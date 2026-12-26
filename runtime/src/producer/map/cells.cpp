// Source-grounded map-matrix decoding for native physical field cells.
#include "runtime/src/producer/map/cells.hpp"

#include "runtime/src/codec/reader.hpp"

namespace portemon::runtime::producer::map {
namespace {

Result<MapMatrix> invalid_matrix(const char* context) {
    return Result<MapMatrix>::failure(Error{ErrorCode::invalid_input, context});
}

} // namespace

Result<MapMatrix> decode_map_matrix(std::span<const std::byte> source,
                                    std::uint32_t default_map_header_id) {
    constexpr std::uint32_t max_cells = 799;
    constexpr std::uint8_t max_name = 16;
    if (default_map_header_id > 0xffffU)
        return invalid_matrix("MAP_MATRIX_DEFAULT_HEADER_OUT_OF_RANGE");
    const codec::Reader reader(source);
    const auto width_value = reader.u8(0);
    const auto height_value = reader.u8(1);
    const auto headers_flag = reader.u8(2);
    const auto altitudes_flag = reader.u8(3);
    const auto name_length_value = reader.u8(4);
    if (!width_value || !height_value || !headers_flag || !altitudes_flag || !name_length_value)
        return invalid_matrix("MAP_MATRIX_HEADER_OUT_OF_BOUNDS");
    const std::uint32_t width = width_value.value();
    const std::uint32_t height = height_value.value();
    const std::uint32_t count = width * height;
    const std::uint8_t name_length = name_length_value.value();
    if (width == 0 || height == 0 || count > max_cells || headers_flag.value() > 1 ||
        altitudes_flag.value() > 1 || name_length > max_name)
        return invalid_matrix("MAP_MATRIX_HEADER_INVALID");
    const auto name_bytes = reader.bytes(5, name_length);
    if (!name_bytes)
        return invalid_matrix("MAP_MATRIX_NAME_OUT_OF_BOUNDS");
    std::string name;
    name.reserve(name_length);
    for (const std::byte value : name_bytes.value())
        name.push_back(static_cast<char>(std::to_integer<std::uint8_t>(value)));
    std::size_t cursor = 5U + name_length;
    std::vector<std::uint16_t> headers(count, static_cast<std::uint16_t>(default_map_header_id));
    if (headers_flag.value() != 0) {
        for (std::uint32_t index = 0; index < count; ++index) {
            const auto header = reader.u16le(cursor);
            if (!header)
                return invalid_matrix("MAP_MATRIX_HEADERS_OUT_OF_BOUNDS");
            headers[index] = header.value();
            cursor += 2;
        }
    }
    std::vector<std::uint8_t> altitudes(count, 0);
    if (altitudes_flag.value() != 0) {
        for (std::uint32_t index = 0; index < count; ++index) {
            const auto altitude = reader.u8(cursor);
            if (!altitude)
                return invalid_matrix("MAP_MATRIX_ALTITUDES_OUT_OF_BOUNDS");
            altitudes[index] = altitude.value();
            ++cursor;
        }
    }
    std::vector<MatrixCell> cells;
    cells.reserve(count);
    for (std::uint32_t index = 0; index < count; ++index) {
        const auto land_member = reader.u16le(cursor);
        if (!land_member)
            return invalid_matrix("MAP_MATRIX_LAND_MEMBERS_OUT_OF_BOUNDS");
        cursor += 2;
        cells.push_back(MatrixCell{index, index % width, index / width, headers[index],
                                   altitudes[index], land_member.value()});
    }
    return Result<MapMatrix>::success(MapMatrix{width, height, std::move(name),
                                                headers_flag.value() != 0,
                                                altitudes_flag.value() != 0, std::move(cells)});
}

Result<MatrixCell> select_representative_cell(const MapMatrix& matrix,
                                              std::uint32_t map_header_id) {
    std::vector<const MatrixCell*> matching;
    matching.reserve(matrix.cells.size());
    for (const MatrixCell& cell : matrix.cells)
        if (!matrix.has_headers || cell.map_header_id == map_header_id)
            matching.push_back(&cell);
    const MatrixCell* chosen = select_representative_cell_ptr<MatrixCell>(matching);
    if (chosen == nullptr)
        return Result<MatrixCell>::failure(
            Error{ErrorCode::invalid_input, "map has no cell in its configured matrix"});
    return Result<MatrixCell>::success(*chosen);
}

} // namespace portemon::runtime::producer::map
