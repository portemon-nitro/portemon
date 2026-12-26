// Common BMD0/BTX0 Nitro G3D file and section headers.
#include "runtime/src/nitro/g3d.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/producer/map/terrain_conformer.hpp"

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

    struct PendingTarget final {
        std::uint32_t index;
        std::string name;
        std::array<SrtChannelView, 5> channels;
    };
    std::vector<SrtAnimation> animations;
    animations.reserve(dictionary.value().entries.size());
    const codec::Reader reader(section->bytes);
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        const codec::Reader entry_reader(entry.bytes);
        const auto record_offset = entry_reader.u32le(0);
        if (!record_offset)
            return malformed_srt("NSBTA_RECORD_REFERENCE_OUT_OF_BOUNDS");
        const std::size_t record = record_offset.value();
        const auto frame_count = reader.u16le(record + 4U);
        const auto target_count = reader.u8(record + 9U);
        const auto target_offset = reader.u16le(record + 14U);
        if (!frame_count || !target_count || !target_offset || frame_count.value() == 0)
            return malformed_srt("NSBTA_RECORD_HEADER_OUT_OF_BOUNDS");
        const std::size_t table = record + 8U + target_offset.value();
        const auto stride = reader.u16le(table);
        const auto name_offset = reader.u16le(table + 2U);
        if (!stride || !name_offset || stride.value() < 40U)
            return malformed_srt("NSBTA_TARGET_TABLE_OUT_OF_BOUNDS");
        std::vector<PendingTarget> pending;
        pending.reserve(target_count.value());
        std::vector<std::size_t> curve_offsets;
        for (std::size_t index = 0; index < target_count.value(); ++index) {
            const std::size_t target = record + 12U + target_offset.value() +
                                       static_cast<std::size_t>(stride.value()) * index;
            const auto name = reader.ascii(table + name_offset.value() + index * 16U, 16);
            if (!name)
                return malformed_srt("NSBTA_TARGET_NAME_OUT_OF_BOUNDS");
            std::string target_name = name.value();
            while (!target_name.empty() && target_name.back() == '\0')
                target_name.pop_back();
            std::array<SrtChannelView, 5> channels;
            constexpr std::array<std::size_t, 5> channel_offsets{0, 8, 16, 24, 32};
            for (std::size_t channel = 0; channel < channels.size(); ++channel) {
                const auto decoded = read_srt_channel(
                    reader, record, target + channel_offsets[channel], channel == 2);
                if (!decoded)
                    return malformed_srt(decoded.error().context);
                channels[channel] = decoded.value();
                if (!channels[channel].constant)
                    curve_offsets.push_back(channels[channel].key_offset);
            }
            pending.push_back(
                PendingTarget{static_cast<std::uint32_t>(index), std::move(target_name), channels});
        }
        std::sort(curve_offsets.begin(), curve_offsets.end());
        curve_offsets.erase(std::unique(curve_offsets.begin(), curve_offsets.end()),
                            curve_offsets.end());
        SrtAnimation animation{entry.name, frame_count.value(), {}};
        animation.targets.reserve(pending.size());
        for (const PendingTarget& target : pending) {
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
                auto value = project_srt_channel(reader, channel, section->bytes.size(), next);
                if (!value)
                    return malformed_srt(value.error().context);
                projected[channel_index] = std::move(value).value();
                if (const auto* curve = std::get_if<SrtCurve>(&projected[channel_index]);
                    curve && curve->limit != animation.frame_count)
                    return malformed_srt("NSBTA_CURVE_LIMIT_MISMATCH");
            }
            animation.targets.push_back(SrtTarget{
                target.index, target.name, std::move(projected[3]), std::move(projected[4]),
                std::move(projected[2]), std::move(projected[0]), std::move(projected[1])});
        }
        animations.push_back(std::move(animation));
    }
    return Result<std::vector<SrtAnimation>>::success(std::move(animations));
}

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

    struct PendingCurve final {
        std::size_t key_base;
        std::uint8_t keys_per_value;
        bool rotation;
        JointChannel* channel;
    };
    const codec::Reader reader(section->bytes);
    std::vector<JointAnimation> animations;
    animations.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        const codec::Reader entry_reader(entry.bytes);
        const auto offset = entry_reader.u32le(0);
        if (!offset)
            return malformed_jnt("NSBCA_RECORD_REFERENCE_OUT_OF_BOUNDS");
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
            return malformed_jnt("NSBCA_RECORD_HEADER_OUT_OF_BOUNDS");
        if (record > section->bytes.size())
            return malformed_jnt("NSBCA_RECORD_OUT_OF_BOUNDS");
        const auto target_offsets =
            reader.bytes(record + 20U, static_cast<std::size_t>(target_count.value()) * 2U);
        if (!target_offsets)
            return malformed_jnt("NSBCA_TARGET_TABLE_OUT_OF_BOUNDS");

        JointAnimation animation{entry.name, frame_count.value(), animation_flags.value(), {}, {},
                                 {}};
        animation.targets.reserve(target_count.value());
        std::vector<PendingCurve> curves;
        std::optional<std::uint16_t> highest_pivot;
        std::optional<std::uint16_t> highest_compressed;
        const auto note_rotation = [&](std::uint32_t value) {
            const std::uint16_t index = static_cast<std::uint16_t>(value & 0x7fffU);
            if ((value & 0x8000U) != 0)
                highest_pivot = std::max(highest_pivot.value_or(0), index);
            else
                highest_compressed = std::max(highest_compressed.value_or(0), index);
        };

        for (std::size_t target_index = 0; target_index < target_count.value(); ++target_index) {
            const auto target_relative = reader.u16le(record + 20U + target_index * 2U);
            if (!target_relative || record > section->bytes.size() ||
                target_relative.value() > section->bytes.size() - record)
                return malformed_jnt("NSBCA_TARGET_OFFSET_OUT_OF_BOUNDS");
            const std::size_t target_at = record + target_relative.value();
            const auto flags = reader.u32le(target_at);
            if (!flags)
                return malformed_jnt("NSBCA_TARGET_FLAGS_OUT_OF_BOUNDS");
            animation.targets.emplace_back();
            JointTarget& target = animation.targets.back();
            target.index = static_cast<std::uint32_t>(target_index);
            target.node_index = static_cast<std::uint8_t>(flags.value() >> 24U);
            target.flags = flags.value();
            if ((flags.value() & 0x1U) != 0) {
                for (JointChannel& channel : target.trans)
                    channel.source = JointChannelSource::identity;
                target.rot.source = JointChannelSource::identity;
                for (JointChannel& channel : target.scale)
                    channel.source = JointChannelSource::identity;
                continue;
            }
            std::size_t cursor = target_at + 4U;
            const auto curve_channel = [&](std::uint8_t keys_per_value, bool rotation,
                                           JointChannel& channel) -> bool {
                const auto flag = reader.u32le(cursor);
                const auto curve_offset = reader.u32le(cursor + 4U);
                if (!flag || !curve_offset)
                    return false;
                const std::uint8_t rate = (flag.value() & 0x40000000U) != 0   ? 2U
                                          : (flag.value() & 0x80000000U) != 0 ? 4U
                                                                              : 1U;
                const std::uint32_t limit = (flag.value() >> 16U) & 0x1fffU;
                channel.source = JointChannelSource::curve;
                channel.curve = JointCurve{
                    rate, limit, (flag.value() & 0x20000000U) != 0 ? "fx16" : "fx32", {}};
                curves.push_back(PendingCurve{record + curve_offset.value(), keys_per_value,
                                              rotation, &channel});
                cursor += 8U;
                return true;
            };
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
                        return malformed_jnt("NSBCA_TRANS_CONSTANT_OUT_OF_BOUNDS");
                    channel =
                        JointChannel{JointChannelSource::constant, value.value(), 0, std::nullopt};
                    cursor += 4U;
                } else if (!curve_channel(1, false, channel)) {
                    return malformed_jnt("NSBCA_TRANS_CURVE_OUT_OF_BOUNDS");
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
                    return malformed_jnt("NSBCA_ROT_CONSTANT_OUT_OF_BOUNDS");
                rotation =
                    JointChannel{JointChannelSource::constant, value.value(), 0, std::nullopt};
                note_rotation(value.value());
                cursor += 4U;
            } else if (!curve_channel(1, true, rotation)) {
                return malformed_jnt("NSBCA_ROT_CURVE_OUT_OF_BOUNDS");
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
                        return malformed_jnt("NSBCA_SCALE_CONSTANT_OUT_OF_BOUNDS");
                    channel = JointChannel{JointChannelSource::constant, value.value(),
                                           inverse.value(), std::nullopt};
                    cursor += 8U;
                } else if (!curve_channel(2, false, channel)) {
                    return malformed_jnt("NSBCA_SCALE_CURVE_OUT_OF_BOUNDS");
                }
            }
        }

        std::vector<std::size_t> key_bases;
        key_bases.reserve(curves.size());
        for (const PendingCurve& curve : curves)
            key_bases.push_back(curve.key_base);
        std::sort(key_bases.begin(), key_bases.end());
        key_bases.erase(std::unique(key_bases.begin(), key_bases.end()), key_bases.end());
        for (const PendingCurve& pending : curves) {
            JointCurve& curve = *pending.channel->curve;
            if (curve.limit == 0 || curve.limit != animation.frame_count)
                return malformed_jnt("NSBCA_CURVE_LIMIT_MISMATCH");
            const auto next =
                std::upper_bound(key_bases.begin(), key_bases.end(), pending.key_base);
            const std::size_t end = next == key_bases.end() ? section->bytes.size() : *next;
            if (pending.key_base > end)
                return malformed_jnt("NSBCA_CURVE_KEYS_OUT_OF_BOUNDS");
            const bool fx16_storage = !pending.rotation && curve.storage == "fx16";
            const std::size_t word_size = fx16_storage ? 2U : pending.rotation ? 2U : 4U;
            const std::size_t stride = word_size * pending.keys_per_value;
            const std::size_t available = end - pending.key_base;
            const std::size_t count = std::min<std::size_t>(curve.limit, available / stride);
            curve.keys.reserve(count);
            for (std::size_t key_index = 0; key_index < count; ++key_index) {
                std::vector<std::int64_t> key;
                key.reserve(pending.keys_per_value);
                for (std::size_t value_index = 0; value_index < pending.keys_per_value;
                     ++value_index) {
                    const std::size_t at =
                        pending.key_base + key_index * stride + value_index * word_size;
                    if (word_size == 2U) {
                        const auto word = reader.u16le(at);
                        if (!word)
                            return malformed_jnt("NSBCA_CURVE_KEYS_OUT_OF_BOUNDS");
                        if (pending.rotation)
                            key.push_back(word.value());
                        else
                            key.push_back(word.value() <= 0x7fffU
                                              ? word.value()
                                              : static_cast<std::int32_t>(word.value()) - 0x10000);
                    } else {
                        const auto word = reader.u32le(at);
                        if (!word)
                            return malformed_jnt("NSBCA_CURVE_KEYS_OUT_OF_BOUNDS");
                        key.push_back(word.value());
                    }
                }
                if (pending.rotation)
                    note_rotation(static_cast<std::uint32_t>(key.front()));
                curve.keys.push_back(std::move(key));
            }
        }

        if (highest_pivot) {
            animation.rot_data.reserve(static_cast<std::size_t>(*highest_pivot) + 1U);
            for (std::size_t index = 0; index <= *highest_pivot; ++index) {
                const std::size_t at = record + rotation_offset.value() + index * 6U;
                const auto control = reader.u16le(at);
                const auto a = reader.u16le(at + 2U);
                const auto b = reader.u16le(at + 4U);
                if (!control || !a || !b)
                    return malformed_jnt("NSBCA_ROTATION_TABLE_OUT_OF_BOUNDS");
                const auto signed_word = [](std::uint16_t value) {
                    return static_cast<std::int16_t>(value);
                };
                animation.rot_data.push_back(
                    {control.value(), signed_word(a.value()), signed_word(b.value())});
            }
        }
        if (highest_compressed) {
            animation.pivot_data.reserve(static_cast<std::size_t>(*highest_compressed) + 1U);
            for (std::size_t index = 0; index <= *highest_compressed; ++index) {
                std::array<std::int16_t, 5> values{};
                for (std::size_t value_index = 0; value_index < values.size(); ++value_index) {
                    const auto value = reader.u16le(record + compressed_rotation_offset.value() +
                                                    index * 10U + value_index * 2U);
                    if (!value)
                        return malformed_jnt("NSBCA_PIVOT_TABLE_OUT_OF_BOUNDS");
                    values[value_index] = static_cast<std::int16_t>(value.value());
                }
                animation.pivot_data.push_back(values);
            }
        }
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

    struct PendingChannel final {
        std::uint32_t flag;
        bool alpha;
    };
    struct PendingTarget final {
        std::uint32_t index;
        std::string name;
        std::array<PendingChannel, 5> channels;
    };
    const codec::Reader reader(section->bytes);
    std::vector<MaterialAnimation> animations;
    animations.reserve(dictionary.value().entries.size());
    for (const DictionaryEntry& entry : dictionary.value().entries) {
        const codec::Reader entry_reader(entry.bytes);
        const auto record_offset = entry_reader.u32le(0);
        if (!record_offset)
            return malformed_material("NSBMA_RECORD_REFERENCE_OUT_OF_BOUNDS");
        const std::size_t record = record_offset.value();
        const auto frame_count = reader.u16le(record + 4U);
        const auto target_count = reader.u8(record + 9U);
        const auto target_offset = reader.u16le(record + 14U);
        if (!frame_count || !target_count || !target_offset)
            return malformed_material("NSBMA_RECORD_HEADER_OUT_OF_BOUNDS");
        const std::size_t table = record + 8U + target_offset.value();
        const auto stride = reader.u16le(table);
        const auto names_offset = reader.u16le(table + 2U);
        if (!stride || !names_offset || stride.value() < 20U)
            return malformed_material("NSBMA_TARGET_TABLE_OUT_OF_BOUNDS");

        std::vector<PendingTarget> pending;
        pending.reserve(target_count.value());
        std::vector<std::size_t> curve_bases;
        for (std::size_t index = 0; index < target_count.value(); ++index) {
            const std::size_t target_record =
                record + 0x0cU + target_offset.value() + stride.value() * index;
            const auto target_name = reader.ascii(table + names_offset.value() + index * 16U, 16U);
            if (!target_name)
                return malformed_material("NSBMA_TARGET_NAME_OUT_OF_BOUNDS");
            std::string name = target_name.value();
            if (const std::size_t terminator = name.find('\0'); terminator != std::string::npos)
                name.resize(terminator);
            PendingTarget target{static_cast<std::uint32_t>(index), std::move(name), {}};
            for (std::size_t channel = 0; channel < target.channels.size(); ++channel) {
                const auto flag = reader.u32le(target_record + channel * 4U);
                if (!flag)
                    return malformed_material("NSBMA_TARGET_RECORD_OUT_OF_BOUNDS");
                target.channels[channel] = PendingChannel{flag.value(), channel == 4U};
                if ((flag.value() & 0x20000000U) == 0)
                    curve_bases.push_back(record + (flag.value() & 0xffffU));
            }
            pending.push_back(std::move(target));
        }
        std::sort(curve_bases.begin(), curve_bases.end());
        curve_bases.erase(std::unique(curve_bases.begin(), curve_bases.end()), curve_bases.end());

        MaterialAnimation animation{entry.name, frame_count.value(), {}};
        animation.targets.reserve(pending.size());
        for (PendingTarget& source_target : pending) {
            MaterialTarget target{source_target.index, std::move(source_target.name), {}};
            for (std::size_t channel_index = 0; channel_index < source_target.channels.size();
                 ++channel_index) {
                const PendingChannel channel = source_target.channels[channel_index];
                const std::uint32_t flag = channel.flag;
                const bool constant = (flag & 0x20000000U) != 0;
                const std::uint32_t offset_or_value = flag & 0xffffU;
                const std::uint8_t rate = (flag & 0x40000000U) != 0   ? 2U
                                          : (flag & 0x80000000U) != 0 ? 4U
                                                                      : 1U;
                const std::uint16_t limit = static_cast<std::uint16_t>((flag >> 16U) & 0x1fffU);
                MaterialChannel projected{constant ? MaterialChannelSource::constant
                                                   : MaterialChannelSource::curve,
                                          static_cast<std::uint16_t>(offset_or_value),
                                          limit,
                                          rate,
                                          channel.alpha,
                                          {}};
                if (!constant) {
                    const std::size_t base = record + offset_or_value;
                    const auto next =
                        std::upper_bound(curve_bases.begin(), curve_bases.end(), base);
                    const std::size_t bound = next == curve_bases.end()
                                                  ? section->bytes.size()
                                                  : std::min(section->bytes.size(), *next);
                    if (base > bound)
                        return malformed_material("NSBMA_CURVE_KEYS_OUT_OF_BOUNDS");
                    const std::size_t stride_bytes = channel.alpha ? 1U : 2U;
                    const std::size_t available = (bound - base) / stride_bytes;
                    const std::size_t count = std::min<std::size_t>(limit, available);
                    projected.keys.reserve(count);
                    for (std::size_t key_index = 0; key_index < count; ++key_index) {
                        if (channel.alpha) {
                            const auto key = reader.u8(base + key_index);
                            if (!key)
                                return malformed_material("NSBMA_CURVE_KEYS_OUT_OF_BOUNDS");
                            projected.keys.push_back(key.value());
                        } else {
                            const auto key = reader.u16le(base + key_index * 2U);
                            if (!key)
                                return malformed_material("NSBMA_CURVE_KEYS_OUT_OF_BOUNDS");
                            projected.keys.push_back(key.value());
                        }
                    }
                }
                target.channels[channel_index] = std::move(projected);
            }
            animation.targets.push_back(std::move(target));
        }
        animations.push_back(std::move(animation));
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
        if (entry.bytes.size() < 4)
            return Result<std::vector<Node>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_NODE_REFERENCE_TOO_SMALL"});
        const codec::Reader reference_reader(entry.bytes);
        const auto data_offset = reference_reader.u32le(0);
        if (!data_offset || data_offset.value() == 0)
            return Result<std::vector<Node>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_NODE_DATA_OFFSET_ZERO"});

        const std::size_t base = node_dictionary_offset + data_offset.value();
        const auto flags_result = reader.u16le(base);
        const auto reserved_result = reader.u16le(base + 2U);
        if (!flags_result || !reserved_result)
            return Result<std::vector<Node>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_NODE_DATA_OUT_OF_BOUNDS"});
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
                    return Result<std::vector<Node>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_NODE_TRANSLATION_OUT_OF_BOUNDS"});
                component = fx32(value.value());
                cursor += 4U;
            }
        }

        if ((flags & 0x0002U) == 0) {
            if ((flags & 0x0008U) != 0) {
                const auto a_raw = reader.u16le(cursor);
                const auto b_raw = reader.u16le(cursor + 2U);
                const std::size_t pivot = (flags >> 4U) & 0x0fU;
                if (!a_raw || !b_raw || pivot > 8U)
                    return Result<std::vector<Node>>::failure(Error{
                        ErrorCode::invalid_input, "NSBMD_NODE_PIVOT_INVALID_OR_OUT_OF_BOUNDS"});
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
            } else {
                node.rotation[0] = fx16(reserved_result.value());
                for (std::size_t index = 1; index < node.rotation.size(); ++index) {
                    const auto value = reader.u16le(cursor);
                    if (!value)
                        return Result<std::vector<Node>>::failure(
                            Error{ErrorCode::invalid_input, "NSBMD_NODE_ROTATION_OUT_OF_BOUNDS"});
                    node.rotation[index] = fx16(value.value());
                    cursor += 2U;
                }
            }
        }

        if ((flags & 0x0004U) == 0) {
            for (float& component : node.scale) {
                const auto value = reader.u32le(cursor);
                if (!value)
                    return Result<std::vector<Node>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_NODE_SCALE_OUT_OF_BOUNDS"});
                component = fx32(value.value());
                cursor += 4U;
            }
            if (scaling_rule != 0) {
                std::array<float, 3> inverse{};
                for (float& component : inverse) {
                    const auto value = reader.u32le(cursor);
                    if (!value)
                        return Result<std::vector<Node>>::failure(Error{
                            ErrorCode::invalid_input, "NSBMD_NODE_INVERSE_SCALE_OUT_OF_BOUNDS"});
                    component = fx32(value.value());
                    cursor += 4U;
                }
                node.inverse_scale = inverse;
            }
        }
        nodes.push_back(std::move(node));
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

Result<std::vector<MaterialRecord>> decode_model_materials(const ModelReference& model,
                                                           std::uint32_t material_offset) {
    constexpr std::size_t material_dictionary_offset = 4;
    constexpr std::size_t material_prefix_size = 0x2c;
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
        if (entry.bytes.size() < 2)
            return Result<std::vector<MaterialRecord>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_REFERENCE_TOO_SMALL"});
        const codec::Reader reference_reader(entry.bytes);
        const auto data_offset = reference_reader.u16le(0);
        if (!data_offset)
            return Result<std::vector<MaterialRecord>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_REFERENCE_OUT_OF_BOUNDS"});
        const std::size_t base = material_base + data_offset.value();
        const auto header = reader.bytes(base, material_prefix_size);
        if (!header)
            return Result<std::vector<MaterialRecord>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_OUT_OF_BOUNDS"});
        const auto item_tag = reader.u16le(base);
        const auto size = reader.u16le(base + 2U);
        if (!item_tag || !size || size.value() < material_prefix_size)
            return Result<std::vector<MaterialRecord>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_BAD_MATERIAL_SIZE"});
        if (item_tag.value() != 0)
            return Result<std::vector<MaterialRecord>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_UNSUPPORTED_MATERIAL_TAG"});
        const auto full_record = reader.bytes(base, size.value());
        if (!full_record)
            return Result<std::vector<MaterialRecord>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_OUT_OF_BOUNDS"});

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
            return Result<std::vector<MaterialRecord>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_MATERIAL_OUT_OF_BOUNDS"});
        materials.push_back(MaterialRecord{
            entry.index, entry.name, item_tag.value(), size.value(), diffuse_ambient.value(),
            specular_emission.value(), polygon_attribute.value(), polygon_mask.value(),
            texture_parameter.value(), texture_mask.value(), palette_base.value(), flags.value(),
            width.value(), height.value(), fx32(magnification_width.value()),
            fx32(magnification_height.value()), std::nullopt, std::nullopt,
            full_record.value().subspan(material_prefix_size)});
    }

    const auto apply_bindings = [&](std::uint16_t dictionary_offset,
                                    bool texture) -> Result<std::monostate> {
        const auto bindings = decode_dictionary(model.bytes, material_base + dictionary_offset);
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
                    return Result<std::monostate>::failure(Error{
                        ErrorCode::invalid_input, "NSBMD_MATERIAL_BINDING_LIST_OUT_OF_BOUNDS"});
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
    };
    const auto texture_result = apply_bindings(texture_binding_offset.value(), true);
    if (!texture_result)
        return Result<std::vector<MaterialRecord>>::failure(texture_result.error());
    const auto palette_result = apply_bindings(palette_binding_offset.value(), false);
    if (!palette_result)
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

Result<TexturePack> decode_model_texture_pack(std::span<const std::byte> source) {
    const auto file = decode_file(source, "BMD0");
    if (!file)
        return Result<TexturePack>::failure(file.error());
    const Section* tex0 = find_section(file.value(), "TEX0");
    if (tex0 == nullptr)
        return Result<TexturePack>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_TEX0_SECTION_MISSING"});
    return decode_tex0(tex0->bytes);
}

Result<std::vector<EvaluatedDraw>>
evaluate_static_draws(const ModelInfo& info, const Sbc& sbc, std::span<const Node> nodes,
                      std::span<const InverseBindMatrix> inverse_bind_matrices) {
    using Matrix = std::array<float, 16>;
    if (info.scaling_rule > 1U)
        return Result<std::vector<EvaluatedDraw>>::failure(
            Error{ErrorCode::invalid_input, "NSBMD_UNSUPPORTED_SCALING_RULE"});
    const auto identity = [] { return Matrix{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}; };
    const auto multiply = [](const Matrix& left, const Matrix& right) {
        Matrix output{};
        for (std::size_t column = 0; column < 4; ++column)
            for (std::size_t row = 0; row < 4; ++row)
                for (std::size_t inner = 0; inner < 4; ++inner)
                    output[column * 4U + row] +=
                        left[inner * 4U + row] * right[column * 4U + inner];
        return output;
    };
    const auto scaled = [&](const Matrix& source, float scale) {
        Matrix factor{scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, 1};
        return multiply(source, factor);
    };
    const auto find_node = [&](std::uint8_t index) -> const Node* {
        for (const Node& node : nodes)
            if (node.index == index)
                return &node;
        return nullptr;
    };

    Matrix current = identity();
    std::array<std::optional<Matrix>, 32> matrix_slots{};
    std::array<std::optional<Matrix>, 256> node_matrices{};
    std::array<bool, 256> node_visible{};
    // Maya inverse-scale cache: published[node] marks a PARENT-flagged
    // joint; maya_scale[node] holds its inverse scale when it has one.
    std::array<bool, 256> maya_published{};
    std::array<std::optional<std::array<float, 3>>, 256> maya_scale{};
    node_visible.fill(true);
    std::uint8_t current_node = 0;
    std::uint8_t current_material = 0;
    bool material_reapplied = true;
    bool billboard = false;
    std::optional<Matrix> billboard_base;
    std::vector<EvaluatedDraw> draws;

    for (const SbcCommand& command : sbc.commands) {
        const auto arg = [&](std::size_t index) -> std::uint8_t {
            return index < command.arguments.size() ? command.arguments[index] : 0;
        };
        switch (command.opcode) {
        case 0x00: // NOP
            break;
        case 0x01: // RET
            return Result<std::vector<EvaluatedDraw>>::success(std::move(draws));
        case 0x02: // NODE
            current_node = arg(0);
            node_visible[current_node] = (arg(1) & 1U) != 0;
            break;
        case 0x03: { // MTX
            const std::uint8_t slot = arg(0);
            if (slot >= 32U || !matrix_slots[slot])
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_NOT_FOUND"});
            current = *matrix_slots[slot];
            billboard = false;
            billboard_base.reset();
            break;
        }
        case 0x04: // MAT
            current_material = arg(0);
            material_reapplied = true;
            break;
        case 0x05: // SHP
            if (node_visible[current_node])
                draws.push_back(EvaluatedDraw{current_node, current_material, arg(0),
                                              material_reapplied, current, billboard,
                                              billboard_base});
            material_reapplied = false;
            break;
        case 0x06: { // NODEDESC
            const std::uint8_t node_index = arg(0);
            const std::uint8_t parent_index = arg(1);
            const std::uint8_t flags = arg(2);
            if (info.scaling_rule == 0U && flags != 0)
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_UNSUPPORTED_NODEDESC_FLAGS"});
            if (info.scaling_rule == 1U && (flags & ~0x03U) != 0)
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_UNSUPPORTED_NODEDESC_FLAGS"});
            const bool has_store = (command.option & 1U) != 0;
            const bool has_restore = (command.option & 2U) != 0;
            const std::uint8_t store_slot = arg(3);
            const std::uint8_t restore_slot = arg(has_store ? 4U : 3U);
            if ((has_store && store_slot >= 32U) || (has_restore && restore_slot >= 32U))
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_OUT_OF_BOUNDS"});
            Matrix base = identity();
            if (has_restore) {
                if (!matrix_slots[restore_slot])
                    return Result<std::vector<EvaluatedDraw>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_NOT_FOUND"});
                base = *matrix_slots[restore_slot];
            } else if (parent_index != node_index) {
                if (!node_matrices[parent_index])
                    return Result<std::vector<EvaluatedDraw>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_SBC_NODE_PARENT_MISSING"});
                base = *node_matrices[parent_index];
            }
            const Node* node = find_node(node_index);
            if (!node)
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_SBC_NODE_NOT_FOUND"});
            std::optional<std::array<float, 3>> scale_ex0;
            if (info.scaling_rule == 1U) {
                const bool scale_one = (node->flags & 4U) != 0;
                if (!scale_one && !node->inverse_scale)
                    return Result<std::vector<EvaluatedDraw>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_JOINT_MISSING_INVERSE_SCALE"});
                if ((flags & 0x02U) != 0) {
                    maya_published[node_index] = true;
                    maya_scale[node_index] =
                        scale_one ? std::nullopt
                                  : std::optional<std::array<float, 3>>(node->inverse_scale);
                }
                if ((flags & 0x01U) != 0 && maya_published[parent_index])
                    scale_ex0 = maya_scale[parent_index];
            }
            Matrix local = identity();
            if ((node->flags & 1U) == 0) {
                local[12] = node->translation[0];
                local[13] = node->translation[1];
                local[14] = node->translation[2];
            }
            if (scale_ex0) {
                Matrix compensation{(*scale_ex0)[0],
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
                local = multiply(local, compensation);
            }
            if ((node->flags & 2U) == 0) {
                Matrix rotation = identity();
                for (std::size_t column = 0; column < 3; ++column)
                    for (std::size_t row = 0; row < 3; ++row)
                        rotation[column * 4U + row] = node->rotation[column * 3U + row];
                local = multiply(local, rotation);
            }
            if ((node->flags & 4U) == 0) {
                Matrix scale{node->scale[0],
                             0,
                             0,
                             0,
                             0,
                             node->scale[1],
                             0,
                             0,
                             0,
                             0,
                             node->scale[2],
                             0,
                             0,
                             0,
                             0,
                             1};
                local = multiply(local, scale);
            }
            if (node->matrix_stack_index >= 32U)
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_OUT_OF_BOUNDS"});
            current = multiply(base, local);
            node_matrices[node_index] = current;
            matrix_slots[node->matrix_stack_index] = current;
            if (has_store)
                matrix_slots[store_slot] = current;
            current_node = node_index;
            billboard = false;
            billboard_base.reset();
            break;
        }
        case 0x07: { // BB
            const bool has_store = (command.option & 1U) != 0U;
            const bool has_restore = (command.option & 2U) != 0U;
            if (has_restore) {
                const std::uint8_t restore_slot = arg(has_store ? 2U : 1U);
                if (restore_slot >= 32U || !matrix_slots[restore_slot])
                    return Result<std::vector<EvaluatedDraw>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_NOT_FOUND"});
                current = *matrix_slots[restore_slot];
            }
            billboard_base = current;
            if (has_store) {
                if (arg(1) >= 32U)
                    return Result<std::vector<EvaluatedDraw>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_OUT_OF_BOUNDS"});
                matrix_slots[arg(1)] = current;
            }
            billboard = true;
            current = identity();
            current_node = arg(0);
            break;
        }
        case 0x09: { // NODEMIX
            if (command.arguments.size() < 2U)
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_SBC_NODEMIX_ARGUMENTS_INVALID"});
            const std::size_t term_count = command.arguments[1];
            if (term_count < 2U || command.arguments.size() != 2U + term_count * 3U)
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_SBC_NODEMIX_TERMS_INVALID"});
            Matrix blended{};
            blended[15] = 1.0F;
            constexpr std::array<std::size_t, 12> affine_cells{0, 1, 2,  4,  5,  6,
                                                               8, 9, 10, 12, 13, 14};
            // Rigidity compares only the 3x3 linear part: the inverse normal
            // matrix is a direction matrix and carries no translation, so
            // the translation cells (12, 13, 14) must not enter the drift.
            constexpr std::array<std::size_t, 9> linear_cells{0, 1, 2, 4, 5, 6, 8, 9, 10};
            for (std::size_t index = 0; index < term_count; ++index) {
                const std::size_t arg_offset = 2U + index * 3U;
                const std::uint8_t slot = command.arguments[arg_offset];
                const std::uint8_t joint = command.arguments[arg_offset + 1U];
                const std::uint8_t ratio = command.arguments[arg_offset + 2U];
                if (slot >= 32U || !matrix_slots[slot])
                    return Result<std::vector<EvaluatedDraw>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_NOT_FOUND"});
                if (joint >= inverse_bind_matrices.size())
                    return Result<std::vector<EvaluatedDraw>>::failure(
                        Error{ErrorCode::invalid_input, "NSBMD_SBC_NODEMIX_JOINT_NOT_FOUND"});
                for (const std::size_t cell : linear_cells) {
                    const float drift = inverse_bind_matrices[joint].inverse_normal[cell] -
                                        inverse_bind_matrices[joint].inverse_position[cell];
                    if (drift > 1.0F / 4096.0F || drift < -1.0F / 4096.0F)
                        return Result<std::vector<EvaluatedDraw>>::failure(Error{
                            ErrorCode::invalid_input, "NSBMD_SBC_NODEMIX_NONRIGID_BIND_POSE"});
                }
                const Matrix term =
                    multiply(*matrix_slots[slot], inverse_bind_matrices[joint].inverse_position);
                const float weight = static_cast<float>(ratio) / 256.0F;
                for (const std::size_t cell : affine_cells)
                    blended[cell] += weight * term[cell];
            }
            if (command.arguments[0] >= 32U)
                return Result<std::vector<EvaluatedDraw>>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_SBC_SLOT_OUT_OF_BOUNDS"});
            current = blended;
            matrix_slots[command.arguments[0]] = blended;
            billboard = false;
            billboard_base.reset();
            break;
        }
        case 0x0b: // POSSCALE
            current = scaled(current, command.option == 1 ? info.inverse_position_scale
                                                          : info.position_scale);
            break;
        case 0x0d: // PRJMAP does not affect position matrices
            break;
        default:
            return Result<std::vector<EvaluatedDraw>>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_SBC_UNSUPPORTED_TRANSFORM_COMMAND"});
        }
    }
    return Result<std::vector<EvaluatedDraw>>::success(std::move(draws));
}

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
    const std::size_t pixel_count = static_cast<std::size_t>(texture.width) * texture.height;
    DecodedTexture decoded{texture.width, texture.height, std::vector<std::byte>(pixel_count * 4U),
                           false,         false,          false};
    const auto finish = [&]() {
        for (std::size_t pixel = 0; pixel < pixel_count; ++pixel) {
            const std::uint8_t alpha = std::to_integer<std::uint8_t>(decoded.rgba[pixel * 4U + 3U]);
            decoded.has_zero_alpha |= alpha == 0;
            decoded.has_opaque_alpha |= alpha == 255;
            decoded.has_partial_alpha |= alpha != 0 && alpha != 255;
        }
        return Result<DecodedTexture>::success(std::move(decoded));
    };
    const auto texels = pack.source.subspan(texture.data_absolute, texture.data_size);
    const auto palette_rgb = [&](std::size_t index) -> std::optional<std::array<std::uint8_t, 3>> {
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
    };
    if (texture.format == 5) {
        if (!texture.compressed_info_offset || texture.width % 4U != 0 || texture.height % 4U != 0)
            return Result<DecodedTexture>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_BAD_COMPRESSED_DIMENSIONS"});
        const std::size_t blocks_per_row = texture.width / 4U;
        const std::size_t block_count = blocks_per_row * (texture.height / 4U);
        if (texture.data_size != block_count * 4U ||
            *texture.compressed_info_offset + block_count * 2U > pack.source.size())
            return Result<DecodedTexture>::failure(
                Error{ErrorCode::invalid_input, "NSBTX_BAD_COMPRESSED_DATA_LENGTH"});
        const auto blend = [](std::uint8_t a, std::uint8_t b, unsigned numerator,
                              unsigned denominator) {
            return static_cast<std::uint8_t>((static_cast<unsigned>(a) * numerator +
                                              static_cast<unsigned>(b) * (denominator - numerator) +
                                              denominator / 2U) /
                                             denominator);
        };
        for (std::size_t block = 0; block < block_count; ++block) {
            const std::size_t control_offset = *texture.compressed_info_offset + block * 2U;
            const std::uint16_t control =
                static_cast<std::uint16_t>(
                    std::to_integer<std::uint8_t>(pack.source[control_offset])) |
                static_cast<std::uint16_t>(
                    std::to_integer<std::uint8_t>(pack.source[control_offset + 1U]) << 8U);
            const std::size_t base = static_cast<std::size_t>(control & 0x3fffU) * 2U;
            const std::size_t mode = control >> 14U;
            const auto c0 = palette_rgb(base);
            const auto c1 = palette_rgb(base + 1U);
            if (!c0 || !c1)
                return Result<DecodedTexture>::failure(
                    Error{ErrorCode::invalid_input, "NSBTX_PALETTE_DATA_OUT_OF_BOUNDS"});
            std::array<std::array<std::uint8_t, 3>, 4> colors{*c0, *c1, {}, {}};
            std::array<std::uint8_t, 4> alphas{255, 255, 255, 255};
            if (mode == 0 || mode == 2) {
                const auto c2 = palette_rgb(base + 2U);
                if (!c2)
                    return Result<DecodedTexture>::failure(
                        Error{ErrorCode::invalid_input, "NSBTX_PALETTE_DATA_OUT_OF_BOUNDS"});
                colors[2] = *c2;
                if (mode == 0) {
                    colors[3] = {0, 0, 0};
                    alphas[3] = 0;
                } else {
                    const auto c3 = palette_rgb(base + 3U);
                    if (!c3)
                        return Result<DecodedTexture>::failure(
                            Error{ErrorCode::invalid_input, "NSBTX_PALETTE_DATA_OUT_OF_BOUNDS"});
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
        }
        return finish();
    }
    for (std::size_t pixel = 0; pixel < pixel_count; ++pixel) {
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
            std::size_t index = 0;
            std::uint8_t alpha = 255;
            if (texture.format == 1) {
                const std::uint8_t packed = std::to_integer<std::uint8_t>(texels[pixel]);
                index = packed & 31U;
                alpha = static_cast<std::uint8_t>((((packed >> 5U) * 255U) + 3U) / 7U);
            } else if (texture.format == 2) {
                index =
                    (std::to_integer<std::uint8_t>(texels[pixel / 4U]) >> ((pixel % 4U) * 2U)) & 3U;
            } else if (texture.format == 3) {
                index = (std::to_integer<std::uint8_t>(texels[pixel / 2U]) >> ((pixel % 2U) * 4U)) &
                        15U;
            } else if (texture.format == 4) {
                index = std::to_integer<std::uint8_t>(texels[pixel]);
            } else if (texture.format == 6) {
                const std::uint8_t packed = std::to_integer<std::uint8_t>(texels[pixel]);
                index = packed & 7U;
                alpha = static_cast<std::uint8_t>((((packed >> 3U) * 255U) + 15U) / 31U);
            } else
                return Result<DecodedTexture>::failure(
                    Error{ErrorCode::invalid_input, "NSBTX_UNSUPPORTED_FORMAT"});
            const auto color = palette_rgb(index);
            if (!color)
                return Result<DecodedTexture>::failure(
                    Error{ErrorCode::invalid_input, "NSBTX_PALETTE_DATA_OUT_OF_BOUNDS"});
            rgba = {(*color)[0], (*color)[1], (*color)[2], alpha};
            if (texture.format == 2 || texture.format == 3 || texture.format == 4)
                rgba[3] =
                    static_cast<std::uint8_t>(texture.color0_transparent && index == 0 ? 0 : 255);
        }
        for (std::size_t channel = 0; channel < rgba.size(); ++channel)
            decoded.rgba[pixel * 4U + channel] = static_cast<std::byte>(rgba[channel]);
    }
    return finish();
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

Result<EncodedTextureBank> encode_texture_bank(std::string_view texture_name,
                                               std::optional<std::string_view> palette_name,
                                               const DecodedTexture& texture) {
    if (texture_name.empty() || texture_name.size() > 0xffffU ||
        texture_name.find('\0') != std::string_view::npos ||
        (palette_name && (palette_name->empty() || palette_name->size() > 0xffffU ||
                          palette_name->find('\0') != std::string_view::npos)) ||
        texture.width == 0 || texture.height == 0 ||
        texture.rgba.size() != static_cast<std::size_t>(texture.width) * texture.height * 4U)
        return Result<EncodedTextureBank>::failure(
            Error{ErrorCode::invalid_input, "NATIVE_TEXTURE_BANK_BAD_FIELD"});
    const auto u16 = [](std::string& out, std::uint16_t value) {
        out.push_back(static_cast<char>(value & 0xffU));
        out.push_back(static_cast<char>(value >> 8U));
    };
    const auto u32 = [](std::string& out, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            out.push_back(static_cast<char>((value >> (index * 8U)) & 0xffU));
    };
    const std::size_t pixels = static_cast<std::size_t>(texture.width) * texture.height;
    std::unordered_map<std::uint32_t, std::uint8_t> palette_indices;
    std::vector<std::array<std::byte, 4>> palette;
    std::vector<std::byte> indices(pixels);
    bool indexed = true;
    for (std::size_t pixel = 0; pixel < pixels; ++pixel) {
        const std::size_t offset = pixel * 4U;
        const std::uint32_t word =
            std::to_integer<std::uint8_t>(texture.rgba[offset]) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texture.rgba[offset + 1U]))
             << 8U) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texture.rgba[offset + 2U]))
             << 16U) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texture.rgba[offset + 3U]))
             << 24U);
        auto found = palette_indices.find(word);
        if (found == palette_indices.end()) {
            if (palette.size() == 256U) {
                indexed = false;
                break;
            }
            const auto index = static_cast<std::uint8_t>(palette.size());
            palette_indices.emplace(word, index);
            palette.push_back({texture.rgba[offset], texture.rgba[offset + 1U],
                               texture.rgba[offset + 2U], texture.rgba[offset + 3U]});
            found = palette_indices.find(word);
        }
        indices[pixel] = static_cast<std::byte>(found->second);
    }
    std::string raster{"G4IM", 4};
    u16(raster, 1);
    u16(raster, indexed ? 1 : 2);
    u32(raster, texture.width);
    u32(raster, texture.height);
    u32(raster, indexed ? static_cast<std::uint32_t>(palette.size()) : 0U);
    const std::uint32_t payload_size =
        indexed ? static_cast<std::uint32_t>(palette.size() * 4U + pixels)
                : static_cast<std::uint32_t>(pixels * 4U);
    u32(raster, payload_size);
    if (indexed) {
        for (const auto& color : palette)
            for (const std::byte channel : color)
                raster.push_back(static_cast<char>(std::to_integer<std::uint8_t>(channel)));
        for (const std::byte index : indices)
            raster.push_back(static_cast<char>(std::to_integer<std::uint8_t>(index)));
    } else {
        for (const std::byte channel : texture.rgba)
            raster.push_back(static_cast<char>(std::to_integer<std::uint8_t>(channel)));
    }
    std::string bytes{"G4TX", 4};
    u16(bytes, 2);
    u16(bytes, 0);
    u16(bytes, static_cast<std::uint16_t>(texture_name.size()));
    u16(bytes, static_cast<std::uint16_t>(palette_name ? palette_name->size() : 0));
    u32(bytes, static_cast<std::uint32_t>(raster.size()));
    bytes.append(texture_name);
    if (palette_name)
        bytes.append(*palette_name);
    bytes.append(raster);
    std::string identity{"texdec-v4"};
    identity.append(bytes);
    const auto identity_bytes = std::as_bytes(std::span(identity.data(), identity.size()));
    return Result<EncodedTextureBank>::success(
        EncodedTextureBank{std::move(bytes), codec::sha1_hex(identity_bytes)});
}

Result<std::vector<std::byte>> compile_static_model_bank(
    std::span<const ShapeReference> shapes, std::span<const EvaluatedDraw> draws,
    std::span<const MaterialRecord> materials,
    std::span<const std::optional<DecodedTexture>> textures, bool conform_terrain) {
    struct BankDraw final {
        std::vector<std::byte> vertices;
        std::vector<std::byte> indices;
        std::uint32_t vertex_count;
        std::uint32_t index_count;
        std::uint32_t index_width;
        std::array<double, 9> bounds;
        std::size_t vertex_offset;
        std::size_t index_offset;
    };
    const auto fail = [](std::string code) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::invalid_input, std::move(code)});
    };
    const auto append_u16 = [](std::vector<std::byte>& output, std::uint16_t value) {
        output.push_back(static_cast<std::byte>(value & 0xffU));
        output.push_back(static_cast<std::byte>(value >> 8U));
    };
    const auto append_u32 = [](std::vector<std::byte>& output, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            output.push_back(static_cast<std::byte>((value >> (index * 8U)) & 0xffU));
    };
    const auto append_u64 = [](std::vector<std::byte>& output, std::uint64_t value) {
        for (std::size_t index = 0; index < 8; ++index)
            output.push_back(static_cast<std::byte>((value >> (index * 8U)) & 0xffU));
    };
    const auto align4 = [](std::size_t value) { return (value + 3U) & ~std::size_t{3}; };
    const auto rgb5 = [](std::uint16_t value) {
        return static_cast<std::uint8_t>((static_cast<unsigned>(value) * 255U + 15U) / 31U);
    };
    struct ColorState final {
        std::array<std::uint8_t, 4> color;
        std::uint8_t source;
    };
    struct TransformedDraw final {
        gx::Geometry geometry;
        bool terrain_eligible;
    };
    std::optional<ColorState> carried_color;
    std::vector<BankDraw> bank_draws;
    bank_draws.reserve(draws.size());
    std::vector<TransformedDraw> transformed_draws;
    transformed_draws.reserve(draws.size());
    for (const EvaluatedDraw& draw : draws) {
        const auto shape =
            std::find_if(shapes.begin(), shapes.end(), [&](const ShapeReference& candidate) {
                return candidate.index == draw.shape_index;
            });
        if (shape == shapes.end())
            return fail("NATIVE_GX_DRAW_SHAPE_NOT_FOUND");
        const auto material =
            std::find_if(materials.begin(), materials.end(), [&](const MaterialRecord& candidate) {
                return candidate.index == draw.material_index;
            });
        if (material == materials.end())
            return fail("NATIVE_GX_DRAW_MATERIAL_NOT_FOUND");
        if (draw.material_reapplied) {
            const std::uint16_t diffuse =
                static_cast<std::uint16_t>(material->diffuse_ambient_raw & 0x7fffU);
            if ((material->diffuse_ambient_raw & 0x8000U) != 0)
                carried_color = ColorState{{rgb5(diffuse & 31U), rgb5((diffuse >> 5U) & 31U),
                                            rgb5((diffuse >> 10U) & 31U), 255},
                                           2};
            else
                carried_color.reset();
        }
        if (draw.material_index >= textures.size())
            return fail("NATIVE_GX_TEXTURE_MATERIAL_INDEX_OUT_OF_RANGE");
        const DecodedTexture* texture =
            textures[draw.material_index] ? &*textures[draw.material_index] : nullptr;
        if (texture && (texture->width == 0 || texture->height == 0))
            return fail("NATIVE_GX_TEXTURE_DIMENSIONS_INVALID");
        const std::size_t vertex_count = shape->geometry.vertices.size();
        const std::size_t index_count = shape->geometry.indices.size();
        if (vertex_count == 0 || index_count == 0 || index_count % 3U != 0 ||
            vertex_count > std::numeric_limits<std::uint32_t>::max() ||
            index_count > std::numeric_limits<std::uint32_t>::max())
            return fail("NATIVE_GX_DRAW_GEOMETRY_INVALID");
        gx::Geometry geometry;
        geometry.vertices.reserve(vertex_count);
        geometry.indices.assign(shape->geometry.indices.begin(), shape->geometry.indices.end());
        for (const gx::Vertex& source_vertex : shape->geometry.vertices) {
            ColorState state{source_vertex.color, source_vertex.color_source};
            if (source_vertex.color_source_explicit)
                carried_color = state;
            else if (carried_color)
                state = *carried_color;
            else
                return fail("NATIVE_GX_VERTEX_COLOR_SOURCE_UNRESOLVED");
            const float x = (draw.matrix[0] * source_vertex.position[0] +
                             draw.matrix[4] * source_vertex.position[1] +
                             draw.matrix[8] * source_vertex.position[2] + draw.matrix[12]) /
                            16.0F;
            const float y = (draw.matrix[1] * source_vertex.position[0] +
                             draw.matrix[5] * source_vertex.position[1] +
                             draw.matrix[9] * source_vertex.position[2] + draw.matrix[13]) /
                            16.0F;
            const float z = (draw.matrix[2] * source_vertex.position[0] +
                             draw.matrix[6] * source_vertex.position[1] +
                             draw.matrix[10] * source_vertex.position[2] + draw.matrix[14]) /
                            16.0F;
            float nx = draw.matrix[0] * source_vertex.normal[0] +
                       draw.matrix[4] * source_vertex.normal[1] +
                       draw.matrix[8] * source_vertex.normal[2];
            float ny = draw.matrix[1] * source_vertex.normal[0] +
                       draw.matrix[5] * source_vertex.normal[1] +
                       draw.matrix[9] * source_vertex.normal[2];
            float nz = draw.matrix[2] * source_vertex.normal[0] +
                       draw.matrix[6] * source_vertex.normal[1] +
                       draw.matrix[10] * source_vertex.normal[2];
            const float normal_length = std::sqrt(nx * nx + ny * ny + nz * nz);
            if (normal_length > 0.0F) {
                nx /= normal_length;
                ny /= normal_length;
                nz /= normal_length;
            }
            const float u = source_vertex.texture_coordinate[0] / (texture ? texture->width : 1.0F);
            const float v =
                source_vertex.texture_coordinate[1] / (texture ? texture->height : 1.0F);
            geometry.vertices.push_back(
                gx::Vertex{{x, y, z}, {u, v}, {nx, ny, nz}, state.color, state.source, true});
        }
        for (const std::uint32_t index : geometry.indices) {
            if (index >= vertex_count)
                return fail("NATIVE_GX_INDEX_OUT_OF_RANGE");
        }
        const std::uint32_t polygon_attr =
            material->polygon_attribute_raw & material->polygon_attribute_mask;
        const bool terrain_eligible = conform_terrain && ((polygon_attr >> 6U) & 3U) != 0U &&
                                      ((polygon_attr >> 16U) & 31U) != 0U;
        transformed_draws.push_back(TransformedDraw{std::move(geometry), terrain_eligible});
    }
    if (conform_terrain) {
        std::vector<gx::Geometry*> eligible;
        for (TransformedDraw& draw : transformed_draws)
            if (draw.terrain_eligible)
                eligible.push_back(&draw.geometry);
        if (eligible.size() > 1) {
            auto conformed = producer::map::conform_terrain_boundaries(eligible);
            if (!conformed)
                return fail(conformed.error().context);
        }
    }
    for (const TransformedDraw& draw : transformed_draws) {
        const gx::Geometry& geometry = draw.geometry;
        const std::size_t vertex_count = geometry.vertices.size();
        BankDraw packed{
            {},
            {},
            static_cast<std::uint32_t>(vertex_count),
            static_cast<std::uint32_t>(geometry.indices.size()),
            vertex_count <= 65535U ? 2U : 4U,
            {std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
             std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
             std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(), 0,
             0, 0},
            0,
            0};
        packed.vertices.reserve(vertex_count * 13U * 4U);
        for (const gx::Vertex& vertex : geometry.vertices) {
            const auto emit_float = [&packed, &append_u32](float value) {
                append_u32(packed.vertices, std::bit_cast<std::uint32_t>(value));
            };
            for (const float value :
                 {vertex.position[0], vertex.position[1], vertex.position[2],
                  vertex.texture_coordinate[0], vertex.texture_coordinate[1], vertex.normal[0],
                  vertex.normal[1], vertex.normal[2], static_cast<float>(vertex.color[0]) / 255.0F,
                  static_cast<float>(vertex.color[1]) / 255.0F,
                  static_cast<float>(vertex.color[2]) / 255.0F,
                  static_cast<float>(vertex.color[3]) / 255.0F,
                  static_cast<float>(vertex.color_source)})
                emit_float(value);
            packed.bounds[0] = std::min(packed.bounds[0], static_cast<double>(vertex.position[0]));
            packed.bounds[1] = std::max(packed.bounds[1], static_cast<double>(vertex.position[0]));
            packed.bounds[2] = std::min(packed.bounds[2], static_cast<double>(vertex.position[1]));
            packed.bounds[3] = std::max(packed.bounds[3], static_cast<double>(vertex.position[1]));
            packed.bounds[4] = std::min(packed.bounds[4], static_cast<double>(vertex.position[2]));
            packed.bounds[5] = std::max(packed.bounds[5], static_cast<double>(vertex.position[2]));
        }
        for (const std::uint32_t index : geometry.indices) {
            if (index >= vertex_count)
                return fail("NATIVE_GX_INDEX_OUT_OF_RANGE");
            if (packed.index_width == 2U)
                append_u16(packed.indices, static_cast<std::uint16_t>(index));
            else
                append_u32(packed.indices, index);
        }
        for (std::size_t axis = 0; axis < 3; ++axis)
            packed.bounds[6U + axis] =
                (packed.bounds[axis * 2U] + packed.bounds[axis * 2U + 1U]) / 2.0;
        bank_draws.push_back(std::move(packed));
    }
    std::size_t cursor = align4(16U + bank_draws.size() * 92U);
    for (BankDraw& draw : bank_draws) {
        draw.vertex_offset = cursor;
        cursor = align4(cursor + draw.vertices.size());
        draw.index_offset = cursor;
        cursor = align4(cursor + draw.indices.size());
    }
    if (cursor > std::numeric_limits<std::uint32_t>::max())
        return fail("NATIVE_GX_BANK_TOO_LARGE");
    std::vector<std::byte> output;
    output.reserve(cursor);
    output.insert(output.end(), {std::byte{'G'}, std::byte{'4'}, std::byte{'G'}, std::byte{'X'}});
    append_u16(output, 3);
    append_u16(output, 0);
    append_u32(output, static_cast<std::uint32_t>(cursor));
    append_u32(output, static_cast<std::uint32_t>(bank_draws.size()));
    for (const BankDraw& draw : bank_draws) {
        append_u32(output, draw.vertex_count);
        append_u32(output, draw.index_count);
        append_u32(output, draw.index_width);
        append_u32(output, static_cast<std::uint32_t>(draw.vertex_offset));
        append_u32(output, static_cast<std::uint32_t>(draw.index_offset));
        for (const double bound : draw.bounds)
            append_u64(output, std::bit_cast<std::uint64_t>(bound));
    }
    output.resize(align4(output.size()));
    for (const BankDraw& draw : bank_draws) {
        output.insert(output.end(), draw.vertices.begin(), draw.vertices.end());
        output.resize(align4(output.size()));
        output.insert(output.end(), draw.indices.begin(), draw.indices.end());
        output.resize(align4(output.size()));
    }
    assert(output.size() == cursor);
    return Result<std::vector<std::byte>>::success(std::move(output));
}

Result<Sbc> decode_sbc(std::span<const std::byte> source) {
    const codec::Reader reader(source);
    Sbc sbc{};
    std::size_t position = 0;
    std::uint8_t current_node = 0;
    std::uint8_t current_material = 0;
    bool material_since_shape = true;
    bool inverse_position_scale = false;
    while (position < source.size()) {
        const auto command = reader.u8(position);
        if (!command)
            return Result<Sbc>::failure(
                Error{ErrorCode::invalid_input, "SBC_COMMAND_OUT_OF_BOUNDS"});
        const std::uint8_t opcode = command.value() & 0x1fU;
        const std::uint8_t option = command.value() >> 5U;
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
            argument_count =
                opcode == 0x02 || opcode == 0x06 ? 2U + (opcode == 0x06 ? 1U : 0U) : 1U;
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
                return Result<Sbc>::failure(
                    Error{ErrorCode::invalid_input, "SBC_NODEMIX_HEADER_OUT_OF_BOUNDS"});
            const auto term_count = reader.u8(position + 2U);
            if (!term_count)
                return Result<Sbc>::failure(
                    Error{ErrorCode::invalid_input, "SBC_NODEMIX_HEADER_OUT_OF_BOUNDS"});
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
            return Result<Sbc>::failure(
                Error{ErrorCode::invalid_input, "SBC_UNKNOWN_OR_UNSUPPORTED_OPCODE"});
        }
        if (!valid_option)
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
        sbc.commands.push_back(std::move(decoded_command));

        const auto slot_invalid = [&]() {
            return Result<Sbc>::failure(
                Error{ErrorCode::invalid_input, "SBC_MATRIX_SLOT_OUT_OF_BOUNDS"});
        };
        const auto argument_at = [&](std::size_t index) {
            return reader.u8(position + 1U + index).value();
        };
        if (opcode == 0x03 && args[0] >= 32U)
            return slot_invalid();
        if (opcode == 0x06) {
            if ((option & 1U) != 0 && argument_at(3U) >= 32U)
                return slot_invalid();
            if ((option & 2U) != 0 && argument_at((option & 1U) != 0 ? 4U : 3U) >= 32U)
                return slot_invalid();
        }
        if (opcode == 0x07 || opcode == 0x08) {
            if ((option & 1U) != 0 && args[1] >= 32U)
                return slot_invalid();
            if ((option & 2U) != 0 && args[(option & 1U) != 0 ? 2U : 1U] >= 32U)
                return slot_invalid();
        }
        if (opcode == 0x09) {
            if (args[0] >= 32U)
                return slot_invalid();
            for (std::size_t term_index = 0; 2U + term_index * 3U < argument_count; ++term_index)
                if (reader.u8(position + 1U + 2U + term_index * 3U).value() >= 32U)
                    return slot_invalid();
        }

        switch (opcode) {
        case 0x02:
        case 0x06:
        case 0x07:
        case 0x08:
            current_node = args[0];
            break;
        case 0x04:
            current_material = args[0];
            material_since_shape = true;
            break;
        case 0x05:
            sbc.draws.push_back(SbcDraw{current_node, current_material, args[0],
                                        material_since_shape, inverse_position_scale});
            material_since_shape = false;
            break;
        case 0x0b:
            inverse_position_scale = option == 1;
            break;
        default:
            break;
        }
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
