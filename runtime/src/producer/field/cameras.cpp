// HGSS field-camera table discovery, projection and cache output.
#include "runtime/src/producer/field/cameras.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"

#include <bit>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <numbers>
#include <span>
#include <string>
#include <utility>

namespace portemon::runtime::producer::field_camera {
namespace {

using LiteralEntry = portemon::runtime::producer::LiteralEntry;
using LiteralKey = portemon::runtime::producer::LiteralKey;
using LiteralValue = portemon::runtime::producer::LiteralValue;

LiteralValue string_value(std::string value) { return LiteralValue{std::move(value)}; }
LiteralValue number_value(double value) { return LiteralValue{value}; }

LiteralValue record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue numeric_record(std::vector<std::pair<std::uint32_t, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{static_cast<std::int64_t>(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

std::uint16_t read_u16(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset])) |
           static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset + 1]) << 8U);
}

std::uint32_t read_u32(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset])) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 1])) << 8U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 2])) << 16U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 3])) << 24U);
}

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

Result<storage::ImmutableBuffer>
make_buffer(std::string_view text, const std::shared_ptr<storage::ByteAccounting>& accounting) {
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

Result<storage::StoredBlob> pack(std::string_view text,
                                 const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto logical = make_buffer(text, accounting);
    if (!logical)
        return Result<storage::StoredBlob>::failure(logical.error());
    return storage::StoredBlob::pack(std::move(logical).value(), accounting);
}

Result<std::vector<LiteralValue>> project_records(const FieldCameraOperation& operation,
                                                  std::span<const std::byte> overlay,
                                                  std::size_t table_offset) {
    if (operation.record_size != 0x24 ||
        operation.record_count > std::numeric_limits<std::size_t>::max() / operation.record_size)
        return Result<std::vector<LiteralValue>>::failure(
            invalid("field-camera record dimensions are invalid"));
    const std::size_t byte_length =
        static_cast<std::size_t>(operation.record_count) * operation.record_size;
    if (table_offset > overlay.size() || byte_length > overlay.size() - table_offset)
        return Result<std::vector<LiteralValue>>::failure(
            invalid("field-camera records exceed the overlay"));
    std::vector<LiteralValue> records;
    records.reserve(operation.record_count);
    constexpr double fx32_per_tile = 4096.0 * 16.0;
    for (std::uint32_t camera_type = 0; camera_type < operation.record_count; ++camera_type) {
        const std::size_t base = table_offset + static_cast<std::size_t>(camera_type) * 0x24;
        const unsigned projection_raw = std::to_integer<unsigned>(overlay[base + 0x0c]);
        if (projection_raw > 1)
            return Result<std::vector<LiteralValue>>::failure(
                invalid("field-camera projection type is unknown"));
        const auto signed_angle = [](std::uint16_t raw) {
            return static_cast<std::int32_t>(std::bit_cast<std::int16_t>(raw));
        };
        const auto signed_fx = [](std::uint32_t raw) {
            return static_cast<std::int64_t>(std::bit_cast<std::int32_t>(raw));
        };
        const std::int32_t angle_x = signed_angle(read_u16(overlay, base + 4));
        const std::int32_t angle_y = signed_angle(read_u16(overlay, base + 6));
        const std::int32_t angle_z = signed_angle(read_u16(overlay, base + 8));
        const std::uint16_t half_fov_raw = read_u16(overlay, base + 0x0e);
        const double half_fov_degrees = static_cast<double>(half_fov_raw) * 360.0 / 65536.0;
        const double angle_x_degrees = static_cast<double>(angle_x) * 360.0 / 65536.0;
        const double angle_y_degrees = static_cast<double>(angle_y) * 360.0 / 65536.0;
        const double angle_z_degrees = static_cast<double>(angle_z) * 360.0 / 65536.0;
        const double half_fov_radians =
            static_cast<double>(half_fov_raw) * 2.0 * std::numbers::pi / 65536.0;
        const double distance_tiles = static_cast<double>(read_u32(overlay, base)) / fx32_per_tile;
        const double near_tiles =
            static_cast<double>(read_u32(overlay, base + 0x10)) / fx32_per_tile;
        const double far_tiles =
            static_cast<double>(read_u32(overlay, base + 0x14)) / fx32_per_tile;
        const double offset_x =
            static_cast<double>(signed_fx(read_u32(overlay, base + 0x18))) / fx32_per_tile;
        const double offset_y =
            static_cast<double>(signed_fx(read_u32(overlay, base + 0x1c))) / fx32_per_tile;
        const double offset_z =
            static_cast<double>(signed_fx(read_u32(overlay, base + 0x20))) / fx32_per_tile;
        records.push_back(record({
            {"cameraType", number_value(camera_type)},
            {"projection", string_value(projection_raw == 0 ? "perspective" : "orthographic")},
            {"projectionType", string_value(projection_raw == 0 ? "perspective" : "orthographic")},
            {"angleXRaw", number_value(angle_x)},
            {"angleYRaw", number_value(angle_y)},
            {"angleZRaw", number_value(angle_z)},
            {"distanceTiles", number_value(distance_tiles)},
            {"angleXDegrees", number_value(angle_x_degrees)},
            {"elevationDegrees", number_value(-angle_x_degrees)},
            {"yawDegrees", number_value(angle_y_degrees)},
            {"rollDegrees", number_value(angle_z_degrees)},
            {"halfFovDegrees", number_value(half_fov_degrees)},
            {"fullVerticalFovDegrees", number_value(half_fov_degrees * 2.0)},
            {"halfFovRadians", number_value(half_fov_radians)},
            {"fullVerticalFovRadians", number_value(half_fov_radians * 2.0)},
            {"nearTiles", number_value(near_tiles)},
            {"farTiles", number_value(far_tiles)},
            {"targetOffsetTiles", record({{"x", number_value(offset_x)},
                                          {"y", number_value(offset_y)},
                                          {"z", number_value(offset_z)}})},
        }));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(records));
}

} // namespace

Result<PreparedArtifact>
compile_cameras(const FieldCameraOperation& operation, const JobRef& job,
                std::vector<JobRef> depends, const rom::SourceOwner& source,
                const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (source == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("field-camera compilation requires a verified ROM"));
    auto info = rom::overlay_info(source, operation.cpu, operation.overlay_id);
    if (!info)
        return Result<PreparedArtifact>::failure(info.error());
    auto overlay_owner = rom::read_overlay(source, operation.cpu, operation.overlay_id, accounting);
    if (!overlay_owner)
        return Result<PreparedArtifact>::failure(overlay_owner.error());
    const std::span<const std::byte> overlay = overlay_owner.value()->bytes();
    std::optional<std::uint32_t> table_ram_address;
    for (const std::uint32_t pointer_offset : operation.pointer_file_offsets) {
        if (pointer_offset > overlay.size() || overlay.size() - pointer_offset < 4)
            return Result<PreparedArtifact>::failure(
                invalid("field-camera pointer exceeds the overlay"));
        const std::uint32_t pointer = read_u32(overlay, pointer_offset);
        if (table_ram_address && *table_ram_address != pointer)
            return Result<PreparedArtifact>::failure(invalid("field-camera pointers disagree"));
        table_ram_address = pointer;
    }
    if (!table_ram_address || *table_ram_address != operation.expected_table_ram_address ||
        *table_ram_address < info.value().record.ram_address)
        return Result<PreparedArtifact>::failure(
            invalid("field-camera table address is unexpected"));
    const std::size_t table_offset =
        static_cast<std::size_t>(*table_ram_address - info.value().record.ram_address);
    auto decoded = project_records(operation, overlay, table_offset);
    if (!decoded)
        return Result<PreparedArtifact>::failure(decoded.error());
    const std::string overlay_sha1 = codec::sha1_hex(overlay);
    std::vector<std::pair<std::uint32_t, LiteralValue>> indexed_records;
    indexed_records.reserve(decoded.value().size());
    for (std::size_t index = 0; index < decoded.value().size(); ++index)
        indexed_records.emplace_back(static_cast<std::uint32_t>(index),
                                     std::move(decoded.value()[index]));
    LiteralValue profiles = record({
        {"schema", string_value("g4-field-camera-profiles-v1")},
        {"recordCount", number_value(operation.record_count)},
        {"profiles", numeric_record(std::move(indexed_records))},
    });
    std::vector<LiteralValue> pointer_offsets;
    pointer_offsets.reserve(operation.pointer_file_offsets.size());
    for (const std::uint32_t offset : operation.pointer_file_offsets)
        pointer_offsets.push_back(number_value(offset));
    LiteralValue provenance = record({
        {"cpu", string_value(operation.cpu)},
        {"overlayId", number_value(operation.overlay_id)},
        {"fileId", number_value(info.value().record.file_id)},
        {"path", string_value(info.value().path)},
        {"pointerFileOffsets", array(std::move(pointer_offsets))},
        {"tableRamAddress", number_value(*table_ram_address)},
        {"tableFileOffset", number_value(static_cast<double>(table_offset))},
        {"recordSize", number_value(operation.record_size)},
        {"recordCount", number_value(operation.record_count)},
        {"overlaySha1", string_value(overlay_sha1)},
    });
    auto profiles_source = codec::encode_lua_data(profiles);
    auto provenance_source = codec::encode_lua_data(provenance);
    if (!profiles_source)
        return Result<PreparedArtifact>::failure(profiles_source.error());
    if (!provenance_source)
        return Result<PreparedArtifact>::failure(provenance_source.error());
    const std::string marker = "g4-field-camera-cache-v1:" + source->sha1() + ":" + overlay_sha1;
    auto profiles_blob = pack(profiles_source.value(), accounting);
    auto provenance_blob = pack(provenance_source.value(), accounting);
    auto marker_blob = pack(marker, accounting);
    if (!profiles_blob)
        return Result<PreparedArtifact>::failure(profiles_blob.error());
    if (!provenance_blob)
        return Result<PreparedArtifact>::failure(provenance_blob.error());
    if (!marker_blob)
        return Result<PreparedArtifact>::failure(marker_blob.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back({operation.profiles.path, std::move(profiles_blob).value()});
    outputs.push_back({operation.provenance.path, std::move(provenance_blob).value()});
    outputs.push_back({operation.marker.path, std::move(marker_blob).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        job, std::move(depends), std::move(outputs), OperationResult{std::monostate{}}});
}

} // namespace portemon::runtime::producer::field_camera
