// Common BMD0/BTX0 Nitro G3D file and section headers.
#include "runtime/src/nitro/g3d.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <bit>
#include <cmath>
#include <limits>
#include <unordered_map>

namespace portemon::runtime::nitro::g3d {
namespace {

Result<File> malformed(std::string context) {
    return Result<File>::failure(Error{ErrorCode::invalid_input, std::move(context)});
}

Result<Dictionary> malformed_dictionary(std::string context) {
    return Result<Dictionary>::failure(Error{ErrorCode::invalid_input, std::move(context)});
}

Result<std::vector<ModelReference>> malformed_models(std::string context) {
    return Result<std::vector<ModelReference>>::failure(
        Error{ErrorCode::invalid_input, std::move(context)});
}

Result<std::vector<SrtAnimation>> malformed_srt(std::string context) {
    return Result<std::vector<SrtAnimation>>::failure(
        Error{ErrorCode::invalid_input, std::move(context)});
}

Result<std::vector<JointAnimation>> malformed_jnt(std::string context) {
    return Result<std::vector<JointAnimation>>::failure(
        Error{ErrorCode::invalid_input, std::move(context)});
}

Result<std::vector<PatternAnimation>> malformed_pattern(std::string context) {
    return Result<std::vector<PatternAnimation>>::failure(
        Error{ErrorCode::invalid_input, std::move(context)});
}

Result<std::vector<MaterialAnimation>> malformed_material(std::string context) {
    return Result<std::vector<MaterialAnimation>>::failure(
        Error{ErrorCode::invalid_input, std::move(context)});
}

std::int32_t signed_u32(std::uint32_t value) {
    return value <= 0x7fffffffU
               ? static_cast<std::int32_t>(value)
               : static_cast<std::int32_t>(static_cast<std::int64_t>(value) - 0x100000000LL);
}

float fx32(std::uint32_t value) { return static_cast<float>(signed_u32(value)) / 4096.0F; }

float fx16(std::uint16_t value) {
    const std::int32_t signed_value =
        value <= 0x7fffU ? value : static_cast<std::int32_t>(value) - 0x10000;
    return static_cast<float>(signed_value) / 4096.0F;
}

struct SrtChannelView final {
    std::uint32_t flag;
    std::uint32_t value_or_offset;
    std::size_t key_offset;
    std::uint8_t rate;
    std::uint32_t limit;
    std::string storage;
    bool constant;
    bool rotation;
};

Result<SrtChannelView> read_srt_channel(const codec::Reader& reader, std::size_t record,
                                        std::size_t at, bool rotation) {
    const auto flag = reader.u32le(at);
    const auto value_or_offset = reader.u32le(at + 4U);
    if (!flag || !value_or_offset)
        return Result<SrtChannelView>::failure(
            Error{ErrorCode::invalid_input, "NSBTA_CHANNEL_OUT_OF_BOUNDS"});
    const bool constant = (flag.value() & 0x20000000U) != 0;
    const std::uint8_t rate = (flag.value() & 0x40000000U) != 0   ? 2U
                              : (flag.value() & 0x80000000U) != 0 ? 4U
                                                                  : 1U;
    return Result<SrtChannelView>::success(
        SrtChannelView{flag.value(), value_or_offset.value(), record + value_or_offset.value(),
                       rate, flag.value() & 0xffffU,
                       (flag.value() & 0x10000000U) != 0 ? "fx16" : "fx32", constant, rotation});
}

Result<SrtChannel> project_srt_channel(const codec::Reader& reader, const SrtChannelView& channel,
                                       std::size_t section_size,
                                       std::optional<std::size_t> next_curve) {
    if (channel.constant)
        return Result<SrtChannel>::success(channel.value_or_offset);
    if (channel.limit == 0)
        return Result<SrtChannel>::failure(
            Error{ErrorCode::invalid_input, "NSBTA_CURVE_HAS_ZERO_LIMIT"});
    const std::size_t stride = channel.rotation || channel.storage == "fx32" ? 4U : 2U;
    if (channel.key_offset > section_size)
        return Result<SrtChannel>::failure(
            Error{ErrorCode::invalid_input, "NSBTA_CURVE_KEYS_OUT_OF_BOUNDS"});
    std::size_t available = section_size - channel.key_offset;
    if (next_curve) {
        if (*next_curve <= channel.key_offset)
            return Result<SrtChannel>::failure(
                Error{ErrorCode::invalid_input, "NSBTA_CURVE_ORDER_INVALID"});
        available = std::min(available, *next_curve - channel.key_offset);
    }
    const std::size_t count = std::min<std::size_t>(channel.limit, available / stride);
    SrtCurve curve{channel.rate, channel.limit, channel.storage, {}};
    curve.keys.reserve(count);
    for (std::size_t index = 0; index < count; ++index) {
        const std::size_t at = channel.key_offset + index * stride;
        if (channel.rotation || channel.storage == "fx32") {
            const auto word = reader.u32le(at);
            if (!word)
                return Result<SrtChannel>::failure(
                    Error{ErrorCode::invalid_input, "NSBTA_CURVE_KEYS_OUT_OF_BOUNDS"});
            curve.keys.push_back(word.value());
        } else {
            const auto half = reader.u16le(at);
            if (!half)
                return Result<SrtChannel>::failure(
                    Error{ErrorCode::invalid_input, "NSBTA_CURVE_KEYS_OUT_OF_BOUNDS"});
            const std::int32_t signed_value =
                half.value() <= 0x7fffU ? half.value()
                                        : static_cast<std::int32_t>(half.value()) - 0x10000;
            curve.keys.push_back(signed_value);
        }
    }
    return Result<SrtChannel>::success(std::move(curve));
}

} // namespace

Result<File> decode_file(std::span<const std::byte> source,
                         std::optional<std::string_view> expected_magic) {
    constexpr std::size_t header_size = 0x10;
    if (source.size() < header_size)
        return malformed("NITRO_FILE_TOO_SMALL");

    const codec::Reader reader(source);
    const auto magic = reader.ascii(0, 4);
    const auto bom = reader.u16le(4);
    const auto version = reader.u16le(6);
    const auto file_size = reader.u32le(8);
    const auto declared_header_size = reader.u16le(12);
    const auto section_count = reader.u16le(14);
    if (!magic || !bom || !version || !file_size || !declared_header_size || !section_count)
        return malformed("NITRO_FILE_HEADER_OUT_OF_BOUNDS");
    if (expected_magic && magic.value() != *expected_magic)
        return malformed("NITRO_FILE_BAD_MAGIC");
    if (bom.value() != 0xfeffU)
        return malformed("NITRO_FILE_BAD_BOM");
    if (file_size.value() != source.size())
        return malformed("NITRO_FILE_BAD_SIZE");

    File file{magic.value(),
              version.value(),
              file_size.value(),
              declared_header_size.value(),
              source,
              {}};
    file.sections.reserve(section_count.value());
    std::uint32_t previous_offset = 0;
    for (std::uint32_t index = 0; index < section_count.value(); ++index) {
        const std::size_t table_offset = header_size + static_cast<std::size_t>(index) * 4U;
        const auto offset = reader.u32le(table_offset);
        if (!offset)
            return malformed("NITRO_FILE_SECTION_TABLE_OUT_OF_BOUNDS");
        if ((index != 0 && offset.value() <= previous_offset) || offset.value() > source.size() ||
            8U > source.size() - offset.value())
            return malformed("NITRO_FILE_BAD_SECTION_ORDER_OR_BOUNDS");

        const auto section_magic = reader.ascii(offset.value(), 4);
        const auto section_size = reader.u32le(static_cast<std::size_t>(offset.value()) + 4U);
        if (!section_magic || !section_size || section_size.value() < 8U ||
            section_size.value() > source.size() - offset.value())
            return malformed("NITRO_FILE_SECTION_BAD_SIZE");
        const auto section_bytes = reader.bytes(offset.value(), section_size.value());
        if (!section_bytes)
            return malformed("NITRO_FILE_SECTION_OUT_OF_BOUNDS");
        file.sections.push_back(Section{index, section_magic.value(), offset.value(),
                                        section_size.value(), section_bytes.value()});
        previous_offset = offset.value();
    }
    return Result<File>::success(std::move(file));
}

namespace {

struct SrtPendingTarget final {
    std::uint32_t index;
    std::string name;
    std::array<SrtChannelView, 5> channels;
};

Failure invalid_input_failure(std::string context) {
    return Failure{Error{ErrorCode::invalid_input, std::move(context)}};
}

Result<SrtAnimation> decode_srt_entry(const codec::Reader& reader, std::size_t section_size,
                                      const DictionaryEntry& entry) {
    const codec::Reader entry_reader(entry.bytes);
    const auto record_offset = entry_reader.u32le(0);
    if (!record_offset)
        return invalid_input_failure("NSBTA_RECORD_REFERENCE_OUT_OF_BOUNDS");
    const std::size_t record = record_offset.value();
    const auto frame_count = reader.u16le(record + 4U);
    const auto target_count = reader.u8(record + 9U);
    const auto target_offset = reader.u16le(record + 14U);
    if (!frame_count || !target_count || !target_offset || frame_count.value() == 0)
        return invalid_input_failure("NSBTA_RECORD_HEADER_OUT_OF_BOUNDS");
    const std::size_t table = record + 8U + target_offset.value();
    const auto stride = reader.u16le(table);
    const auto name_offset = reader.u16le(table + 2U);
    if (!stride || !name_offset || stride.value() < 40U)
        return invalid_input_failure("NSBTA_TARGET_TABLE_OUT_OF_BOUNDS");
    std::vector<SrtPendingTarget> pending;
    pending.reserve(target_count.value());
    std::vector<std::size_t> curve_offsets;
    for (std::size_t index = 0; index < target_count.value(); ++index) {
        const std::size_t target =
            record + 12U + target_offset.value() + static_cast<std::size_t>(stride.value()) * index;
        const auto name = reader.ascii(table + name_offset.value() + index * 16U, 16);
        if (!name)
            return invalid_input_failure("NSBTA_TARGET_NAME_OUT_OF_BOUNDS");
        std::string target_name = name.value();
        while (!target_name.empty() && target_name.back() == '\0')
            target_name.pop_back();
        std::array<SrtChannelView, 5> channels;
        constexpr std::array<std::size_t, 5> channel_offsets{0, 8, 16, 24, 32};
        for (std::size_t channel = 0; channel < channels.size(); ++channel) {
            const auto decoded =
                read_srt_channel(reader, record, target + channel_offsets[channel], channel == 2);
            if (!decoded)
                return invalid_input_failure(decoded.error().context);
            channels[channel] = decoded.value();
            if (!channels[channel].constant)
                curve_offsets.push_back(channels[channel].key_offset);
        }
        pending.push_back(
            SrtPendingTarget{static_cast<std::uint32_t>(index), std::move(target_name), channels});
    }
    std::sort(curve_offsets.begin(), curve_offsets.end());
    curve_offsets.erase(std::unique(curve_offsets.begin(), curve_offsets.end()),
                        curve_offsets.end());
    SrtAnimation animation{entry.name, frame_count.value(), {}};
    animation.targets.reserve(pending.size());
    for (const SrtPendingTarget& target : pending) {
        std::array<SrtChannel, 5> projected;
        for (std::size_t channel_index = 0; channel_index < projected.size(); ++channel_index) {
            const SrtChannelView& channel = target.channels[channel_index];
            std::optional<std::size_t> next;
            if (!channel.constant) {
                const auto found = std::upper_bound(curve_offsets.begin(), curve_offsets.end(),
                                                    channel.key_offset);
                if (found != curve_offsets.end())
                    next = *found;
            }
            auto value = project_srt_channel(reader, channel, section_size, next);
            if (!value)
                return invalid_input_failure(value.error().context);
            projected[channel_index] = std::move(value).value();
            if (const auto* curve = std::get_if<SrtCurve>(&projected[channel_index]);
                curve && curve->limit != animation.frame_count)
                return invalid_input_failure("NSBTA_CURVE_LIMIT_MISMATCH");
        }
        animation.targets.push_back(SrtTarget{target.index, target.name, std::move(projected[3]),
                                              std::move(projected[4]), std::move(projected[2]),
                                              std::move(projected[0]), std::move(projected[1])});
    }
    return Result<SrtAnimation>::success(std::move(animation));
}

} // namespace

Result<std::vector<SrtAnimation>> decode_nsbta(std::span<const std::byte> source) {
    const auto file = decode_file(source, "BTA0");
    if (!file)
        return malformed_srt(file.error().context);
    const Section* section = find_section(file.value(), "SRT0");
    if (!section)
        return malformed_srt("NSBTA_NO_SRT0");
    const auto dictionary = decode_dictionary(section->bytes, 8);
    if (!dictionary)
        return malformed_srt(dictionary.error().context);

    const codec::Reader reader(section->bytes);
    std::vector<SrtAnimation> animations;
    animations.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        auto animation = decode_srt_entry(reader, section->bytes.size(), entry);
        if (!animation)
            return malformed_srt(animation.error().context);
        animations.push_back(std::move(animation).value());
    }
    return Result<std::vector<SrtAnimation>>::success(std::move(animations));
}

namespace {

struct NsbcaPendingCurve final {
    std::size_t key_base;
    std::uint8_t keys_per_value;
    bool rotation;
    JointChannel* channel;
};

struct NsbcaRecordHeader final {
    std::size_t record;
    std::uint16_t frame_count;
    std::uint16_t target_count;
    std::uint32_t animation_flags;
    std::uint32_t rotation_offset;
    std::uint32_t compressed_rotation_offset;
};

Result<NsbcaRecordHeader> read_nsbca_record(const codec::Reader& reader,
                                            std::span<const std::byte> entry_bytes,
                                            std::size_t section_size) {
    const codec::Reader entry_reader(entry_bytes);
    const auto offset = entry_reader.u32le(0);
    if (!offset)
        return Result<NsbcaRecordHeader>::failure(
            Error{ErrorCode::invalid_input, "NSBCA_RECORD_REFERENCE_OUT_OF_BOUNDS"});
    const std::size_t record = offset.value();
    const auto magic = reader.ascii(record, 4);
    const auto frame_count = reader.u16le(record + 4U);
    const auto target_count = reader.u16le(record + 6U);
    const auto animation_flags = reader.u32le(record + 8U);
    const auto rotation_offset = reader.u32le(record + 12U);
    const auto compressed_rotation_offset = reader.u32le(record + 16U);
    if (!magic || magic.value() != std::string("J\0AC", 4) || !frame_count ||
        frame_count.value() == 0 || !target_count || !animation_flags || !rotation_offset ||
        !compressed_rotation_offset)
        return Result<NsbcaRecordHeader>::failure(
            Error{ErrorCode::invalid_input, "NSBCA_RECORD_HEADER_OUT_OF_BOUNDS"});
    if (target_count.value() > 256U)
        return Result<NsbcaRecordHeader>::failure(
            Error{ErrorCode::invalid_input, "NSBCA_TARGET_COUNT_EXCEEDS_NODE_LIMIT"});
    if (record > section_size)
        return Result<NsbcaRecordHeader>::failure(
            Error{ErrorCode::invalid_input, "NSBCA_RECORD_OUT_OF_BOUNDS"});
    const auto target_offsets =
        reader.bytes(record + 20U, static_cast<std::size_t>(target_count.value()) * 2U);
    if (!target_offsets)
        return Result<NsbcaRecordHeader>::failure(
            Error{ErrorCode::invalid_input, "NSBCA_TARGET_TABLE_OUT_OF_BOUNDS"});
    return Result<NsbcaRecordHeader>::success(NsbcaRecordHeader{
        record, frame_count.value(), target_count.value(), animation_flags.value(),
        rotation_offset.value(), compressed_rotation_offset.value()});
}

void note_nsbca_rotation(std::uint32_t value, std::optional<std::uint16_t>& highest_pivot,
                         std::optional<std::uint16_t>& highest_compressed) {
    const std::uint16_t index = static_cast<std::uint16_t>(value & 0x7fffU);
    if ((value & 0x8000U) != 0)
        highest_pivot = std::max(highest_pivot.value_or(0), index);
    else
        highest_compressed = std::max(highest_compressed.value_or(0), index);
}

bool read_nsbca_curve_channel(const codec::Reader& reader, std::size_t record, std::size_t& cursor,
                              std::vector<NsbcaPendingCurve>& curves, std::uint8_t keys_per_value,
                              bool rotation, JointChannel& channel) {
    const auto flag = reader.u32le(cursor);
    const auto curve_offset = reader.u32le(cursor + 4U);
    if (!flag || !curve_offset)
        return false;
    const std::uint8_t rate = (flag.value() & 0x40000000U) != 0   ? 2U
                              : (flag.value() & 0x80000000U) != 0 ? 4U
                                                                  : 1U;
    const std::uint32_t limit = (flag.value() >> 16U) & 0x1fffU;
    channel.source = JointChannelSource::curve;
    channel.curve =
        JointCurve{rate, limit, (flag.value() & 0x20000000U) != 0 ? "fx16" : "fx32", {}};
    curves.push_back(
        NsbcaPendingCurve{record + curve_offset.value(), keys_per_value, rotation, &channel});
    cursor += 8U;
    return true;
}

Result<std::monostate> decode_nsbca_target(const codec::Reader& reader, std::size_t section_size,
                                           std::size_t record, std::size_t target_index,
                                           JointTarget& target,
                                           std::vector<NsbcaPendingCurve>& curves,
                                           std::optional<std::uint16_t>& highest_pivot,
                                           std::optional<std::uint16_t>& highest_compressed) {
    const auto fail = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
    const auto target_relative = reader.u16le(record + 20U + target_index * 2U);
    if (!target_relative || record > section_size ||
        target_relative.value() > section_size - record)
        return fail("NSBCA_TARGET_OFFSET_OUT_OF_BOUNDS");
    const std::size_t target_at = record + target_relative.value();
    const auto flags = reader.u32le(target_at);
    if (!flags)
        return fail("NSBCA_TARGET_FLAGS_OUT_OF_BOUNDS");
    target.index = static_cast<std::uint32_t>(target_index);
    target.node_index = static_cast<std::uint8_t>(flags.value() >> 24U);
    target.flags = flags.value();
    if ((flags.value() & 0x1U) != 0) {
        for (JointChannel& channel : target.trans)
            channel.source = JointChannelSource::identity;
        target.rot.source = JointChannelSource::identity;
        for (JointChannel& channel : target.scale)
            channel.source = JointChannelSource::identity;
        return Result<std::monostate>::success();
    }
    std::size_t cursor = target_at + 4U;
    const auto trans_source = (flags.value() & 0x2U) != 0   ? JointChannelSource::identity
                              : (flags.value() & 0x4U) != 0 ? JointChannelSource::model
                                                            : JointChannelSource::curve;
    for (std::size_t axis = 0; axis < target.trans.size(); ++axis) {
        const std::uint32_t constant_bit = 0x8U << axis;
        JointChannel& channel = target.trans[axis];
        if (trans_source != JointChannelSource::curve) {
            channel.source = trans_source;
        } else if ((flags.value() & constant_bit) != 0) {
            const auto value = reader.u32le(cursor);
            if (!value)
                return fail("NSBCA_TRANS_CONSTANT_OUT_OF_BOUNDS");
            channel = JointChannel{JointChannelSource::constant, value.value(), 0, std::nullopt};
            cursor += 4U;
        } else if (!read_nsbca_curve_channel(reader, record, cursor, curves, 1, false, channel)) {
            return fail("NSBCA_TRANS_CURVE_OUT_OF_BOUNDS");
        }
    }

    JointChannel& rotation = target.rot;
    if ((flags.value() & 0x40U) != 0)
        rotation.source = JointChannelSource::identity;
    else if ((flags.value() & 0x80U) != 0)
        rotation.source = JointChannelSource::model;
    else if ((flags.value() & 0x100U) != 0) {
        const auto value = reader.u32le(cursor);
        if (!value)
            return fail("NSBCA_ROT_CONSTANT_OUT_OF_BOUNDS");
        rotation = JointChannel{JointChannelSource::constant, value.value(), 0, std::nullopt};
        note_nsbca_rotation(value.value(), highest_pivot, highest_compressed);
        cursor += 4U;
    } else if (!read_nsbca_curve_channel(reader, record, cursor, curves, 1, true, rotation)) {
        return fail("NSBCA_ROT_CURVE_OUT_OF_BOUNDS");
    }

    const auto scale_source = (flags.value() & 0x200U) != 0   ? JointChannelSource::identity
                              : (flags.value() & 0x400U) != 0 ? JointChannelSource::model
                                                              : JointChannelSource::curve;
    for (std::size_t axis = 0; axis < target.scale.size(); ++axis) {
        const std::uint32_t constant_bit = 0x800U << axis;
        JointChannel& channel = target.scale[axis];
        if (scale_source != JointChannelSource::curve) {
            channel.source = scale_source;
        } else if ((flags.value() & constant_bit) != 0) {
            const auto value = reader.u32le(cursor);
            const auto inverse = reader.u32le(cursor + 4U);
            if (!value || !inverse)
                return fail("NSBCA_SCALE_CONSTANT_OUT_OF_BOUNDS");
            channel = JointChannel{JointChannelSource::constant, value.value(), inverse.value(),
                                   std::nullopt};
            cursor += 8U;
        } else if (!read_nsbca_curve_channel(reader, record, cursor, curves, 2, false, channel)) {
            return fail("NSBCA_SCALE_CURVE_OUT_OF_BOUNDS");
        }
    }
    return Result<std::monostate>::success();
}

std::optional<Result<std::monostate>> read_nsbca_key_value(const codec::Reader& reader,
                                                           std::size_t at, std::size_t word_size,
                                                           bool rotation, std::int64_t& value) {
    if (word_size == 2U) {
        const auto word = reader.u16le(at);
        if (!word)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "NSBCA_CURVE_KEYS_OUT_OF_BOUNDS"});
        value = rotation
                    ? static_cast<std::int64_t>(word.value())
                    : (word.value() <= 0x7fffU ? word.value()
                                               : static_cast<std::int32_t>(word.value()) - 0x10000);
        return std::nullopt;
    }
    const auto word = reader.u32le(at);
    if (!word)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "NSBCA_CURVE_KEYS_OUT_OF_BOUNDS"});
    value = word.value();
    return std::nullopt;
}

Result<std::monostate> fill_nsbca_curves(const codec::Reader& reader, std::size_t section_size,
                                         const std::vector<NsbcaPendingCurve>& curves,
                                         std::uint16_t frame_count, std::size_t& decoded_elements,
                                         std::optional<std::uint16_t>& highest_pivot,
                                         std::optional<std::uint16_t>& highest_compressed) {
    const auto fail = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
    constexpr std::size_t max_decoded_elements = 1U << 20;
    std::vector<std::size_t> key_bases;
    key_bases.reserve(curves.size());
    for (const NsbcaPendingCurve& curve : curves)
        key_bases.push_back(curve.key_base);
    std::sort(key_bases.begin(), key_bases.end());
    key_bases.erase(std::unique(key_bases.begin(), key_bases.end()), key_bases.end());
    for (const NsbcaPendingCurve& pending : curves) {
        if (!pending.channel->curve)
            return fail("NSBCA_CURVE_LIMIT_MISMATCH");
        JointCurve& curve = *pending.channel->curve;
        if (curve.limit == 0 || curve.limit != frame_count)
            return fail("NSBCA_CURVE_LIMIT_MISMATCH");
        const auto next = std::upper_bound(key_bases.begin(), key_bases.end(), pending.key_base);
        const std::size_t end = next == key_bases.end() ? section_size : *next;
        if (pending.key_base > end)
            return fail("NSBCA_CURVE_KEYS_OUT_OF_BOUNDS");
        const std::size_t word_size = !pending.rotation && curve.storage == "fx16" ? 2U
                                      : pending.rotation                           ? 2U
                                                                                   : 4U;
        const std::size_t stride = word_size * pending.keys_per_value;
        const std::size_t count =
            std::min<std::size_t>(curve.limit, (end - pending.key_base) / stride);
        curve.keys.reserve(count);
        for (std::size_t key_index = 0; key_index < count; ++key_index) {
            std::vector<std::int64_t> key;
            key.reserve(pending.keys_per_value);
            for (std::size_t value_index = 0; value_index < pending.keys_per_value; ++value_index) {
                key.push_back(0);
                const std::size_t at =
                    pending.key_base + key_index * stride + value_index * word_size;
                if (auto failed =
                        read_nsbca_key_value(reader, at, word_size, pending.rotation, key.back()))
                    return *failed;
            }
            if (pending.rotation)
                note_nsbca_rotation(static_cast<std::uint32_t>(key.front()), highest_pivot,
                                    highest_compressed);
            decoded_elements += key.size();
            if (decoded_elements > max_decoded_elements)
                return fail("NSBCA_DECODED_ELEMENTS_EXCEED_LIMIT");
            curve.keys.push_back(std::move(key));
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
read_nsbca_rotation_tables(const codec::Reader& reader, const NsbcaRecordHeader& header,
                           JointAnimation& animation,
                           const std::optional<std::uint16_t>& highest_pivot,
                           const std::optional<std::uint16_t>& highest_compressed) {
    const auto fail = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
    if (highest_pivot) {
        animation.rot_data.reserve(static_cast<std::size_t>(*highest_pivot) + 1U);
        for (std::size_t index = 0; index <= *highest_pivot; ++index) {
            const std::size_t at = header.record + header.rotation_offset + index * 6U;
            const auto control = reader.u16le(at);
            const auto a = reader.u16le(at + 2U);
            const auto b = reader.u16le(at + 4U);
            if (!control || !a || !b)
                return fail("NSBCA_ROTATION_TABLE_OUT_OF_BOUNDS");
            animation.rot_data.push_back({control.value(), static_cast<std::int16_t>(a.value()),
                                          static_cast<std::int16_t>(b.value())});
        }
    }
    if (highest_compressed) {
        animation.pivot_data.reserve(static_cast<std::size_t>(*highest_compressed) + 1U);
        for (std::size_t index = 0; index <= *highest_compressed; ++index) {
            std::array<std::int16_t, 5> values{};
            for (std::size_t value_index = 0; value_index < values.size(); ++value_index) {
                const auto value = reader.u16le(header.record + header.compressed_rotation_offset +
                                                index * 10U + value_index * 2U);
                if (!value)
                    return fail("NSBCA_PIVOT_TABLE_OUT_OF_BOUNDS");
                values[value_index] = static_cast<std::int16_t>(value.value());
            }
            animation.pivot_data.push_back(values);
        }
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<std::vector<JointAnimation>> decode_nsbca(std::span<const std::byte> source) {
    const auto file = decode_file(source, "BCA0");
    if (!file)
        return malformed_jnt(file.error().context);
    const Section* section = find_section(file.value(), "JNT0");
    if (!section)
        return malformed_jnt("NSBCA_NO_JNT0");
    const auto dictionary = decode_dictionary(section->bytes, 8);
    if (!dictionary)
        return malformed_jnt(dictionary.error().context);

    const codec::Reader reader(section->bytes);
    // Decoded-element budget: aliased records may repeat one key block
    // per target, so file size alone does not bound the output.
    std::size_t decoded_elements = 0;
    std::vector<JointAnimation> animations;
    animations.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        const auto header = read_nsbca_record(reader, entry.bytes, section->bytes.size());
        if (!header)
            return malformed_jnt(header.error().context);
        JointAnimation animation{
            entry.name, header.value().frame_count, header.value().animation_flags, {}, {}, {}};
        animation.targets.reserve(header.value().target_count);
        std::vector<NsbcaPendingCurve> curves;
        std::optional<std::uint16_t> highest_pivot;
        std::optional<std::uint16_t> highest_compressed;
        for (std::size_t target_index = 0; target_index < header.value().target_count;
             ++target_index) {
            animation.targets.emplace_back();
            if (auto decoded = decode_nsbca_target(
                    reader, section->bytes.size(), header.value().record, target_index,
                    animation.targets.back(), curves, highest_pivot, highest_compressed);
                !decoded)
                return malformed_jnt(decoded.error().context);
        }
        if (auto filled =
                fill_nsbca_curves(reader, section->bytes.size(), curves, header.value().frame_count,
                                  decoded_elements, highest_pivot, highest_compressed);
            !filled)
            return malformed_jnt(filled.error().context);
        if (auto tables = read_nsbca_rotation_tables(reader, header.value(), animation,
                                                     highest_pivot, highest_compressed);
            !tables)
            return malformed_jnt(tables.error().context);
        animations.push_back(std::move(animation));
    }
    return Result<std::vector<JointAnimation>>::success(std::move(animations));
}

Result<std::vector<PatternAnimation>> decode_nsbtp(std::span<const std::byte> source) {
    const auto file = decode_file(source, "BTP0");
    if (!file)
        return malformed_pattern(file.error().context);
    const Section* section = find_section(file.value(), "PAT0");
    if (!section)
        return malformed_pattern("NSBTP_NO_PAT0");
    const auto dictionary = decode_dictionary(section->bytes, 8);
    if (!dictionary)
        return malformed_pattern(dictionary.error().context);

    const codec::Reader reader(section->bytes);
    std::vector<PatternAnimation> animations;
    animations.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        const codec::Reader entry_reader(entry.bytes);
        const auto record_offset = entry_reader.u32le(0);
        if (!record_offset)
            return malformed_pattern("NSBTP_RECORD_REFERENCE_OUT_OF_BOUNDS");
        const std::size_t record = record_offset.value();
        const auto frame_count = reader.u16le(record + 4U);
        const auto texture_count = reader.u8(record + 6U);
        const auto palette_count = reader.u8(record + 7U);
        const auto texture_names_offset = reader.u16le(record + 8U);
        const auto palette_names_offset = reader.u16le(record + 10U);
        const auto target_count = reader.u8(record + 13U);
        const auto target_offset = reader.u16le(record + 18U);
        if (!frame_count || !texture_count || !palette_count || !texture_names_offset ||
            !palette_names_offset || !target_count || !target_offset || frame_count.value() == 0)
            return malformed_pattern("NSBTP_RECORD_HEADER_OUT_OF_BOUNDS");

        const std::size_t table = record + 0x0cU + target_offset.value();
        const auto stride = reader.u16le(table);
        const auto names_offset = reader.u16le(table + 2U);
        if (!stride || !names_offset || stride.value() < 8U)
            return malformed_pattern("NSBTP_TARGET_TABLE_OUT_OF_BOUNDS");

        PatternAnimation animation{entry.name, frame_count.value(), {}, {}, {}};
        auto read_names = [&](std::uint16_t offset, std::uint8_t count,
                              std::vector<std::string>& names) -> bool {
            names.reserve(count);
            for (std::size_t index = 0; index < count; ++index) {
                const auto raw_name = reader.ascii(record + offset + index * 16U, 16U);
                if (!raw_name)
                    return false;
                std::string name = raw_name.value();
                if (const std::size_t terminator = name.find('\0'); terminator != std::string::npos)
                    name.resize(terminator);
                names.push_back(std::move(name));
            }
            return true;
        };
        if (!read_names(texture_names_offset.value(), texture_count.value(),
                        animation.texture_names) ||
            !read_names(palette_names_offset.value(), palette_count.value(),
                        animation.palette_names))
            return malformed_pattern("NSBTP_NAME_TABLE_OUT_OF_BOUNDS");

        animation.targets.reserve(target_count.value());
        for (std::size_t index = 0; index < target_count.value(); ++index) {
            const std::size_t target_record = table + 4U + stride.value() * index;
            const auto key_count = reader.u32le(target_record);
            const auto rate_word = reader.u16le(target_record + 4U);
            const auto keys_offset = reader.u16le(target_record + 6U);
            if (!key_count || !rate_word || !keys_offset)
                return malformed_pattern("NSBTP_KEY_RECORD_OUT_OF_BOUNDS");
            const auto target_name = reader.ascii(table + names_offset.value() + index * 16U, 16U);
            if (!target_name)
                return malformed_pattern("NSBTP_TARGET_NAME_OUT_OF_BOUNDS");
            std::string name = target_name.value();
            if (const std::size_t terminator = name.find('\0'); terminator != std::string::npos)
                name.resize(terminator);
            PatternTarget target{static_cast<std::uint32_t>(index),
                                 std::move(name),
                                 static_cast<std::int16_t>(rate_word.value()),
                                 {}};
            const std::size_t keys_base = record + keys_offset.value();
            if (keys_base > section->bytes.size() ||
                key_count.value() > (section->bytes.size() - keys_base) / 4U)
                return malformed_pattern("NSBTP_KEY_COUNT_OUT_OF_BOUNDS");
            target.keys.reserve(key_count.value());
            for (std::size_t key_index = 0; key_index < key_count.value(); ++key_index) {
                const std::size_t key = record + keys_offset.value() + key_index * 4U;
                const auto frame = reader.u16le(key);
                const auto texture = reader.u8(key + 2U);
                const auto palette = reader.u8(key + 3U);
                if (!frame || !texture || !palette)
                    return malformed_pattern("NSBTP_KEY_OUT_OF_BOUNDS");
                target.keys.push_back(PatternKey{frame.value(), texture.value(), palette.value()});
            }
            animation.targets.push_back(std::move(target));
        }
        animations.push_back(std::move(animation));
    }
    return Result<std::vector<PatternAnimation>>::success(std::move(animations));
}

namespace {

struct NsbmaPendingChannel final {
    std::uint32_t flag;
    bool alpha;
};

struct NsbmaPendingTarget final {
    std::uint32_t index;
    std::string name;
    std::array<NsbmaPendingChannel, 5> channels;
};

Result<MaterialChannel> project_nsbma_channel(const codec::Reader& reader, std::size_t record,
                                              std::size_t section_size,
                                              const std::vector<std::size_t>& curve_bases,
                                              const NsbmaPendingChannel& channel) {
    const std::uint32_t flag = channel.flag;
    const bool constant = (flag & 0x20000000U) != 0;
    const std::uint32_t offset_or_value = flag & 0xffffU;
    const std::uint8_t rate = (flag & 0x40000000U) != 0 ? 2U : (flag & 0x80000000U) != 0 ? 4U : 1U;
    const std::uint16_t limit = static_cast<std::uint16_t>((flag >> 16U) & 0x1fffU);
    MaterialChannel projected{constant ? MaterialChannelSource::constant
                                       : MaterialChannelSource::curve,
                              static_cast<std::uint16_t>(offset_or_value),
                              limit,
                              rate,
                              channel.alpha,
                              {}};
    if (constant)
        return Result<MaterialChannel>::success(std::move(projected));
    if (offset_or_value == 0)
        return invalid_input_failure("NSBMA_COMPILE_ABSENT_CHANNEL");
    const std::size_t base = record + offset_or_value;
    const auto next = std::upper_bound(curve_bases.begin(), curve_bases.end(), base);
    const std::size_t bound =
        next == curve_bases.end() ? section_size : std::min(section_size, *next);
    if (base > bound)
        return invalid_input_failure("NSBMA_CURVE_KEYS_OUT_OF_BOUNDS");
    const std::size_t stride_bytes = channel.alpha ? 1U : 2U;
    const std::size_t count = std::min<std::size_t>(limit, (bound - base) / stride_bytes);
    projected.keys.reserve(count);
    for (std::size_t key_index = 0; key_index < count; ++key_index) {
        if (channel.alpha) {
            const auto key = reader.u8(base + key_index);
            if (key)
                projected.keys.push_back(key.value());
        } else {
            const auto key = reader.u16le(base + key_index * 2U);
            if (key)
                projected.keys.push_back(key.value());
        }
    }
    return Result<MaterialChannel>::success(std::move(projected));
}

Result<MaterialAnimation> decode_nsbma_entry(const codec::Reader& reader, std::size_t section_size,
                                             const DictionaryEntry& entry) {
    const codec::Reader entry_reader(entry.bytes);
    const auto record_offset = entry_reader.u32le(0);
    if (!record_offset)
        return invalid_input_failure("NSBMA_RECORD_REFERENCE_OUT_OF_BOUNDS");
    const std::size_t record = record_offset.value();
    const auto frame_count = reader.u16le(record + 4U);
    const auto target_count = reader.u8(record + 9U);
    const auto target_offset = reader.u16le(record + 14U);
    if (!frame_count || frame_count.value() == 0 || !target_count || !target_offset)
        return invalid_input_failure("NSBMA_RECORD_HEADER_OUT_OF_BOUNDS");
    const std::size_t table = record + 8U + target_offset.value();
    const auto stride = reader.u16le(table);
    const auto names_offset = reader.u16le(table + 2U);
    if (!stride || !names_offset || stride.value() < 20U)
        return invalid_input_failure("NSBMA_TARGET_TABLE_OUT_OF_BOUNDS");

    std::vector<NsbmaPendingTarget> pending;
    pending.reserve(target_count.value());
    std::vector<std::size_t> curve_bases;
    for (std::size_t index = 0; index < target_count.value(); ++index) {
        const std::size_t target_record =
            record + 0x0cU + target_offset.value() + stride.value() * index;
        const auto target_name = reader.ascii(table + names_offset.value() + index * 16U, 16U);
        if (!target_name)
            return invalid_input_failure("NSBMA_TARGET_NAME_OUT_OF_BOUNDS");
        std::string name = target_name.value();
        if (const std::size_t terminator = name.find('\0'); terminator != std::string::npos)
            name.resize(terminator);
        NsbmaPendingTarget target{static_cast<std::uint32_t>(index), std::move(name), {}};
        for (std::size_t channel = 0; channel < target.channels.size(); ++channel) {
            const auto flag = reader.u32le(target_record + channel * 4U);
            if (!flag)
                return invalid_input_failure("NSBMA_TARGET_RECORD_OUT_OF_BOUNDS");
            target.channels[channel] = NsbmaPendingChannel{flag.value(), channel == 4U};
            if ((flag.value() & 0x20000000U) == 0)
                curve_bases.push_back(record + (flag.value() & 0xffffU));
        }
        pending.push_back(std::move(target));
    }
    std::sort(curve_bases.begin(), curve_bases.end());
    curve_bases.erase(std::unique(curve_bases.begin(), curve_bases.end()), curve_bases.end());

    MaterialAnimation animation{entry.name, frame_count.value(), {}};
    animation.targets.reserve(pending.size());
    for (NsbmaPendingTarget& source_target : pending) {
        MaterialTarget target{source_target.index, std::move(source_target.name), {}};
        for (std::size_t channel_index = 0; channel_index < source_target.channels.size();
             ++channel_index) {
            const NsbmaPendingChannel channel = source_target.channels[channel_index];
            auto projected =
                project_nsbma_channel(reader, record, section_size, curve_bases, channel);
            if (!projected)
                return invalid_input_failure(projected.error().context);
            target.channels[channel_index] = std::move(projected).value();
        }
        animation.targets.push_back(std::move(target));
    }
    return Result<MaterialAnimation>::success(std::move(animation));
}

} // namespace

Result<std::vector<MaterialAnimation>> decode_nsbma(std::span<const std::byte> source) {
    const auto file = decode_file(source, "BMA0");
    if (!file)
        return malformed_material(file.error().context);
    const Section* section = find_section(file.value(), "MAT0");
    if (!section)
        return malformed_material("NSBMA_NO_MAT0");
    const auto dictionary = decode_dictionary(section->bytes, 8);
    if (!dictionary)
        return malformed_material(dictionary.error().context);

    const codec::Reader reader(section->bytes);
    std::vector<MaterialAnimation> animations;
    animations.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        auto animation = decode_nsbma_entry(reader, section->bytes.size(), entry);
        if (!animation)
            return malformed_material(animation.error().context);
        animations.push_back(std::move(animation).value());
    }
    return Result<std::vector<MaterialAnimation>>::success(std::move(animations));
}

const Section* find_section(const File& file, std::string_view magic) noexcept {
    for (const Section& section : file.sections)
        if (section.magic == magic)
            return &section;
    return nullptr;
}

Result<Dictionary> decode_dictionary(std::span<const std::byte> source, std::size_t base) {
    constexpr std::size_t header_size = 8;
    constexpr std::size_t name_size = 16;
    const codec::Reader reader(source);
    const auto header = reader.bytes(base, header_size);
    if (!header)
        return malformed_dictionary("NITRO_DICT_HEADER_OUT_OF_BOUNDS");

    const auto revision = reader.u8(base);
    const auto count = reader.u8(base + 1U);
    const auto size = reader.u16le(base + 2U);
    const auto entry_offset = reader.u16le(base + 6U);
    if (!revision || !count || !size || !entry_offset)
        return malformed_dictionary("NITRO_DICT_HEADER_OUT_OF_BOUNDS");

    const std::size_t tree_offset = base + header_size;
    const std::size_t tree_size = (static_cast<std::size_t>(count.value()) + 1U) * 4U;
    const auto nodes = reader.bytes(tree_offset, tree_size);
    if (!nodes)
        return malformed_dictionary("NITRO_DICT_TREE_OUT_OF_BOUNDS");

    const std::size_t entry_base = base + entry_offset.value();
    const auto entry_header = reader.bytes(entry_base, 4);
    if (!entry_header)
        return malformed_dictionary("NITRO_DICT_ENTRY_HEADER_OUT_OF_BOUNDS");
    const auto unit_size = reader.u16le(entry_base);
    const auto name_offset = reader.u16le(entry_base + 2U);
    if (!unit_size || !name_offset)
        return malformed_dictionary("NITRO_DICT_ENTRY_HEADER_OUT_OF_BOUNDS");

    const std::size_t data_start = entry_base + 4U;
    const std::size_t names_start = entry_base + name_offset.value();
    Dictionary dictionary{revision.value(),
                          count.value(),
                          size.value(),
                          entry_offset.value(),
                          unit_size.value(),
                          nodes.value(),
                          {}};
    dictionary.entries.reserve(count.value());
    for (std::size_t index = 0; index < count.value(); ++index) {
        const std::size_t data_offset = data_start + index * unit_size.value();
        const auto data = reader.bytes(data_offset, unit_size.value());
        const auto raw_name = reader.ascii(names_start + index * name_size, name_size);
        if (!data || !raw_name)
            return malformed_dictionary("NITRO_DICT_ENTRY_OUT_OF_BOUNDS");

        std::string name = raw_name.value();
        while (!name.empty() && name.back() == '\0')
            name.pop_back();
        for (const DictionaryEntry& previous : dictionary.entries)
            if (previous.name == name)
                return malformed_dictionary("NITRO_DICT_DUPLICATE_NAME");
        dictionary.entries.push_back(DictionaryEntry{static_cast<std::uint32_t>(index),
                                                     std::move(name), data_offset, data.value()});
    }
    return Result<Dictionary>::success(std::move(dictionary));
}

Result<std::vector<ModelReference>> decode_mdl0_models(const File& file) {
    const Section* section = find_section(file, "MDL0");
    if (!section)
        return malformed_models("NSBMD_NO_MDL0");

    // MDL0 begins with its 8-byte block header, followed by the model dictionary.
    const auto dictionary = decode_dictionary(section->bytes, 8);
    if (!dictionary)
        return malformed_models(dictionary.error().context);

    const codec::Reader reader(section->bytes);
    std::vector<ModelReference> models;
    models.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        if (entry.bytes.size() < 4)
            return malformed_models("NSBMD_MODEL_REFERENCE_TOO_SMALL");
        const codec::Reader reference_reader(entry.bytes);
        const auto offset = reference_reader.u32le(0);
        if (!offset)
            return malformed_models("NSBMD_MODEL_REFERENCE_OUT_OF_BOUNDS");
        const auto model_size = reader.u32le(offset.value());
        if (!model_size || model_size.value() < 4)
            return malformed_models("NSBMD_MODEL_HEADER_OUT_OF_BOUNDS");
        const auto model_bytes = reader.bytes(offset.value(), model_size.value());
        if (!model_bytes)
            return malformed_models("NSBMD_MODEL_OUT_OF_BOUNDS");
        models.push_back(
            ModelReference{entry.index, entry.name, offset.value(), model_bytes.value()});
    }
    return Result<std::vector<ModelReference>>::success(std::move(models));
}

Result<ModelHeaderInfo> decode_model_header_info(const ModelReference& model) {
    constexpr std::size_t info_offset = 0x14;
    constexpr std::size_t info_size = 0x2c;
    if (model.bytes.size() < info_offset + info_size)
        return Result<ModelHeaderInfo>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_MODEL_INFO_OUT_OF_BOUNDS"});

    const codec::Reader reader(model.bytes);
    const auto size = reader.u32le(0);
    const auto sbc_offset = reader.u32le(4);
    const auto material_offset = reader.u32le(8);
    const auto shape_offset = reader.u32le(12);
    const auto envelope_offset = reader.u32le(16);
    const std::size_t info = info_offset;
    const auto sbc_type = reader.u8(info);
    const auto scaling_rule = reader.u8(info + 1U);
    const auto texture_matrix_mode = reader.u8(info + 2U);
    const auto node_count = reader.u8(info + 3U);
    const auto material_count = reader.u8(info + 4U);
    const auto shape_count = reader.u8(info + 5U);
    const auto first_unused = reader.u8(info + 6U);
    const auto position_scale = reader.u32le(info + 8U);
    const auto inverse_position_scale = reader.u32le(info + 12U);
    const auto vertex_count = reader.u16le(info + 16U);
    const auto polygon_count = reader.u16le(info + 18U);
    const auto triangle_count = reader.u16le(info + 20U);
    const auto quad_count = reader.u16le(info + 22U);
    if (!size || !sbc_offset || !material_offset || !shape_offset || !envelope_offset ||
        !sbc_type || !scaling_rule || !texture_matrix_mode || !node_count || !material_count ||
        !shape_count || !first_unused || !position_scale || !inverse_position_scale ||
        !vertex_count || !polygon_count || !triangle_count || !quad_count)
        return Result<ModelHeaderInfo>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_MODEL_HEADER_OUT_OF_BOUNDS"});

    ModelInfo model_info{sbc_type.value(),
                         scaling_rule.value(),
                         texture_matrix_mode.value(),
                         node_count.value(),
                         material_count.value(),
                         shape_count.value(),
                         first_unused.value(),
                         fx32(position_scale.value()),
                         fx32(inverse_position_scale.value()),
                         vertex_count.value(),
                         polygon_count.value(),
                         triangle_count.value(),
                         quad_count.value(),
                         {},
                         0.0F,
                         0.0F};
    for (std::size_t index = 0; index < model_info.box.size(); ++index) {
        const auto value = reader.u16le(info + 24U + index * 2U);
        if (!value)
            return Result<ModelHeaderInfo>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MODEL_INFO_OUT_OF_BOUNDS"});
        model_info.box[index] = fx16(value.value());
    }
    const auto box_position_scale = reader.u32le(info + 36U);
    const auto box_inverse_position_scale = reader.u32le(info + 40U);
    if (!box_position_scale || !box_inverse_position_scale)
        return Result<ModelHeaderInfo>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_MODEL_INFO_OUT_OF_BOUNDS"});
    model_info.box_position_scale = fx32(box_position_scale.value());
    model_info.box_inverse_position_scale = fx32(box_inverse_position_scale.value());
    return Result<ModelHeaderInfo>::success(
        ModelHeaderInfo{size.value(), sbc_offset.value(), material_offset.value(),
                        shape_offset.value(), envelope_offset.value(), model_info});
}

namespace {

std::optional<Result<Node>> decode_node_rotation(const codec::Reader& reader, Node& node,
                                                 std::uint16_t flags, std::uint16_t reserved,
                                                 std::size_t& cursor) {
    if ((flags & 0x0008U) != 0) {
        const auto a_raw = reader.u16le(cursor);
        const auto b_raw = reader.u16le(cursor + 2U);
        const std::size_t pivot = (flags >> 4U) & 0x0fU;
        if (!a_raw || !b_raw || pivot > 8U)
            return Result<Node>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_NODE_PIVOT_INVALID_OR_OUT_OF_BOUNDS"});
        constexpr std::array<std::array<std::size_t, 4>, 9> pivot_util{{
            {{4, 5, 7, 8}},
            {{3, 5, 6, 8}},
            {{3, 4, 6, 7}},
            {{1, 2, 7, 8}},
            {{0, 2, 6, 8}},
            {{0, 1, 6, 7}},
            {{1, 2, 4, 5}},
            {{0, 2, 3, 5}},
            {{0, 1, 3, 4}},
        }};
        node.rotation.fill(0.0F);
        node.rotation[pivot] = (flags & 0x0100U) != 0 ? -1.0F : 1.0F;
        const auto& positions = pivot_util[pivot];
        const float a = fx16(a_raw.value());
        const float b = fx16(b_raw.value());
        node.rotation[positions[0]] = a;
        node.rotation[positions[1]] = b;
        node.rotation[positions[2]] = (flags & 0x0200U) != 0 ? -b : b;
        node.rotation[positions[3]] = (flags & 0x0400U) != 0 ? -a : a;
        cursor += 4U;
        return std::nullopt;
    }
    node.rotation[0] = fx16(reserved);
    for (std::size_t index = 1; index < node.rotation.size(); ++index) {
        const auto value = reader.u16le(cursor);
        if (!value)
            return Result<Node>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_NODE_ROTATION_OUT_OF_BOUNDS"});
        node.rotation[index] = fx16(value.value());
        cursor += 2U;
    }
    return std::nullopt;
}

Result<Node> decode_model_node(const codec::Reader& reader, const DictionaryEntry& entry,
                               std::size_t dictionary_offset, std::uint8_t scaling_rule) {
    const auto fail = [](const char* context) {
        return Result<Node>::failure(Error{ErrorCode::invalid_input, context});
    };
    if (entry.bytes.size() < 4)
        return fail("NSBMD_NODE_REFERENCE_TOO_SMALL");
    const codec::Reader reference_reader(entry.bytes);
    const auto data_offset = reference_reader.u32le(0);
    if (!data_offset || data_offset.value() == 0)
        return fail("NSBMD_NODE_DATA_OFFSET_ZERO");

    const std::size_t base = dictionary_offset + data_offset.value();
    const auto flags_result = reader.u16le(base);
    const auto reserved_result = reader.u16le(base + 2U);
    if (!flags_result || !reserved_result)
        return fail("NSBMD_NODE_DATA_OUT_OF_BOUNDS");
    const std::uint16_t flags = flags_result.value();
    std::size_t cursor = base + 4U;

    Node node{entry.index,
              entry.name,
              flags,
              static_cast<std::uint8_t>((flags >> 11U) & 0x1fU),
              {0.0F, 0.0F, 0.0F},
              {1.0F, 0.0F, 0.0F, 0.0F, 1.0F, 0.0F, 0.0F, 0.0F, 1.0F},
              {1.0F, 1.0F, 1.0F},
              std::nullopt};
    if ((flags & 0x0001U) == 0) {
        for (float& component : node.translation) {
            const auto value = reader.u32le(cursor);
            if (!value)
                return fail("NSBMD_NODE_TRANSLATION_OUT_OF_BOUNDS");
            component = fx32(value.value());
            cursor += 4U;
        }
    }

    if ((flags & 0x0002U) == 0) {
        if (auto failed =
                decode_node_rotation(reader, node, flags, reserved_result.value(), cursor))
            return *failed;
    }

    if ((flags & 0x0004U) == 0) {
        for (float& component : node.scale) {
            const auto value = reader.u32le(cursor);
            if (!value)
                return fail("NSBMD_NODE_SCALE_OUT_OF_BOUNDS");
            component = fx32(value.value());
            cursor += 4U;
        }
        if (scaling_rule != 0) {
            std::array<float, 3> inverse{};
            for (float& component : inverse) {
                const auto value = reader.u32le(cursor);
                if (!value)
                    return fail("NSBMD_NODE_INVERSE_SCALE_OUT_OF_BOUNDS");
                component = fx32(value.value());
                cursor += 4U;
            }
            node.inverse_scale = inverse;
        }
    }
    return Result<Node>::success(std::move(node));
}

} // namespace

Result<std::vector<Node>> decode_model_nodes(const ModelReference& model,
                                             std::uint8_t scaling_rule) {
    constexpr std::size_t node_dictionary_offset = 0x40;
    const auto dictionary = decode_dictionary(model.bytes, node_dictionary_offset);
    if (!dictionary)
        return Result<std::vector<Node>>::failure(dictionary.error());

    const codec::Reader reader(model.bytes);
    std::vector<Node> nodes;
    nodes.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        auto node = decode_model_node(reader, entry, node_dictionary_offset, scaling_rule);
        if (!node)
            return Result<std::vector<Node>>::failure(node.error());
        nodes.push_back(std::move(node).value());
    }
    return Result<std::vector<Node>>::success(std::move(nodes));
}

Result<std::vector<InverseBindMatrix>>
decode_inverse_bind_matrices(std::span<const std::byte> source) {
    constexpr std::size_t words_per_record = 21;
    constexpr std::size_t record_size = words_per_record * sizeof(std::uint32_t);
    if (source.size() % record_size != 0U)
        return Result<std::vector<InverseBindMatrix>>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_EVP_MATRIX_BLOCK_SIZE_INVALID"});
    const codec::Reader reader(source);
    std::vector<InverseBindMatrix> matrices;
    matrices.reserve(source.size() / record_size);
    for (std::size_t record = 0; record < source.size() / record_size; ++record) {
        const std::size_t base = record * record_size;
        std::array<float, words_per_record> values{};
        for (std::size_t index = 0; index < words_per_record; ++index) {
            const auto raw = reader.u32le(base + index * 4U);
            if (!raw)
                return Result<std::vector<InverseBindMatrix>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_EVP_MATRIX_OUT_OF_BOUNDS"});
            values[index] = fx32(raw.value());
        }
        InverseBindMatrix matrix{};
        matrix.inverse_position = {
            values[0], values[1], values[2], 0.0F, values[3], values[4],  values[5],  0.0F,
            values[6], values[7], values[8], 0.0F, values[9], values[10], values[11], 1.0F};
        matrix.inverse_normal = {
            values[12], values[13], values[14], 0.0F, values[15], values[16], values[17], 0.0F,
            values[18], values[19], values[20], 0.0F, 0.0F,       0.0F,       0.0F,       1.0F};
        matrices.push_back(matrix);
    }
    return Result<std::vector<InverseBindMatrix>>::success(std::move(matrices));
}

Result<std::vector<ShapeSource>> decode_model_shape_sources(const ModelReference& model,
                                                            std::uint32_t shape_offset) {
    const auto dictionary = decode_dictionary(model.bytes, shape_offset);
    if (!dictionary)
        return Result<std::vector<ShapeSource>>::failure(dictionary.error());

    const codec::Reader reader(model.bytes);
    std::vector<ShapeSource> shapes;
    shapes.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        if (entry.bytes.size() < 4)
            return Result<std::vector<ShapeSource>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_SHAPE_REFERENCE_TOO_SMALL"});
        const codec::Reader reference_reader(entry.bytes);
        const auto data_offset = reference_reader.u32le(0);
        if (!data_offset)
            return Result<std::vector<ShapeSource>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_SHAPE_REFERENCE_OUT_OF_BOUNDS"});
        const std::size_t data_base = static_cast<std::size_t>(shape_offset) + data_offset.value();
        const auto display_list_offset = reader.u32le(data_base + 8U);
        const auto display_list_size = reader.u32le(data_base + 12U);
        if (!display_list_offset || !display_list_size)
            return Result<std::vector<ShapeSource>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_SHAPE_DATA_OUT_OF_BOUNDS"});
        const std::size_t list_offset = data_base + display_list_offset.value();
        const auto display_list = reader.bytes(list_offset, display_list_size.value());
        if (!display_list)
            return Result<std::vector<ShapeSource>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_SHAPE_DISPLAY_LIST_OUT_OF_BOUNDS"});
        shapes.push_back(
            ShapeSource{entry.index, entry.name, model.offset + list_offset, display_list.value()});
    }
    return Result<std::vector<ShapeSource>>::success(std::move(shapes));
}

Result<std::vector<ShapeReference>> decode_model_shapes(const ModelReference& model,
                                                        std::uint32_t shape_offset) {
    auto sources = decode_model_shape_sources(model, shape_offset);
    if (!sources)
        return Result<std::vector<ShapeReference>>::failure(sources.error());
    std::vector<ShapeReference> shapes;
    shapes.reserve(sources.value().size());
    for (const ShapeSource& source : sources.value()) {
        auto geometry = nitro::gx::decode_display_list(source.display_list);
        if (!geometry)
            return Result<std::vector<ShapeReference>>::failure(geometry.error());
        shapes.push_back(ShapeReference{source.index, source.name, source.display_list_offset,
                                        source.display_list, std::move(geometry).value()});
    }
    return Result<std::vector<ShapeReference>>::success(std::move(shapes));
}

namespace {

Result<MaterialRecord> decode_model_material(const codec::Reader& reader, std::size_t material_base,
                                             const DictionaryEntry& entry) {
    constexpr std::size_t material_prefix_size = 0x2c;
    const auto fail = [](const char* context) {
        return Result<MaterialRecord>::failure(Error{ErrorCode::invalid_input, context});
    };
    if (entry.bytes.size() < 2)
        return fail("NSBMD_MATERIAL_REFERENCE_TOO_SMALL");
    const codec::Reader reference_reader(entry.bytes);
    const auto data_offset = reference_reader.u16le(0);
    if (!data_offset)
        return fail("NSBMD_MATERIAL_REFERENCE_OUT_OF_BOUNDS");
    const std::size_t base = material_base + data_offset.value();
    const auto header = reader.bytes(base, material_prefix_size);
    if (!header)
        return fail("NSBMD_MATERIAL_OUT_OF_BOUNDS");
    const auto item_tag = reader.u16le(base);
    const auto size = reader.u16le(base + 2U);
    if (!item_tag || !size || size.value() < material_prefix_size)
        return fail("NSBMD_BAD_MATERIAL_SIZE");
    if (item_tag.value() != 0)
        return fail("NSBMD_UNSUPPORTED_MATERIAL_TAG");
    const auto full_record = reader.bytes(base, size.value());
    if (!full_record)
        return fail("NSBMD_MATERIAL_OUT_OF_BOUNDS");

    const auto diffuse_ambient = reader.u32le(base + 4U);
    const auto specular_emission = reader.u32le(base + 8U);
    const auto polygon_attribute = reader.u32le(base + 12U);
    const auto polygon_mask = reader.u32le(base + 16U);
    const auto texture_parameter = reader.u32le(base + 20U);
    const auto texture_mask = reader.u32le(base + 24U);
    const auto palette_base = reader.u16le(base + 28U);
    const auto flags = reader.u16le(base + 30U);
    const auto width = reader.u16le(base + 32U);
    const auto height = reader.u16le(base + 34U);
    const auto magnification_width = reader.u32le(base + 36U);
    const auto magnification_height = reader.u32le(base + 40U);
    if (!diffuse_ambient || !specular_emission || !polygon_attribute || !polygon_mask ||
        !texture_parameter || !texture_mask || !palette_base || !flags || !width || !height ||
        !magnification_width || !magnification_height)
        return fail("NSBMD_MATERIAL_OUT_OF_BOUNDS");
    return Result<MaterialRecord>::success(MaterialRecord{
        entry.index, entry.name, item_tag.value(), size.value(), diffuse_ambient.value(),
        specular_emission.value(), polygon_attribute.value(), polygon_mask.value(),
        texture_parameter.value(), texture_mask.value(), palette_base.value(), flags.value(),
        width.value(), height.value(), fx32(magnification_width.value()),
        fx32(magnification_height.value()), std::nullopt, std::nullopt,
        full_record.value().subspan(material_prefix_size)});
}

Result<std::monostate> apply_material_bindings(const codec::Reader& reader,
                                               std::span<const std::byte> model_bytes,
                                               std::size_t material_base,
                                               std::uint16_t dictionary_offset, bool texture,
                                               std::vector<MaterialRecord>& materials) {
    const auto bindings = decode_dictionary(model_bytes, material_base + dictionary_offset);
    if (!bindings)
        return Result<std::monostate>::failure(bindings.error());
    for (const DictionaryEntry& binding : bindings.value().entries) {
        if (binding.bytes.size() < 3)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_ENTRY_TOO_SMALL"});
        const codec::Reader binding_reader(binding.bytes);
        const auto list_offset = binding_reader.u16le(0);
        const auto count = binding_reader.u8(2);
        if (!list_offset || !count)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_ENTRY_OUT_OF_BOUNDS"});
        for (std::size_t index = 0; index < count.value(); ++index) {
            const auto material_index = reader.u8(material_base + list_offset.value() + index);
            if (!material_index)
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_LIST_OUT_OF_BOUNDS"});
            for (MaterialRecord& material : materials) {
                if (material.index != material_index.value())
                    continue;
                if (texture)
                    material.texture_name = binding.name;
                else
                    material.palette_name = binding.name;
            }
        }
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<std::vector<MaterialRecord>> decode_model_materials(const ModelReference& model,
                                                           std::uint32_t material_offset) {
    constexpr std::size_t material_dictionary_offset = 4;
    const std::size_t material_base = material_offset;
    const auto dictionary =
        decode_dictionary(model.bytes, material_base + material_dictionary_offset);
    if (!dictionary)
        return Result<std::vector<MaterialRecord>>::failure(dictionary.error());
    const codec::Reader reader(model.bytes);
    const auto texture_binding_offset = reader.u16le(material_base);
    const auto palette_binding_offset = reader.u16le(material_base + 2U);
    if (!texture_binding_offset || !palette_binding_offset)
        return Result<std::vector<MaterialRecord>>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_HEADER_OUT_OF_BOUNDS"});

    std::vector<MaterialRecord> materials;
    materials.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        auto material = decode_model_material(reader, material_base, entry);
        if (!material)
            return Result<std::vector<MaterialRecord>>::failure(material.error());
        materials.push_back(std::move(material).value());
    }

    if (auto texture_result = apply_material_bindings(
            reader, model.bytes, material_base, texture_binding_offset.value(), true, materials);
        !texture_result)
        return Result<std::vector<MaterialRecord>>::failure(texture_result.error());
    if (auto palette_result = apply_material_bindings(
            reader, model.bytes, material_base, palette_binding_offset.value(), false, materials);
        !palette_result)
        return Result<std::vector<MaterialRecord>>::failure(palette_result.error());
    return Result<std::vector<MaterialRecord>>::success(std::move(materials));
}

Result<std::vector<MaterialAssociation>>
decode_model_material_associations(const ModelReference& model, std::uint32_t material_offset,
                                   bool texture) {
    const std::size_t material_base = material_offset;
    const codec::Reader reader(model.bytes);
    const auto binding_offset = reader.u16le(material_base + (texture ? 0U : 2U));
    if (!binding_offset)
        return Result<std::vector<MaterialAssociation>>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_HEADER_OUT_OF_BOUNDS"});
    const auto dictionary = decode_dictionary(model.bytes, material_base + binding_offset.value());
    if (!dictionary)
        return Result<std::vector<MaterialAssociation>>::failure(dictionary.error());

    std::vector<MaterialAssociation> associations;
    associations.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        if (entry.bytes.size() < 3U)
            return Result<std::vector<MaterialAssociation>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_ENTRY_TOO_SMALL"});
        const codec::Reader reference_reader(entry.bytes);
        const auto list_offset = reference_reader.u16le(0);
        const auto count = reference_reader.u8(2);
        if (!list_offset || !count)
            return Result<std::vector<MaterialAssociation>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_ENTRY_OUT_OF_BOUNDS"});
        MaterialAssociation association{entry.name, {}};
        association.materials.reserve(count.value());
        for (std::size_t index = 0; index < count.value(); ++index) {
            const auto material_index = reader.u8(material_base + list_offset.value() + index);
            if (!material_index)
                return Result<std::vector<MaterialAssociation>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_LIST_OUT_OF_BOUNDS"});
            association.materials.push_back(material_index.value());
        }
        associations.push_back(std::move(association));
    }
    return Result<std::vector<MaterialAssociation>>::success(std::move(associations));
}

Result<TexturePack> decode_tex0(std::span<const std::byte> source) {
    constexpr std::size_t header_size = 0x3c;
    const codec::Reader reader(source);
    const auto header = reader.bytes(0, header_size);
    const auto magic = reader.ascii(0, 4);
    if (!header || !magic || magic.value() != "TEX0")
        return Result<TexturePack>::failure(
            Error{ErrorCode::invalid_input, "NSBTX_BAD_MAGIC_OR_HEADER"});
    const auto texture_dictionary_offset = reader.u16le(0x0e);
    const auto texture_data_offset = reader.u32le(0x14);
    const auto compressed_texture_data_offset = reader.u32le(0x24);
    const auto compressed_palette_index_offset = reader.u32le(0x28);
    const auto palette_dictionary_offset = reader.u16le(0x34);
    const auto palette_data_offset = reader.u32le(0x38);
    const auto palette_size_units = reader.u16le(0x30);
    if (!texture_dictionary_offset || !texture_data_offset || !compressed_texture_data_offset ||
        !compressed_palette_index_offset || !palette_dictionary_offset || !palette_data_offset ||
        !palette_size_units)
        return Result<TexturePack>::failure(
            Error{ErrorCode::invalid_input, "NSBTX_HEADER_OUT_OF_BOUNDS"});
    const auto textures = decode_dictionary(source, texture_dictionary_offset.value());
    const auto palettes = decode_dictionary(source, palette_dictionary_offset.value());
    if (!textures)
        return Result<TexturePack>::failure(textures.error());
    if (!palettes)
        return Result<TexturePack>::failure(palettes.error());

    const std::size_t palette_end =
        palette_data_offset.value() + static_cast<std::size_t>(palette_size_units.value()) * 8U;
    if (palette_end < palette_data_offset.value() || palette_end > source.size())
        return Result<TexturePack>::failure(
            Error{ErrorCode::invalid_input, "NSBTX_PALETTE_BLOCK_OUT_OF_BOUNDS"});
    TexturePack pack{{},
                     {},
                     texture_data_offset.value(),
                     compressed_texture_data_offset.value(),
                     compressed_palette_index_offset.value(),
                     palette_data_offset.value(),
                     palette_end,
                     source};
    pack.textures.reserve(textures.value().entries.size());
    for (const DictionaryEntry& entry : textures.value().entries) {
        if (entry.bytes.size() < 4)
            return Result<TexturePack>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_TEXTURE_ENTRY_TOO_SMALL"});
        const codec::Reader texture_reader(entry.bytes);
        const auto parameter = texture_reader.u32le(0);
        if (!parameter)
            return Result<TexturePack>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_TEXTURE_ENTRY_OUT_OF_BOUNDS"});
        const std::uint32_t word = parameter.value();
        const std::uint8_t format = static_cast<std::uint8_t>((word >> 26U) & 7U);
        const std::uint16_t width = static_cast<std::uint16_t>(8U << ((word >> 20U) & 7U));
        const std::uint16_t height = static_cast<std::uint16_t>(8U << ((word >> 23U) & 7U));
        const std::size_t texels = static_cast<std::size_t>(width) * height;
        std::size_t data_size = 0;
        switch (format) {
        case 1:
        case 4:
        case 6:
            data_size = texels;
            break;
        case 2:
        case 5:
            data_size = texels / 4U;
            break;
        case 3:
            data_size = texels / 2U;
            break;
        case 7:
            data_size = texels * 2U;
            break;
        default:
            break;
        }
        const std::size_t texel_offset = static_cast<std::size_t>(word & 0xffffU) * 8U;
        const std::size_t data_base =
            format == 5 ? compressed_texture_data_offset.value() : texture_data_offset.value();
        const std::size_t data_absolute = data_base + texel_offset;
        if (data_absolute < data_base || !reader.bytes(data_absolute, data_size))
            return Result<TexturePack>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_TEXEL_DATA_OUT_OF_BOUNDS"});
        std::optional<std::size_t> compressed_info;
        if (format == 5) {
            compressed_info = compressed_palette_index_offset.value() + texel_offset / 2U;
            if (*compressed_info < compressed_palette_index_offset.value() ||
                !reader.bytes(*compressed_info, data_size / 2U))
                return Result<TexturePack>::failure(
                    Error{ErrorCode::invalid_input, "NSBTX_COMPRESSED_PALETTE_DATA_OUT_OF_BOUNDS"});
        }
        pack.textures.push_back(TextureRecord{
            entry.index, entry.name, format, width, height, ((word >> 29U) & 1U) != 0,
            ((word >> 16U) & 1U) != 0, ((word >> 17U) & 1U) != 0, ((word >> 18U) & 1U) != 0,
            ((word >> 19U) & 1U) != 0, static_cast<std::uint8_t>((word >> 30U) & 3U), texel_offset,
            data_size, word, data_absolute, compressed_info, entry.bytes.subspan(4)});
    }
    pack.palettes.reserve(palettes.value().entries.size());
    for (const DictionaryEntry& entry : palettes.value().entries) {
        if (entry.bytes.size() < 4)
            return Result<TexturePack>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_PALETTE_ENTRY_TOO_SMALL"});
        const codec::Reader palette_reader(entry.bytes);
        const auto offset_units = palette_reader.u16le(0);
        const auto flag = palette_reader.u16le(2);
        if (!offset_units || !flag)
            return Result<TexturePack>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_PALETTE_ENTRY_OUT_OF_BOUNDS"});
        const std::size_t data_offset = static_cast<std::size_t>(offset_units.value()) * 8U;
        const std::size_t data_absolute = palette_data_offset.value() + data_offset;
        if (data_absolute < palette_data_offset.value() || data_absolute > palette_end)
            return Result<TexturePack>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_PALETTE_OFFSET_OUT_OF_BOUNDS"});
        pack.palettes.push_back(
            PaletteRecord{entry.index, entry.name, data_offset, flag.value(), data_absolute});
    }
    return Result<TexturePack>::success(std::move(pack));
}

Result<TexturePack> decode_btx0(std::span<const std::byte> source) {
    const auto file = decode_file(source, "BTX0");
    if (!file)
        return Result<TexturePack>::failure(file.error());
    const Section* tex0 = find_section(file.value(), "TEX0");
    if (tex0 == nullptr)
        return Result<TexturePack>::failure(
            Error{ErrorCode::invalid_input, "NSBTX_TEX0_SECTION_MISSING"});
    return decode_tex0(tex0->bytes);
}

Result<std::optional<TexturePack>> decode_model_texture_pack(std::span<const std::byte> source) {
    const auto file = decode_file(source, "BMD0");
    if (!file)
        return Result<std::optional<TexturePack>>::failure(file.error());
    const Section* tex0 = find_section(file.value(), "TEX0");
    if (tex0 == nullptr)
        return Result<std::optional<TexturePack>>::success(std::nullopt);
    auto pack = decode_tex0(tex0->bytes);
    if (!pack)
        return Result<std::optional<TexturePack>>::failure(pack.error());
    return Result<std::optional<TexturePack>>::success(
        std::optional<TexturePack>(std::move(pack).value()));
}

namespace {

using SbcMatrix = std::array<float, 16>;

SbcMatrix sbc_identity_matrix() {
    return SbcMatrix{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
}

SbcMatrix multiply_sbc_matrix(const SbcMatrix& left, const SbcMatrix& right) {
    SbcMatrix output{};
    for (std::size_t column = 0; column < 4; ++column)
        for (std::size_t row = 0; row < 4; ++row)
            for (std::size_t inner = 0; inner < 4; ++inner)
                output[column * 4U + row] += left[inner * 4U + row] * right[column * 4U + inner];
    return output;
}

struct StaticDrawEvaluator final {
    const ModelInfo& info;
    std::span<const Node> nodes;
    std::span<const InverseBindMatrix> inverse_bind_matrices;

    SbcMatrix current = sbc_identity_matrix();
    std::array<std::optional<SbcMatrix>, 32> matrix_slots{};
    std::array<std::optional<SbcMatrix>, 256> node_matrices{};
    std::array<bool, 256> node_visible{};
    // Maya inverse-scale cache: published[node] marks a PARENT-flagged
    // joint; maya_scale[node] holds its inverse scale when it has one.
    std::array<bool, 256> maya_published{};
    std::array<std::optional<std::array<float, 3>>, 256> maya_scale{};
    std::uint8_t current_node = 0;
    std::uint8_t current_material = 0;
    bool material_reapplied = true;
    bool billboard = false;
    std::optional<SbcMatrix> billboard_base;
    std::vector<EvaluatedDraw> draws;
    bool finished = false;

    StaticDrawEvaluator(const ModelInfo& model_info, std::span<const Node> model_nodes,
                        std::span<const InverseBindMatrix> bind_matrices)
        : info(model_info), nodes(model_nodes), inverse_bind_matrices(bind_matrices) {
        node_visible.fill(true);
    }

    static Error failure(const char* context) { return Error{ErrorCode::invalid_input, context}; }

    static std::uint8_t argument(const SbcCommand& command, std::size_t index) {
        return index < command.arguments.size() ? command.arguments[index] : 0;
    }

    [[nodiscard]] const Node* find_node(std::uint8_t index) const {
        for (const Node& node : nodes)
            if (node.index == index)
                return &node;
        return nullptr;
    }

    [[nodiscard]] SbcMatrix scaled(const SbcMatrix& source, float scale) const {
        const SbcMatrix factor{scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, 1};
        return multiply_sbc_matrix(source, factor);
    }

    std::optional<Error> run(const std::vector<SbcCommand>& commands) {
        for (const SbcCommand& command : commands) {
            if (auto failed = step(command))
                return failed;
            if (finished)
                break;
        }
        return std::nullopt;
    }

    std::optional<Error> step(const SbcCommand& command) {
        switch (command.opcode) {
        case 0x00: // NOP
            return std::nullopt;
        case 0x01: // RET
            finished = true;
            return std::nullopt;
        case 0x02: // NODE
            current_node = argument(command, 0);
            node_visible[current_node] = (argument(command, 1) & 1U) != 0;
            return std::nullopt;
        case 0x03: // MTX
            return handle_mtx(command);
        case 0x04: // MAT
            current_material = argument(command, 0);
            material_reapplied = true;
            return std::nullopt;
        case 0x05: // SHP
            if (node_visible[current_node])
                draws.push_back(EvaluatedDraw{current_node, current_material, argument(command, 0),
                                              material_reapplied, current, billboard,
                                              billboard_base});
            material_reapplied = false;
            return std::nullopt;
        case 0x06: // NODEDESC
            return handle_nodedesc(command);
        case 0x07: // BB
            return handle_billboard(command);
        case 0x09: // NODEMIX
            return handle_nodemix(command);
        case 0x0b: // POSSCALE
            current = scaled(current, command.option == 1 ? info.inverse_position_scale
                                                          : info.position_scale);
            return std::nullopt;
        case 0x0d: // PRJMAP does not affect position matrices
            return std::nullopt;
        default:
            return failure("NSBMD_SBC_UNSUPPORTED_TRANSFORM_COMMAND");
        }
    }

    std::optional<Error> handle_mtx(const SbcCommand& command) {
        const std::uint8_t slot = argument(command, 0);
        if (slot >= 32U)
            return failure("NSBMD_SBC_SLOT_NOT_FOUND");
        const auto& slot_matrix = matrix_slots[slot];
        if (!slot_matrix)
            return failure("NSBMD_SBC_SLOT_NOT_FOUND");
        current = *slot_matrix;
        billboard = false;
        billboard_base.reset();
        return std::nullopt;
    }

    Result<std::optional<std::array<float, 3>>> nodedesc_inverse_scale(const Node& node,
                                                                       std::uint8_t node_index,
                                                                       std::uint8_t parent_index,
                                                                       std::uint8_t flags) {
        using ScaleResult = Result<std::optional<std::array<float, 3>>>;
        if (info.scaling_rule != 1U)
            return ScaleResult::success(std::nullopt);
        const bool scale_one = (node.flags & 4U) != 0;
        if (!scale_one && !node.inverse_scale)
            return ScaleResult::failure(failure("NSBMD_JOINT_MISSING_INVERSE_SCALE"));
        if ((flags & 0x02U) != 0) {
            maya_published[node_index] = true;
            maya_scale[node_index] =
                scale_one ? std::nullopt : std::optional<std::array<float, 3>>(node.inverse_scale);
        }
        if ((flags & 0x01U) != 0 && maya_published[parent_index])
            return ScaleResult::success(maya_scale[parent_index]);
        return ScaleResult::success(std::nullopt);
    }

    std::optional<Error> handle_nodedesc(const SbcCommand& command) {
        const std::uint8_t node_index = argument(command, 0);
        const std::uint8_t parent_index = argument(command, 1);
        const std::uint8_t flags = argument(command, 2);
        if (info.scaling_rule == 0U && flags != 0)
            return failure("NSBMD_UNSUPPORTED_NODEDESC_FLAGS");
        if (info.scaling_rule == 1U && (flags & ~0x03U) != 0)
            return failure("NSBMD_UNSUPPORTED_NODEDESC_FLAGS");
        const bool has_store = (command.option & 1U) != 0;
        const bool has_restore = (command.option & 2U) != 0;
        const std::uint8_t store_slot = argument(command, 3);
        const std::uint8_t restore_slot = argument(command, has_store ? 4U : 3U);
        if ((has_store && store_slot >= 32U) || (has_restore && restore_slot >= 32U))
            return failure("NSBMD_SBC_SLOT_OUT_OF_BOUNDS");
        SbcMatrix base = sbc_identity_matrix();
        if (has_restore) {
            const auto& restored = matrix_slots[restore_slot];
            if (!restored)
                return failure("NSBMD_SBC_SLOT_NOT_FOUND");
            base = *restored;
        } else if (parent_index != node_index) {
            const auto& parent_matrix = node_matrices[parent_index];
            if (!parent_matrix)
                return failure("NSBMD_SBC_NODE_PARENT_MISSING");
            base = *parent_matrix;
        }
        const Node* node = find_node(node_index);
        if (!node)
            return failure("NSBMD_SBC_NODE_NOT_FOUND");
        auto scale_ex0 = nodedesc_inverse_scale(*node, node_index, parent_index, flags);
        if (!scale_ex0)
            return scale_ex0.error();
        current = multiply_sbc_matrix(base, node_local_matrix(*node, std::move(scale_ex0).value()));
        if (node->matrix_stack_index >= 32U)
            return failure("NSBMD_SBC_SLOT_OUT_OF_BOUNDS");
        node_matrices[node_index] = current;
        matrix_slots[node->matrix_stack_index] = current;
        if (has_store)
            matrix_slots[store_slot] = current;
        current_node = node_index;
        billboard = false;
        billboard_base.reset();
        return std::nullopt;
    }

    [[nodiscard]] SbcMatrix
    node_local_matrix(const Node& node,
                      const std::optional<std::array<float, 3>>& scale_ex0) const {
        SbcMatrix local = sbc_identity_matrix();
        if ((node.flags & 1U) == 0) {
            local[12] = node.translation[0];
            local[13] = node.translation[1];
            local[14] = node.translation[2];
        }
        if (scale_ex0) {
            const SbcMatrix compensation{(*scale_ex0)[0],
                                         0,
                                         0,
                                         0,
                                         0,
                                         (*scale_ex0)[1],
                                         0,
                                         0,
                                         0,
                                         0,
                                         (*scale_ex0)[2],
                                         0,
                                         0,
                                         0,
                                         0,
                                         1};
            local = multiply_sbc_matrix(local, compensation);
        }
        if ((node.flags & 2U) == 0) {
            SbcMatrix rotation = sbc_identity_matrix();
            for (std::size_t column = 0; column < 3; ++column)
                for (std::size_t row = 0; row < 3; ++row)
                    rotation[column * 4U + row] = node.rotation[column * 3U + row];
            local = multiply_sbc_matrix(local, rotation);
        }
        if ((node.flags & 4U) == 0) {
            const SbcMatrix scale{
                node.scale[0], 0, 0, 0, 0, node.scale[1], 0, 0, 0, 0, node.scale[2], 0, 0, 0, 0, 1};
            local = multiply_sbc_matrix(local, scale);
        }
        return local;
    }

    std::optional<Error> handle_billboard(const SbcCommand& command) {
        const bool has_store = (command.option & 1U) != 0U;
        const bool has_restore = (command.option & 2U) != 0U;
        if (has_restore) {
            const std::uint8_t restore_slot = argument(command, has_store ? 2U : 1U);
            if (restore_slot >= 32U)
                return failure("NSBMD_SBC_SLOT_NOT_FOUND");
            const auto& restored = matrix_slots[restore_slot];
            if (!restored)
                return failure("NSBMD_SBC_SLOT_NOT_FOUND");
            current = *restored;
        }
        billboard_base = current;
        if (has_store) {
            if (argument(command, 1) >= 32U)
                return failure("NSBMD_SBC_SLOT_OUT_OF_BOUNDS");
            matrix_slots[argument(command, 1)] = current;
        }
        billboard = true;
        current = sbc_identity_matrix();
        current_node = argument(command, 0);
        return std::nullopt;
    }

    std::optional<Error> handle_nodemix(const SbcCommand& command) {
        if (command.arguments.size() < 2U)
            return failure("NSBMD_SBC_NODEMIX_ARGUMENTS_INVALID");
        const std::size_t term_count = command.arguments[1];
        if (term_count < 2U || command.arguments.size() != 2U + term_count * 3U)
            return failure("NSBMD_SBC_NODEMIX_TERMS_INVALID");
        SbcMatrix blended{};
        blended[15] = 1.0F;
        constexpr std::array<std::size_t, 12> affine_cells{0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14};
        // Rigidity compares only the 3x3 linear part: the inverse normal
        // matrix is a direction matrix and carries no translation, so
        // the translation cells (12, 13, 14) must not enter the drift.
        constexpr std::array<std::size_t, 9> linear_cells{0, 1, 2, 4, 5, 6, 8, 9, 10};
        for (std::size_t index = 0; index < term_count; ++index) {
            const std::size_t arg_offset = 2U + index * 3U;
            if (auto failed = blend_nodemix_term(
                    command.arguments[arg_offset], command.arguments[arg_offset + 1U],
                    command.arguments[arg_offset + 2U], linear_cells, affine_cells, blended))
                return failed;
        }
        if (command.arguments[0] >= 32U)
            return failure("NSBMD_SBC_SLOT_OUT_OF_BOUNDS");
        current = blended;
        matrix_slots[command.arguments[0]] = blended;
        billboard = false;
        billboard_base.reset();
        return std::nullopt;
    }

    template <std::size_t LinearCount, std::size_t AffineCount>
    std::optional<Error>
    blend_nodemix_term(std::uint8_t slot, std::uint8_t joint, std::uint8_t ratio,
                       const std::array<std::size_t, LinearCount>& linear_cells,
                       const std::array<std::size_t, AffineCount>& affine_cells,
                       SbcMatrix& blended) const {
        if (slot >= 32U)
            return failure("NSBMD_SBC_SLOT_NOT_FOUND");
        const auto& slot_matrix = matrix_slots[slot];
        if (!slot_matrix)
            return failure("NSBMD_SBC_SLOT_NOT_FOUND");
        if (joint >= inverse_bind_matrices.size())
            return failure("NSBMD_SBC_NODEMIX_JOINT_NOT_FOUND");
        for (const std::size_t cell : linear_cells) {
            const float drift = inverse_bind_matrices[joint].inverse_normal[cell] -
                                inverse_bind_matrices[joint].inverse_position[cell];
            if (drift > 1.0F / 4096.0F || drift < -1.0F / 4096.0F)
                return failure("NSBMD_SBC_NODEMIX_NONRIGID_BIND_POSE");
        }
        const SbcMatrix term =
            multiply_sbc_matrix(*slot_matrix, inverse_bind_matrices[joint].inverse_position);
        const float weight = static_cast<float>(ratio) / 256.0F;
        for (const std::size_t cell : affine_cells)
            blended[cell] += weight * term[cell];
        return std::nullopt;
    }
};

} // namespace

Result<std::vector<EvaluatedDraw>>
evaluate_static_draws(const ModelInfo& info, const Sbc& sbc, std::span<const Node> nodes,
                      std::span<const InverseBindMatrix> inverse_bind_matrices) {
    if (info.scaling_rule > 1U)
        return Result<std::vector<EvaluatedDraw>>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_UNSUPPORTED_SCALING_RULE"});
    StaticDrawEvaluator evaluator(info, nodes, inverse_bind_matrices);
    if (auto failed = evaluator.run(sbc.commands))
        return Result<std::vector<EvaluatedDraw>>::failure(*failed);
    return Result<std::vector<EvaluatedDraw>>::success(std::move(evaluator.draws));
}

namespace {

struct TextureDecoder final {
    const TexturePack& pack;
    const TextureRecord& texture;
    const PaletteRecord* palette;
    std::span<const std::byte> texels;
    DecodedTexture decoded;
    std::size_t pixel_count;

    TextureDecoder(const TexturePack& texture_pack, const TextureRecord& record,
                   const PaletteRecord* palette_record)
        : pack(texture_pack), texture(record), palette(palette_record),
          texels(pack.source.subspan(texture.data_absolute, texture.data_size)),
          decoded{
              texture.width,
              texture.height,
              std::vector<std::byte>(static_cast<std::size_t>(texture.width) * texture.height * 4U),
              false,
              false,
              false},
          pixel_count(static_cast<std::size_t>(texture.width) * texture.height) {}

    static Error failure(const char* context) { return Error{ErrorCode::invalid_input, context}; }

    [[nodiscard]] std::optional<std::array<std::uint8_t, 3>> palette_rgb(std::size_t index) const {
        assert(palette != nullptr);
        const std::size_t offset = palette->data_absolute + index * 2U;
        if (offset + 2U > pack.palette_data_end)
            return std::nullopt;
        const std::uint16_t raw =
            static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(pack.source[offset])) |
            static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(pack.source[offset + 1U])
                                       << 8U);
        const auto expand = [](std::uint16_t channel) {
            return static_cast<std::uint8_t>((channel * 255U + 15U) / 31U);
        };
        return std::array<std::uint8_t, 3>{expand(raw & 31U), expand((raw >> 5U) & 31U),
                                           expand((raw >> 10U) & 31U)};
    }

    Result<DecodedTexture> finish() {
        for (std::size_t pixel = 0; pixel < pixel_count; ++pixel) {
            const std::uint8_t alpha = std::to_integer<std::uint8_t>(decoded.rgba[pixel * 4U + 3U]);
            decoded.has_zero_alpha |= alpha == 0;
            decoded.has_opaque_alpha |= alpha == 255;
            decoded.has_partial_alpha |= alpha != 0 && alpha != 255;
        }
        return Result<DecodedTexture>::success(std::move(decoded));
    }

    static std::uint8_t blend(std::uint8_t a, std::uint8_t b, unsigned numerator,
                              unsigned denominator) {
        return static_cast<std::uint8_t>((static_cast<unsigned>(a) * numerator +
                                          static_cast<unsigned>(b) * (denominator - numerator) +
                                          denominator / 2U) /
                                         denominator);
    }

    Result<std::monostate> run_compressed() {
        if (!texture.compressed_info_offset || texture.width % 4U != 0 || texture.height % 4U != 0)
            return Result<std::monostate>::failure(failure("NSBTX_BAD_COMPRESSED_DIMENSIONS"));
        const std::size_t blocks_per_row = texture.width / 4U;
        const std::size_t block_count = blocks_per_row * (texture.height / 4U);
        const std::size_t info_offset = *texture.compressed_info_offset;
        if (texture.data_size != block_count * 4U ||
            info_offset + block_count * 2U > pack.source.size())
            return Result<std::monostate>::failure(failure("NSBTX_BAD_COMPRESSED_DATA_LENGTH"));
        for (std::size_t block = 0; block < block_count; ++block) {
            if (auto failed = decode_compressed_block(block, blocks_per_row, info_offset))
                return Result<std::monostate>::failure(*failed);
        }
        return Result<std::monostate>::success();
    }

    std::optional<Error> compressed_block_colors(std::size_t base, std::size_t mode,
                                                 std::array<std::array<std::uint8_t, 3>, 4>& colors,
                                                 std::array<std::uint8_t, 4>& alphas) const {
        const auto c0 = palette_rgb(base);
        const auto c1 = palette_rgb(base + 1U);
        if (!c0 || !c1)
            return failure("NSBTX_PALETTE_DATA_OUT_OF_BOUNDS");
        colors = {*c0, *c1, {}, {}};
        alphas = {255, 255, 255, 255};
        if (mode == 0 || mode == 2) {
            const auto c2 = palette_rgb(base + 2U);
            if (!c2)
                return failure("NSBTX_PALETTE_DATA_OUT_OF_BOUNDS");
            colors[2] = *c2;
            if (mode == 0) {
                colors[3] = {0, 0, 0};
                alphas[3] = 0;
            } else {
                const auto c3 = palette_rgb(base + 3U);
                if (!c3)
                    return failure("NSBTX_PALETTE_DATA_OUT_OF_BOUNDS");
                colors[3] = *c3;
            }
        } else if (mode == 1) {
            for (std::size_t channel = 0; channel < 3; ++channel)
                colors[2][channel] = blend((*c0)[channel], (*c1)[channel], 1U, 2U);
            colors[3] = {0, 0, 0};
            alphas[3] = 0;
        } else {
            for (std::size_t channel = 0; channel < 3; ++channel) {
                colors[2][channel] = blend((*c0)[channel], (*c1)[channel], 5U, 8U);
                colors[3][channel] = blend((*c0)[channel], (*c1)[channel], 3U, 8U);
            }
        }
        return std::nullopt;
    }

    std::optional<Error> decode_compressed_block(std::size_t block, std::size_t blocks_per_row,
                                                 std::size_t info_offset) {
        const std::size_t control_offset = info_offset + block * 2U;
        const std::uint16_t control =
            static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(pack.source[control_offset])) |
            static_cast<std::uint16_t>(
                std::to_integer<std::uint8_t>(pack.source[control_offset + 1U]) << 8U);
        const std::size_t base = static_cast<std::size_t>(control & 0x3fffU) * 2U;
        const std::size_t mode = control >> 14U;
        std::array<std::array<std::uint8_t, 3>, 4> colors{};
        std::array<std::uint8_t, 4> alphas{};
        if (auto failed = compressed_block_colors(base, mode, colors, alphas))
            return failed;
        for (std::size_t row = 0; row < 4; ++row) {
            const std::uint8_t packed = std::to_integer<std::uint8_t>(texels[block * 4U + row]);
            for (std::size_t column = 0; column < 4; ++column) {
                const std::size_t color_index = (packed >> (column * 2U)) & 3U;
                const std::size_t x = (block % blocks_per_row) * 4U + column;
                const std::size_t y = (block / blocks_per_row) * 4U + row;
                const std::size_t pixel = y * texture.width + x;
                for (std::size_t channel = 0; channel < 3; ++channel)
                    decoded.rgba[pixel * 4U + channel] =
                        static_cast<std::byte>(colors[color_index][channel]);
                decoded.rgba[pixel * 4U + 3U] = static_cast<std::byte>(alphas[color_index]);
            }
        }
        return std::nullopt;
    }

    std::optional<Error> decode_plain_pixel(std::size_t pixel) {
        std::array<std::uint8_t, 4> rgba{};
        if (texture.format == 7) {
            const std::size_t offset = texture.data_absolute + pixel * 2U;
            const std::uint16_t raw =
                static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(pack.source[offset])) |
                static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(pack.source[offset + 1U])
                                           << 8U);
            rgba = {static_cast<std::uint8_t>(((raw & 31U) * 255U + 15U) / 31U),
                    static_cast<std::uint8_t>((((raw >> 5U) & 31U) * 255U + 15U) / 31U),
                    static_cast<std::uint8_t>((((raw >> 10U) & 31U) * 255U + 15U) / 31U),
                    static_cast<std::uint8_t>((raw & 0x8000U) != 0 ? 255U : 0U)};
        } else {
            if (auto failed = decode_indexed_pixel(pixel, rgba))
                return failed;
        }
        for (std::size_t channel = 0; channel < rgba.size(); ++channel)
            decoded.rgba[pixel * 4U + channel] = static_cast<std::byte>(rgba[channel]);
        return std::nullopt;
    }

    std::optional<Error> decode_indexed_pixel(std::size_t pixel,
                                              std::array<std::uint8_t, 4>& rgba) {
        std::size_t index = 0;
        std::uint8_t alpha = 255;
        if (texture.format == 1) {
            const std::uint8_t packed = std::to_integer<std::uint8_t>(texels[pixel]);
            index = packed & 31U;
            alpha = static_cast<std::uint8_t>((((packed >> 5U) * 255U) + 3U) / 7U);
        } else if (texture.format == 2) {
            index = (std::to_integer<std::uint8_t>(texels[pixel / 4U]) >> ((pixel % 4U) * 2U)) & 3U;
        } else if (texture.format == 3) {
            index =
                (std::to_integer<std::uint8_t>(texels[pixel / 2U]) >> ((pixel % 2U) * 4U)) & 15U;
        } else if (texture.format == 4) {
            index = std::to_integer<std::uint8_t>(texels[pixel]);
        } else if (texture.format == 6) {
            const std::uint8_t packed = std::to_integer<std::uint8_t>(texels[pixel]);
            index = packed & 7U;
            alpha = static_cast<std::uint8_t>((((packed >> 3U) * 255U) + 15U) / 31U);
        } else {
            return failure("NSBTX_UNSUPPORTED_FORMAT");
        }
        const auto color = palette_rgb(index);
        if (!color)
            return failure("NSBTX_PALETTE_DATA_OUT_OF_BOUNDS");
        rgba = {(*color)[0], (*color)[1], (*color)[2], alpha};
        if (texture.format == 2 || texture.format == 3 || texture.format == 4)
            rgba[3] = static_cast<std::uint8_t>(texture.color0_transparent && index == 0 ? 0 : 255);
        return std::nullopt;
    }
};

} // namespace

Result<DecodedTexture> decode_texture(const TexturePack& pack, std::string_view texture_name,
                                      std::optional<std::string_view> palette_name) {
    const auto texture_it = std::find_if(
        pack.textures.begin(), pack.textures.end(),
        [texture_name](const TextureRecord& texture) { return texture.name == texture_name; });
    if (texture_it == pack.textures.end())
        return Result<DecodedTexture>::failure(
            Error{ErrorCode::invalid_input, "NSBTX_TEXTURE_NAME_NOT_FOUND"});
    const TextureRecord& texture = *texture_it;
    const PaletteRecord* palette = nullptr;
    if (palette_name) {
        const auto palette_it = std::find_if(pack.palettes.begin(), pack.palettes.end(),
                                             [palette_name](const PaletteRecord& candidate) {
                                                 return candidate.name == *palette_name;
                                             });
        if (palette_it == pack.palettes.end())
            return Result<DecodedTexture>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_PALETTE_NAME_NOT_FOUND"});
        palette = &*palette_it;
    }
    if ((texture.format != 7 && palette == nullptr) || (texture.format == 7 && palette_name))
        return Result<DecodedTexture>::failure(
            Error{ErrorCode::invalid_input, "NSBTX_MATERIAL_PALETTE_MISMATCH"});
    if (texture.data_absolute > pack.source.size() ||
        texture.data_size > pack.source.size() - texture.data_absolute ||
        pack.palette_data_end > pack.source.size() ||
        pack.palette_data_offset > pack.palette_data_end ||
        (palette && (palette->data_absolute < pack.palette_data_offset ||
                     palette->data_absolute > pack.palette_data_end)))
        return Result<DecodedTexture>::failure(
            Error{ErrorCode::invalid_input, "NSBTX_TEXTURE_PACK_RANGE_OUT_OF_BOUNDS"});

    TextureDecoder decoder(pack, texture, palette);
    if (texture.format == 5) {
        if (auto ran = decoder.run_compressed(); !ran)
            return Result<DecodedTexture>::failure(ran.error());
        return decoder.finish();
    }
    for (std::size_t pixel = 0; pixel < decoder.pixel_count; ++pixel) {
        if (auto failed = decoder.decode_plain_pixel(pixel))
            return Result<DecodedTexture>::failure(*failed);
    }
    return decoder.finish();
}

Result<std::vector<std::optional<DecodedTexture>>>
decode_material_textures(std::span<const MaterialRecord> materials, const TexturePack& pack) {
    std::vector<std::optional<DecodedTexture>> decoded;
    decoded.reserve(materials.size());
    for (const MaterialRecord& material : materials) {
        if (!material.texture_name) {
            decoded.emplace_back(std::nullopt);
            continue;
        }
        const auto texture = std::find_if(pack.textures.begin(), pack.textures.end(),
                                          [&](const TextureRecord& candidate) {
                                              return candidate.name == *material.texture_name;
                                          });
        if (texture == pack.textures.end()) {
            decoded.emplace_back(std::nullopt);
            continue;
        }
        std::optional<std::string_view> palette_name;
        if (texture->format != 7 && material.palette_name)
            palette_name = *material.palette_name;
        const auto result = decode_texture(pack, *material.texture_name, palette_name);
        if (!result)
            return Result<std::vector<std::optional<DecodedTexture>>>::failure(result.error());
        decoded.emplace_back(result.value());
    }
    return Result<std::vector<std::optional<DecodedTexture>>>::success(std::move(decoded));
}

namespace {

struct SbcCommandShape final {
    std::size_t argument_count;
    bool valid_option;
};

Result<SbcCommandShape> sbc_command_shape(const codec::Reader& reader, std::size_t position,
                                          std::uint8_t opcode, std::uint8_t option) {
    const auto failure = [](const char* context) {
        return Result<SbcCommandShape>::failure(Error{ErrorCode::invalid_input, context});
    };
    std::size_t argument_count = 0;
    bool valid_option = option == 0;
    switch (opcode) {
    case 0x00: // NOP
    case 0x01: // RET
        break;
    case 0x02: // NODE
    case 0x06: // NODEDESC
    case 0x07: // BB
    case 0x08: // BBY
        valid_option = option <= (opcode == 0x02 ? 0 : 3);
        argument_count = opcode == 0x02 || opcode == 0x06 ? 2U + (opcode == 0x06 ? 1U : 0U) : 1U;
        if (opcode == 0x06 || opcode == 0x07 || opcode == 0x08)
            argument_count += static_cast<std::size_t>(option & 1U) +
                              static_cast<std::size_t>((option >> 1U) & 1U);
        break;
    case 0x03: // MTX
        argument_count = 1;
        break;
    case 0x04: // MAT
        valid_option = option <= 2;
        argument_count = 1;
        break;
    case 0x05: // SHP
        argument_count = 1;
        break;
    case 0x09: { // NODEMIX
        const auto prefix = reader.bytes(position, 3);
        if (!prefix)
            return failure("SBC_NODEMIX_HEADER_OUT_OF_BOUNDS");
        const auto term_count = reader.u8(position + 2U);
        if (!term_count)
            return failure("SBC_NODEMIX_HEADER_OUT_OF_BOUNDS");
        argument_count = 2U + static_cast<std::size_t>(term_count.value()) * 3U;
        break;
    }
    case 0x0a: // CALLDL
        argument_count = 8;
        break;
    case 0x0b: // POSSCALE
        valid_option = option <= 1;
        break;
    case 0x0c: // ENVMAP
    case 0x0d: // PRJMAP
        argument_count = 2;
        break;
    default:
        return failure("SBC_UNKNOWN_OR_UNSUPPORTED_OPCODE");
    }
    return Result<SbcCommandShape>::success(SbcCommandShape{argument_count, valid_option});
}

bool sbc_slots_valid(const codec::Reader& reader, std::size_t position, std::uint8_t opcode,
                     std::uint8_t option, std::size_t argument_count,
                     const std::array<std::uint8_t, 3>& args) {
    const auto argument_at = [&](std::size_t index) {
        return reader.u8(position + 1U + index).value();
    };
    if (opcode == 0x03 && args[0] >= 32U)
        return false;
    if (opcode == 0x06) {
        if ((option & 1U) != 0 && argument_at(3U) >= 32U)
            return false;
        if ((option & 2U) != 0 && argument_at((option & 1U) != 0 ? 4U : 3U) >= 32U)
            return false;
    }
    if (opcode == 0x07 || opcode == 0x08) {
        if ((option & 1U) != 0 && args[1] >= 32U)
            return false;
        if ((option & 2U) != 0 && args[(option & 1U) != 0 ? 2U : 1U] >= 32U)
            return false;
    }
    if (opcode == 0x09) {
        if (args[0] >= 32U)
            return false;
        for (std::size_t term_index = 0; 2U + term_index * 3U < argument_count; ++term_index)
            if (reader.u8(position + 1U + 2U + term_index * 3U).value() >= 32U)
                return false;
    }
    return true;
}

} // namespace

Result<Sbc> decode_sbc(std::span<const std::byte> source) {
    const codec::Reader reader(source);
    Sbc sbc{};
    std::size_t position = 0;
    while (position < source.size()) {
        const auto command = reader.u8(position);
        if (!command)
            return Result<Sbc>::failure(
                Error{ErrorCode::invalid_input, "SBC_COMMAND_OUT_OF_BOUNDS"});
        const std::uint8_t opcode = command.value() & 0x1fU;
        const std::uint8_t option = command.value() >> 5U;
        const auto shape = sbc_command_shape(reader, position, opcode, option);
        if (!shape)
            return Result<Sbc>::failure(shape.error());
        const std::size_t argument_count = shape.value().argument_count;
        if (!shape.value().valid_option)
            return Result<Sbc>::failure(Error{ErrorCode::invalid_input, "SBC_INVALID_OPTION_BITS"});
        if (!reader.bytes(position, 1U + argument_count))
            return Result<Sbc>::failure(
                Error{ErrorCode::invalid_input, "SBC_COMMAND_ARGUMENTS_OUT_OF_BOUNDS"});
        SbcCommand decoded_command{opcode, option, position, {}};
        decoded_command.arguments.reserve(argument_count);
        std::array<std::uint8_t, 3> args{};
        for (std::size_t index = 0; index < argument_count; ++index) {
            const auto argument = reader.u8(position + 1U + index);
            if (!argument)
                return Result<Sbc>::failure(
                    Error{ErrorCode::invalid_input, "SBC_COMMAND_ARGUMENTS_OUT_OF_BOUNDS"});
            if (index < args.size())
                args[index] = argument.value();
            decoded_command.arguments.push_back(argument.value());
        }
        if (!sbc_slots_valid(reader, position, opcode, option, argument_count, args))
            return Result<Sbc>::failure(
                Error{ErrorCode::invalid_input, "SBC_MATRIX_SLOT_OUT_OF_BOUNDS"});
        sbc.commands.push_back(std::move(decoded_command));
        ++sbc.opcode_counts[opcode];
        position += argument_count + 1U;
        if (opcode == 0x01)
            break;
    }
    return Result<Sbc>::success(std::move(sbc));
}

Result<Sbc> decode_model_sbc(const ModelReference& model, std::uint32_t sbc_offset,
                             std::uint32_t material_offset) {
    if (material_offset < sbc_offset || material_offset > model.bytes.size())
        return Result<Sbc>::failure(Error{ErrorCode::invalid_input, "NSBMD_SBC_RANGE_INVALID"});
    return decode_sbc(model.bytes.subspan(sbc_offset, material_offset - sbc_offset));
}

} // namespace portemon::runtime::nitro::g3d
