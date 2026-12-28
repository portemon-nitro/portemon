// Checked Nitro GX display-list decoding for model geometry.
#include "runtime/src/nitro/gx/gx.hpp"

#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <optional>
#include <string>
#include <string_view>

namespace portemon::runtime::nitro::gx {
namespace {

double fx12(std::uint16_t value) {
    const std::int32_t signed_value =
        value <= 0x7fffU ? value : static_cast<std::int32_t>(value) - 0x10000;
    return static_cast<double>(signed_value) / 4096.0;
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

} // namespace

std::array<std::uint8_t, 3> rgb555_to_rgb888(std::uint16_t word) {
    return {rgb5(word & 0x1fU), rgb5((word >> 5U) & 0x1fU), rgb5((word >> 10U) & 0x1fU)};
}

namespace {

std::int32_t signed16(std::uint32_t value) {
    const std::int32_t component = static_cast<std::int32_t>(value & 0xffffU);
    return component >= 0x8000 ? component - 0x10000 : component;
}

Matrix identity_matrix() { return {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}; }

// The linear part of a position matrix: the matrix that transforms normals.
Matrix linear_part(const Matrix& matrix) {
    return {matrix[0], matrix[1], matrix[2],  0, matrix[4], matrix[5], matrix[6], 0,
            matrix[8], matrix[9], matrix[10], 0, 0,         0,         0,         1};
}

Matrix multiply_matrix(const Matrix& left, const Matrix& right) {
    Matrix result{};
    for (std::size_t column = 0; column < 4; ++column)
        for (std::size_t row = 0; row < 4; ++row)
            for (std::size_t inner = 0; inner < 4; ++inner)
                result[column * 4U + row] += left[inner * 4U + row] * right[column * 4U + inner];
    return result;
}

double fx32(std::uint32_t value) {
    const std::int32_t signed_value =
        value <= 0x7fffffffU
            ? static_cast<std::int32_t>(value)
            : static_cast<std::int32_t>(static_cast<std::int64_t>(value) - 0x100000000LL);
    return static_cast<double>(signed_value) / 4096.0;
}

} // namespace

namespace {

// One GX display-list state machine for both the static Geometry
// projection and the dynamic segmented projection. The segment
// handling (restore-slot boundaries, run/source carry-over and
// segment publication) is the only difference between the paths;
// the static path additionally rejects matrix-mode and restore
// commands, whose slot/projection state is owned by the surrounding
// SBC stream rather than by a single display list.
struct DisplayListDecoder final {
    struct PushFrame final {
        Matrix position;
        Matrix direction;
        std::optional<std::uint8_t> source;
    };

    DisplayListDecoder(std::span<const std::byte> source, bool dynamic, const DecodeStart& start)
        : source_(source), normal_(start.state.normal), position_matrix_(start.matrix),
          vector_matrix_(linear_part(start.matrix)), dynamic_(dynamic),
          color_source_(start.state.color_source), color_(start.state.color) {
        if (dynamic_)
            mtx_mode_ = 2;
    }

    [[nodiscard]] EngineState engine_state() const {
        return EngineState{color_, normal_, color_source_};
    }

    std::optional<Error> run() {
        while (group_offset_ < source_.size()) {
            const auto opcode_bytes = reader_.bytes(group_offset_, 4);
            if (!opcode_bytes)
                return make_error("GX_OPCODE_GROUP_OUT_OF_BOUNDS");
            std::size_t parameter_offset = group_offset_ + 4U;
            for (std::size_t slot = 0; slot < 4U; ++slot) {
                const std::uint8_t opcode =
                    std::to_integer<std::uint8_t>(opcode_bytes.value()[slot]);
                const auto parameter_count = parameter_count_for(opcode);
                if (!parameter_count)
                    return make_error(dynamic_ ? "GX_DYNAMIC_OPCODE_UNSUPPORTED"
                                               : "GX_UNKNOWN_OR_UNSUPPORTED_OPCODE");
                if (auto failed = step(opcode, parameter_offset, *parameter_count))
                    return failed;
                parameter_offset += *parameter_count * 4U;
            }
            group_offset_ = parameter_offset;
        }
        if (dynamic_ && inside_primitive_)
            return make_error("GX_DYNAMIC_UNTERMINATED_PRIMITIVE");
        return std::nullopt;
    }

    Geometry finish_static() {
        if (geometry_.vertices.empty()) {
            geometry_.bounds = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
        } else {
            auto minimum = geometry_.vertices.front().position;
            auto maximum = geometry_.vertices.front().position;
            for (const Vertex& vertex : geometry_.vertices)
                for (std::size_t axis = 0; axis < 3; ++axis) {
                    minimum[axis] = std::min(minimum[axis], vertex.position[axis]);
                    maximum[axis] = std::max(maximum[axis], vertex.position[axis]);
                }
            geometry_.bounds = {minimum[0], minimum[1], minimum[2],
                                maximum[0], maximum[1], maximum[2]};
        }
        return std::move(geometry_);
    }

    std::vector<DynamicSegment> finish_dynamic() {
        append_segment();
        return std::move(segments_);
    }

  private:
    static std::optional<std::size_t> parameter_count_for(std::uint8_t opcode) {
        switch (opcode) {
        case 0x00: // NOP
        case 0x41: // END_VTXS
        case 0x11: // MTX_PUSH
        case 0x15: // MTX_IDENTITY
            return 0;
        case 0x10: // MTX_MODE
        case 0x12: // MTX_POP
        case 0x13: // MTX_STORE
        case 0x14: // MTX_RESTORE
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
            return 1;
        case 0x16: // MTX_LOAD_4x4
        case 0x18: // MTX_MULT_4x4
            return 16;
        case 0x17: // MTX_LOAD_4x3
        case 0x19: // MTX_MULT_4x3
            return 12;
        case 0x1a: // MTX_MULT_3x3
            return 9;
        case 0x1b: // MTX_SCALE
        case 0x1c: // MTX_TRANS
            return 3;
        case 0x34: // SHININESS (lighting state only)
            return 32;
        case 0x23: // VTX_16
            return 2;
        default:
            return std::nullopt;
        }
    }

    static Error make_error(std::string_view context) {
        return Error{ErrorCode::invalid_input, std::string(context)};
    }

    [[nodiscard]] Error parameter_error() const {
        return make_error(dynamic_ ? "GX_DYNAMIC_PARAMETER_OUT_OF_BOUNDS"
                                   : "GX_COMMAND_PARAMETERS_OUT_OF_BOUNDS");
    }

    std::optional<Error> step(std::uint8_t opcode, std::size_t parameter_offset,
                              std::size_t parameter_count) {
        if (!reader_.bytes(parameter_offset, parameter_count * 4U))
            return parameter_error();
        std::array<std::uint32_t, 32> words{};
        for (std::size_t index = 0; index < parameter_count; ++index) {
            const auto word = reader_.u32le(parameter_offset + index * 4U);
            if (!word)
                return parameter_error();
            words[index] = word.value();
        }
        if (opcode == 0x40)
            return handle_begin(words[0]);
        if (opcode == 0x41)
            return handle_end();
        if (opcode == 0x20) {
            const auto rgb = rgb555_to_rgb888(static_cast<std::uint16_t>(words[0]));
            color_ = {rgb[0], rgb[1], rgb[2]};
            color_source_ = 0;
            return std::nullopt;
        }
        if (opcode == 0x21) {
            normal_ = {static_cast<double>(signed10(words[0])) / 512.0,
                       static_cast<double>(signed10(words[0] >> 10U)) / 512.0,
                       static_cast<double>(signed10(words[0] >> 20U)) / 512.0};
            color_source_ = 1;
            return std::nullopt;
        }
        if (opcode == 0x22) {
            texture_coordinate_ = {static_cast<double>(signed16(words[0])) / 16.0,
                                   static_cast<double>(signed16(words[0] >> 16U)) / 16.0};
            return std::nullopt;
        }
        if (opcode == 0x10)
            return handle_mode(words[0]);
        if (opcode == 0x11)
            return handle_push();
        if (opcode == 0x12)
            return handle_pop(words[0]);
        if (opcode == 0x13)
            return handle_store(words[0]);
        if (opcode == 0x14)
            return handle_restore(words[0]);
        if (opcode >= 0x15 && opcode <= 0x1c)
            return handle_matrix(opcode, words, parameter_count);
        if (opcode >= 0x23 && opcode <= 0x28)
            return handle_vertex(opcode, words);
        return std::nullopt;
    }

    std::optional<Error> handle_begin(std::uint32_t primitive_word) {
        if (primitive_word > 3U || (dynamic_ && inside_primitive_))
            return make_error(dynamic_ ? "GX_DYNAMIC_PRIMITIVE_UNSUPPORTED"
                                       : "GX_UNSUPPORTED_PRIMITIVE");
        primitive_ = static_cast<std::uint8_t>(primitive_word);
        inside_primitive_ = true;
        if (dynamic_) {
            run_split_ = false;
            run_parity_ = 0;
        }
        run_.clear();
        run_sources_.clear();
        return std::nullopt;
    }

    std::optional<Error> handle_end() {
        if (dynamic_) {
            // Strip and quad-strip tails are dropped at END (the
            // hardware discards incomplete primitives); triangle and
            // quad lists keep their strict completeness checks.
            const bool incomplete = !inside_primitive_ ||
                                    (primitive_ == 0U && run_.size() % 3U != 0U && !run_split_) ||
                                    (primitive_ == 1U && run_.size() % 4U != 0U && !run_split_);
            if (incomplete)
                return make_error("GX_DYNAMIC_INCOMPLETE_TRIANGLE_LIST");
            run_split_ = false;
            run_.clear();
            run_sources_.clear();
        }
        inside_primitive_ = false;
        return std::nullopt;
    }

    std::optional<Error> handle_mode(std::uint32_t mode_word) {
        if (!dynamic_)
            return make_error("GX_STATIC_MATRIX_MODE_UNSUPPORTED at offset " +
                              std::to_string(group_offset_));
        mtx_mode_ = static_cast<std::uint8_t>(mode_word % 4U);
        if (mtx_mode_ == 0U)
            return make_error("GX_PROJECTION_MATRIX_MODE_UNSUPPORTED");
        return std::nullopt;
    }

    [[nodiscard]] std::optional<Error> dynamic_guard() const {
        if (!dynamic_ || mtx_mode_ != 1U)
            return std::nullopt;
        return make_error("GX_DYNAMIC_POSITION_ONLY_MATRIX_OP_UNSUPPORTED");
    }

    std::optional<Error> handle_push() {
        if (auto guarded = dynamic_guard())
            return guarded;
        const std::size_t limit = dynamic_ ? 32U : 31U;
        if (stack_.size() >= limit)
            return make_error("GX_MATRIX_STACK_OVERFLOW");
        stack_.push_back(PushFrame{position_matrix_, vector_matrix_, position_source_});
        return std::nullopt;
    }

    std::optional<Error> handle_pop(std::uint32_t pop_word) {
        if (!dynamic_) {
            const std::int32_t pop_count = signed6(pop_word);
            const std::size_t count =
                static_cast<std::size_t>(pop_count < 0 ? -pop_count : pop_count);
            if (count == 0 || count > stack_.size())
                return make_error("GX_MATRIX_STACK_UNDERFLOW");
            position_matrix_ = stack_[stack_.size() - count].position;
            stack_.resize(stack_.size() - count);
            return std::nullopt;
        }
        if (stack_.empty())
            return std::nullopt;
        if (auto guarded = dynamic_guard())
            return guarded;
        const PushFrame popped = stack_.back();
        stack_.pop_back();
        if (popped.source != position_source_) {
            if (auto split = dynamic_boundary(popped.source))
                return split;
        }
        position_matrix_ = popped.position;
        vector_matrix_ = popped.direction;
        return std::nullopt;
    }

    std::optional<Error> handle_store(std::uint32_t store_word) {
        if (dynamic_)
            return make_error("GX_DYNAMIC_STORE_UNSUPPORTED");
        matrix_slots_[static_cast<std::uint8_t>(store_word & 0x1fU)] = position_matrix_;
        return std::nullopt;
    }

    [[nodiscard]] bool touches_position() const { return mtx_mode_ == 1U || mtx_mode_ == 2U; }

    std::optional<Error> handle_restore(std::uint32_t restore_word) {
        if (!dynamic_)
            return make_error("GX_STATIC_RESTORE_UNSUPPORTED at offset " +
                              std::to_string(group_offset_));
        const std::uint8_t restore_slot = static_cast<std::uint8_t>(restore_word & 31U);
        if (!touches_position())
            return std::nullopt;
        if (auto guarded = dynamic_guard())
            return guarded;
        return dynamic_boundary(std::optional<std::uint8_t>(restore_slot));
    }

    static Matrix matrix_operand(std::uint8_t opcode, const std::array<std::uint32_t, 32>& words,
                                 std::size_t parameter_count) {
        Matrix operand = identity_matrix();
        if (opcode == 0x1b) {
            operand[0] = fx32(words[0]);
            operand[5] = fx32(words[1]);
            operand[10] = fx32(words[2]);
        } else if (opcode == 0x1c) {
            operand[12] = fx32(words[0]);
            operand[13] = fx32(words[1]);
            operand[14] = fx32(words[2]);
        } else if (opcode != 0x15) {
            const std::size_t dimension = opcode == 0x16 || opcode == 0x18 ? 4U : 3U;
            for (std::size_t index = 0; index < parameter_count; ++index)
                operand[(index / dimension) * 4U + index % dimension] = fx32(words[index]);
        }
        return operand;
    }

    std::optional<Error> handle_matrix(std::uint8_t opcode,
                                       const std::array<std::uint32_t, 32>& words,
                                       std::size_t parameter_count) {
        if (auto guarded = dynamic_guard())
            return guarded;
        const bool load = opcode == 0x15 || opcode == 0x16 || opcode == 0x17;
        const Matrix operand = matrix_operand(opcode, words, parameter_count);
        const bool apply_position = !dynamic_ || touches_position();
        const bool apply_direction = !dynamic_ || mtx_mode_ == 2U;
        if (apply_position)
            position_matrix_ = load ? operand : multiply_matrix(position_matrix_, operand);
        if (apply_direction) {
            Matrix direction = operand;
            direction[3] = 0;
            direction[7] = 0;
            direction[11] = 0;
            direction[12] = 0;
            direction[13] = 0;
            direction[14] = 0;
            direction[15] = 1;
            vector_matrix_ = load ? direction : multiply_matrix(vector_matrix_, direction);
        }
        return std::nullopt;
    }

    void update_position(std::uint8_t opcode, const std::array<std::uint32_t, 32>& words) {
        // Partial vertex commands reuse the persistent position
        // components, exactly as the hardware does.
        if (opcode == 0x23) {
            current_position_ = {fx12(static_cast<std::uint16_t>(words[0])),
                                 fx12(static_cast<std::uint16_t>(words[0] >> 16U)),
                                 fx12(static_cast<std::uint16_t>(words[1]))};
        } else if (opcode == 0x24) {
            current_position_ = {static_cast<double>(signed10(words[0])) / 64.0,
                                 static_cast<double>(signed10(words[0] >> 10U)) / 64.0,
                                 static_cast<double>(signed10(words[0] >> 20U)) / 64.0};
        } else if (opcode == 0x25) {
            current_position_[0] = fx12(static_cast<std::uint16_t>(words[0]));
            current_position_[1] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
        } else if (opcode == 0x26) {
            current_position_[0] = fx12(static_cast<std::uint16_t>(words[0]));
            current_position_[2] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
        } else if (opcode == 0x27) {
            current_position_[1] = fx12(static_cast<std::uint16_t>(words[0]));
            current_position_[2] = fx12(static_cast<std::uint16_t>(words[0] >> 16U));
        } else {
            current_position_[0] += static_cast<double>(signed10(words[0])) / 4096.0;
            current_position_[1] += static_cast<double>(signed10(words[0] >> 10U)) / 4096.0;
            current_position_[2] += static_cast<double>(signed10(words[0] >> 20U)) / 4096.0;
        }
    }

    static std::array<double, 3> transform_point(const Matrix& matrix,
                                                 const std::array<double, 3>& point) {
        return {matrix[0] * point[0] + matrix[4] * point[1] + matrix[8] * point[2] + matrix[12],
                matrix[1] * point[0] + matrix[5] * point[1] + matrix[9] * point[2] + matrix[13],
                matrix[2] * point[0] + matrix[6] * point[1] + matrix[10] * point[2] + matrix[14]};
    }

    static std::array<double, 3> transform_vector(const Matrix& matrix,
                                                  const std::array<double, 3>& vector) {
        return {matrix[0] * vector[0] + matrix[4] * vector[1] + matrix[8] * vector[2],
                matrix[1] * vector[0] + matrix[5] * vector[1] + matrix[9] * vector[2],
                matrix[2] * vector[0] + matrix[6] * vector[1] + matrix[10] * vector[2]};
    }

    void emit_latest_triangle(std::uint32_t a, std::uint32_t b, std::uint32_t c) {
        geometry_.indices.push_back(a);
        geometry_.indices.push_back(b);
        geometry_.indices.push_back(c);
    }

    void emit_triangles() {
        const std::size_t count = run_.size();
        const auto vertex = [&](std::size_t back) { return run_[count - back]; };
        if (primitive_ == 0U && count % 3U == 0U) {
            emit_latest_triangle(vertex(3U), vertex(2U), vertex(1U));
        } else if (primitive_ == 1U && count % 4U == 0U) {
            emit_latest_triangle(vertex(4U), vertex(3U), vertex(2U));
            emit_latest_triangle(vertex(4U), vertex(2U), vertex(1U));
        } else if (primitive_ == 2U && count >= 3U) {
            if ((count + run_parity_) % 2U == 1U)
                emit_latest_triangle(vertex(3U), vertex(2U), vertex(1U));
            else
                emit_latest_triangle(vertex(2U), vertex(3U), vertex(1U));
        } else if (primitive_ == 3U && count >= 4U && count % 2U == 0U) {
            emit_latest_triangle(vertex(4U), vertex(3U), vertex(1U));
            emit_latest_triangle(vertex(4U), vertex(1U), vertex(2U));
        }
    }

    std::optional<Error> handle_vertex(std::uint8_t opcode,
                                       const std::array<std::uint32_t, 32>& words) {
        if (!inside_primitive_)
            return make_error("GX_VERTEX_OUTSIDE_PRIMITIVE");
        if (!color_source_)
            return make_error("GX_UNRESOLVED_VERTEX_COLOR_SOURCE");
        const std::uint8_t color_source = *color_source_;
        update_position(opcode, words);
        // The normal's direction carries the meaning; the engine lights it
        // downstream, so its magnitude is normalized away here.
        auto normal = transform_vector(vector_matrix_, normal_);
        const double length =
            std::sqrt(normal[0] * normal[0] + normal[1] * normal[1] + normal[2] * normal[2]);
        if (length > 0.0)
            normal = {normal[0] / length, normal[1] / length, normal[2] / length};
        Vertex vertex{transform_point(position_matrix_, current_position_),
                      texture_coordinate_,
                      normal,
                      {color_[0], color_[1], color_[2], 255},
                      color_source};
        run_.push_back(static_cast<std::uint32_t>(geometry_.vertices.size()));
        run_sources_.push_back(position_source_);
        geometry_.vertices.push_back(vertex);
        emit_triangles();
        return std::nullopt;
    }

    // A segment with vertices is published even when no primitive
    // completed in it: segment numbers count every vertex-bearing
    // segment, and consumers skip the ones without indices.
    void append_segment() {
        if (!geometry_.vertices.empty()) {
            auto minimum = geometry_.vertices.front().position;
            auto maximum = geometry_.vertices.front().position;
            for (const Vertex& vertex : geometry_.vertices)
                for (std::size_t axis = 0; axis < 3; ++axis) {
                    minimum[axis] = std::min(minimum[axis], vertex.position[axis]);
                    maximum[axis] = std::max(maximum[axis], vertex.position[axis]);
                }
            geometry_.bounds = {minimum[0], minimum[1], minimum[2],
                                maximum[0], maximum[1], maximum[2]};
            segments_.push_back(DynamicSegment{current_restore_, std::move(geometry_),
                                               std::move(current_straddles_)});
        }
        geometry_ = Geometry{};
        current_restore_ = position_source_;
        current_straddles_ = {};
    }

    std::optional<Error> dynamic_boundary(std::optional<std::uint8_t> new_source) {
        const std::size_t trailing = primitive_ == 0U ? run_.size() % 3U : run_.size() % 4U;
        std::size_t carried = 0;
        if (inside_primitive_) {
            if (primitive_ == 0U || primitive_ == 1U)
                carried = trailing;
            else if (primitive_ == 2U)
                carried = run_.size() < 3U ? run_.size() : 2U;
            else
                carried = run_.size() < 4U ? run_.size() : (run_.size() % 2U == 0U ? 2U : 3U);
            if (run_.empty())
                carried = 0;
            run_split_ = true;
        }
        if (carried > geometry_.vertices.size())
            return make_error("GX_DYNAMIC_CARRY_OUT_OF_BOUNDS");
        if (carried != 0U) {
            std::vector<Vertex> leading;
            std::vector<std::optional<std::uint8_t>> sources;
            leading.reserve(carried);
            sources.reserve(carried);
            for (std::size_t index = run_.size() - carried; index < run_.size(); ++index) {
                leading.push_back(geometry_.vertices[run_[index]]);
                sources.push_back(run_sources_[index]);
            }
            append_segment();
            current_restore_ = new_source;
            geometry_.vertices = std::move(leading);
            current_straddles_ = std::move(sources);
            run_parity_ += run_.size() - carried;
            run_.resize(carried);
            run_sources_.erase(run_sources_.begin(),
                               run_sources_.end() - static_cast<std::ptrdiff_t>(carried));
            for (std::size_t index = 0; index < carried; ++index)
                run_[index] = static_cast<std::uint32_t>(index);
        } else {
            run_parity_ += run_.size();
            append_segment();
            current_restore_ = new_source;
            run_.clear();
            run_sources_.clear();
        }
        position_source_ = new_source;
        position_matrix_ = identity_matrix();
        vector_matrix_ = identity_matrix();
        return std::nullopt;
    }

    std::size_t group_offset_ = 0;
    std::size_t run_parity_ = 0;
    std::span<const std::byte> source_;
    codec::Reader reader_{source_};
    std::array<double, 2> texture_coordinate_{0.0, 0.0};
    std::vector<DynamicSegment> segments_;
    std::vector<std::optional<std::uint8_t>> current_straddles_;
    std::vector<std::uint32_t> run_;
    std::vector<std::optional<std::uint8_t>> run_sources_;
    std::array<double, 3> current_position_{0.0, 0.0, 0.0};
    std::array<double, 3> normal_;
    std::vector<PushFrame> stack_;
    Geometry geometry_;
    Matrix position_matrix_;
    Matrix vector_matrix_;
    std::array<std::optional<Matrix>, 32> matrix_slots_{};
    bool dynamic_;
    bool run_split_ = false;
    std::uint8_t primitive_ = 0;
    bool inside_primitive_ = false;
    std::uint8_t mtx_mode_ = 0;
    std::optional<std::uint8_t> current_restore_;
    std::optional<std::uint8_t> position_source_;
    std::optional<std::uint8_t> color_source_;
    std::array<std::uint8_t, 3> color_;
};

} // namespace

Result<DecodedList> decode_display_list(std::span<const std::byte> source,
                                        const DecodeStart& start) {
    DisplayListDecoder decoder(source, false, start);
    if (auto failed = decoder.run())
        return Result<DecodedList>::failure(*failed);
    return Result<DecodedList>::success(
        DecodedList{decoder.finish_static(), decoder.engine_state()});
}

Result<DecodedDynamicList> decode_dynamic_display_list(std::span<const std::byte> source,
                                                       const DecodeStart& start) {
    DisplayListDecoder decoder(source, true, start);
    if (auto failed = decoder.run())
        return Result<DecodedDynamicList>::failure(*failed);
    auto segments = decoder.finish_dynamic();
    return Result<DecodedDynamicList>::success(
        DecodedDynamicList{std::move(segments), decoder.engine_state()});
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

struct IndexedTexel final {
    std::uint32_t index;
    std::uint8_t alpha;
};

// Palette index (and packed alpha for the A3I5/A5I3 formats) of one
// pixel in an indexed texel format.
IndexedTexel indexed_texel(std::uint8_t format, std::size_t pixel,
                           std::span<const std::byte> texels) {
    const auto byte_at = [&](std::size_t at) {
        return static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texels[at]));
    };
    if (format == 2U)
        return {(byte_at(pixel / 4U) >> ((pixel % 4U) * 2U)) & 3U, 255};
    if (format == 3U)
        return {(byte_at(pixel / 2U) >> ((pixel % 2U) * 4U)) & 15U, 255};
    if (format == 4U)
        return {byte_at(pixel), 255};
    if (format == 6U) {
        const std::uint32_t value = byte_at(pixel);
        return {value % 8U, static_cast<std::uint8_t>(((value / 8U) * 255U + 15U) / 31U)};
    }
    const std::uint32_t value = byte_at(pixel);
    return {value % 32U, static_cast<std::uint8_t>(((value / 32U) * 255U + 3U) / 7U)};
}

std::uint32_t required_palette_count(std::uint8_t format, std::uint64_t pixel_count,
                                     std::span<const std::byte> texels) {
    std::uint32_t palette_count = 0;
    for (std::size_t pixel = 0; pixel < static_cast<std::size_t>(pixel_count); ++pixel) {
        const std::uint32_t index = indexed_texel(format, pixel, texels).index;
        if (index + 1U > palette_count)
            palette_count = index + 1U;
    }
    return palette_count;
}

std::array<std::uint8_t, 4>
decode_texel_rgba(std::uint8_t format, std::size_t pixel, std::span<const std::byte> texels,
                  const std::vector<std::array<std::uint8_t, 3>>& palette_colors,
                  bool color0_transparent) {
    if (format == 7U) {
        const std::size_t at = pixel * 2U;
        const std::uint16_t word =
            static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(texels[at])) |
            static_cast<std::uint16_t>(
                static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(texels[at + 1U])) << 8U);
        const auto rgb = rgb555_to_rgb888(word);
        return {rgb[0], rgb[1], rgb[2],
                static_cast<std::uint8_t>((word & 0x8000U) != 0U ? 255U : 0U)};
    }
    const IndexedTexel texel = indexed_texel(format, pixel, texels);
    const auto& color = palette_colors[texel.index];
    std::uint8_t alpha = texel.alpha;
    if (format == 2U || format == 3U || format == 4U)
        alpha = static_cast<std::uint8_t>(color0_transparent && texel.index == 0U ? 0U : 255U);
    return {color[0], color[1], color[2], alpha};
}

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
    std::uint64_t expected_texels = pixel_count;
    if (format == 2U)
        expected_texels = (pixel_count + 3U) / 4U;
    else if (format == 3U)
        expected_texels = (pixel_count + 1U) / 2U;
    else if (format == 7U)
        expected_texels = pixel_count * 2U;
    if (texels.size() != expected_texels)
        return texture_failure("texel data has an unexpected length");
    const std::uint32_t palette_count =
        format == 7U ? 0U : required_palette_count(format, pixel_count, texels);
    if (palette.size() / 2U < palette_count)
        return texture_failure("palette data is shorter than the texel references");
    std::vector<std::array<std::uint8_t, 3>> palette_colors;
    palette_colors.reserve(palette_count);
    for (std::uint32_t index = 0; index < palette_count; ++index) {
        const std::uint16_t word =
            static_cast<std::uint16_t>(
                std::to_integer<std::uint8_t>(palette[static_cast<std::size_t>(index) * 2U])) |
            static_cast<std::uint16_t>(static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(
                                           palette[static_cast<std::size_t>(index) * 2U + 1U]))
                                       << 8U);
        palette_colors.push_back(rgb555_to_rgb888(word));
    }
    DecodedTexturePixels decoded{width, height, {}, false, false, false};
    decoded.rgba.resize(static_cast<std::size_t>(pixel_count) * 4U);
    for (std::size_t pixel = 0; pixel < static_cast<std::size_t>(pixel_count); ++pixel) {
        const auto rgba =
            decode_texel_rgba(format, pixel, texels, palette_colors, color0_transparent);
        const std::size_t at = pixel * 4U;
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
