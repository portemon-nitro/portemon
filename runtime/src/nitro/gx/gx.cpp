// Checked Nitro GX display-list decoding for model geometry.
#include "runtime/src/nitro/gx/gx.hpp"

#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <optional>

namespace portemon::runtime::nitro::gx {
namespace {

using Matrix = std::array<float, 16>;

Result<Geometry> malformed(std::string context) {
    return Result<Geometry>::failure(Error{ErrorCode::invalid_input, std::move(context)});
}

float fx12(std::uint16_t value) {
    const std::int32_t signed_value =
        value <= 0x7fffU ? value : static_cast<std::int32_t>(value) - 0x10000;
    return static_cast<float>(signed_value) / 4096.0F;
}

std::int32_t signed10(std::uint32_t value) {
    const std::int32_t component = static_cast<std::int32_t>(value & 0x3ffU);
    return component >= 0x200 ? component - 0x400 : component;
}

std::int32_t signed6(std::uint32_t value) {
    const std::int32_t component = static_cast<std::int32_t>(value & 0x3fU);
    return component >= 0x20 ? component - 0x40 : component;
}

std::uint8_t rgb5(std::uint32_t value) {
    return static_cast<std::uint8_t>(std::floor(static_cast<double>(value) * 255.0 / 31.0 + 0.5));
}

std::int32_t signed16(std::uint32_t value) {
    const std::int32_t component = static_cast<std::int32_t>(value & 0xffffU);
    return component >= 0x8000 ? component - 0x10000 : component;
}

Matrix identity_matrix() { return {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}; }

Matrix multiply_matrix(const Matrix& left, const Matrix& right) {
    Matrix result{};
    for (std::size_t column = 0; column < 4; ++column)
        for (std::size_t row = 0; row < 4; ++row)
            for (std::size_t inner = 0; inner < 4; ++inner)
                result[column * 4U + row] += left[inner * 4U + row] * right[column * 4U + inner];
    return result;
}

float fx32(std::uint32_t value) {
    const std::int32_t signed_value =
        value <= 0x7fffffffU
            ? static_cast<std::int32_t>(value)
            : static_cast<std::int32_t>(static_cast<std::int64_t>(value) - 0x100000000LL);
    return static_cast<float>(signed_value) / 4096.0F;
}

} // namespace

Result<Geometry> decode_display_list(std::span<const std::byte> source) {
    const codec::Reader reader(source);
    Geometry geometry;
    std::array<float, 3> minimum{std::numeric_limits<float>::max(),
                                 std::numeric_limits<float>::max(),
                                 std::numeric_limits<float>::max()};
    std::array<float, 3> maximum{std::numeric_limits<float>::lowest(),
                                 std::numeric_limits<float>::lowest(),
                                 std::numeric_limits<float>::lowest()};
    std::uint8_t primitive = 0;
    std::array<float, 2> texture_coordinate{0.0F, 0.0F};
    std::array<float, 3> normal{0.0F, 1.0F, 0.0F};
    std::array<float, 3> current_position{0.0F, 0.0F, 0.0F};
    std::array<std::uint8_t, 3> color{255, 255, 255};
    std::uint8_t color_source = 0;
    bool color_source_explicit = false;
    Matrix position_matrix = identity_matrix();
    Matrix vector_matrix = identity_matrix();
    std::uint8_t matrix_mode = 0;
    std::vector<Matrix> matrix_stack;
    std::array<std::optional<Matrix>, 32> matrix_slots{};
    bool inside_primitive = false;
    std::vector<std::uint32_t> primitive_vertices;
    std::size_t position = 0;

    const auto emit_triangle = [&](std::uint32_t a, std::uint32_t b, std::uint32_t c) {
        geometry.indices.push_back(a);
        geometry.indices.push_back(b);
        geometry.indices.push_back(c);
    };

    while (position < source.size()) {
        const auto opcode_bytes = reader.bytes(position, 4);
        if (!opcode_bytes)
            return malformed("GX_OPCODE_GROUP_OUT_OF_BOUNDS");
        std::array<std::uint8_t, 4> opcodes{};
        for (std::size_t index = 0; index < opcodes.size(); ++index)
            opcodes[index] = std::to_integer<std::uint8_t>(opcode_bytes.value()[index]);
        std::size_t parameter_offset = position + 4U;
        for (const std::uint8_t opcode : opcodes) {
            std::size_t parameter_count = 0;
            switch (opcode) {
            case 0x00: // NOP
            case 0x41: // END_VTXS
            case 0x11: // MTX_PUSH
            case 0x15: // MTX_IDENTITY
                break;
            case 0x10: // MTX_MODE
            case 0x12: // MTX_POP
            case 0x13: // MTX_STORE
            case 0x14: // MTX_RESTORE
                parameter_count = 1;
                break;
            case 0x16: // MTX_LOAD_4x4
            case 0x18: // MTX_MULT_4x4
                parameter_count = 16;
                break;
            case 0x17: // MTX_LOAD_4x3
            case 0x19: // MTX_MULT_4x3
                parameter_count = 12;
                break;
            case 0x1a: // MTX_MULT_3x3
                parameter_count = 9;
                break;
            case 0x1b: // MTX_SCALE
            case 0x1c: // MTX_TRANS
                parameter_count = 3;
                break;
            case 0x40: // BEGIN_VTXS
            case 0x20: // COLOR
            case 0x21: // NORMAL
            case 0x22: // TEXCOORD
            case 0x24: // VTX_10
            case 0x25: // VTX_XY
            case 0x26: // VTX_XZ
            case 0x27: // VTX_YZ
            case 0x28: // VTX_DIFF
            case 0x29: // POLYGON_ATTR (geometry state only)
            case 0x2a: // TEXIMAGE_PARAM (geometry state only)
            case 0x2b: // PLTT_BASE (geometry state only)
            case 0x30: // DIF_AMB (lighting state only)
            case 0x31: // SPE_EMI (lighting state only)
            case 0x32: // LIGHT_VECTOR (lighting state only)
            case 0x33: // LIGHT_COLOR (lighting state only)
                parameter_count = 1;
                break;
            case 0x34: // SHININESS (lighting state only)
                parameter_count = 32;
                break;
            case 0x23: // VTX_16
                parameter_count = 2;
                break;
            default:
                return malformed("GX_UNKNOWN_OR_UNSUPPORTED_OPCODE");
            }
            const auto parameters = reader.bytes(parameter_offset, parameter_count * 4U);
            if (!parameters)
                return malformed("GX_COMMAND_PARAMETERS_OUT_OF_BOUNDS");
            std::array<std::uint32_t, 32> words{};
            for (std::size_t index = 0; index < parameter_count; ++index) {
                const auto word = reader.u32le(parameter_offset + index * 4U);
                if (!word)
                    return malformed("GX_COMMAND_PARAMETERS_OUT_OF_BOUNDS");
                words[index] = word.value();
            }
            parameter_offset += parameter_count * 4U;

            if (opcode == 0x40) {
                primitive = static_cast<std::uint8_t>(words[0]);
                if (primitive > 3)
                    return malformed("GX_UNSUPPORTED_PRIMITIVE");
                primitive_vertices.clear();
                inside_primitive = true;
            } else if (opcode == 0x20) {
                const std::uint32_t packed = words[0];
                color = {rgb5(packed & 0x1fU), rgb5((packed >> 5U) & 0x1fU),
                         rgb5((packed >> 10U) & 0x1fU)};
                color_source = 0;
                color_source_explicit = true;
            } else if (opcode == 0x21) {
                normal = {static_cast<float>(signed10(words[0])) / 512.0F,
                          static_cast<float>(signed10(words[0] >> 10U)) / 512.0F,
                          static_cast<float>(signed10(words[0] >> 20U)) / 512.0F};
                color_source = 1;
                color_source_explicit = true;
            } else if (opcode == 0x22) {
                texture_coordinate = {static_cast<float>(signed16(words[0])) / 16.0F,
                                      static_cast<float>(signed16(words[0] >> 16U)) / 16.0F};
            } else if (opcode == 0x10) {
                if (words[0] > 3U)
                    return malformed("GX_INVALID_MATRIX_MODE");
                matrix_mode = static_cast<std::uint8_t>(words[0]);
            } else if (opcode == 0x11) {
                if (matrix_stack.size() >= 31U)
                    return malformed("GX_MATRIX_STACK_OVERFLOW");
                matrix_stack.push_back(position_matrix);
            } else if (opcode == 0x12) {
                const std::int32_t pop_count = signed6(words[0]);
                const std::size_t count =
                    static_cast<std::size_t>(pop_count < 0 ? -pop_count : pop_count);
                if (count == 0 || count > matrix_stack.size())
                    return malformed("GX_MATRIX_STACK_UNDERFLOW");
                position_matrix = matrix_stack[matrix_stack.size() - count];
                matrix_stack.resize(matrix_stack.size() - count);
            } else if (opcode == 0x13) {
                const std::uint8_t slot = static_cast<std::uint8_t>(words[0] & 0x1fU);
                matrix_slots[slot] = position_matrix;
            } else if (opcode == 0x14) {
                const std::uint8_t slot = static_cast<std::uint8_t>(words[0] & 0x1fU);
                position_matrix = matrix_slots[slot].value_or(identity_matrix());
                vector_matrix = position_matrix;
                vector_matrix[3] = 0;
                vector_matrix[7] = 0;
                vector_matrix[11] = 0;
                vector_matrix[12] = 0;
                vector_matrix[13] = 0;
                vector_matrix[14] = 0;
                vector_matrix[15] = 1;
            } else if (opcode == 0x15) {
                if (matrix_mode == 0 || matrix_mode == 1)
                    position_matrix = identity_matrix();
                if (matrix_mode == 0 || matrix_mode == 2)
                    vector_matrix = identity_matrix();
            } else if (opcode >= 0x16 && opcode <= 0x1c) {
                Matrix operand = identity_matrix();
                const bool load = opcode == 0x16 || opcode == 0x17;
                if (opcode == 0x1b || opcode == 0x1c) {
                    if (opcode == 0x1b) {
                        operand[0] = fx32(words[0]);
                        operand[5] = fx32(words[1]);
                        operand[10] = fx32(words[2]);
                    } else {
                        operand[12] = fx32(words[0]);
                        operand[13] = fx32(words[1]);
                        operand[14] = fx32(words[2]);
                    }
                } else {
                    const std::size_t dimension = opcode == 0x16 || opcode == 0x18 ? 4U : 3U;
                    for (std::size_t index = 0; index < parameter_count; ++index) {
                        const std::size_t column = index / dimension;
                        const std::size_t row = index % dimension;
                        operand[column * 4U + row] = fx32(words[index]);
                    }
                }
                if (matrix_mode == 0 || matrix_mode == 1) {
                    if (load)
                        position_matrix = operand;
                    else
                        position_matrix = multiply_matrix(position_matrix, operand);
                }
                if (matrix_mode == 0 || matrix_mode == 2) {
                    Matrix direction = operand;
                    direction[3] = 0;
                    direction[7] = 0;
                    direction[11] = 0;
                    direction[12] = 0;
                    direction[13] = 0;
                    direction[14] = 0;
                    direction[15] = 1;
                    if (load)
                        vector_matrix = direction;
                    else
                        vector_matrix = multiply_matrix(vector_matrix, direction);
                }
            } else if (opcode >= 0x23 && opcode <= 0x28) {
                if (!inside_primitive)
                    return malformed("GX_VERTEX_OUTSIDE_PRIMITIVE");
                // Partial vertex commands reuse the persistent position
                // components, exactly as the hardware (and the retired
                // decoder) does.
                if (opcode == 0x23) {
                    current_position = {fx12(static_cast<std::uint16_t>(words[0])),
                                        fx12(static_cast<std::uint16_t>(words[0] >> 16U)),
                                        fx12(static_cast<std::uint16_t>(words[1]))};
                } else if (opcode == 0x24) {
                    current_position = {static_cast<float>(signed10(words[0])) / 64.0F,
                                        static_cast<float>(signed10(words[0] >> 10U)) / 64.0F,
                                        static_cast<float>(signed10(words[0] >> 20U)) / 64.0F};
                } else if (opcode == 0x25) {
                    current_position[0] = fx12(static_cast<std::uint16_t>(words[0]));
                    current_position[1] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
                } else if (opcode == 0x26) {
                    current_position[0] = fx12(static_cast<std::uint16_t>(words[0]));
                    current_position[2] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
                } else if (opcode == 0x27) {
                    current_position[1] = fx12(static_cast<std::uint16_t>(words[0]));
                    current_position[2] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
                } else {
                    current_position[0] += static_cast<float>(signed10(words[0])) / 4096.0F;
                    current_position[1] += static_cast<float>(signed10(words[0] >> 10U)) / 4096.0F;
                    current_position[2] += static_cast<float>(signed10(words[0] >> 20U)) / 4096.0F;
                }
                Vertex vertex{current_position, texture_coordinate,
                              normal,           {color[0], color[1], color[2], 255},
                              color_source,     color_source_explicit};
                const auto source_position = vertex.position;
                vertex.position = {
                    position_matrix[0] * source_position[0] +
                        position_matrix[4] * source_position[1] +
                        position_matrix[8] * source_position[2] + position_matrix[12],
                    position_matrix[1] * source_position[0] +
                        position_matrix[5] * source_position[1] +
                        position_matrix[9] * source_position[2] + position_matrix[13],
                    position_matrix[2] * source_position[0] +
                        position_matrix[6] * source_position[1] +
                        position_matrix[10] * source_position[2] + position_matrix[14],
                };
                const auto source_normal = vertex.normal;
                vertex.normal = {
                    vector_matrix[0] * source_normal[0] + vector_matrix[4] * source_normal[1] +
                        vector_matrix[8] * source_normal[2],
                    vector_matrix[1] * source_normal[0] + vector_matrix[5] * source_normal[1] +
                        vector_matrix[9] * source_normal[2],
                    vector_matrix[2] * source_normal[0] + vector_matrix[6] * source_normal[1] +
                        vector_matrix[10] * source_normal[2],
                };
                const auto index = static_cast<std::uint32_t>(geometry.vertices.size());
                geometry.vertices.push_back(vertex);
                primitive_vertices.push_back(index);
                for (std::size_t axis = 0; axis < 3; ++axis) {
                    minimum[axis] = std::min(minimum[axis], vertex.position[axis]);
                    maximum[axis] = std::max(maximum[axis], vertex.position[axis]);
                }
                const std::size_t count = primitive_vertices.size();
                if (primitive == 0 && count % 3U == 0U)
                    emit_triangle(primitive_vertices[count - 3U], primitive_vertices[count - 2U],
                                  primitive_vertices[count - 1U]);
                else if (primitive == 1 && count % 4U == 0U) {
                    emit_triangle(primitive_vertices[count - 4U], primitive_vertices[count - 3U],
                                  primitive_vertices[count - 2U]);
                    emit_triangle(primitive_vertices[count - 4U], primitive_vertices[count - 2U],
                                  primitive_vertices[count - 1U]);
                } else if (primitive == 2 && count >= 3U) {
                    if (count % 2U == 1U)
                        emit_triangle(primitive_vertices[count - 3U],
                                      primitive_vertices[count - 2U],
                                      primitive_vertices[count - 1U]);
                    else
                        emit_triangle(primitive_vertices[count - 2U],
                                      primitive_vertices[count - 3U],
                                      primitive_vertices[count - 1U]);
                } else if (primitive == 3 && count >= 4U && count % 2U == 0U) {
                    const auto base = primitive_vertices[count - 4U];
                    emit_triangle(base, primitive_vertices[count - 3U],
                                  primitive_vertices[count - 1U]);
                    emit_triangle(base, primitive_vertices[count - 1U],
                                  primitive_vertices[count - 2U]);
                }
            } else if (opcode == 0x41) {
                inside_primitive = false;
            }
        }
        position = parameter_offset;
    }
    if (geometry.vertices.empty())
        geometry.bounds = {0.0F, 0.0F, 0.0F, 0.0F, 0.0F, 0.0F};
    else
        geometry.bounds = {minimum[0], minimum[1], minimum[2], maximum[0], maximum[1], maximum[2]};
    return Result<Geometry>::success(std::move(geometry));
}

Result<std::vector<DynamicSegment>> decode_dynamic_display_list(std::span<const std::byte> source) {
    const codec::Reader reader(source);
    const auto fail = [](const char* context) {
        return Result<std::vector<DynamicSegment>>::failure(
            Error{ErrorCode::invalid_input, context});
    };
    std::vector<DynamicSegment> segments;
    DynamicSegment current{std::nullopt, {}, {}};
    std::vector<std::uint32_t> run;
    std::vector<std::optional<std::uint8_t>> run_sources;
    std::optional<std::uint8_t> position_source;
    std::array<float, 2> texture_coordinate{};
    std::array<float, 3> normal{0.0F, 1.0F, 0.0F};
    std::array<float, 3> current_position{};
    std::array<std::uint8_t, 3> color{255, 255, 255};
    std::uint8_t color_source = 0;
    bool color_source_explicit = false;
    bool in_primitive = false;
    std::uint8_t primitive = 0;
    std::uint8_t mtx_mode = 2;
    Matrix position_matrix_dyn = identity_matrix();
    Matrix direction_matrix_dyn = identity_matrix();
    struct DynamicPush final {
        Matrix position;
        Matrix direction;
        std::optional<std::uint8_t> source;
    };
    std::array<DynamicPush, 32> push_stack{};
    std::size_t push_depth = 0;
    bool run_split = false;
    std::size_t run_parity = 0;
    std::size_t position = 0;

    const auto append_segment = [&]() {
        if (!current.geometry.indices.empty()) {
            if (current.geometry.vertices.empty()) {
                current.geometry.bounds = {0.0F, 0.0F, 0.0F, 0.0F, 0.0F, 0.0F};
            } else {
                auto minimum = current.geometry.vertices.front().position;
                auto maximum = current.geometry.vertices.front().position;
                for (const Vertex& vertex : current.geometry.vertices)
                    for (std::size_t axis = 0; axis < 3; ++axis) {
                        minimum[axis] = std::min(minimum[axis], vertex.position[axis]);
                        maximum[axis] = std::max(maximum[axis], vertex.position[axis]);
                    }
                current.geometry.bounds = {minimum[0], minimum[1], minimum[2],
                                           maximum[0], maximum[1], maximum[2]};
            }
            segments.push_back(std::move(current));
        }
        current = DynamicSegment{position_source, {}, {}};
    };
    const auto touches_position = [&]() { return mtx_mode == 1U || mtx_mode == 2U; };
    const auto touches_direction = [&]() { return mtx_mode == 2U; };
    const auto dynamic_boundary =
        [&](std::optional<std::uint8_t> new_source) -> Result<std::monostate> {
        const std::size_t trailing = primitive == 0U ? run.size() % 3U : run.size() % 4U;
        std::size_t carried = 0;
        if (in_primitive) {
            if (primitive == 0U || primitive == 1U)
                carried = trailing;
            else if (primitive == 2U)
                carried = run.size() < 3U ? run.size() : 2U;
            else
                carried = run.size() < 4U ? run.size() : (run.size() % 2U == 0U ? 2U : 3U);
            if (run.size() == 0U)
                carried = 0;
            run_split = true;
        }
        if (carried > current.geometry.vertices.size())
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "GX_DYNAMIC_CARRY_OUT_OF_BOUNDS"});
        if (carried != 0U) {
            std::vector<Vertex> leading;
            std::vector<std::optional<std::uint8_t>> sources;
            leading.reserve(carried);
            sources.reserve(carried);
            for (std::size_t index = run.size() - carried; index < run.size(); ++index) {
                leading.push_back(current.geometry.vertices[run[index]]);
                sources.push_back(run_sources[index]);
            }
            append_segment();
            current.restore_slot = new_source;
            current.geometry.vertices = std::move(leading);
            current.straddle_sources = std::move(sources);
            run_parity += run.size() - carried;
            run.resize(carried);
            run_sources.resize(carried);
            for (std::size_t index = 0; index < carried; ++index)
                run[index] = static_cast<std::uint32_t>(index);
        } else {
            run_parity += run.size();
            append_segment();
            current.restore_slot = new_source;
            run.clear();
            run_sources.clear();
        }
        position_source = new_source;
        position_matrix_dyn = identity_matrix();
        direction_matrix_dyn = identity_matrix();
        return Result<std::monostate>::success();
    };
    const auto dynamic_guard = [&]() -> Result<std::monostate> {
        if (mtx_mode == 1U)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "GX_DYNAMIC_POSITION_ONLY_MATRIX_OP_UNSUPPORTED"});
        return Result<std::monostate>::success();
    };

    while (position < source.size()) {
        const auto opcode_bytes = reader.bytes(position, 4);
        if (!opcode_bytes)
            return fail("GX_OPCODE_GROUP_OUT_OF_BOUNDS");
        std::size_t parameter_offset = position + 4U;
        for (std::size_t slot = 0; slot < 4U; ++slot) {
            const std::uint8_t opcode = std::to_integer<std::uint8_t>(opcode_bytes.value()[slot]);
            std::size_t parameter_count = 0;
            switch (opcode) {
            case 0x00:
            case 0x41:
            case 0x11:
            case 0x15:
                break;
            case 0x10:
            case 0x12:
            case 0x13:
                parameter_count = 1;
                break;
            case 0x16:
            case 0x18:
                parameter_count = 16;
                break;
            case 0x17:
            case 0x19:
                parameter_count = 12;
                break;
            case 0x1a:
                parameter_count = 9;
                break;
            case 0x1b:
            case 0x1c:
                parameter_count = 3;
                break;
            case 0x14:
            case 0x40:
            case 0x20:
            case 0x21:
            case 0x22:
            case 0x24:
            case 0x25:
            case 0x26:
            case 0x27:
            case 0x28:
            case 0x29:
            case 0x2a:
            case 0x2b:
            case 0x30:
            case 0x31:
            case 0x32:
            case 0x33:
                parameter_count = 1;
                break;
            case 0x34:
                parameter_count = 32;
                break;
            case 0x23:
                parameter_count = 2;
                break;
            default:
                return fail("GX_DYNAMIC_OPCODE_UNSUPPORTED");
            }
            std::array<std::uint32_t, 32> words{};
            for (std::size_t index = 0; index < parameter_count; ++index) {
                const auto value = reader.u32le(parameter_offset + index * 4U);
                if (!value)
                    return fail("GX_DYNAMIC_PARAMETER_OUT_OF_BOUNDS");
                words[index] = value.value();
            }
            parameter_offset += parameter_count * 4U;

            if (opcode == 0x40) {
                if (words[0] > 3U || in_primitive)
                    return fail("GX_DYNAMIC_PRIMITIVE_UNSUPPORTED");
                in_primitive = true;
                primitive = static_cast<std::uint8_t>(words[0]);
                run_split = false;
                run_parity = 0;
                run.clear();
                run_sources.clear();
            } else if (opcode == 0x21) {
                normal = {static_cast<float>(signed10(words[0])) / 512.0F,
                          static_cast<float>(signed10(words[0] >> 10U)) / 512.0F,
                          static_cast<float>(signed10(words[0] >> 20U)) / 512.0F};
                color_source = 1;
                color_source_explicit = true;
            } else if (opcode == 0x22) {
                texture_coordinate = {static_cast<float>(signed16(words[0])) / 16.0F,
                                      static_cast<float>(signed16(words[0] >> 16U)) / 16.0F};
            } else if (opcode == 0x20) {
                const std::uint32_t packed = words[0];
                color = {rgb5(packed & 0x1fU), rgb5((packed >> 5U) & 0x1fU),
                         rgb5((packed >> 10U) & 0x1fU)};
                color_source = 0;
                color_source_explicit = true;
            } else if (opcode >= 0x23 && opcode <= 0x28) {
                if (!in_primitive)
                    return fail("GX_VERTEX_OUTSIDE_PRIMITIVE");
                if (opcode == 0x23) {
                    current_position = {fx12(static_cast<std::uint16_t>(words[0])),
                                        fx12(static_cast<std::uint16_t>(words[0] >> 16U)),
                                        fx12(static_cast<std::uint16_t>(words[1]))};
                } else if (opcode == 0x24) {
                    current_position = {static_cast<float>(signed10(words[0])) / 64.0F,
                                        static_cast<float>(signed10(words[0] >> 10U)) / 64.0F,
                                        static_cast<float>(signed10(words[0] >> 20U)) / 64.0F};
                } else if (opcode == 0x25) {
                    current_position[0] = fx12(static_cast<std::uint16_t>(words[0]));
                    current_position[1] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
                } else if (opcode == 0x26) {
                    current_position[0] = fx12(static_cast<std::uint16_t>(words[0]));
                    current_position[2] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
                } else if (opcode == 0x27) {
                    current_position[1] = fx12(static_cast<std::uint16_t>(words[0]));
                    current_position[2] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
                } else {
                    current_position[0] += static_cast<float>(signed10(words[0])) / 4096.0F;
                    current_position[1] += static_cast<float>(signed10(words[0] >> 10U)) / 4096.0F;
                    current_position[2] += static_cast<float>(signed10(words[0] >> 20U)) / 4096.0F;
                }
                const std::array<float, 3> world_position{
                    position_matrix_dyn[0] * current_position[0] +
                        position_matrix_dyn[4] * current_position[1] +
                        position_matrix_dyn[8] * current_position[2] + position_matrix_dyn[12],
                    position_matrix_dyn[1] * current_position[0] +
                        position_matrix_dyn[5] * current_position[1] +
                        position_matrix_dyn[9] * current_position[2] + position_matrix_dyn[13],
                    position_matrix_dyn[2] * current_position[0] +
                        position_matrix_dyn[6] * current_position[1] +
                        position_matrix_dyn[10] * current_position[2] + position_matrix_dyn[14]};
                const std::array<float, 3> world_normal{
                    direction_matrix_dyn[0] * normal[0] + direction_matrix_dyn[4] * normal[1] +
                        direction_matrix_dyn[8] * normal[2],
                    direction_matrix_dyn[1] * normal[0] + direction_matrix_dyn[5] * normal[1] +
                        direction_matrix_dyn[9] * normal[2],
                    direction_matrix_dyn[2] * normal[0] + direction_matrix_dyn[6] * normal[1] +
                        direction_matrix_dyn[10] * normal[2]};
                Vertex vertex{world_position, texture_coordinate,
                              world_normal,   {color[0], color[1], color[2], 255},
                              color_source,   color_source_explicit};
                const auto index = static_cast<std::uint32_t>(current.geometry.vertices.size());
                current.geometry.vertices.push_back(vertex);
                run.push_back(index);
                run_sources.push_back(position_source);
                if (primitive == 0U && run.size() % 3U == 0U) {
                    current.geometry.indices.insert(current.geometry.indices.end(), run.end() - 3,
                                                    run.end());
                } else if (primitive == 1U && run.size() % 4U == 0U) {
                    const auto a = run[run.size() - 4U];
                    const auto b = run[run.size() - 3U];
                    const auto c = run[run.size() - 2U];
                    const auto d = run[run.size() - 1U];
                    current.geometry.indices.insert(current.geometry.indices.end(),
                                                    {a, b, c, a, c, d});
                } else if (primitive == 2U && run.size() >= 3U) {
                    const auto a = run[run.size() - 3U];
                    const auto b = run[run.size() - 2U];
                    const auto c = run[run.size() - 1U];
                    if ((run.size() + run_parity) % 2U == 1U)
                        current.geometry.indices.insert(current.geometry.indices.end(), {a, b, c});
                    else
                        current.geometry.indices.insert(current.geometry.indices.end(), {b, a, c});
                } else if (primitive == 3U && run.size() >= 4U && run.size() % 2U == 0U) {
                    const auto base = run[run.size() - 4U];
                    current.geometry.indices.insert(current.geometry.indices.end(),
                                                    {base, run[run.size() - 3U],
                                                     run[run.size() - 1U], base,
                                                     run[run.size() - 1U], run[run.size() - 2U]});
                }
            } else if (opcode == 0x10) {
                mtx_mode = static_cast<std::uint8_t>(words[0] % 4U);
                if (mtx_mode == 0U)
                    return fail("GX_PROJECTION_MATRIX_MODE_UNSUPPORTED");
            } else if (opcode == 0x11) {
                if (auto guarded = dynamic_guard(); !guarded)
                    return fail(guarded.error().context.c_str());
                if (push_depth >= 32U)
                    return fail("GX_MATRIX_STACK_OVERFLOW");
                push_stack[push_depth] = {position_matrix_dyn, direction_matrix_dyn,
                                          position_source};
                push_depth += 1U;
            } else if (opcode == 0x12) {
                if (push_depth > 0U) {
                    if (auto guarded = dynamic_guard(); !guarded)
                        return fail(guarded.error().context.c_str());
                    push_depth -= 1U;
                    const DynamicPush popped = push_stack[push_depth];
                    if (popped.source != position_source) {
                        if (auto split = dynamic_boundary(popped.source); !split)
                            return fail(split.error().context.c_str());
                    }
                    position_matrix_dyn = popped.position;
                    direction_matrix_dyn = popped.direction;
                }
            } else if (opcode == 0x13) {
                return fail("GX_DYNAMIC_STORE_UNSUPPORTED");
            } else if (opcode >= 0x15 && opcode <= 0x1c) {
                if (auto guarded = dynamic_guard(); !guarded)
                    return fail(guarded.error().context.c_str());
                Matrix operand = identity_matrix();
                const bool load = opcode == 0x15 || opcode == 0x16 || opcode == 0x17;
                if (opcode == 0x15) {
                    // identity operand already
                } else if (opcode == 0x1b) {
                    operand[0] = fx32(words[0]);
                    operand[5] = fx32(words[1]);
                    operand[10] = fx32(words[2]);
                } else if (opcode == 0x1c) {
                    operand[12] = fx32(words[0]);
                    operand[13] = fx32(words[1]);
                    operand[14] = fx32(words[2]);
                } else {
                    const std::size_t dimension = opcode == 0x16 || opcode == 0x18 ? 4U : 3U;
                    const std::size_t count = parameter_count;
                    for (std::size_t index = 0; index < count; ++index) {
                        const std::size_t column = index / dimension;
                        const std::size_t row = index % dimension;
                        operand[column * 4U + row] = fx32(words[index]);
                    }
                    if (opcode == 0x1a)
                        operand[15] = 1.0F;
                }
                if (touches_position()) {
                    position_matrix_dyn =
                        load ? operand : multiply_matrix(position_matrix_dyn, operand);
                }
                if (touches_direction()) {
                    Matrix direction = operand;
                    direction[3] = 0;
                    direction[7] = 0;
                    direction[11] = 0;
                    direction[12] = 0;
                    direction[13] = 0;
                    direction[14] = 0;
                    direction[15] = 1;
                    direction_matrix_dyn =
                        load ? direction : multiply_matrix(direction_matrix_dyn, direction);
                }
            } else if (opcode == 0x14) {
                const std::uint8_t restore_slot = static_cast<std::uint8_t>(words[0] & 31U);
                if (touches_position()) {
                    if (auto guarded = dynamic_guard(); !guarded)
                        return fail(guarded.error().context.c_str());
                    if (auto split = dynamic_boundary(std::optional<std::uint8_t>(restore_slot));
                        !split)
                        return fail(split.error().context.c_str());
                }
            } else if (opcode == 0x41) {
                // Strip and quad-strip tails are dropped at END (the
                // hardware discards incomplete primitives); triangle and
                // quad lists keep their strict completeness checks.
                const bool incomplete = !in_primitive ||
                                        (primitive == 0U && run.size() % 3U != 0U && !run_split) ||
                                        (primitive == 1U && run.size() % 4U != 0U && !run_split);
                if (incomplete)
                    return fail("GX_DYNAMIC_INCOMPLETE_TRIANGLE_LIST");
                run_split = false;
                in_primitive = false;
                run.clear();
                run_sources.clear();
            }
        }
        position = parameter_offset;
    }
    if (in_primitive)
        return fail("GX_DYNAMIC_UNTERMINATED_PRIMITIVE");
    append_segment();
    return Result<std::vector<DynamicSegment>>::success(std::move(segments));
}

namespace {

Result<DecodedTexturePixels> texture_failure(std::string_view message) {
    return Result<DecodedTexturePixels>::failure(
        Error{ErrorCode::invalid_input, std::string(message)});
}

// Row-major straight-alpha RGBA8 decode of one Nitro texture image
// for the indexed and direct-color formats the particle compiler
// stages. The compressed format needs index data the SPL texture
// blocks do not carry and fails.
constexpr std::uint32_t texture_dimension_limit = 1024U;

} // namespace

Result<DecodedTexturePixels> decode_texture_pixels(std::uint8_t format, std::uint32_t width,
                                                   std::uint32_t height,
                                                   std::span<const std::byte> texels,
                                                   std::span<const std::byte> palette,
                                                   bool color0_transparent) {
    if (format != 1U && format != 2U && format != 3U && format != 4U && format != 6U &&
        format != 7U)
        return texture_failure("SPL texture has an unsupported texel format");
    if (width == 0U || width > texture_dimension_limit || height == 0U ||
        height > texture_dimension_limit)
        return texture_failure("texture dimensions must be positive integers");
    const std::uint64_t pixel_count = static_cast<std::uint64_t>(width) * height;
    std::uint64_t expected_texels = 0;
    if (format == 1U || format == 4U || format == 6U)
        expected_texels = pixel_count;
    else if (format == 2U)
        expected_texels = (pixel_count + 3U) / 4U;
    else if (format == 3U)
        expected_texels = (pixel_count + 1U) / 2U;
    else
        expected_texels = pixel_count * 2U;
    if (texels.size() != expected_texels)
        return texture_failure("texel data has an unexpected length");
    std::uint32_t palette_count = 0;
    if (format != 7U) {
        for (std::size_t pixel = 0; pixel < static_cast<std::size_t>(pixel_count); ++pixel) {
            std::uint32_t index = 0;
            if (format == 1U) {
                index =
                    static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texels[pixel])) % 32U;
            } else if (format == 2U) {
                index = (static_cast<std::uint32_t>(
                             std::to_integer<std::uint8_t>(texels[pixel / 4U])) >>
                         ((pixel % 4U) * 2U)) &
                        3U;
            } else if (format == 3U) {
                index = (static_cast<std::uint32_t>(
                             std::to_integer<std::uint8_t>(texels[pixel / 2U])) >>
                         ((pixel % 2U) * 4U)) &
                        15U;
            } else if (format == 4U) {
                index = static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texels[pixel]));
            } else {
                index =
                    static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texels[pixel])) % 8U;
            }
            if (index + 1U > palette_count)
                palette_count = index + 1U;
        }
        if (palette.size() / 2U < palette_count)
            return texture_failure("palette data is shorter than the texel references");
    }
    std::vector<std::array<std::uint8_t, 3>> palette_colors;
    palette_colors.reserve(palette_count);
    for (std::uint32_t index = 0; index < palette_count; ++index) {
        const std::uint16_t word =
            static_cast<std::uint16_t>(
                std::to_integer<std::uint8_t>(palette[static_cast<std::size_t>(index) * 2U])) |
            static_cast<std::uint16_t>(static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(
                                           palette[static_cast<std::size_t>(index) * 2U + 1U]))
                                       << 8U);
        palette_colors.push_back(
            {rgb5(word & 31U), rgb5((word >> 5U) & 31U), rgb5((word >> 10U) & 31U)});
    }
    DecodedTexturePixels decoded{width, height, {}, false, false, false};
    decoded.rgba.resize(static_cast<std::size_t>(pixel_count) * 4U);
    for (std::size_t pixel = 0; pixel < static_cast<std::size_t>(pixel_count); ++pixel) {
        std::array<std::uint8_t, 4> rgba{0, 0, 0, 255};
        if (format == 7U) {
            const std::size_t at = static_cast<std::size_t>(pixel) * 2U;
            const std::uint16_t word =
                static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(texels[at])) |
                static_cast<std::uint16_t>(
                    static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(texels[at + 1U]))
                    << 8U);
            rgba = {rgb5(word & 31U), rgb5((word >> 5U) & 31U), rgb5((word >> 10U) & 31U),
                    static_cast<std::uint8_t>((word & 0x8000U) != 0U ? 255U : 0U)};
        } else {
            std::uint32_t index = 0;
            std::uint8_t alpha = 255;
            if (format == 1U) {
                const std::uint8_t value = std::to_integer<std::uint8_t>(texels[pixel]);
                index = value % 32U;
                alpha = static_cast<std::uint8_t>(
                    (static_cast<std::uint32_t>(value / 32U) * 255U + 3U) / 7U);
            } else if (format == 2U) {
                index = (static_cast<std::uint32_t>(
                             std::to_integer<std::uint8_t>(texels[pixel / 4U])) >>
                         ((pixel % 4U) * 2U)) &
                        3U;
            } else if (format == 3U) {
                index = (static_cast<std::uint32_t>(
                             std::to_integer<std::uint8_t>(texels[pixel / 2U])) >>
                         ((pixel % 2U) * 4U)) &
                        15U;
            } else if (format == 4U) {
                index = static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texels[pixel]));
            } else {
                const std::uint8_t value = std::to_integer<std::uint8_t>(texels[pixel]);
                index = value % 8U;
                alpha = static_cast<std::uint8_t>(
                    (static_cast<std::uint32_t>(value / 8U) * 255U + 15U) / 31U);
            }
            const auto& color = palette_colors[index];
            rgba = {color[0], color[1], color[2], alpha};
            if (format == 2U || format == 3U || format == 4U)
                rgba[3] = static_cast<std::uint8_t>(color0_transparent && index == 0U ? 0U : 255U);
        }
        const std::size_t at = static_cast<std::size_t>(pixel) * 4U;
        decoded.rgba[at] = rgba[0];
        decoded.rgba[at + 1U] = rgba[1];
        decoded.rgba[at + 2U] = rgba[2];
        decoded.rgba[at + 3U] = rgba[3];
        if (rgba[3] == 0U)
            decoded.has_zero_alpha = true;
        else if (rgba[3] == 255U)
            decoded.has_opaque_alpha = true;
        else
            decoded.has_partial_alpha = true;
    }
    return Result<DecodedTexturePixels>::success(std::move(decoded));
}

} // namespace portemon::runtime::nitro::gx
