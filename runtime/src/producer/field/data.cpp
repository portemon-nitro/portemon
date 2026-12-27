// Closed HGSS field map-data compilation (hgss.map_data): zone events,
// script headers, soundplates, render environment, field-move encounters,
// and the semantic field record validated by FieldMapDataCache.
#include "runtime/src/producer/field/data.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/rom/overlay.hpp"
#include "runtime/src/rom/source.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <cctype>
#include <charconv>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <system_error>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::field_data {
namespace {

Error invalid_data(const char* context) { return Error{ErrorCode::invalid_input, context}; }

LiteralValue data_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue data_number(std::uint32_t value) { return LiteralValue{static_cast<double>(value)}; }

LiteralValue data_number(std::int64_t value) { return LiteralValue{static_cast<double>(value)}; }

LiteralValue data_boolean(bool value) { return LiteralValue{value}; }

LiteralValue data_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue data_record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue data_numeric_record(std::vector<std::pair<std::int64_t, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{key}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

bool valid_map_data_path(std::string_view path) noexcept {
    if (!(path.starts_with("data/generated/") || path.starts_with("assets/generated/")))
        return false;
    if (path.empty() || path.front() == '/' || path.find('\\') != std::string_view::npos)
        return false;
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view component =
            path.substr(start, (end == std::string_view::npos ? path.size() : end) - start);
        if (component.empty() || component == "." || component == "..")
            return false;
        if (end == std::string_view::npos)
            break;
        start = end + 1;
    }
    return true;
}

Result<storage::ImmutableBuffer>
data_buffer(std::string_view text, const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto created = storage::BufferBuilder::create(text.size(), accounting,
                                                  storage::ByteCategory::active_logical);
    if (!created)
        return Result<storage::ImmutableBuffer>::failure(created.error());
    auto builder = std::move(created).value();
    auto appended = builder.append(std::as_bytes(std::span(text)));
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).seal();
}

Result<storage::StoredBlob> data_pack(std::string_view text,
                                      const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto logical = data_buffer(text, accounting);
    if (!logical)
        return Result<storage::StoredBlob>::failure(logical.error());
    return storage::StoredBlob::pack(std::move(logical).value(), accounting);
}

std::int16_t decode_s16(std::uint16_t raw) { return std::bit_cast<std::int16_t>(raw); }

std::int32_t decode_s32(std::uint32_t raw) { return std::bit_cast<std::int32_t>(raw); }

std::string direction_name(std::int64_t raw) {
    switch (raw) {
    case 0:
        return "north";
    case 1:
        return "south";
    case 2:
        return "west";
    case 3:
        return "east";
    default:
        return "unknown";
    }
}

std::string vanilla_script_id(std::uint32_t bank_id, std::uint32_t script_index) {
    char buffer[64];
    std::snprintf(buffer, sizeof(buffer), "vanilla.hgss.scr_seq.%04u.script_%03u", bank_id,
                  script_index);
    return std::string(buffer);
}

std::string lowercase_ascii(std::string value) {
    for (char& character : value)
        character = static_cast<char>(std::tolower(static_cast<unsigned char>(character)));
    return value;
}

using ScriptId = std::variant<std::uint32_t, std::string>;

bool script_is_zero(const ScriptId& script) {
    const auto* number = std::get_if<std::uint32_t>(&script);
    return number != nullptr && *number == 0U;
}

LiteralValue script_literal(const ScriptId& script) {
    if (const auto* number = std::get_if<std::uint32_t>(&script))
        return data_number(*number);
    return data_string(std::get<std::string>(script));
}

// Zone-event decoding: count-prefixed background/object/warp/coordinate
// records with the retail 20/32/12/16-byte layouts.
struct ZoneBackgroundEvent final {
    std::uint32_t index;
    std::uint32_t script_id;
    std::uint32_t type;
    std::int32_t x;
    std::int32_t z;
    std::int32_t y;
    std::uint32_t direction_raw;
};

struct ZoneObjectEvent final {
    std::uint32_t index;
    std::uint32_t object_event_id;
    std::uint32_t sprite_id;
    std::uint32_t movement;
    std::uint32_t type;
    std::uint32_t event_flag;
    std::uint32_t script_id;
    std::int16_t facing_raw;
    std::uint32_t param0;
    std::uint32_t param1;
    std::uint32_t param2;
    std::int16_t x_range;
    std::int16_t y_range;
    std::uint32_t x;
    std::uint32_t z;
    std::int32_t y;
};

struct ZoneWarp final {
    std::uint32_t index;
    std::uint32_t x;
    std::uint32_t z;
    std::uint32_t destination_map_id;
    std::uint32_t destination_warp_id;
    std::uint32_t y;
};

struct ZoneCoordinateEvent final {
    std::uint32_t index;
    std::uint32_t script_id;
    std::int16_t x;
    std::int16_t z;
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t y;
    std::uint32_t required_value;
    std::uint32_t variable_id;
};

struct ZoneEvents final {
    std::vector<ZoneBackgroundEvent> background;
    std::vector<ZoneObjectEvent> objects;
    std::vector<ZoneWarp> warps;
    std::vector<ZoneCoordinateEvent> coordinates;
};

Result<std::uint32_t> zone_count(const codec::Reader& reader, std::size_t total,
                                 std::size_t& offset) {
    if (offset + 4 > total)
        return Result<std::uint32_t>::failure(invalid_data("zone-event count is truncated"));
    const auto value = reader.u32le(offset);
    if (!value)
        return Result<std::uint32_t>::failure(value.error());
    offset += 4;
    return Result<std::uint32_t>::success(value.value());
}

Result<ZoneEvents> decode_zone_events(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const std::size_t total = bytes.size();
    std::size_t offset = 0;
    ZoneEvents events;
    const auto need = [&](std::size_t length) -> Result<std::monostate> {
        if (offset + length <= total)
            return Result<std::monostate>::success();
        return Result<std::monostate>::failure(invalid_data("zone-event record is truncated"));
    };
    const auto read_category = [&](std::uint32_t count, std::size_t record_size,
                                   const char* category) -> Result<std::monostate> {
        const std::uint64_t required =
            static_cast<std::uint64_t>(count) * static_cast<std::uint64_t>(record_size);
        const std::uint64_t available =
            total >= offset ? static_cast<std::uint64_t>(total - offset) : 0U;
        if (required > available)
            return Result<std::monostate>::failure(
                invalid_data("zone-event records exceed their member"));
        (void)category;
        return Result<std::monostate>::success();
    };
    auto background_count = zone_count(reader, total, offset);
    if (!background_count)
        return Result<ZoneEvents>::failure(background_count.error());
    auto fits = read_category(background_count.value(), 20U, "backgroundEvents");
    if (!fits)
        return Result<ZoneEvents>::failure(fits.error());
    for (std::uint32_t index = 0; index < background_count.value(); ++index) {
        auto ok = need(20U);
        if (!ok)
            return Result<ZoneEvents>::failure(ok.error());
        const auto script_id = reader.u16le(offset);
        const auto type = reader.u16le(offset + 2U);
        const auto x = reader.u32le(offset + 4U);
        const auto z = reader.u32le(offset + 8U);
        const auto y = reader.u32le(offset + 12U);
        const auto direction = reader.u32le(offset + 16U);
        if (!script_id || !type || !x || !z || !y || !direction)
            return Result<ZoneEvents>::failure(invalid_data("zone-event background is truncated"));
        if (type.value() == 2U && (script_id.value() < 8000U || script_id.value() > 8230U))
            return Result<ZoneEvents>::failure(
                invalid_data("hidden-item standard script is out of range"));
        events.background.push_back(
            ZoneBackgroundEvent{index, script_id.value(), type.value(), decode_s32(x.value()),
                                decode_s32(z.value()), decode_s32(y.value()), direction.value()});
        offset += 20U;
    }
    auto object_count = zone_count(reader, total, offset);
    if (!object_count)
        return Result<ZoneEvents>::failure(object_count.error());
    fits = read_category(object_count.value(), 32U, "objectEvents");
    if (!fits)
        return Result<ZoneEvents>::failure(fits.error());
    for (std::uint32_t index = 0; index < object_count.value(); ++index) {
        auto ok = need(32U);
        if (!ok)
            return Result<ZoneEvents>::failure(ok.error());
        const auto object_id = reader.u16le(offset);
        const auto sprite = reader.u16le(offset + 2U);
        const auto movement = reader.u16le(offset + 4U);
        const auto type = reader.u16le(offset + 6U);
        const auto flag = reader.u16le(offset + 8U);
        const auto script = reader.u16le(offset + 10U);
        const auto facing = reader.u16le(offset + 12U);
        const auto param0 = reader.u16le(offset + 14U);
        const auto param1 = reader.u16le(offset + 16U);
        const auto param2 = reader.u16le(offset + 18U);
        const auto x_range = reader.u16le(offset + 20U);
        const auto y_range = reader.u16le(offset + 22U);
        const auto x = reader.u16le(offset + 24U);
        const auto z = reader.u16le(offset + 26U);
        const auto y = reader.u32le(offset + 28U);
        if (!object_id || !sprite || !movement || !type || !flag || !script || !facing || !param0 ||
            !param1 || !param2 || !x_range || !y_range || !x || !z || !y)
            return Result<ZoneEvents>::failure(invalid_data("zone-event object is truncated"));
        events.objects.push_back(ZoneObjectEvent{
            index, object_id.value(), sprite.value(), movement.value(), type.value(), flag.value(),
            script.value(), decode_s16(facing.value()), param0.value(), param1.value(),
            param2.value(), decode_s16(x_range.value()), decode_s16(y_range.value()), x.value(),
            z.value(), decode_s32(y.value())});
        offset += 32U;
    }
    auto warp_count = zone_count(reader, total, offset);
    if (!warp_count)
        return Result<ZoneEvents>::failure(warp_count.error());
    fits = read_category(warp_count.value(), 12U, "warps");
    if (!fits)
        return Result<ZoneEvents>::failure(fits.error());
    for (std::uint32_t index = 0; index < warp_count.value(); ++index) {
        auto ok = need(12U);
        if (!ok)
            return Result<ZoneEvents>::failure(ok.error());
        const auto x = reader.u16le(offset);
        const auto z = reader.u16le(offset + 2U);
        const auto map = reader.u16le(offset + 4U);
        const auto warp = reader.u16le(offset + 6U);
        const auto y = reader.u32le(offset + 8U);
        if (!x || !z || !map || !warp || !y)
            return Result<ZoneEvents>::failure(invalid_data("zone-event warp is truncated"));
        events.warps.push_back(
            ZoneWarp{index, x.value(), z.value(), map.value(), warp.value(), y.value()});
        offset += 12U;
    }
    auto coordinate_count = zone_count(reader, total, offset);
    if (!coordinate_count)
        return Result<ZoneEvents>::failure(coordinate_count.error());
    fits = read_category(coordinate_count.value(), 16U, "coordinateEvents");
    if (!fits)
        return Result<ZoneEvents>::failure(fits.error());
    for (std::uint32_t index = 0; index < coordinate_count.value(); ++index) {
        auto ok = need(16U);
        if (!ok)
            return Result<ZoneEvents>::failure(ok.error());
        const auto script = reader.u16le(offset);
        const auto x = reader.u16le(offset + 2U);
        const auto z = reader.u16le(offset + 4U);
        const auto width = reader.u16le(offset + 6U);
        const auto height = reader.u16le(offset + 8U);
        const auto y = reader.u16le(offset + 10U);
        const auto required = reader.u16le(offset + 12U);
        const auto variable = reader.u16le(offset + 14U);
        if (!script || !x || !z || !width || !height || !y || !required || !variable)
            return Result<ZoneEvents>::failure(invalid_data("zone-event coordinate is truncated"));
        events.coordinates.push_back(ZoneCoordinateEvent{
            index, script.value(), decode_s16(x.value()), decode_s16(z.value()), width.value(),
            height.value(), y.value(), required.value(), variable.value()});
        offset += 16U;
    }
    if (offset != total)
        return Result<ZoneEvents>::failure(invalid_data("zone-event member has trailing bytes"));
    return Result<ZoneEvents>::success(std::move(events));
}

struct InitScriptRule final {
    std::uint32_t variable_id;
    std::uint32_t equals;
    std::string script_id;
};

struct InitScript final {
    std::string type;
    std::vector<InitScriptRule> rules;
    std::string script_id;
};

// Script-header init-stream decoding with OnFrame equality tables.
Result<std::string> script_header_id_for(const std::map<std::uint32_t, std::string>& std_names,
                                         std::uint32_t script_bank_id, std::uint32_t raw) {
    if (raw < 1U)
        return Result<std::string>::failure(invalid_data("script header script id is invalid"));
    const auto known = std_names.find(raw);
    if (known != std_names.end())
        return Result<std::string>::success("common." + known->second);
    return Result<std::string>::success(vanilla_script_id(script_bank_id, raw - 1U));
}

struct ScriptHeaderTableRef final {
    std::size_t descriptor;
    std::size_t offset;
    std::size_t end_offset = 0;
};
Result<std::monostate>
parse_script_header_entries(const codec::Reader& reader, std::size_t total,
                            const std::map<std::uint32_t, std::string>& std_names,
                            std::uint32_t script_bank_id, std::vector<InitScript>& descriptors,
                            std::vector<ScriptHeaderTableRef>& tables, std::size_t& cursor) {
    while (true) {
        const auto type = reader.u8(cursor);
        if (!type)
            return Result<std::monostate>::failure(
                invalid_data("script header entry stream is truncated"));
        if (type.value() == 0U)
            break;
        if (type.value() == 1U) {
            const auto displacement = reader.u32le(cursor + 1U);
            if (!displacement)
                return Result<std::monostate>::failure(
                    invalid_data("script header OnFrame entry is truncated"));
            const std::int32_t signed_displacement = decode_s32(displacement.value());
            const std::int64_t target = static_cast<std::int64_t>(cursor) + 5 + signed_displacement;
            if (target < 0 || static_cast<std::uint64_t>(target) > total)
                return Result<std::monostate>::failure(
                    invalid_data("script header OnFrame table is outside its member"));
            tables.push_back(
                ScriptHeaderTableRef{descriptors.size(), static_cast<std::size_t>(target), 0});
            descriptors.push_back(InitScript{"on_frame_eq", {}, ""});
            cursor += 5;
        } else {
            std::string name;
            if (type.value() == 2U)
                name = "on_transition";
            else if (type.value() == 3U)
                name = "on_resume";
            else if (type.value() == 4U)
                name = "on_load";
            else
                return Result<std::monostate>::failure(
                    invalid_data("script header entry type is unknown"));
            const auto raw = reader.u16le(cursor + 1U);
            const auto reserved = reader.u16le(cursor + 3U);
            if (!raw || !reserved)
                return Result<std::monostate>::failure(
                    invalid_data("script header fixed entry is truncated"));
            if (reserved.value() != 0U)
                return Result<std::monostate>::failure(
                    invalid_data("script header fixed entry is reserved"));
            auto script = script_header_id_for(std_names, script_bank_id, raw.value());
            if (!script)
                return Result<std::monostate>::failure(script.error());
            descriptors.push_back(InitScript{std::move(name), {}, std::move(script).value()});
            cursor += 5;
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
parse_script_header_tables(const codec::Reader& reader,
                           const std::map<std::uint32_t, std::string>& std_names,
                           std::uint32_t script_bank_id, std::vector<InitScript>& descriptors,
                           std::vector<ScriptHeaderTableRef>& tables) {
    for (ScriptHeaderTableRef& reference : tables) {
        std::size_t table_cursor = reference.offset;
        while (true) {
            const auto variable = reader.u16le(table_cursor);
            if (!variable)
                return Result<std::monostate>::failure(
                    invalid_data("script header OnFrame table is truncated"));
            if (variable.value() == 0U) {
                reference.end_offset = table_cursor + 2;
                break;
            }
            const auto equals = reader.u16le(table_cursor + 2U);
            const auto raw = reader.u16le(table_cursor + 4U);
            if (!equals || !raw)
                return Result<std::monostate>::failure(
                    invalid_data("script header OnFrame entry is truncated"));
            auto script = script_header_id_for(std_names, script_bank_id, raw.value());
            if (!script)
                return Result<std::monostate>::failure(script.error());
            descriptors[reference.descriptor].rules.push_back(
                InitScriptRule{variable.value(), equals.value(), std::move(script).value()});
            table_cursor += 6;
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
check_script_header_trailing(const codec::Reader& reader, std::size_t total, std::size_t cursor,
                             const std::vector<ScriptHeaderTableRef>& tables) {
    for (std::size_t offset = cursor + 1; offset < total; ++offset) {
        const auto byte = reader.u8(offset);
        if (!byte)
            return Result<std::monostate>::failure(
                invalid_data("script header trailing check is out of bounds"));
        if (byte.value() == 0U)
            continue;
        bool in_table = false;
        for (const ScriptHeaderTableRef& reference : tables) {
            if (offset >= reference.offset && offset < reference.end_offset) {
                in_table = true;
                break;
            }
        }
        if (!in_table)
            return Result<std::monostate>::failure(
                invalid_data("script header has nonzero trailing data"));
    }
    return Result<std::monostate>::success();
}
Result<std::vector<InitScript>>
parse_script_header(std::span<const std::byte> bytes, std::uint32_t script_bank_id,
                    const std::map<std::uint32_t, std::string>& std_names) {
    std::vector<InitScript> descriptors;
    if (bytes.empty())
        return Result<std::vector<InitScript>>::success(std::move(descriptors));
    const codec::Reader reader(bytes);
    const std::size_t total = bytes.size();
    std::vector<ScriptHeaderTableRef> tables;
    std::size_t cursor = 0;
    if (auto step = parse_script_header_entries(reader, total, std_names, script_bank_id,
                                                descriptors, tables, cursor);
        !step)
        return Result<std::vector<InitScript>>::failure(step.error());

    if (auto step =
            parse_script_header_tables(reader, std_names, script_bank_id, descriptors, tables);
        !step)
        return Result<std::vector<InitScript>>::failure(step.error());

    if (auto step = check_script_header_trailing(reader, total, cursor, tables); !step)
        return Result<std::vector<InitScript>>::failure(step.error());

    return Result<std::vector<InitScript>>::success(std::move(descriptors));
}

struct SoundplateRecord final {
    std::uint32_t sound_id;
    std::uint32_t volume_index;
    std::uint32_t x;
    std::uint32_t z;
    std::uint32_t x_bounds;
    std::uint32_t z_bounds;
};

Result<std::vector<SoundplateRecord>> decode_soundplates(std::span<const std::byte> bytes) {
    if (bytes.size() < 4)
        return Result<std::vector<SoundplateRecord>>::failure(
            invalid_data("soundplate payload is too short"));
    const codec::Reader reader(bytes);
    const auto record_bytes = reader.u16le(2);
    if (!record_bytes)
        return Result<std::vector<SoundplateRecord>>::failure(
            invalid_data("soundplate header is truncated"));
    if (record_bytes.value() % 8U != 0U)
        return Result<std::vector<SoundplateRecord>>::failure(
            invalid_data("soundplate record block is misaligned"));
    if (4U + record_bytes.value() > bytes.size())
        return Result<std::vector<SoundplateRecord>>::failure(
            invalid_data("soundplate records exceed their payload"));
    if (4U + record_bytes.value() < bytes.size())
        return Result<std::vector<SoundplateRecord>>::failure(
            invalid_data("soundplate payload has trailing bytes"));
    std::vector<SoundplateRecord> records;
    records.reserve(record_bytes.value() / 8U);
    for (std::uint32_t id = 0; id < record_bytes.value() / 8U; ++id) {
        const std::size_t offset = 4U + id * 8U;
        const auto sound = reader.u8(offset);
        const auto volume = reader.u8(offset + 1U);
        const auto x = reader.u8(offset + 4U);
        const auto z = reader.u8(offset + 5U);
        const auto x_bounds = reader.u8(offset + 6U);
        const auto z_bounds = reader.u8(offset + 7U);
        if (!sound || !volume || !x || !z || !x_bounds || !z_bounds)
            return Result<std::vector<SoundplateRecord>>::failure(
                invalid_data("soundplate record is truncated"));
        records.push_back(SoundplateRecord{sound.value(), volume.value(), x.value(), z.value(),
                                           x_bounds.value(), z_bounds.value()});
    }
    return Result<std::vector<SoundplateRecord>>::success(std::move(records));
}

struct HiddenItem final {
    std::uint32_t item_id;
    std::uint32_t quantity;
};

// ARM9 hidden-item table: backwards-LZ normalization when the decoded image
// grows, then the anchored 231-row table with the known HGSS source records.
Result<std::map<std::uint32_t, HiddenItem>> decode_hidden_items(const rom::SourceOwner& source) {
    const std::span<const std::byte> rom = source->bytes()->bytes();
    if (rom.size() < 0x30U)
        return Result<std::map<std::uint32_t, HiddenItem>>::failure(
            invalid_data("main ARM9 image is unavailable"));
    const codec::Reader header(rom);
    const auto arm_offset = header.u32le(0x20U);
    const auto arm_size = header.u32le(0x2cU);
    if (!arm_offset || !arm_size)
        return Result<std::map<std::uint32_t, HiddenItem>>::failure(
            invalid_data("main ARM9 image is unavailable"));
    const std::uint64_t end = static_cast<std::uint64_t>(arm_offset.value()) + arm_size.value();
    if (end > rom.size())
        return Result<std::map<std::uint32_t, HiddenItem>>::failure(
            invalid_data("main ARM9 image is unavailable"));
    std::span<const std::byte> raw = rom.subspan(arm_offset.value(), arm_size.value());
    std::vector<std::byte> normalized(raw.begin(), raw.end());
    if (raw.size() >= 8U) {
        const codec::Reader footer(raw);
        const auto added = footer.u32le(raw.size() - 4U);
        if (added) {
            const std::uint64_t expected = static_cast<std::uint64_t>(raw.size()) + added.value();
            if (expected <= std::numeric_limits<std::uint32_t>::max()) {
                auto decoded =
                    rom::decode_backwards_overlay(raw, static_cast<std::size_t>(expected));
                if (decoded && decoded.value().size() > raw.size())
                    normalized = std::move(decoded).value();
            }
        }
    }
    constexpr std::array<std::byte, 24> anchor{
        std::byte{17}, std::byte{0}, std::byte{1},  std::byte{0}, std::byte{0},   std::byte{0},
        std::byte{0},  std::byte{0}, std::byte{92}, std::byte{0}, std::byte{1},   std::byte{0},
        std::byte{0},  std::byte{0}, std::byte{1},  std::byte{0}, std::byte{92},  std::byte{0},
        std::byte{1},  std::byte{0}, std::byte{0},  std::byte{0}, std::byte{225}, std::byte{0}};
    std::vector<std::size_t> offsets;
    for (std::size_t base = 0; base + anchor.size() <= normalized.size(); ++base) {
        bool match = true;
        for (std::size_t index = 0; index < anchor.size(); ++index) {
            if (normalized[base + index] != anchor[index]) {
                match = false;
                break;
            }
        }
        if (match)
            offsets.push_back(base);
    }
    if (offsets.empty())
        return Result<std::map<std::uint32_t, HiddenItem>>::failure(
            invalid_data("hidden-item table anchor was not found"));
    if (offsets.size() > 1U)
        return Result<std::map<std::uint32_t, HiddenItem>>::failure(
            invalid_data("hidden-item table anchor is ambiguous"));
    constexpr std::uint32_t record_count = 231;
    constexpr std::size_t record_size = 8;
    const std::size_t table_size = static_cast<std::size_t>(record_count) * record_size;
    if (normalized.size() - offsets.front() < table_size)
        return Result<std::map<std::uint32_t, HiddenItem>>::failure(
            invalid_data("hidden-item table is truncated"));
    const codec::Reader reader(std::span<const std::byte>(normalized.data(), normalized.size()));
    std::map<std::uint32_t, HiddenItem> by_index;
    for (std::uint32_t row = 0; row < record_count; ++row) {
        const std::size_t at = offsets.front() + row * record_size;
        const auto item = reader.u16le(at);
        const auto quantity = reader.u8(at + 2U);
        const auto unknown_byte = reader.u8(at + 3U);
        const auto unknown_word = reader.u16le(at + 4U);
        const auto index = reader.u16le(at + 6U);
        if (!item || !quantity || !unknown_byte || !unknown_word || !index || item.value() == 0U ||
            quantity.value() == 0U || unknown_byte.value() != 0U || unknown_word.value() != 0U ||
            index.value() >= record_count || by_index.contains(index.value()))
            return Result<std::map<std::uint32_t, HiddenItem>>::failure(
                invalid_data("hidden-item table row is invalid"));
        by_index.emplace(index.value(), HiddenItem{item.value(), quantity.value()});
    }
    const auto known = [&](std::uint32_t index, std::uint32_t item) {
        const auto found = by_index.find(index);
        return found != by_index.end() && found->second.item_id == item;
    };
    if (!known(0U, 17U) || !known(1U, 92U) || !known(225U, 92U) || !known(230U, 53U))
        return Result<std::map<std::uint32_t, HiddenItem>>::failure(
            invalid_data("hidden-item table does not match its source records"));
    return Result<std::map<std::uint32_t, HiddenItem>>::success(std::move(by_index));
}

// The ARM9 scan runs once per verified source: later maps reuse the table
// instead of re-decompressing and re-scanning the whole ARM9 image.
Result<std::map<std::uint32_t, HiddenItem>> load_hidden_items(const rom::SourceOwner& source) {
    struct CacheEntry final {
        std::weak_ptr<const rom::VerifiedSource> owner;
        std::shared_ptr<const std::map<std::uint32_t, HiddenItem>> table;
    };
    static std::mutex cache_mutex;
    static std::map<const rom::VerifiedSource*, CacheEntry> cache;
    const rom::VerifiedSource* key = source.get();
    {
        std::lock_guard lock(cache_mutex);
        for (auto it = cache.begin(); it != cache.end();) {
            if (it->second.owner.expired())
                it = cache.erase(it);
            else
                ++it;
        }
        const auto found = cache.find(key);
        if (found != cache.end() && found->second.owner.lock().get() == key)
            return Result<std::map<std::uint32_t, HiddenItem>>::success(*found->second.table);
    }
    auto decoded = decode_hidden_items(source);
    if (!decoded)
        return decoded;
    auto table = std::make_shared<const std::map<std::uint32_t, HiddenItem>>(decoded.value());
    {
        std::lock_guard lock(cache_mutex);
        cache[key] = CacheEntry{std::weak_ptr<const rom::VerifiedSource>(source), table};
    }
    return Result<std::map<std::uint32_t, HiddenItem>>::success(*table);
}

struct MatrixChoice final {
    bool resolved;
    std::string reason;
    std::uint32_t land_member;
};

MatrixChoice analyze_matrix(const map::MapMatrix& matrix, std::uint32_t map_id) {
    if (map_id == 0U)
        return MatrixChoice{false, "default_header_filler", 0U};
    auto selected = map::select_representative_cell(matrix, map_id);
    if (!selected)
        return MatrixChoice{false, "no_matching_cell", 0U};
    return MatrixChoice{true, "", selected.value().land_data_member_id};
}

LiteralValue fog_literal(const FogPreset& preset) {
    std::vector<LiteralValue> table;
    table.reserve(32);
    for (std::uint32_t index = 0; index < 32; ++index)
        table.push_back(data_number(preset.flash_table ? 255U : index * 4U));
    return data_record({{"enabled", data_boolean(preset.enabled)},
                        {"slope", data_number(preset.slope)},
                        {"offset", data_number(preset.offset)},
                        {"color", data_number(preset.color)},
                        {"alpha", data_number(preset.alpha)},
                        {"table", data_array(std::move(table))}});
}

std::string map_common_name(const std::map<std::uint32_t, std::string>& std_names,
                            std::uint32_t raw) {
    const auto known = std_names.find(raw);
    if (known != std_names.end())
        return "common." + known->second;
    return "common.std_" + std::to_string(raw);
}

ScriptId map_normalize_script(const std::map<std::uint32_t, std::string>& std_names,
                              std::uint32_t raw) {
    if (raw == 0xffffU)
        return ScriptId{0U};
    if (std_names.contains(raw))
        return ScriptId{map_common_name(std_names, raw)};
    return ScriptId{raw};
}

auto map_read_member(const rom::SourceOwner& source, const MapDataOperation& operation,
                     const std::shared_ptr<storage::ByteAccounting>& accounting,
                     std::size_t source_index, std::uint32_t member_id) {
    return rom::read_narc_member(source, operation.source_paths[source_index], member_id,
                                 accounting);
}

struct MapDataLookups final {
    const MapCatalogRecord* profile_map = nullptr;
    std::map<std::uint32_t, std::string> std_names;
    std::map<std::uint32_t, std::string> species_keys;
    std::map<std::uint32_t, std::uint32_t> sight_types;
    std::map<std::uint32_t, std::string> obstacle_kinds;
    std::map<std::uint32_t, std::string> apricorn_by_index;
    std::map<std::string, std::uint32_t> apricorn_sprite_by_key;
};

struct MapDataZoneData final {
    ZoneEvents zone_events;
    std::vector<InitScript> init_scripts;
    std::map<std::uint32_t, HiddenItem> hidden_items;
    std::string zone_member_sha1;
    std::string header_member_sha1;
};

struct MapBackgroundEvent final {
    ZoneBackgroundEvent event;
    ScriptId script;
    std::optional<HiddenItem> hidden;
};

struct MapObjectEvent final {
    ZoneObjectEvent event;
    ScriptId script;
};

struct MapCoordinateEvent final {
    ZoneCoordinateEvent event;
    ScriptId script;
};

struct MapNormalizedEvents final {
    std::vector<MapBackgroundEvent> backgrounds;
    std::vector<MapObjectEvent> objects;
    std::vector<MapCoordinateEvent> coordinates;
};

struct MapMatrixSection final {
    MatrixChoice choice;
    std::vector<LiteralValue> soundplate_values;
    std::optional<std::uint32_t> land_member_id;
    std::optional<std::string> land_member_sha1;
    std::string matrix_member_sha1;
};

struct MapAreaSection final {
    map::AreaData area;
    std::uint8_t light_profile = 0;
    std::string area_member_sha1;
    std::string light_source_sha1;
    LiteralValue render_environment;
    std::string environment;
    std::string battle_background;
    std::string second_light_source_sha1;
};

struct MapRockSmash final {
    LiteralValue rock_smash;
    std::string rock_member_sha1;
};

struct MapHeadbutt final {
    LiteralValue headbutt;
    std::string headbutt_member_sha1;
};

Result<MapDataLookups> build_map_data_lookups(const MapDataOperation& operation,
                                              const MapSelector& selector) {
    const MapCatalogRecord* profile_map = nullptr;
    for (const MapCatalogRecord& record : operation.map_catalog) {
        if (record.id == selector.map_id) {
            profile_map = &record;
            break;
        }
    }
    if (profile_map == nullptr)
        return Result<MapDataLookups>::failure(
            invalid_data("map-data selector is absent from its profile"));

    std::map<std::uint32_t, std::string> std_names;
    for (const MapDataStdScriptName& name : operation.std_scripts.names)
        std_names.emplace(name.id, name.value);
    std::map<std::uint32_t, std::string> species_keys;
    for (const MapDataSpeciesKey& key : operation.mon_species_keys)
        species_keys.emplace(key.id, key.key);
    std::map<std::uint32_t, std::uint32_t> sight_types;
    for (const MapDataSightType& entry : operation.trainer_sight_types)
        sight_types.emplace(entry.id, entry.value);
    std::map<std::uint32_t, std::string> obstacle_kinds;
    for (const MapDataObstacleKind& entry : operation.obstacle_kinds)
        obstacle_kinds.emplace(entry.sprite_id, entry.kind);
    std::map<std::uint32_t, std::string> apricorn_by_index;
    for (const MapDataApricornTree& entry : operation.apricorn.tree_by_index)
        apricorn_by_index.emplace(entry.index, entry.key);
    std::map<std::string, std::uint32_t> apricorn_sprite_by_key;
    for (const MapDataApricornSprite& entry : operation.apricorn.tree_sprite_id_by_key)
        apricorn_sprite_by_key.emplace(entry.key, entry.sprite_id);
    return Result<MapDataLookups>::success(
        MapDataLookups{profile_map, std::move(std_names), std::move(species_keys),
                       std::move(sight_types), std::move(obstacle_kinds),
                       std::move(apricorn_by_index), std::move(apricorn_sprite_by_key)});
}

Result<MapDataZoneData>
decode_map_zone_data(const rom::SourceOwner& source, const MapDataOperation& operation,
                     const std::shared_ptr<storage::ByteAccounting>& accounting,
                     const MapDataLookups& lookups) {
    auto zone_member =
        map_read_member(source, operation, accounting, 0U, lookups.profile_map->event_member_id);
    if (!zone_member)
        return Result<MapDataZoneData>::failure(zone_member.error());
    auto zone_events = decode_zone_events(zone_member.value()->bytes());
    if (!zone_events)
        return Result<MapDataZoneData>::failure(zone_events.error());

    auto header_member = map_read_member(source, operation, accounting, 1U,
                                         lookups.profile_map->script_header_member_id);
    if (!header_member)
        return Result<MapDataZoneData>::failure(header_member.error());
    auto init_scripts = parse_script_header(
        header_member.value()->bytes(), lookups.profile_map->scripts_member_id, lookups.std_names);
    if (!init_scripts)
        return Result<MapDataZoneData>::failure(init_scripts.error());

    // Hidden-item parameters resolve lazily: only background events carrying
    // the hidden-item type read the ARM9 table.
    bool needs_hidden_items = false;
    for (const ZoneBackgroundEvent& event : zone_events.value().background) {
        if (event.type == 2U) {
            needs_hidden_items = true;
            break;
        }
    }
    std::map<std::uint32_t, HiddenItem> hidden_items;
    if (needs_hidden_items) {
        auto loaded = load_hidden_items(source);
        if (!loaded)
            return Result<MapDataZoneData>::failure(loaded.error());
        hidden_items = std::move(loaded).value();
    }
    return Result<MapDataZoneData>::success(
        MapDataZoneData{std::move(zone_events).value(), std::move(init_scripts).value(),
                        std::move(hidden_items), codec::sha1_hex(zone_member.value()->bytes()),
                        codec::sha1_hex(header_member.value()->bytes())});
}

Result<MapNormalizedEvents>
normalize_map_events(const ZoneEvents& zone_events,
                     const std::map<std::uint32_t, HiddenItem>& hidden_items,
                     const std::map<std::uint32_t, std::string>& std_names) {
    std::vector<MapBackgroundEvent> backgrounds;
    backgrounds.reserve(zone_events.background.size());
    for (const ZoneBackgroundEvent& event : zone_events.background) {
        MapBackgroundEvent normalized{event, map_normalize_script(std_names, event.script_id),
                                      std::nullopt};
        if (event.type == 2U) {
            const std::uint32_t index = event.script_id - 8000U;
            if (index > 230U)
                return Result<MapNormalizedEvents>::failure(
                    invalid_data("hidden-item source index is out of range"));
            const auto found = hidden_items.find(index);
            if (found == hidden_items.end())
                return Result<MapNormalizedEvents>::failure(
                    invalid_data("source table has no hidden-item index"));
            normalized.hidden = HiddenItem{found->second.item_id, found->second.quantity};
        }
        backgrounds.push_back(std::move(normalized));
    }
    std::vector<MapObjectEvent> normalized_objects;
    normalized_objects.reserve(zone_events.objects.size());
    for (const ZoneObjectEvent& event : zone_events.objects)
        normalized_objects.push_back(
            MapObjectEvent{event, map_normalize_script(std_names, event.script_id)});
    std::vector<MapCoordinateEvent> coordinates;
    coordinates.reserve(zone_events.coordinates.size());
    for (const ZoneCoordinateEvent& event : zone_events.coordinates)
        coordinates.push_back(
            MapCoordinateEvent{event, map_normalize_script(std_names, event.script_id)});
    return Result<MapNormalizedEvents>::success(MapNormalizedEvents{
        std::move(backgrounds), std::move(normalized_objects), std::move(coordinates)});
}

Result<std::vector<LiteralValue>>
assemble_map_object_values(const MapDataOperation& operation,
                           std::span<const MapObjectEvent> normalized_objects,
                           const MapDataLookups& lookups) {
    const auto trainer_script = [](std::uint32_t script_index) {
        return vanilla_script_id(953U, script_index);
    };
    std::vector<LiteralValue> object_values;
    object_values.reserve(normalized_objects.size());
    std::set<std::uint32_t> seen_object_ids;
    for (std::size_t position = 0; position < normalized_objects.size(); ++position) {
        const ZoneObjectEvent& event = normalized_objects[position].event;
        const ScriptId& script = normalized_objects[position].script;
        if (seen_object_ids.contains(event.object_event_id)) {
            if (!script_is_zero(script))
                return Result<std::vector<LiteralValue>>::failure(
                    invalid_data("object event id is reused by a scripted event"));
            continue;
        }
        seen_object_ids.insert(event.object_event_id);
        if (event.movement >= operation.movement_types.size() ||
            operation.movement_types[event.movement].empty())
            return Result<std::vector<LiteralValue>>::failure(
                invalid_data("object event has an invalid movement selector"));
        ScriptId resolved = script;
        std::optional<LiteralValue> trainer;
        if (const auto* raw = std::get_if<std::uint32_t>(&script)) {
            for (const MapDataTrainerRange& range : operation.trainer_ranges) {
                const std::int64_t script_index =
                    static_cast<std::int64_t>(*raw) - range.range_start;
                if (script_index == 739) {
                    resolved = ScriptId{trainer_script(739U)};
                    break;
                }
                if (script_index >= 0 && script_index < 739) {
                    const std::uint32_t trainer_id = static_cast<std::uint32_t>(script_index) + 1U;
                    const auto sight = lookups.sight_types.find(event.type);
                    const std::uint32_t sight_type =
                        sight == lookups.sight_types.end() ? event.type : sight->second;
                    resolved = ScriptId{trainer_script(738U)};
                    trainer = data_record({{"trainerId", data_number(trainer_id)},
                                           {"partner", data_string(range.partner)},
                                           {"sightType", data_number(sight_type)},
                                           {"sightRange", data_number(event.param0)},
                                           {"approachScript", data_string(trainer_script(739U))}});
                    break;
                }
            }
        }
        std::uint32_t sprite_id = event.sprite_id;
        std::optional<LiteralValue> apricorn;
        if (const auto* name = std::get_if<std::string>(&resolved)) {
            if (*name == "common.apricorn_tree") {
                const std::uint32_t tree_index = event.param0;
                const auto key = lookups.apricorn_by_index.find(tree_index);
                const auto expected = key == lookups.apricorn_by_index.end()
                                          ? lookups.apricorn_sprite_by_key.end()
                                          : lookups.apricorn_sprite_by_key.find(key->second);
                if (tree_index > 30U || key == lookups.apricorn_by_index.end() ||
                    event.sprite_id > 0xffffffU ||
                    expected == lookups.apricorn_sprite_by_key.end() ||
                    (event.sprite_id != operation.apricorn.depleted_tree_sprite_id &&
                     event.sprite_id != expected->second))
                    return Result<std::vector<LiteralValue>>::failure(
                        invalid_data("apricorn tree source identity is invalid"));
                sprite_id = expected->second;
                apricorn = data_record({{"treeIndex", data_number(tree_index)},
                                        {"apricornKey", data_string(key->second)}});
            }
        }
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"index", data_number(event.index)},
            {"objectEventId", data_number(event.object_event_id)},
            {"spriteId", data_number(sprite_id)},
            {"type", data_number(event.type)},
            {"eventFlag", data_number(event.event_flag)},
            {"scriptId", script_literal(resolved)},
            {"facingDirectionRaw", data_number(static_cast<std::int64_t>(event.facing_raw))},
            {"facingDirection", data_string(direction_name(event.facing_raw))},
            {"param0", data_number(event.param0)},
            {"param1", data_number(event.param1)},
            {"param2", data_number(event.param2)},
            {"xRange", data_number(static_cast<std::int64_t>(event.x_range))},
            {"yRange", data_number(static_cast<std::int64_t>(event.y_range))},
            {"x", data_number(event.x)},
            {"z", data_number(event.z)},
            {"y", data_number(static_cast<std::int64_t>(event.y))},
            {"movementType", data_string(operation.movement_types[event.movement])},
        };
        if (trainer)
            fields.emplace_back("trainer", std::move(trainer).value());
        if (apricorn)
            fields.emplace_back("apricorn", std::move(apricorn).value());
        const auto obstacle = lookups.obstacle_kinds.find(event.sprite_id);
        if (obstacle != lookups.obstacle_kinds.end())
            fields.emplace_back("obstacleKind", data_string(obstacle->second));
        object_values.push_back(data_record(std::move(fields)));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(object_values));
}

std::tuple<std::vector<LiteralValue>, std::vector<LiteralValue>, std::vector<LiteralValue>>
assemble_map_event_values(std::span<const MapBackgroundEvent> backgrounds,
                          std::span<const MapCoordinateEvent> coordinates,
                          const ZoneEvents& zone_events) {
    std::vector<LiteralValue> background_values;
    background_values.reserve(backgrounds.size());
    for (const MapBackgroundEvent& entry : backgrounds) {
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"index", data_number(entry.event.index)},
            {"scriptId", script_literal(entry.script)},
            {"type", data_number(entry.event.type)},
            {"x", data_number(static_cast<std::int64_t>(entry.event.x))},
            {"z", data_number(static_cast<std::int64_t>(entry.event.z))},
            {"y", data_number(static_cast<std::int64_t>(entry.event.y))},
            {"directionRaw", data_number(entry.event.direction_raw)},
            {"direction",
             data_string(direction_name(static_cast<std::int64_t>(entry.event.direction_raw)))},
        };
        if (entry.hidden) {
            fields.emplace_back(
                "hiddenItem",
                data_record({{"itemId", data_number(entry.hidden->item_id)},
                             {"quantity", data_number(entry.hidden->quantity)},
                             {"flagId", data_number(800U + (entry.event.script_id - 8000U))}}));
        }
        background_values.push_back(data_record(std::move(fields)));
    }

    std::vector<LiteralValue> warp_values;
    warp_values.reserve(zone_events.warps.size());
    for (const ZoneWarp& warp : zone_events.warps) {
        warp_values.push_back(
            data_record({{"index", data_number(warp.index)},
                         {"x", data_number(warp.x)},
                         {"z", data_number(warp.z)},
                         {"destinationMapId", data_number(warp.destination_map_id)},
                         {"destinationWarpId", data_number(warp.destination_warp_id)},
                         {"y", data_number(warp.y)}}));
    }
    std::vector<LiteralValue> coordinate_values;
    coordinate_values.reserve(coordinates.size());
    for (const MapCoordinateEvent& entry : coordinates) {
        coordinate_values.push_back(
            data_record({{"index", data_number(entry.event.index)},
                         {"scriptId", script_literal(entry.script)},
                         {"x", data_number(static_cast<std::int64_t>(entry.event.x))},
                         {"z", data_number(static_cast<std::int64_t>(entry.event.z))},
                         {"width", data_number(entry.event.width)},
                         {"height", data_number(entry.event.height)},
                         {"y", data_number(entry.event.y)},
                         {"requiredValue", data_number(entry.event.required_value)},
                         {"variableId", data_number(entry.event.variable_id)}}));
    }
    return {std::move(background_values), std::move(warp_values), std::move(coordinate_values)};
}

Result<MapMatrixSection>
decode_map_matrix_section(const rom::SourceOwner& source, const MapDataOperation& operation,
                          const std::shared_ptr<storage::ByteAccounting>& accounting,
                          const MapCatalogRecord& profile_map) {
    auto matrix_member =
        map_read_member(source, operation, accounting, 2U, profile_map.matrix_member_id);
    if (!matrix_member)
        return Result<MapMatrixSection>::failure(matrix_member.error());
    const std::string matrix_member_sha1 = codec::sha1_hex(matrix_member.value()->bytes());
    auto matrix = map::decode_map_matrix(matrix_member.value()->bytes(), profile_map.id);
    if (!matrix)
        return Result<MapMatrixSection>::failure(matrix.error());
    const MatrixChoice choice = analyze_matrix(matrix.value(), profile_map.id);

    std::vector<LiteralValue> soundplate_values;
    std::optional<std::uint32_t> land_member_id;
    std::optional<std::string> land_member_sha1;
    if (choice.resolved) {
        auto land_member = map_read_member(source, operation, accounting, 3U, choice.land_member);
        if (!land_member)
            return Result<MapMatrixSection>::failure(land_member.error());
        land_member_sha1 = codec::sha1_hex(land_member.value()->bytes());
        land_member_id = choice.land_member;
        auto land = map::decode_land_data(land_member.value()->bytes());
        if (!land)
            return Result<MapMatrixSection>::failure(land.error());
        if (!land.value().bgs_payload.empty()) {
            std::vector<std::byte> block;
            block.reserve(4U + land.value().bgs_payload.size());
            block.push_back(static_cast<std::byte>(0x34U));
            block.push_back(static_cast<std::byte>(0x12U));
            const std::uint16_t payload_size =
                static_cast<std::uint16_t>(land.value().bgs_payload.size());
            block.push_back(static_cast<std::byte>(payload_size & 0xffU));
            block.push_back(static_cast<std::byte>(payload_size >> 8U));
            block.insert(block.end(), land.value().bgs_payload.begin(),
                         land.value().bgs_payload.end());
            auto plates = decode_soundplates(std::span<const std::byte>(block));
            if (!plates)
                return Result<MapMatrixSection>::failure(plates.error());
            for (std::size_t index = 0; index < plates.value().size(); ++index) {
                const SoundplateRecord& record = plates.value()[index];
                const MapDataSoundplate* ref = nullptr;
                for (const MapDataSoundplate& candidate : operation.audio.soundplates) {
                    if (candidate.sound_id == record.sound_id) {
                        ref = &candidate;
                        break;
                    }
                }
                if (ref == nullptr)
                    return Result<MapMatrixSection>::failure(
                        invalid_data("land soundplate references an unknown sound"));
                std::vector<std::pair<std::string, LiteralValue>> plate{
                    {"x", data_number(record.x)},
                    {"z", data_number(record.z)},
                    {"xBounds", data_number(record.x_bounds)},
                    {"zBounds", data_number(record.z_bounds)},
                    {"sequence", data_string(ref->sequence)},
                    {"useFieldMusicBank", data_boolean(ref->use_field_music_bank)},
                };
                if (record.volume_index < operation.audio.bgm_duck_targets.size()) {
                    plate.emplace_back(
                        "bgmTarget",
                        data_number(operation.audio.bgm_duck_targets[record.volume_index]));
                    plate.emplace_back("ambientTarget",
                                       data_number(ref->ambient_levels[record.volume_index]));
                }
                if (ref->disable_when &&
                    (!ref->disable_when->map || *ref->disable_when->map == profile_map.symbol))
                    plate.emplace_back("disabledWhenFlag", data_number(ref->disable_when->flag_id));
                soundplate_values.push_back(data_record(std::move(plate)));
            }
        }
    }
    return Result<MapMatrixSection>::success(MapMatrixSection{choice, std::move(soundplate_values),
                                                              land_member_id, land_member_sha1,
                                                              matrix_member_sha1});
}

Result<MapAreaSection>
decode_map_area_section(const rom::SourceOwner& source, const MapDataOperation& operation,
                        const std::shared_ptr<storage::ByteAccounting>& accounting,
                        const MapCatalogRecord& profile_map) {
    auto area_member =
        map_read_member(source, operation, accounting, 4U, profile_map.area_data_member_id);
    if (!area_member)
        return Result<MapAreaSection>::failure(area_member.error());
    const std::string area_member_sha1 = codec::sha1_hex(area_member.value()->bytes());
    auto area = map::decode_area_data(area_member.value()->bytes());
    if (!area)
        return Result<MapAreaSection>::failure(area.error());
    const std::uint8_t light_profile = map::light_profile_for(area.value());
    auto light_bytes =
        rom::read_file(source, std::string(map::light_profile_path_for(light_profile)), accounting);
    if (!light_bytes)
        return Result<MapAreaSection>::failure(light_bytes.error());
    const std::string light_source_sha1 = codec::sha1_hex(light_bytes.value()->bytes());
    auto light_records = map::parse_light_profile_text(light_bytes.value()->bytes());
    if (!light_records)
        return Result<MapAreaSection>::failure(light_records.error());
    // Dungeon areas (raw light type 2) carry the second dungeon
    // profile (dun20_02) beside the selected first profile: the
    // lighthouse light switch swaps it in for the visit.
    std::optional<LiteralValue> second_dungeon_records;
    std::string second_light_source_sha1;
    if (area.value().light_type_raw == 2) {
        auto second_bytes =
            rom::read_file(source, std::string(map::light_profile_path_for(4)), accounting);
        if (!second_bytes)
            return Result<MapAreaSection>::failure(second_bytes.error());
        second_light_source_sha1 = codec::sha1_hex(second_bytes.value()->bytes());
        auto second_records = map::parse_light_profile_text(second_bytes.value()->bytes());
        if (!second_records)
            return Result<MapAreaSection>::failure(second_records.error());
        second_dungeon_records = std::move(second_records).value();
    }
    std::vector<std::pair<std::int64_t, LiteralValue>> edge_colors;
    for (std::int64_t index = 0; index < 8; ++index) {
        const std::uint32_t color = (index == 0 && area.value().light_type_raw == 0) ? 0U : 4228U;
        edge_colors.emplace_back(index, data_number(color));
    }
    if (profile_map.weather > 13U)
        return Result<MapAreaSection>::failure(invalid_data("map weather is outside HGSS presets"));
    std::vector<std::pair<std::string, LiteralValue>> lighting_fields{
        {"records", std::move(light_records).value()}};
    if (second_dungeon_records)
        lighting_fields.emplace_back("secondDungeonRecords", std::move(*second_dungeon_records));
    LiteralValue render_environment =
        data_record({{"lighting", data_record(std::move(lighting_fields))},
                     {"edgeColors", data_numeric_record(std::move(edge_colors))},
                     {"weatherId", data_number(profile_map.weather)},
                     {"fog", fog_literal(operation.fog_presets[profile_map.weather])}});

    std::string environment;
    bool environment_found = false;
    for (const MapDataTransitionEnvironment& entry : operation.transition_environments) {
        if (entry.map_type == profile_map.map_type) {
            environment = entry.environment;
            environment_found = true;
            break;
        }
    }
    if (!environment_found)
        return Result<MapAreaSection>::failure(
            invalid_data("map header has no transition environment mapping"));

    std::string battle_background = lowercase_ascii(profile_map.battle_background);
    if (std::find(operation.battle_backgrounds.begin(), operation.battle_backgrounds.end(),
                  battle_background) == operation.battle_backgrounds.end())
        return Result<MapAreaSection>::failure(
            invalid_data("map battle background has no runtime scene key"));
    return Result<MapAreaSection>::success(MapAreaSection{
        std::move(area).value(), light_profile, area_member_sha1, light_source_sha1,
        std::move(render_environment), environment, battle_background, second_light_source_sha1});
}

Result<MapRockSmash>
decode_map_rock_smash(const rom::SourceOwner& source, const MapDataOperation& operation,
                      const std::shared_ptr<storage::ByteAccounting>& accounting,
                      const MapCatalogRecord& profile_map) {
    auto rock_member = map_read_member(source, operation, accounting, 5U, profile_map.id);
    if (!rock_member)
        return Result<MapRockSmash>::failure(rock_member.error());
    const std::string rock_member_sha1 = codec::sha1_hex(rock_member.value()->bytes());
    const std::span<const std::byte> rock_bytes = rock_member.value()->bytes();
    if (rock_bytes.size() != 4U)
        return Result<MapRockSmash>::failure(invalid_data("rock smash member is invalid"));
    const codec::Reader rock_reader(rock_bytes);
    const auto rock_odds = rock_reader.u16le(0U);
    const auto rock_table = rock_reader.u16le(2U);
    if (!rock_odds || !rock_table)
        return Result<MapRockSmash>::failure(invalid_data("rock smash member is truncated"));
    if (rock_odds.value() > 100U)
        return Result<MapRockSmash>::failure(invalid_data("rock smash odds exceed 100"));
    const std::uint32_t wanted_table = rock_odds.value() == 0U ? 0U : rock_table.value();
    const MapDataRockSmashTable* rock_items = nullptr;
    for (const MapDataRockSmashTable& table : operation.rock_smash_tables) {
        if (table.table_type == wanted_table) {
            rock_items = &table;
            break;
        }
    }
    if (rock_items == nullptr)
        return Result<MapRockSmash>::failure(invalid_data("rock smash item table type is unknown"));
    std::vector<LiteralValue> rock_item_values;
    rock_item_values.reserve(rock_items->items.size());
    for (const std::string& item : rock_items->items)
        rock_item_values.push_back(data_string(item));
    LiteralValue rock_smash =
        data_record({{"odds", data_number(static_cast<std::uint32_t>(rock_odds.value()))},
                     {"items", data_array(std::move(rock_item_values))}});
    return Result<MapRockSmash>::success(MapRockSmash{std::move(rock_smash), rock_member_sha1});
}

Result<MapHeadbutt> decode_map_headbutt(const rom::SourceOwner& source,
                                        const MapDataOperation& operation,
                                        const std::shared_ptr<storage::ByteAccounting>& accounting,
                                        const MapCatalogRecord& profile_map,
                                        const std::map<std::uint32_t, std::string>& species_keys) {
    auto headbutt_member = map_read_member(source, operation, accounting, 6U, profile_map.id);
    if (!headbutt_member)
        return Result<MapHeadbutt>::failure(headbutt_member.error());
    const std::string headbutt_member_sha1 = codec::sha1_hex(headbutt_member.value()->bytes());
    const std::span<const std::byte> headbutt_bytes = headbutt_member.value()->bytes();
    if (headbutt_bytes.size() < 4U)
        return Result<MapHeadbutt>::failure(invalid_data("headbutt member is invalid"));
    const codec::Reader headbutt_reader(headbutt_bytes);
    const auto regular_count = headbutt_reader.u16le(0U);
    const auto secret_count = headbutt_reader.u16le(2U);
    if (!regular_count || !secret_count)
        return Result<MapHeadbutt>::failure(invalid_data("headbutt member is truncated"));
    std::vector<LiteralValue> regular_trees;
    std::vector<LiteralValue> secret_trees;
    LiteralValue headbutt_slots = data_record(
        {{"common", data_array({})}, {"rare", data_array({})}, {"secret", data_array({})}});
    if (regular_count.value() != 0U) {
        constexpr std::size_t slot_bytes = std::size_t{6U} * 4U;
        const std::uint64_t expected =
            4ULL + 3ULL * slot_bytes +
            (static_cast<std::uint64_t>(regular_count.value()) + secret_count.value()) * 24ULL;
        if (expected != headbutt_bytes.size())
            return Result<MapHeadbutt>::failure(
                invalid_data("headbutt member size does not match its tree counts"));
        std::array<std::vector<LiteralValue>, 3> slot_tables;
        for (std::size_t table = 0; table < 3; ++table) {
            for (std::size_t slot = 0; slot < 6; ++slot) {
                const std::size_t at = 4U + table * slot_bytes + slot * 4U;
                const auto species = headbutt_reader.u16le(at);
                const auto min_level = headbutt_reader.u8(at + 2U);
                const auto max_level = headbutt_reader.u8(at + 3U);
                if (!species || !min_level || !max_level)
                    return Result<MapHeadbutt>::failure(invalid_data("headbutt slot is truncated"));
                const auto name = species_keys.find(species.value());
                if (name == species_keys.end())
                    return Result<MapHeadbutt>::failure(
                        invalid_data("headbutt slot names an unknown species"));
                slot_tables[table].push_back(data_record(
                    {{"species", data_string(name->second)},
                     {"minLevel", data_number(static_cast<std::uint32_t>(min_level.value()))},
                     {"maxLevel", data_number(static_cast<std::uint32_t>(max_level.value()))},
                     {"weight", data_number(operation.headbutt_slot_weights[slot])}}));
            }
        }
        headbutt_slots = data_record({{"common", data_array(std::move(slot_tables[0]))},
                                      {"rare", data_array(std::move(slot_tables[1]))},
                                      {"secret", data_array(std::move(slot_tables[2]))}});
        const auto decode_trees = [&](std::size_t base,
                                      std::uint32_t count) -> Result<std::vector<LiteralValue>> {
            std::vector<LiteralValue> trees;
            trees.reserve(count);
            for (std::uint32_t tree = 0; tree < count; ++tree) {
                std::vector<LiteralValue> coords;
                for (std::uint32_t point = 0; point < 6; ++point) {
                    const std::size_t at =
                        base + (static_cast<std::size_t>(tree) * 6U + point) * 4U;
                    const auto x = headbutt_reader.u16le(at);
                    const auto z = headbutt_reader.u16le(at + 2U);
                    if (!x || !z)
                        return Result<std::vector<LiteralValue>>::failure(
                            invalid_data("headbutt tree is truncated"));
                    const std::int16_t sx = decode_s16(x.value());
                    const std::int16_t sz = decode_s16(z.value());
                    if (sx == -1 && sz == -1)
                        continue;
                    coords.push_back(
                        data_record({{"x", data_number(static_cast<std::int64_t>(sx))},
                                     {"z", data_number(static_cast<std::int64_t>(sz))}}));
                }
                trees.push_back(data_array(std::move(coords)));
            }
            return Result<std::vector<LiteralValue>>::success(std::move(trees));
        };
        const std::size_t coords_offset = 4U + 3U * slot_bytes;
        auto regular = decode_trees(coords_offset, regular_count.value());
        if (!regular)
            return Result<MapHeadbutt>::failure(regular.error());
        regular_trees = std::move(regular).value();
        auto secret =
            decode_trees(coords_offset + static_cast<std::size_t>(regular_count.value()) * 24U,
                         secret_count.value());
        if (!secret)
            return Result<MapHeadbutt>::failure(secret.error());
        secret_trees = std::move(secret).value();
    }
    LiteralValue headbutt = data_record({{"regularTrees", data_array(std::move(regular_trees))},
                                         {"secretTrees", data_array(std::move(secret_trees))},
                                         {"slots", std::move(headbutt_slots)}});
    return Result<MapHeadbutt>::success(MapHeadbutt{std::move(headbutt), headbutt_member_sha1});
}

std::vector<LiteralValue> assemble_map_init_scripts(std::span<const InitScript> init_scripts) {
    std::vector<LiteralValue> init_values;
    init_values.reserve(init_scripts.size());
    for (const InitScript& descriptor : init_scripts) {
        if (descriptor.type == "on_frame_eq") {
            std::vector<LiteralValue> rules;
            rules.reserve(descriptor.rules.size());
            for (const InitScriptRule& rule : descriptor.rules) {
                rules.push_back(data_record({{"variableId", data_number(rule.variable_id)},
                                             {"equals", data_number(rule.equals)},
                                             {"scriptId", data_string(rule.script_id)}}));
            }
            init_values.push_back(data_record(
                {{"type", data_string(descriptor.type)}, {"rules", data_array(std::move(rules))}}));
        } else {
            init_values.push_back(data_record({{"type", data_string(descriptor.type)},
                                               {"scriptId", data_string(descriptor.script_id)}}));
        }
    }
    return init_values;
}

Result<PreparedArtifact> finish_map_data_artifact(
    const MapDataOperation& operation, const JobRef& job, std::vector<JobRef> depends,
    const rom::SourceOwner& source, const std::shared_ptr<storage::ByteAccounting>& accounting,
    const MapSelector& selector, const LiteralValue& field, const MapCatalogRecord& profile_map,
    const std::string& zone_member_sha1, const std::string& header_member_sha1,
    const std::string& matrix_member_sha1, const std::optional<std::uint32_t>& land_member_id,
    const std::optional<std::string>& land_member_sha1, const std::string& area_member_sha1,
    std::uint8_t light_profile, const std::string& light_source_sha1,
    const std::string& second_light_source_sha1, bool second_dungeon,
    const std::string& rock_member_sha1, const std::string& headbutt_member_sha1) {
    // Only the event and script-header archives (0 and 1) are recorded
    // as dependencies; hashing the remaining archives (land data alone
    // is ~19 MB) per map job bought nothing. The two digests come from
    // the session-cached rom::file_sha1 over the pinned cartridge
    // bytes, so each archive is hashed once per session, not per map.
    std::array<std::string, 7> archive_bytes_sha1;
    std::array<std::uint32_t, 7> archive_file_ids{};
    for (std::size_t index = 0; index < 2; ++index) {
        auto file_id = rom::file_id_for_path(source, operation.source_paths[index]);
        if (!file_id)
            return Result<PreparedArtifact>::failure(file_id.error());
        archive_file_ids[index] = file_id.value();
        auto digest = rom::file_sha1(source, file_id.value());
        if (!digest)
            return Result<PreparedArtifact>::failure(digest.error());
        archive_bytes_sha1[index] = std::move(digest).value();
    }
    const auto archive_record = [&](std::size_t index) {
        const MapDataArchiveIdentity& identity = operation.archives[index];
        return data_record({{"symbol", data_string(identity.symbol)},
                            {"alias", data_string(identity.alias)},
                            {"narcId", data_number(identity.narc_id)},
                            {"fileId", data_number(archive_file_ids[index])},
                            {"path", data_string(operation.source_paths[index])},
                            {"sha1", data_string(archive_bytes_sha1[index])}});
    };
    std::vector<std::pair<std::string, LiteralValue>> dependency_entries{
        {"cacheFormat", data_string("g4-field-map-cache-v2")},
        {"mapCatalogVersion", data_string("hgss-map-catalog-v1")},
        {"versionRomSha1", data_string(source->sha1())},
        {"eventNarc", archive_record(0U)},
        {"eventMemberId", data_number(profile_map.event_member_id)},
        {"eventMemberSha1", data_string(zone_member_sha1)},
        {"scriptHeaderMemberId", data_number(profile_map.script_header_member_id)},
        {"scriptHeaderMemberSha1", data_string(header_member_sha1)},
        {"scriptHeaderNarc", archive_record(1U)},
        {"matrixMemberSha1", data_string(matrix_member_sha1)},
    };
    if (land_member_id && land_member_sha1) {
        dependency_entries.emplace_back("landDataMemberId", data_number(*land_member_id));
        dependency_entries.emplace_back("landDataMemberSha1", data_string(*land_member_sha1));
    }
    dependency_entries.emplace_back("areaDataMemberId",
                                    data_number(profile_map.area_data_member_id));
    dependency_entries.emplace_back("areaDataMemberSha1", data_string(area_member_sha1));
    dependency_entries.emplace_back(
        "fieldLightSourcePath",
        data_string(std::string(map::light_profile_path_for(light_profile))));
    dependency_entries.emplace_back("fieldLightSourceSha1", data_string(light_source_sha1));
    if (second_dungeon) {
        dependency_entries.emplace_back("secondDungeonFieldLightSourcePath",
                                        data_string(std::string(map::light_profile_path_for(4))));
        dependency_entries.emplace_back("secondDungeonFieldLightSourceSha1",
                                        data_string(second_light_source_sha1));
    }
    dependency_entries.emplace_back("rockSmashMemberSha1", data_string(rock_member_sha1));
    dependency_entries.emplace_back("headbuttMemberSha1", data_string(headbutt_member_sha1));
    LiteralValue dependencies = data_record(std::move(dependency_entries));

    auto encoded_dependencies = codec::encode_lua_data(dependencies);
    if (!encoded_dependencies)
        return Result<PreparedArtifact>::failure(encoded_dependencies.error());
    const std::string dependency_hash = codec::sha1_hex(std::as_bytes(
        std::span(encoded_dependencies.value().data(), encoded_dependencies.value().size())));
    const std::string marker = "g4-field-map-cache-v2:" + source->sha1() + ":" +
                               std::to_string(selector.map_id) + ":" + dependency_hash;
    auto encoded_field = codec::encode_lua_data(field);
    if (!encoded_field)
        return Result<PreparedArtifact>::failure(encoded_field.error());

    const auto resolve_id = [&](const SelectorIdOutput& binding) {
        std::string id = std::to_string(selector.map_id);
        if (id.size() < 4U)
            id.insert(0, 4U - id.size(), '0');
        return binding.directory + id + binding.suffix;
    };
    const std::string field_path = resolve_id(operation.field);
    const std::string dependencies_path = resolve_id(operation.dependencies);
    const std::string marker_path = resolve_id(operation.marker);
    if (!valid_map_data_path(field_path) || !valid_map_data_path(dependencies_path) ||
        !valid_map_data_path(marker_path) || field_path == dependencies_path ||
        field_path == marker_path || dependencies_path == marker_path)
        return Result<PreparedArtifact>::failure(
            invalid_data("map-data output paths are invalid or duplicated"));
    std::vector<PreparedOutput> outputs;
    const auto add_output = [&](const std::string& path,
                                std::string_view bytes) -> Result<std::monostate> {
        auto packed = data_pack(bytes, accounting);
        if (!packed)
            return Result<std::monostate>::failure(packed.error());
        outputs.push_back(PreparedOutput{path, std::move(packed).value()});
        return Result<std::monostate>::success();
    };
    auto added = add_output(field_path, encoded_field.value());
    if (!added)
        return Result<PreparedArtifact>::failure(added.error());
    added = add_output(dependencies_path, encoded_dependencies.value());
    if (!added)
        return Result<PreparedArtifact>::failure(added.error());
    added = add_output(marker_path, marker);
    if (!added)
        return Result<PreparedArtifact>::failure(added.error());
    std::vector<std::string> output_paths{field_path, dependencies_path, marker_path};
    auto paths_valid =
        validate_operation_result_paths(OperationResult{std::monostate{}}, output_paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        job, std::move(depends), std::move(outputs), OperationResult{std::monostate{}}});
}

} // namespace

Result<PreparedArtifact>
compile_map_data(const MapDataOperation& operation, const JobRef& job, std::vector<JobRef> depends,
                 const rom::SourceOwner& source,
                 const std::shared_ptr<storage::ByteAccounting>& accounting,
                 const MapSelector& selector, std::string_view producer_fingerprint,
                 std::string_view version_id) {
    if (source == nullptr || version_id.empty() || producer_fingerprint.empty())
        return Result<PreparedArtifact>::failure(
            invalid_data("map-data execution context is incomplete"));
    auto lookups_result = build_map_data_lookups(operation, selector);
    if (!lookups_result)
        return Result<PreparedArtifact>::failure(lookups_result.error());
    auto lookups = std::move(lookups_result).value();
    const MapCatalogRecord* profile_map = lookups.profile_map;

    auto zone_result = decode_map_zone_data(source, operation, accounting, lookups);
    if (!zone_result)
        return Result<PreparedArtifact>::failure(zone_result.error());
    auto zone_data = std::move(zone_result).value();

    auto normalized_result =
        normalize_map_events(zone_data.zone_events, zone_data.hidden_items, lookups.std_names);
    if (!normalized_result)
        return Result<PreparedArtifact>::failure(normalized_result.error());
    auto normalized = std::move(normalized_result).value();

    auto object_values_result = assemble_map_object_values(operation, normalized.objects, lookups);
    if (!object_values_result)
        return Result<PreparedArtifact>::failure(object_values_result.error());
    auto object_values = std::move(object_values_result).value();

    auto [background_values, warp_values, coordinate_values] = assemble_map_event_values(
        normalized.backgrounds, normalized.coordinates, zone_data.zone_events);

    auto matrix_result = decode_map_matrix_section(source, operation, accounting, *profile_map);
    if (!matrix_result)
        return Result<PreparedArtifact>::failure(matrix_result.error());
    auto matrix_section = std::move(matrix_result).value();

    auto area_result = decode_map_area_section(source, operation, accounting, *profile_map);
    if (!area_result)
        return Result<PreparedArtifact>::failure(area_result.error());
    auto area_section = std::move(area_result).value();

    auto rock_result = decode_map_rock_smash(source, operation, accounting, *profile_map);
    if (!rock_result)
        return Result<PreparedArtifact>::failure(rock_result.error());
    auto rock_section = std::move(rock_result).value();

    auto headbutt_result =
        decode_map_headbutt(source, operation, accounting, *profile_map, lookups.species_keys);
    if (!headbutt_result)
        return Result<PreparedArtifact>::failure(headbutt_result.error());
    auto headbutt_section = std::move(headbutt_result).value();

    const std::string& environment = area_section.environment;
    const std::string& battle_background = area_section.battle_background;
    LiteralValue& render_environment = area_section.render_environment;
    auto soundplate_values = std::move(matrix_section.soundplate_values);
    LiteralValue rock_smash = std::move(rock_section.rock_smash);
    LiteralValue headbutt = std::move(headbutt_section.headbutt);
    std::vector<std::pair<std::string, LiteralValue>> field_entries{
        {"schema", data_string("g4-field-map-v20")},
        {"mapId", data_number(profile_map->id)},
        {"mapSymbol", data_string(profile_map->symbol)},
        {"cameraType", data_number(profile_map->camera_type)},
        {"transitionEnvironment", data_string(environment)},
        {"fieldUse",
         data_record({{"flyAllowed", data_boolean(profile_map->fly_allowed)},
                      {"teleportAllowed", data_boolean(profile_map->fly_allowed &&
                                                       profile_map->map_type != "CITY_TOWN")},
                      {"escapeAllowed", data_boolean(profile_map->escape_rope_allowed)},
                      {"alphFlashRoom", data_boolean(profile_map->symbol ==
                                                     operation.field_move_policy.alph_flash_room)},
                      {"alphEscapeRopeRoom",
                       data_boolean(profile_map->symbol ==
                                    operation.field_move_policy.alph_escape_rope_room)},
                      {"icePathB2F", data_boolean(profile_map->symbol ==
                                                  operation.field_move_policy.ice_path_b2f)},
                      {"cave", data_boolean(environment == "cave")},
                      {"unionOrColosseum",
                       data_boolean(std::find(operation.field_move_policy.union_colosseum.begin(),
                                              operation.field_move_policy.union_colosseum.end(),
                                              profile_map->symbol) !=
                                    operation.field_move_policy.union_colosseum.end())},
                      {"bikeAllowed", data_boolean(profile_map->bike_allowed)}})},
        {"region", data_string(profile_map->region)},
        {"worldMap", data_record({{"mainMatrix", data_boolean(profile_map->matrix_member_id == 0U)},
                                  {"x", data_number(profile_map->world_map_x)},
                                  {"y", data_number(profile_map->world_map_y)}})},
    };
    for (const MapDataFlypoint& entry : operation.field_move_policy.entry_flypoints) {
        if (entry.symbol == profile_map->symbol) {
            field_entries.emplace_back("entryFlypoint", data_number(entry.index));
            break;
        }
    }
    field_entries.emplace_back("messageBankId", data_number(profile_map->message_member_id));
    field_entries.emplace_back("scriptBankId", data_number(profile_map->scripts_member_id));
    auto init_values = assemble_map_init_scripts(zone_data.init_scripts);
    field_entries.emplace_back("initScripts", data_array(std::move(init_values)));
    std::vector<LiteralValue> flag_overrides;
    for (const MapDataFlagOverride& rule : operation.audio.flag_music_overrides) {
        if (rule.map == profile_map->symbol)
            flag_overrides.push_back(data_record(
                {{"flagId", data_number(rule.flag_id)}, {"sequence", data_string(rule.sequence)}}));
    }
    std::vector<LiteralValue> traversal_overrides;
    for (const MapDataTraversalOverride& rule : operation.audio.traversal_overrides) {
        std::vector<std::pair<std::string, LiteralValue>> entry{
            {"traversal", data_string(rule.traversal)},
            {"sequence", data_string(rule.sequence)},
        };
        if (rule.unless_flag_id)
            entry.emplace_back("unlessFlagId", data_number(*rule.unless_flag_id));
        traversal_overrides.push_back(data_record(std::move(entry)));
    }
    field_entries.emplace_back(
        "music", data_record({{"day", data_string("SEQ_" + profile_map->day_music)},
                              {"night", data_string("SEQ_" + profile_map->night_music)},
                              {"flagOverrides", data_array(std::move(flag_overrides))},
                              {"traversalOverrides", data_array(std::move(traversal_overrides))}}));
    field_entries.emplace_back(
        "events", data_record({{"background", data_array(std::move(background_values))},
                               {"objects", data_array(std::move(object_values))},
                               {"warps", data_array(std::move(warp_values))},
                               {"coordinates", data_array(std::move(coordinate_values))}}));
    field_entries.emplace_back("battleBackground", data_string(battle_background));
    field_entries.emplace_back("wildEncounterMemberId",
                               data_number(profile_map->wild_encounter_member_id));
    field_entries.emplace_back("rockSmash", std::move(rock_smash));
    field_entries.emplace_back("headbutt", std::move(headbutt));
    field_entries.emplace_back("soundplates", data_array(std::move(soundplate_values)));
    field_entries.emplace_back("renderEnvironment", std::move(render_environment));
    LiteralValue field = data_record(std::move(field_entries));

    return finish_map_data_artifact(
        operation, job, std::move(depends), source, accounting, selector, field, *profile_map,
        zone_data.zone_member_sha1, zone_data.header_member_sha1, matrix_section.matrix_member_sha1,
        matrix_section.land_member_id, matrix_section.land_member_sha1,
        area_section.area_member_sha1, area_section.light_profile, area_section.light_source_sha1,
        area_section.second_light_source_sha1, area_section.area.light_type_raw == 2,
        rock_section.rock_member_sha1, headbutt_section.headbutt_member_sha1);
}

} // namespace portemon::runtime::producer::field_data
