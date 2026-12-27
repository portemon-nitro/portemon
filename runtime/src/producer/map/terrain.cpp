// Source-grounded HGSS area-data decoding for field terrain compilation.
#include "runtime/src/producer/map/terrain.hpp"

#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <bit>
#include <charconv>
#include <cmath>
#include <numbers>
#include <string_view>
#include <system_error>
#include <utility>

namespace portemon::runtime::producer::map {
namespace {

Error invalid_light(const char* message) { return Error{ErrorCode::invalid_input, message}; }

LiteralValue light_number(std::uint32_t value) { return LiteralValue{static_cast<double>(value)}; }

LiteralValue light_number(double value) { return LiteralValue{value}; }

LiteralValue light_boolean(bool value) { return LiteralValue{value}; }

LiteralValue light_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue light_record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

Result<std::int16_t> bdhc_signed16(const codec::Reader& reader, std::size_t offset) {
    const auto raw = reader.u16le(offset);
    if (!raw)
        return Result<std::int16_t>::failure(raw.error());
    return Result<std::int16_t>::success(std::bit_cast<std::int16_t>(raw.value()));
}

Result<std::int32_t> bdhc_signed32(const codec::Reader& reader, std::size_t offset) {
    const auto raw = reader.u32le(offset);
    if (!raw)
        return Result<std::int32_t>::failure(raw.error());
    return Result<std::int32_t>::success(std::bit_cast<std::int32_t>(raw.value()));
}

Result<BdhcSlope> bdhc_read_normal(const codec::Reader& reader, std::size_t index,
                                   std::size_t offset) {
    const auto x_raw = bdhc_signed32(reader, offset);
    const auto y_raw = bdhc_signed32(reader, offset + 4U);
    const auto z_raw = bdhc_signed32(reader, offset + 8U);
    if (!x_raw || !y_raw || !z_raw)
        return Result<BdhcSlope>::failure(
            Error{ErrorCode::invalid_input, "BDHC_SLOPE_OUT_OF_BOUNDS"});
    const double x = static_cast<double>(x_raw.value());
    const double y = static_cast<double>(y_raw.value());
    const double z = static_cast<double>(z_raw.value());
    const double length = std::sqrt(x * x + y * y + z * z);
    if (length == 0.0)
        return Result<BdhcSlope>::failure(Error{ErrorCode::invalid_input, "BDHC_NORMAL_ZERO"});
    return Result<BdhcSlope>::success(BdhcSlope{static_cast<std::uint16_t>(index),
                                                x_raw.value(),
                                                y_raw.value(),
                                                z_raw.value(),
                                                {x / length, y / length, z / length}});
}

bool bdhc_index_valid(std::uint16_t index, std::size_t count) {
    return static_cast<std::size_t>(index) < count;
}
Result<std::vector<std::vector<std::int32_t>>> parse_light_profile_lines(std::string_view text) {
    std::vector<std::vector<std::int32_t>> lines;
    std::size_t start = 0;
    bool saw_eof = false;
    while (start <= text.size()) {
        const std::size_t end = text.find('\n', start);
        std::string_view line(text.data() + start,
                              (end == std::string::npos ? text.size() : end) - start);
        if (!line.empty() && line.back() == '\r')
            line.remove_suffix(1);
        if (line == "EOF") {
            saw_eof = true;
            break;
        }
        std::vector<std::int32_t> values;
        std::size_t cursor = 0;
        while (cursor < line.size()) {
            const std::size_t comma = line.find(',', cursor);
            const std::size_t length =
                (comma == std::string_view::npos ? line.size() : comma) - cursor;
            if (length != 0) {
                std::int32_t value = 0;
                const char* first = line.data() + cursor;
                const auto parsed = std::from_chars(first, first + length, value);
                if (parsed.ec != std::errc{} || parsed.ptr != first + length)
                    return Result<std::vector<std::vector<std::int32_t>>>::failure(
                        invalid_light("field light profile contains invalid integer"));
                values.push_back(value);
            }
            if (comma == std::string_view::npos)
                break;
            cursor = comma + 1;
        }
        if (!values.empty())
            lines.push_back(std::move(values));
        if (end == std::string::npos)
            break;
        start = end + 1;
    }
    if (!saw_eof)
        return Result<std::vector<std::vector<std::int32_t>>>::failure(
            invalid_light("field light profile has no EOF record"));
    if (lines.empty() || lines.size() % 9 != 0)
        return Result<std::vector<std::vector<std::int32_t>>>::failure(
            invalid_light("field light profile has incomplete records"));
    return Result<std::vector<std::vector<std::int32_t>>>::success(std::move(lines));
}

Result<LiteralValue>
assemble_light_profile_records(const std::vector<std::vector<std::int32_t>>& lines) {
    std::vector<LiteralValue> records;
    std::int32_t last_threshold = -1;
    for (std::size_t base = 0; base < lines.size(); base += 9) {
        if (lines[base].size() != 1 || lines[base][0] < 0 || lines[base][0] > 43200 ||
            lines[base][0] <= last_threshold)
            return Result<LiteralValue>::failure(
                invalid_light("field light threshold is malformed"));
        last_threshold = lines[base][0];
        std::vector<LiteralValue> lights;
        std::vector<LiteralValue> colors;
        std::uint32_t enabled_mask = 0;
        for (std::size_t slot = 0; slot < 4; ++slot) {
            const auto& values = lines[base + 1 + slot];
            if (values.size() != 7 || values[0] < 0 || values[0] > 1)
                return Result<LiteralValue>::failure(
                    invalid_light("field light slot is malformed"));
            for (std::size_t i = 1; i < 4; ++i)
                if (values[i] < 0 || values[i] > 31)
                    return Result<LiteralValue>::failure(
                        invalid_light("field light color is out of range"));
            for (std::size_t i = 4; i < 7; ++i)
                if (values[i] < -4096 || values[i] > 4096)
                    return Result<LiteralValue>::failure(
                        invalid_light("field light vector is out of range"));
            lights.push_back(light_record(
                {{"enabled", light_boolean(values[0] == 1)},
                 {"colorRgb555", light_number(static_cast<std::uint32_t>(
                                     values[1] + values[2] * 32 + values[3] * 1024))},
                 {"vectorFx12", light_array({light_number(static_cast<double>(values[4])),
                                             light_number(static_cast<double>(values[5])),
                                             light_number(static_cast<double>(values[6]))})}}));
            if (values[0] != 0)
                enabled_mask |= std::uint32_t{1} << slot;
        }
        for (std::size_t color = 0; color < 4; ++color) {
            const auto& values = lines[base + 5 + color];
            if (values.size() != 3 ||
                std::any_of(values.begin(), values.end(),
                            [](std::int32_t value) { return value < 0 || value > 31; }))
                return Result<LiteralValue>::failure(
                    invalid_light("field light material color is malformed"));
            colors.push_back(light_number(
                static_cast<std::uint32_t>(values[0] + values[1] * 32 + values[2] * 1024)));
        }
        records.push_back(light_record(
            {{"endHalfSeconds", light_number(static_cast<std::uint32_t>(lines[base][0]))},
             {"enabledLightMask", light_number(enabled_mask)},
             {"lights", light_array(std::move(lights))},
             {"diffuseRgb555", colors[0]},
             {"ambientRgb555", colors[1]},
             {"specularRgb555", colors[2]},
             {"emissionRgb555", colors[3]}}));
    }
    return Result<LiteralValue>::success(light_array(std::move(records)));
}

Result<std::monostate> decode_bdhc_points(const codec::Reader& reader, std::size_t points_offset,
                                          std::uint16_t point_count, BdhcData& data) {
    constexpr std::size_t point_size = 0x08;
    constexpr std::int32_t center = 16;
    data.points.reserve(point_count);
    for (std::size_t index = 0; index < point_count; ++index) {
        const std::size_t offset = points_offset + index * point_size;
        const auto raw0 = reader.u16le(offset);
        const auto x = bdhc_signed16(reader, offset + 2U);
        const auto raw4 = reader.u16le(offset + 4U);
        const auto z = bdhc_signed16(reader, offset + 6U);
        if (!raw0 || !x || !raw4 || !z)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "BDHC_POINT_OUT_OF_BOUNDS"});
        data.points.push_back(BdhcPoint{static_cast<std::uint16_t>(index), raw0.value(), x.value(),
                                        raw4.value(), z.value(),
                                        static_cast<std::int32_t>(x.value()) + center,
                                        static_cast<std::int32_t>(z.value()) + center});
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> decode_bdhc_slopes(const codec::Reader& reader, std::size_t slopes_offset,
                                          std::size_t slope_count, BdhcData& data) {
    data.slopes.reserve(slope_count);
    constexpr std::size_t slope_size = 0x0c;
    for (std::size_t index = 0; index < slope_count; ++index) {
        auto slope = bdhc_read_normal(reader, index, slopes_offset + index * slope_size);
        if (!slope)
            return Result<std::monostate>::failure(slope.error());
        data.slopes.push_back(slope.value());
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> decode_bdhc_heights(const codec::Reader& reader, std::size_t heights_offset,
                                           std::size_t height_count, BdhcData& data) {
    data.heights.reserve(height_count);
    constexpr std::size_t height_size = 0x04;
    constexpr double height_scale = 65536.0;
    for (std::size_t index = 0; index < height_count; ++index) {
        const auto raw = bdhc_signed32(reader, heights_offset + index * height_size);
        if (!raw)
            return Result<std::monostate>::failure(raw.error());
        data.heights.push_back(BdhcHeight{static_cast<std::uint16_t>(index), raw.value(),
                                          -static_cast<double>(raw.value()) / height_scale});
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> decode_bdhc_plates(const codec::Reader& reader, std::size_t plates_offset,
                                          std::size_t plate_count, BdhcData& data) {
    data.plates.reserve(plate_count);
    constexpr std::size_t plate_size = 0x08;
    constexpr std::int32_t center = 16;
    for (std::size_t index = 0; index < plate_count; ++index) {
        const std::size_t offset = plates_offset + index * plate_size;
        const auto min_index = reader.u16le(offset);
        const auto max_index = reader.u16le(offset + 2U);
        const auto slope_index = reader.u16le(offset + 4U);
        const auto height_index = reader.u16le(offset + 6U);
        if (!min_index || !max_index || !slope_index || !height_index ||
            !bdhc_index_valid(min_index.value(), data.points.size()) ||
            !bdhc_index_valid(max_index.value(), data.points.size()) ||
            !bdhc_index_valid(slope_index.value(), data.slopes.size()) ||
            !bdhc_index_valid(height_index.value(), data.heights.size()))
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "BDHC_INDEX_OUT_OF_RANGE"});
        const auto& min_point = data.points[min_index.value()];
        const auto& max_point = data.points[max_index.value()];
        if (min_point.local_edge_x > max_point.local_edge_x ||
            min_point.local_edge_z > max_point.local_edge_z)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "BDHC_BOUNDS_REVERSED"});
        BdhcPlane plane{data.slopes[slope_index.value()].normal, 0.0};
        plane.distance = data.heights[height_index.value()].distance + plane.normal[0] * center +
                         plane.normal[2] * center;
        const bool walkable = min_point.local_edge_x < max_point.local_edge_x &&
                              min_point.local_edge_z < max_point.local_edge_z;
        if (walkable && plane.normal[1] == 0.0)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "BDHC_VERTICAL_NORMAL_ZERO"});
        const bool has_x = std::abs(plane.normal[0]) > 1e-9;
        const bool has_z = std::abs(plane.normal[2]) > 1e-9;
        const std::string slope_class = !has_x && !has_z  ? "flat"
                                        : has_x && !has_z ? "ramp_x"
                                        : !has_x && has_z ? "ramp_z"
                                                          : "custom";
        data.plates.push_back(BdhcPlate{static_cast<std::uint16_t>(index), min_index.value(),
                                        max_index.value(), slope_index.value(),
                                        height_index.value(), min_point.local_edge_x,
                                        min_point.local_edge_z, max_point.local_edge_x,
                                        max_point.local_edge_z, plane, slope_class, walkable});
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> decode_bdhc_access_strips(const codec::Reader& reader,
                                                 std::size_t access_offset,
                                                 std::size_t access_count,
                                                 std::size_t strips_offset, std::size_t strip_count,
                                                 BdhcData& data) {
    constexpr std::size_t strip_size = 0x08;
    constexpr std::size_t access_size = 0x02;
    data.access_entries.reserve(access_count);
    for (std::size_t index = 0; index < access_count; ++index) {
        const auto plate = reader.u16le(access_offset + index * access_size);
        if (!plate || !bdhc_index_valid(plate.value(), data.plates.size()))
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "BDHC_INDEX_OUT_OF_RANGE"});
        data.access_entries.push_back(plate.value());
    }
    data.strips.reserve(strip_count);
    for (std::size_t index = 0; index < strip_count; ++index) {
        const std::size_t offset = strips_offset + index * strip_size;
        const auto reserved = reader.u16le(offset);
        const auto max_z = bdhc_signed16(reader, offset + 2U);
        const auto count = reader.u16le(offset + 4U);
        const auto start = reader.u16le(offset + 6U);
        if (!reserved || !max_z || !count || !start ||
            static_cast<std::size_t>(start.value()) + count.value() > data.access_entries.size())
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "BDHC_ACCESS_RANGE_INVALID"});
        BdhcStrip strip{
            static_cast<std::uint16_t>(index), reserved.value(), max_z.value(), start.value(), {}};
        strip.access_entries.insert(strip.access_entries.end(),
                                    data.access_entries.begin() + start.value(),
                                    data.access_entries.begin() + start.value() + count.value());
        data.strips.push_back(std::move(strip));
    }
    return Result<std::monostate>::success();
}

} // namespace

std::uint8_t light_profile_for(const AreaData& area) {
    return area.light_type_raw == 0 ? 1 : area.light_type_raw == 2 ? 3 : 0;
}

std::string_view light_profile_path_for(std::uint8_t profile) {
    static constexpr std::array<std::string_view, 5> paths{
        "data/area00light.txt", "data/area01light.txt", "data/area02light.txt",
        "data/dun20_01light.txt", "data/dun20_02light.txt"};
    return paths[profile < paths.size() ? profile : 0];
}

std::array<double, 16> building_transform(const BuildingPlacement& placement) {
    using Matrix = std::array<double, 16>;
    const auto multiply = [](const Matrix& left, const Matrix& right) {
        Matrix out{};
        for (std::size_t column = 0; column < 4; ++column)
            for (std::size_t row = 0; row < 4; ++row)
                for (std::size_t inner = 0; inner < 4; ++inner)
                    out[column * 4 + row] += left[inner * 4 + row] * right[column * 4 + inner];
        return out;
    };
    const auto identity = [] {
        Matrix result{};
        result[0] = result[5] = result[10] = result[15] = 1.0;
        return result;
    };
    const auto rotation_x = [&] {
        Matrix result = identity();
        const double cosine = std::cos(placement.rotation[0]);
        const double sine = std::sin(placement.rotation[0]);
        result[5] = cosine;
        result[9] = -sine;
        result[6] = sine;
        result[10] = cosine;
        return result;
    };
    const auto rotation_y = [&] {
        Matrix result = identity();
        const double cosine = std::cos(placement.rotation[1]);
        const double sine = std::sin(placement.rotation[1]);
        result[0] = cosine;
        result[8] = sine;
        result[2] = -sine;
        result[10] = cosine;
        return result;
    };
    const auto rotation_z = [&] {
        Matrix result = identity();
        const double cosine = std::cos(placement.rotation[2]);
        const double sine = std::sin(placement.rotation[2]);
        result[0] = cosine;
        result[4] = -sine;
        result[1] = sine;
        result[5] = cosine;
        return result;
    };
    Matrix translation = identity();
    translation[12] = placement.position[0];
    translation[13] = placement.position[1];
    translation[14] = placement.position[2];
    Matrix scale = identity();
    scale[0] = placement.scale[0];
    scale[5] = placement.scale[1];
    scale[10] = placement.scale[2];
    Matrix transform = multiply(translation, rotation_z());
    transform = multiply(transform, rotation_y());
    transform = multiply(transform, rotation_x());
    transform = multiply(transform, scale);
    return transform;
}

Result<LiteralValue> parse_light_profile_text(std::span<const std::byte> bytes) {
    std::string text(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                     bytes.size());
    auto lines_result = parse_light_profile_lines(text);
    if (!lines_result)
        return Result<LiteralValue>::failure(lines_result.error());
    const auto& lines = lines_result.value();

    return assemble_light_profile_records(lines);
}

Result<AreaData> decode_area_data(std::span<const std::byte> source) {
    if (source.size() != 8)
        return Result<AreaData>::failure(Error{ErrorCode::invalid_input, "AREA_DATA_BAD_SIZE"});
    const codec::Reader reader(source);
    const auto building_texture = reader.u16le(0);
    const auto map_texture = reader.u16le(2);
    const auto dynamic_type = reader.u16le(4);
    const auto area_type = reader.u8(6);
    const auto light_type = reader.u8(7);
    if (!building_texture || !map_texture || !dynamic_type || !area_type || !light_type)
        return Result<AreaData>::failure(
            Error{ErrorCode::invalid_input, "AREA_DATA_OUT_OF_BOUNDS"});
    return Result<AreaData>::success(AreaData{building_texture.value(), map_texture.value(),
                                              dynamic_type.value(), area_type.value(),
                                              light_type.value()});
}

Result<LandData> decode_land_data(std::span<const std::byte> source) {
    constexpr std::size_t header_size = 0x10;
    constexpr std::size_t bgs_offset = 0x10;
    constexpr std::size_t bgs_header_size = 4;
    constexpr std::size_t permissions_size = 0x800;
    constexpr std::size_t building_record_size = 0x30;
    constexpr std::size_t minimum_model_size = 0x10;
    if (source.size() < header_size + bgs_header_size)
        return Result<LandData>::failure(Error{ErrorCode::invalid_input, "LAND_DATA_TOO_SMALL"});
    const codec::Reader reader(source);
    const auto permission_bytes = reader.u32le(0);
    const auto building_bytes = reader.u32le(4);
    const auto model_bytes = reader.u32le(8);
    const auto bdhc_bytes = reader.u32le(12);
    const auto signature = reader.u16le(bgs_offset);
    const auto bgs_size = reader.u16le(bgs_offset + 2U);
    if (!permission_bytes || !building_bytes || !model_bytes || !bdhc_bytes || !signature ||
        !bgs_size)
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_HEADER_OUT_OF_BOUNDS"});
    if (signature.value() != 0x1234U)
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_BAD_BGS_MAGIC"});
    if (permission_bytes.value() != permissions_size ||
        building_bytes.value() % building_record_size != 0 ||
        model_bytes.value() < minimum_model_size)
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_SECTION_SIZE_INVALID"});
    std::size_t cursor = bgs_offset + bgs_header_size;
    const std::size_t bgs_payload_size = bgs_size.value();
    if (bgs_payload_size > source.size() - cursor)
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_BGS_PAYLOAD_OUT_OF_BOUNDS"});
    std::vector<std::byte> bgs_payload(source.begin() + static_cast<std::ptrdiff_t>(cursor),
                                       source.begin() +
                                           static_cast<std::ptrdiff_t>(cursor + bgs_payload_size));
    cursor += bgs_payload_size;
    const auto section_fits = [&source](std::size_t offset, std::size_t size) {
        return offset <= source.size() && size <= source.size() - offset;
    };
    const std::size_t permission_offset = cursor;
    if (!section_fits(cursor, permission_bytes.value()))
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_PERMISSIONS_OUT_OF_BOUNDS"});
    cursor += permission_bytes.value();
    const std::size_t buildings_offset = cursor;
    if (!section_fits(cursor, building_bytes.value()))
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_BUILDINGS_OUT_OF_BOUNDS"});
    cursor += building_bytes.value();
    const std::size_t model_offset = cursor;
    if (!section_fits(cursor, model_bytes.value()))
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_MODEL_OUT_OF_BOUNDS"});
    cursor += model_bytes.value();
    const std::size_t bdhc_offset = cursor;
    if (!section_fits(cursor, bdhc_bytes.value()) || cursor + bdhc_bytes.value() != source.size())
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_BAD_SECTION_SUM"});
    const auto model_magic = reader.ascii(model_offset, 4);
    if (!model_magic || model_magic.value() != "BMD0")
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_BAD_MODEL_MAGIC"});
    if (bdhc_bytes.value() > 0) {
        const auto bdhc_magic = reader.ascii(bdhc_offset, 4);
        if (!bdhc_magic || bdhc_magic.value() != "BDHC")
            return Result<LandData>::failure(
                Error{ErrorCode::invalid_input, "LAND_DATA_BAD_BDHC_MAGIC"});
    }
    const auto permissions = reader.bytes(permission_offset, permission_bytes.value());
    const auto buildings = reader.bytes(buildings_offset, building_bytes.value());
    const auto model = reader.bytes(model_offset, model_bytes.value());
    const auto bdhc = reader.bytes(bdhc_offset, bdhc_bytes.value());
    if (!permissions || !buildings || !model || !bdhc)
        return Result<LandData>::failure(
            Error{ErrorCode::invalid_input, "LAND_DATA_SECTION_OUT_OF_BOUNDS"});
    LandData land{};
    land.bgs_payload = std::move(bgs_payload);
    land.collision.reserve(permissions_size / 2U);
    for (std::size_t offset = 0; offset < permissions_size; offset += 2U) {
        const std::uint8_t permission =
            std::to_integer<std::uint8_t>(permissions.value()[offset + 1U]);
        land.collision.push_back(CollisionCell{
            std::to_integer<std::uint8_t>(permissions.value()[offset]),
            static_cast<std::uint8_t>(permission & 0x7fU), (permission & 0x80U) != 0});
    }
    const auto signed16 = [&](std::size_t offset) {
        return static_cast<std::int16_t>(reader.u16le(offset).value());
    };
    const auto scale = [&](std::size_t offset) {
        return static_cast<double>(std::bit_cast<std::int32_t>(reader.u32le(offset).value())) /
               4096.0;
    };
    land.buildings.reserve(building_bytes.value() / building_record_size);
    for (std::size_t offset = buildings_offset; offset < buildings_offset + building_bytes.value();
         offset += building_record_size) {
        const auto model_member = reader.u32le(offset);
        const auto x_fraction = reader.u16le(offset + 4U);
        const auto y_fraction = reader.u16le(offset + 8U);
        const auto z_fraction = reader.u16le(offset + 12U);
        const auto rotation_x = reader.u32le(offset + 16U);
        const auto rotation_y = reader.u32le(offset + 20U);
        const auto rotation_z = reader.u32le(offset + 24U);
        if (!model_member || !x_fraction || !y_fraction || !z_fraction || !rotation_x ||
            !rotation_y || !rotation_z)
            return Result<LandData>::failure(
                Error{ErrorCode::invalid_input, "LAND_DATA_BUILDING_RECORD_OUT_OF_BOUNDS"});
        const auto position = [&](std::size_t integer_offset, std::uint16_t fraction) {
            return static_cast<double>(signed16(integer_offset)) +
                   static_cast<double>(fraction) / 65536.0;
        };
        const auto angle = [](std::uint32_t raw) {
            return static_cast<double>(raw & 0xffffU) * (2.0 * std::numbers::pi) / 65536.0;
        };
        land.buildings.push_back(BuildingPlacement{
            static_cast<std::uint32_t>((offset - buildings_offset) / building_record_size),
            model_member.value(),
            {position(offset + 6U, x_fraction.value()), position(offset + 10U, y_fraction.value()),
             position(offset + 14U, z_fraction.value())},
            {angle(rotation_x.value()), angle(rotation_y.value()), angle(rotation_z.value())},
            {scale(offset + 28U), scale(offset + 32U), scale(offset + 36U)}});
    }
    land.map_model_bytes.assign(model.value().begin(), model.value().end());
    land.bdhc_bytes.assign(bdhc.value().begin(), bdhc.value().end());
    land.bdhc_offset = static_cast<std::uint32_t>(bdhc_offset);
    return Result<LandData>::success(std::move(land));
}

Result<BdhcData> decode_bdhc(std::span<const std::byte> source) {
    constexpr std::size_t header_size = 0x10;
    constexpr std::size_t point_size = 0x08;
    constexpr std::size_t slope_size = 0x0c;
    constexpr std::size_t height_size = 0x04;
    constexpr std::size_t plate_size = 0x08;
    constexpr std::size_t strip_size = 0x08;
    constexpr std::size_t access_size = 0x02;
    if (source.size() < header_size)
        return Result<BdhcData>::failure(Error{ErrorCode::invalid_input, "BDHC_TRUNCATED"});
    const codec::Reader reader(source);
    const auto magic = reader.ascii(0, 4);
    if (!magic || magic.value() != "BDHC")
        return Result<BdhcData>::failure(Error{ErrorCode::invalid_input, "BDHC_BAD_MAGIC"});
    const auto point_count = reader.u16le(4);
    const auto slope_count = reader.u16le(6);
    const auto height_count = reader.u16le(8);
    const auto plate_count = reader.u16le(10);
    const auto strip_count = reader.u16le(12);
    const auto access_count = reader.u16le(14);
    if (!point_count || !slope_count || !height_count || !plate_count || !strip_count ||
        !access_count)
        return Result<BdhcData>::failure(
            Error{ErrorCode::invalid_input, "BDHC_HEADER_OUT_OF_BOUNDS"});
    const std::size_t points_offset = header_size;
    const std::size_t slopes_offset = points_offset + point_count.value() * point_size;
    const std::size_t heights_offset = slopes_offset + slope_count.value() * slope_size;
    const std::size_t plates_offset = heights_offset + height_count.value() * height_size;
    const std::size_t strips_offset = plates_offset + plate_count.value() * plate_size;
    const std::size_t access_offset = strips_offset + strip_count.value() * strip_size;
    const std::size_t expected_size = access_offset + access_count.value() * access_size;
    if (expected_size != source.size())
        return Result<BdhcData>::failure(
            Error{ErrorCode::invalid_input,
                  expected_size > source.size() ? "BDHC_TRUNCATED" : "BDHC_TRAILING_BYTES"});
    BdhcData data;
    if (auto step = decode_bdhc_points(reader, points_offset, point_count.value(), data); !step)
        return Result<BdhcData>::failure(step.error());

    if (auto step = decode_bdhc_slopes(reader, slopes_offset, slope_count.value(), data); !step)
        return Result<BdhcData>::failure(step.error());

    if (auto step = decode_bdhc_heights(reader, heights_offset, height_count.value(), data); !step)
        return Result<BdhcData>::failure(step.error());

    if (auto step = decode_bdhc_plates(reader, plates_offset, plate_count.value(), data); !step)
        return Result<BdhcData>::failure(step.error());

    if (auto step = decode_bdhc_access_strips(reader, access_offset, access_count.value(),
                                              strips_offset, strip_count.value(), data);
        !step)
        return Result<BdhcData>::failure(step.error());

    return Result<BdhcData>::success(std::move(data));
}

Result<std::vector<std::byte>> encode_collision_grid(const CollisionGrid& grid) {
    if (grid.width == 0 || grid.height == 0 ||
        grid.cells.size() != static_cast<std::size_t>(grid.width) * grid.height)
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::invalid_input, "COLLISION_BAD_DIMENSIONS"});
    std::vector<std::byte> bytes;
    bytes.reserve(10U + grid.cells.size() * 3U);
    for (const char byte : std::string_view{"G4CL"})
        bytes.push_back(static_cast<std::byte>(byte));
    const auto append_u16 = [&bytes](std::uint16_t value) {
        bytes.push_back(static_cast<std::byte>(value & 0xffU));
        bytes.push_back(static_cast<std::byte>(value >> 8U));
    };
    append_u16(1);
    append_u16(grid.width);
    append_u16(grid.height);
    for (const auto& cell : grid.cells) {
        bytes.push_back(static_cast<std::byte>(cell.behavior));
        bytes.push_back(static_cast<std::byte>(cell.terrain_response_id));
        bytes.push_back(cell.blocked ? std::byte{1} : std::byte{0});
    }
    return Result<std::vector<std::byte>>::success(std::move(bytes));
}

Result<CollisionGrid> decode_collision_grid(std::span<const std::byte> source) {
    constexpr std::size_t header_size = 10;
    if (source.size() < header_size)
        return Result<CollisionGrid>::failure(
            Error{ErrorCode::invalid_input, "COLLISION_BAD_SIZE"});
    const codec::Reader reader(source);
    const auto magic = reader.ascii(0, 4);
    const auto version = reader.u16le(4);
    const auto width = reader.u16le(6);
    const auto height = reader.u16le(8);
    if (!magic || magic.value() != "G4CL")
        return Result<CollisionGrid>::failure(
            Error{ErrorCode::invalid_input, "COLLISION_BAD_MAGIC"});
    if (!version || version.value() != 1)
        return Result<CollisionGrid>::failure(
            Error{ErrorCode::invalid_input, "COLLISION_BAD_VERSION"});
    if (!width || !height || width.value() == 0 || height.value() == 0)
        return Result<CollisionGrid>::failure(
            Error{ErrorCode::invalid_input, "COLLISION_BAD_DIMENSIONS"});
    const std::size_t count = static_cast<std::size_t>(width.value()) * height.value();
    if (source.size() != header_size + count * 3U)
        return Result<CollisionGrid>::failure(
            Error{ErrorCode::invalid_input, "COLLISION_BAD_SIZE"});
    CollisionGrid grid{width.value(), height.value(), {}};
    grid.cells.reserve(count);
    for (std::size_t index = 0; index < count; ++index) {
        const std::size_t offset = header_size + index * 3U;
        const auto behavior = reader.u8(offset);
        const auto response = reader.u8(offset + 1U);
        const auto blocked = reader.u8(offset + 2U);
        if (!behavior || !response || !blocked || blocked.value() > 1)
            return Result<CollisionGrid>::failure(
                Error{ErrorCode::invalid_input, "COLLISION_BAD_BLOCKED"});
        grid.cells.push_back(
            CollisionCell{behavior.value(), response.value(), blocked.value() == 1});
    }
    return Result<CollisionGrid>::success(std::move(grid));
}

} // namespace portemon::runtime::producer::map
