// HGSS area-data fields used by terrain and texture-animation compilation.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"

#include <array>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::map {

struct AreaData final {
    std::uint16_t building_texture_pack_id;
    std::uint16_t map_texture_pack_id;
    std::uint16_t dynamic_texture_type;
    std::uint8_t area_type_raw;
    std::uint8_t light_type_raw;
};

struct CollisionCell final {
    std::uint8_t behavior;
    std::uint8_t terrain_response_id;
    bool blocked;

    bool operator==(const CollisionCell&) const = default;
};

struct CollisionGrid final {
    std::uint16_t width;
    std::uint16_t height;
    std::vector<CollisionCell> cells;
};

struct BuildingPlacement final {
    std::uint32_t index;
    std::uint32_t model_member_id;
    std::array<double, 3> position;
    std::array<double, 3> rotation;
    std::array<double, 3> scale;
};

struct LandData final {
    std::vector<CollisionCell> collision;
    std::vector<BuildingPlacement> buildings;
    std::vector<std::byte> map_model_bytes;
    std::vector<std::byte> bdhc_bytes;
    std::uint32_t bdhc_offset;
    std::vector<std::byte> bgs_payload;
};

struct BdhcPoint final {
    std::uint16_t id;
    std::uint16_t raw0;
    std::int16_t x;
    std::uint16_t raw4;
    std::int16_t z;
    std::int32_t local_edge_x;
    std::int32_t local_edge_z;
};

struct BdhcSlope final {
    std::uint16_t id;
    std::int32_t nx_raw;
    std::int32_t ny_raw;
    std::int32_t nz_raw;
    std::array<double, 3> normal;
};

struct BdhcHeight final {
    std::uint16_t id;
    std::int32_t raw;
    double distance;
};

struct BdhcPlane final {
    std::array<double, 3> normal;
    double distance;
};

struct BdhcPlate final {
    std::uint16_t id;
    std::uint16_t min_point_index;
    std::uint16_t max_point_index;
    std::uint16_t slope_index;
    std::uint16_t height_index;
    std::int32_t min_x;
    std::int32_t min_z;
    std::int32_t max_x;
    std::int32_t max_z;
    BdhcPlane plane;
    std::string slope_class;
    bool walkable;
};

struct BdhcStrip final {
    std::uint16_t id;
    std::uint16_t reserved;
    std::int16_t max_z;
    std::uint16_t access_start;
    std::vector<std::uint16_t> access_entries;
};

struct BdhcData final {
    std::vector<BdhcPoint> points;
    std::vector<BdhcSlope> slopes;
    std::vector<BdhcHeight> heights;
    std::vector<BdhcPlate> plates;
    std::vector<BdhcStrip> strips;
    std::vector<std::uint16_t> access_entries;
};

// Field-light profile index and source path for one area record: the
// single owner shared by map scenes and map-data render environments.
[[nodiscard]] std::uint8_t light_profile_for(const AreaData& area);
[[nodiscard]] std::string_view light_profile_path_for(std::uint8_t profile);
// Column-major placement transform (translation * Rz * Ry * Rx * scale).
[[nodiscard]] std::array<double, 16> building_transform(const BuildingPlacement& placement);
[[nodiscard]] Result<AreaData> decode_area_data(std::span<const std::byte> source);
[[nodiscard]] Result<LandData> decode_land_data(std::span<const std::byte> source);
// Parses one field-light profile text into its normalized record array.
// Shared by map scene lighting and field map-data render environments.
[[nodiscard]] Result<LiteralValue> parse_light_profile_text(std::span<const std::byte> bytes);
[[nodiscard]] Result<BdhcData> decode_bdhc(std::span<const std::byte> source);
[[nodiscard]] Result<std::vector<std::byte>> encode_collision_grid(const CollisionGrid& grid);
[[nodiscard]] Result<CollisionGrid> decode_collision_grid(std::span<const std::byte> source);

} // namespace portemon::runtime::producer::map
