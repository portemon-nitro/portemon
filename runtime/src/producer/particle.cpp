// Normalized SPL particle compiler for producer operations.
// Mirrors romdump/src/digest/particle/SplEmitterCompiler.lua: one SPL
// member becomes per-emitter emission records plus staged texture art.
// Texture pixels decode through the shared Nitro GX texel owner; any
// emitter feature outside the observed set fails with emitter context
// instead of silently dropping an effect.
#include "runtime/src/producer/particle.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/gx/gx.hpp"
#include "runtime/src/nitro/spl.hpp"

#include <algorithm>
#include <map>
#include <utility>

namespace portemon::runtime::producer::particle {
namespace {

Result<CompiledParticles> failure(std::string_view message) {
    return Result<CompiledParticles>::failure(
        Error{ErrorCode::invalid_input, std::string(message)});
}

LiteralValue number(double value) { return LiteralValue{value}; }
LiteralValue boolean(bool value) { return LiteralValue{value}; }
LiteralValue text(std::string value) { return LiteralValue{std::move(value)}; }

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
            {LiteralKey{static_cast<std::int64_t>(index + 1U)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

// Canonical G4IM encoder for raw RGBA pixels. Mirrors
// RasterImageFormat.encode: first-seen palette order, indexed branch while
// at most 256 distinct colors, raw RGBA branch beyond that.
[[nodiscard]] Result<std::string> encode_g4im(std::uint32_t width, std::uint32_t height,
                                              std::span<const std::uint8_t> pixels) {
    if (width == 0U || height == 0U || width > 4096U || height > 4096U ||
        static_cast<std::uint64_t>(width) * height * 4U != pixels.size())
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "particle texture raster dimensions are invalid"});
    std::map<std::uint32_t, std::uint8_t> slots;
    std::vector<std::array<std::uint8_t, 4>> palette;
    std::vector<std::uint8_t> indices;
    indices.reserve(static_cast<std::size_t>(width) * height);
    bool overflow = false;
    for (std::size_t index = 0; index < pixels.size(); index += 4U) {
        const std::uint32_t word = static_cast<std::uint32_t>(pixels[index]) |
                                   (static_cast<std::uint32_t>(pixels[index + 1U]) << 8U) |
                                   (static_cast<std::uint32_t>(pixels[index + 2U]) << 16U) |
                                   (static_cast<std::uint32_t>(pixels[index + 3U]) << 24U);
        const auto found = slots.find(word);
        if (found != slots.end()) {
            indices.push_back(found->second);
        } else if (palette.size() < 256U) {
            slots.emplace(word, static_cast<std::uint8_t>(palette.size()));
            palette.push_back(
                {pixels[index], pixels[index + 1U], pixels[index + 2U], pixels[index + 3U]});
            indices.push_back(static_cast<std::uint8_t>(palette.size() - 1U));
        } else {
            overflow = true;
            break;
        }
    }
    std::string encoded;
    encoded.append("G4IM", 4);
    encoded.push_back(static_cast<char>(1));
    encoded.push_back(static_cast<char>(0));
    const auto append_u16 = [&](std::uint32_t value) {
        encoded.push_back(static_cast<char>(value & 0xffU));
        encoded.push_back(static_cast<char>((value >> 8U) & 0xffU));
    };
    const auto append_u32 = [&](std::uint32_t value) {
        for (unsigned shift = 0U; shift < 32U; shift += 8U)
            encoded.push_back(static_cast<char>((value >> shift) & 0xffU));
    };
    if (!overflow) {
        append_u16(1U);
        append_u32(width);
        append_u32(height);
        append_u32(static_cast<std::uint32_t>(palette.size()));
        append_u32(static_cast<std::uint32_t>(palette.size() * 4U + indices.size()));
        for (const auto& color : palette) {
            encoded.push_back(static_cast<char>(color[0]));
            encoded.push_back(static_cast<char>(color[1]));
            encoded.push_back(static_cast<char>(color[2]));
            encoded.push_back(static_cast<char>(color[3]));
        }
        encoded.append(static_cast<const char*>(static_cast<const void*>(indices.data())),
                       indices.size());
        return Result<std::string>::success(std::move(encoded));
    }
    append_u16(2U);
    append_u32(width);
    append_u32(height);
    append_u32(0U);
    append_u32(static_cast<std::uint32_t>(pixels.size()));
    encoded.append(static_cast<const char*>(static_cast<const void*>(pixels.data())),
                   pixels.size());
    return Result<std::string>::success(std::move(encoded));
}

double s16_number(std::int16_t value) { return static_cast<double>(value); }

double s16_fx(std::int32_t value) { return static_cast<double>(value) / 4096.0; }

double u16_number(std::uint16_t value) {
    return static_cast<double>(value >= 32768U ? static_cast<std::int32_t>(value) - 65536
                                               : static_cast<std::int32_t>(value));
}

LiteralValue rgb555(std::uint16_t word) {
    return record({{"r", number(word % 32U)},
                   {"g", number((word / 32U) % 32U)},
                   {"b", number((word / 1024U) % 32U)}});
}

struct StagedTexture final {
    std::string image;
};

} // namespace

Result<CompiledParticles>
compile_impl(std::span<const std::byte> member, std::uint32_t emitter_count,
             const std::function<std::string(std::uint32_t)>& texture_path, bool embed_pixels,
             bool oracle_staged_shape = false) {
    if (!embed_pixels && !texture_path)
        return failure("particle compilation names its texture paths");
    auto decoded = nitro::spl::decode(member);
    if (!decoded)
        return Result<CompiledParticles>::failure(decoded.error());
    const nitro::spl::SplFile& file = decoded.value();
    if (!embed_pixels && file.emitters.size() != emitter_count)
        return failure("particle member carries an unexpected emitter count");
    const codec::Reader reader(member);
    std::vector<StagedTexture> staged;
    std::map<std::uint32_t, std::size_t> by_texture;
    CompiledParticles compiled{};
    std::vector<LiteralValue> texture_values;
    for (const nitro::spl::TextureRecord& texture : file.textures) {
        const auto texel_span = reader.bytes(texture.texel_offset, texture.texel_size);
        const auto palette_span = reader.bytes(texture.palette_offset, texture.palette_size);
        if (!texel_span || !palette_span)
            return failure("particle texture exceeds its member");
        auto pixels = nitro::gx::decode_texture_pixels(
            texture.format, texture.width, texture.height, texel_span.value(), palette_span.value(),
            texture.color0_transparent);
        if (!pixels)
            return Result<CompiledParticles>::failure(pixels.error());
        if (embed_pixels) {
            std::string texel_bytes(
                static_cast<const char*>(static_cast<const void*>(texel_span.value().data())),
                texel_span.value().size());
            std::string palette_bytes(
                static_cast<const char*>(static_cast<const void*>(palette_span.value().data())),
                palette_span.value().size());
            const std::string combined = texel_bytes + palette_bytes;
            const std::string source_hash = codec::sha1_hex(std::as_bytes(std::span(combined)));
            texture_values.push_back(record({
                {"id", number(texture.id)},
                {"format", number(texture.format)},
                {"width", number(texture.width)},
                {"height", number(texture.height)},
                {"sampler", record({{"minFilter", text(texture.sampler.min_filter)},
                                    {"magFilter", text(texture.sampler.mag_filter)},
                                    {"wrapX", text(texture.sampler.wrap_x)},
                                    {"wrapY", text(texture.sampler.wrap_y)}})},
                {"alphaUsage", record({{"hasZero", boolean(pixels.value().has_zero_alpha)},
                                       {"hasPartial", boolean(pixels.value().has_partial_alpha)},
                                       {"hasOpaque", boolean(pixels.value().has_opaque_alpha)}})},
                {"sourceHash", text(source_hash)},
                {"pixels", text(std::string(static_cast<const char*>(static_cast<const void*>(
                                                pixels.value().rgba.data())),
                                            pixels.value().rgba.size()))},
            }));
            by_texture.emplace(texture.id, staged.size());
            staged.push_back(StagedTexture{});
            continue;
        }
        const std::string image = texture_path(texture.id);
        if (image.empty())
            return failure("particle texture path is empty");
        auto raster = encode_g4im(texture.width, texture.height, pixels.value().rgba);
        if (!raster)
            return Result<CompiledParticles>::failure(raster.error());
        compiled.files.emplace_back(image, raster.value());
        if (oracle_staged_shape) {
            // The predecessor staged-record shape (SplEmitterCompiler with
            // texturePath): format and the texel+palette source hash ride
            // beside the sampler/alpha facts.
            std::string texel_bytes(
                static_cast<const char*>(static_cast<const void*>(texel_span.value().data())),
                texel_span.value().size());
            std::string palette_bytes(
                static_cast<const char*>(static_cast<const void*>(palette_span.value().data())),
                palette_span.value().size());
            const std::string combined = texel_bytes + palette_bytes;
            const std::string source_hash = codec::sha1_hex(std::as_bytes(std::span(combined)));
            texture_values.push_back(record({
                {"id", number(texture.id)},
                {"format", number(texture.format)},
                {"width", number(texture.width)},
                {"height", number(texture.height)},
                {"image", text(image)},
                {"sampler", record({{"minFilter", text(texture.sampler.min_filter)},
                                    {"magFilter", text(texture.sampler.mag_filter)},
                                    {"wrapX", text(texture.sampler.wrap_x)},
                                    {"wrapY", text(texture.sampler.wrap_y)}})},
                {"alphaUsage", record({{"hasZero", boolean(pixels.value().has_zero_alpha)},
                                       {"hasPartial", boolean(pixels.value().has_partial_alpha)},
                                       {"hasOpaque", boolean(pixels.value().has_opaque_alpha)}})},
                {"sourceHash", text(source_hash)},
            }));
            by_texture.emplace(texture.id, staged.size());
            staged.push_back(StagedTexture{image});
            continue;
        }
        texture_values.push_back(record({
            {"id", number(texture.id)},
            {"width", number(texture.width)},
            {"height", number(texture.height)},
            {"image", text(image)},
            {"sampler", record({{"minFilter", text(texture.sampler.min_filter)},
                                {"magFilter", text(texture.sampler.mag_filter)},
                                {"wrapX", text(texture.sampler.wrap_x)},
                                {"wrapY", text(texture.sampler.wrap_y)}})},
            {"alphaUsage", record({{"hasZero", boolean(pixels.value().has_zero_alpha)},
                                   {"hasPartial", boolean(pixels.value().has_partial_alpha)},
                                   {"hasOpaque", boolean(pixels.value().has_opaque_alpha)}})},
        }));
        by_texture.emplace(texture.id, staged.size());
        staged.push_back(StagedTexture{image});
    }
    std::vector<LiteralValue> emitter_values;
    for (const nitro::spl::EmitterRecord& emitter : file.emitters) {
        const std::uint32_t circle_axis = (emitter.flag / 64U) % 4U;
        if (circle_axis == 3U && emitter.axis[0] == 0 && emitter.axis[1] == 0 &&
            emitter.axis[2] == 0)
            return failure("particle emitter circle axis names a zero emitter axis");
        const std::uint32_t draw_type = (emitter.flag / 16U) % 4U;
        const std::uint32_t rotation_axis = (emitter.flag / 131072U) % 4U;
        if ((draw_type == 2U || draw_type == 3U) && rotation_axis > 1U)
            return failure("particle emitter indexes an out-of-range polygon rotation function");
        if (emitter.generation_interval == 0U)
            return failure("particle emitter carries no generation interval");
        if (emitter.loop_frame == 0U)
            return failure("particle emitter carries no animation loop frame");
        if (emitter.base_alpha > 31U)
            return failure("particle emitter carries no 5-bit base alpha");
        // Block reads below stay inside the optional SPL blocks the
        // structural parse already proved against the member bounds.
        std::vector<std::pair<std::string, LiteralValue>> animation_fields;
        if (emitter.scale_offset) {
            const std::size_t at = emitter.scale_offset.value();
            const std::uint16_t thresholds = reader.u16le(at + 6U).value();
            const std::uint16_t etc = reader.u16le(at + 8U).value();
            std::vector<std::pair<std::string, LiteralValue>> scale{
                {"startFx", number(u16_number(reader.u16le(at).value()))},
                {"normalFx", number(u16_number(reader.u16le(at + 2U).value()))},
                {"finishFx", number(u16_number(reader.u16le(at + 4U).value()))},
                {"inTick", number(thresholds % 256U)},
                {"outTick", number((thresholds / 256U) % 256U)},
            };
            if (etc % 2U == 1U)
                scale.emplace_back("loop", boolean(true));
            animation_fields.emplace_back("scale", record(std::move(scale)));
        }
        if (emitter.color_offset) {
            const std::size_t at = emitter.color_offset.value();
            const std::uint32_t rates = reader.u32le(at + 4U).value();
            const std::uint16_t etc = reader.u16le(at + 8U).value();
            std::vector<std::pair<std::string, LiteralValue>> color{
                {"startRgb", rgb555(reader.u16le(at).value())},
                {"endRgb", rgb555(reader.u16le(at + 2U).value())},
                {"inTick", number(rates % 256U)},
                {"peakTick", number((rates / 256U) % 256U)},
                {"outTick", number((rates / 65536U) % 256U)},
                {"interpolate", boolean(((etc / 4U) % 2U) == 1U)},
            };
            if (etc % 2U == 1U)
                color.emplace_back("random", boolean(true));
            if ((etc / 2U) % 2U == 1U)
                color.emplace_back("loop", boolean(true));
            animation_fields.emplace_back("color", record(std::move(color)));
        }
        if (emitter.alpha_offset) {
            const std::size_t at = emitter.alpha_offset.value();
            const std::uint16_t levels = reader.u16le(at).value();
            const std::uint16_t etc = reader.u16le(at + 2U).value();
            const std::uint16_t thresholds = reader.u16le(at + 4U).value();
            std::vector<std::pair<std::string, LiteralValue>> alpha{
                {"start", number(levels % 32U)},
                {"normal", number((levels / 32U) % 32U)},
                {"finish", number((levels / 1024U) % 32U)},
                {"flick", number(etc % 256U)},
                {"inTick", number(thresholds % 256U)},
                {"outTick", number((thresholds / 256U) % 256U)},
            };
            if ((etc / 256U) % 2U == 1U)
                alpha.emplace_back("loop", boolean(true));
            animation_fields.emplace_back("alpha", record(std::move(alpha)));
        }
        std::uint32_t texture_id = emitter.texture_index;
        LiteralValue texture_anim{};
        bool has_texture_anim = false;
        if (emitter.texture_anim_offset) {
            const std::size_t at = emitter.texture_anim_offset.value();
            const std::uint8_t use_num = reader.u8(at + 8U).value();
            if (use_num < 1U || use_num > 8U)
                return failure("particle emitter carries an invalid texture animation count");
            std::vector<LiteralValue> animated;
            for (std::uint8_t index = 0; index < use_num; ++index) {
                const std::uint8_t texture_ref = reader.u8(at + index).value();
                if (by_texture.find(texture_ref) == by_texture.end())
                    return failure(
                        "particle emitter texture animation references a missing texture");
                animated.push_back(number(texture_ref));
            }
            const std::uint8_t etc = reader.u8(at + 10U).value();
            texture_anim = record({{"textures", array(std::move(animated))},
                                   {"diff", number(reader.u8(at + 9U).value())},
                                   {"random", boolean(etc % 2U == 1U)},
                                   {"loop", boolean(((etc / 2U) % 2U) == 1U)}});
            has_texture_anim = true;
        }
        const auto staged_texture = by_texture.find(texture_id);
        if (!has_texture_anim && staged_texture == by_texture.end())
            return failure("particle emitter references a missing texture");
        if (has_texture_anim) {
            // The texture animation must start on the emitter texture.
            const std::uint8_t first_ref = reader.u8(emitter.texture_anim_offset.value()).value();
            texture_id = first_ref;
        }
        const StagedTexture& active = staged[by_texture.find(texture_id)->second];
        LiteralValue child_value{};
        bool has_child = false;
        if (emitter.child) {
            const nitro::spl::ChildRecord& child = emitter.child.value();
            const std::uint32_t child_rotation = (child.flag / 8U) % 4U;
            const std::uint32_t child_draw = (child.flag / 128U) % 4U;
            if (child_draw >= 2U && child.polygon_rotation_axis > 1U)
                return failure("particle child indexes an out-of-range polygon rotation function");
            if (child.life == 0U)
                return failure("particle child carries no lifespan");
            if (child.gen_num > 0U && child.gen_interval == 0U)
                return failure("particle child carries no generation interval");
            const auto child_texture = by_texture.find(child.tex_no);
            if (child_texture == by_texture.end())
                return failure("particle child references a missing texture");
            std::vector<std::pair<std::string, LiteralValue>> normalized{
                {"useScaleAnm", boolean(((child.flag / 2U) % 2U) == 1U)},
                {"useAlphaAnm", boolean(((child.flag / 4U) % 2U) == 1U)},
                {"followEmitter", boolean(((child.flag / 32U) % 2U) == 1U)},
                {"useChildColor", boolean(((child.flag / 64U) % 2U) == 1U)},
                {"childColor", record({{"r", number(child.color_rgb[0])},
                                       {"g", number(child.color_rgb[1])},
                                       {"b", number(child.color_rgb[2])}})},
                {"polygonRotationAxis", text(child.polygon_rotation_axis == 1U ? "diagonal" : "y")},
                {"polygonPlane", text(child.polygon_plane == 1U ? "xz" : "xy")},
                {"reverseTex",
                 record({{"s", boolean(child.reverse_s)}, {"t", boolean(child.reverse_t)}})},
                {"drawType", number(child_draw)},
                {"initVelRandom", number(child.init_vel_random)},
                {"scaleEnd", number(child.scale_end)},
                {"life", number(child.life)},
                {"velRatio", number(child.vel_ratio)},
                {"sclRatio", number(child.scl_ratio)},
                {"genNum", number(child.gen_num)},
                {"genStart", number(child.gen_start)},
                {"genInterval", number(child.gen_interval)},
                {"texNo", number(child.tex_no)},
                {"texRepeat",
                 record({{"s", number(child.tex_repeat_s)}, {"t", number(child.tex_repeat_t)}})},
            };
            if (child.affect_fields)
                normalized.emplace_back("affectFields", boolean(true));
            if (!embed_pixels)
                normalized.emplace_back("textureImage", text(staged[child_texture->second].image));
            if (child_rotation != 0U)
                normalized.emplace_back("rotationType", number(child_rotation));
            if (child.dpol_center)
                normalized.emplace_back("directionFromCenter", boolean(true));
            child_value = record(std::move(normalized));
            has_child = true;
        }
        std::vector<LiteralValue> field_values;
        for (const nitro::spl::FieldRecord& field : emitter.fields) {
            const std::size_t at = field.offset;
            if (field.kind == "gravity") {
                field_values.push_back(record({
                    {"kind", text("gravity")},
                    {"magnitude",
                     record({{"x", number(u16_number(reader.u16le(at).value()) / 4096.0)},
                             {"y", number(u16_number(reader.u16le(at + 2U).value()) / 4096.0)},
                             {"z", number(u16_number(reader.u16le(at + 4U).value()) / 4096.0)}})},
                }));
            } else if (field.kind == "random") {
                if (reader.u16le(at + 6U).value() == 0U)
                    return failure("particle random field carries no generation interval");
                field_values.push_back(record({
                    {"kind", text("random")},
                    {"magnitude",
                     record({{"x", number(u16_number(reader.u16le(at).value()) / 4096.0)},
                             {"y", number(u16_number(reader.u16le(at + 2U).value()) / 4096.0)},
                             {"z", number(u16_number(reader.u16le(at + 4U).value()) / 4096.0)}})},
                    {"interval", number(reader.u16le(at + 6U).value())},
                }));
            } else if (field.kind == "magnet") {
                const auto component = [&](std::size_t offset) {
                    const std::int32_t word =
                        static_cast<std::int32_t>(reader.u32le(offset).value());
                    return static_cast<double>(word) / 4096.0;
                };
                field_values.push_back(record({
                    {"kind", text("magnet")},
                    {"position", record({{"x", number(component(at))},
                                         {"y", number(component(at + 4U))},
                                         {"z", number(component(at + 8U))}})},
                    {"magnitude", number(u16_number(reader.u16le(at + 12U).value()) / 4096.0)},
                }));
            } else if (field.kind == "spin") {
                const std::uint16_t axis = reader.u16le(at + 2U).value();
                if (axis > 2U)
                    return failure("particle spin field uses an unrepresented axis");
                field_values.push_back(record({
                    {"kind", text("spin")},
                    {"rotation", number(reader.u16le(at).value())},
                    {"axis", number(axis)},
                }));
            } else if (field.kind == "collision") {
                const std::int32_t height = static_cast<std::int32_t>(reader.u32le(at).value());
                const std::uint16_t response = reader.u16le(at + 6U).value();
                field_values.push_back(record({
                    {"kind", text("collision")},
                    {"height", number(static_cast<double>(height) / 4096.0)},
                    {"bounceFx", number(u16_number(reader.u16le(at + 4U).value()) / 4096.0)},
                    {"response",
                     text(response == 0U ? "kill" : (response == 1U ? "bounce" : "none"))},
                }));
            } else if (field.kind == "convergence") {
                const auto component = [&](std::size_t offset) {
                    const std::int32_t word =
                        static_cast<std::int32_t>(reader.u32le(offset).value());
                    return static_cast<double>(word) / 4096.0;
                };
                field_values.push_back(record({
                    {"kind", text("convergence")},
                    {"position", record({{"x", number(component(at))},
                                         {"y", number(component(at + 4U))},
                                         {"z", number(component(at + 8U))}})},
                    {"ratio", number(u16_number(reader.u16le(at + 12U).value()))},
                }));
            } else {
                return failure("particle field is outside the observed set");
            }
        }
        std::vector<std::pair<std::string, LiteralValue>> normalized{
            {"id", number(emitter.id)},
            {"emitterLife", number(emitter.emitter_life)},
            {"particleLife", number(emitter.particle_life)},
            {"startOffset", number(emitter.start_offset)},
            {"generation",
             record({{"countFx", number(static_cast<double>(emitter.generation_count))},
                     {"interval", number(emitter.generation_interval)}})},
            {"initPosType", number(emitter.flag % 16U)},
            {"circleAxis", number(circle_axis)},
            {"drawType", number(draw_type)},
            {"radius", number(static_cast<double>(emitter.radius) / 4096.0)},
            {"length", number(static_cast<double>(emitter.length) / 4096.0)},
            {"position",
             record({{"x", number(static_cast<double>(emitter.position[0]) / 4096.0)},
                     {"y", number(static_cast<double>(emitter.position[1]) / 4096.0)},
                     {"z", number(static_cast<double>(emitter.position[2]) / 4096.0)}})},
            {"axis", record({{"x", number(s16_fx(emitter.axis[0]))},
                             {"y", number(s16_fx(emitter.axis[1]))},
                             {"z", number(s16_fx(emitter.axis[2]))}})},
            {"baseColorRgb", rgb555(emitter.base_color)},
            {"baseAlpha", number(emitter.base_alpha)},
            {"baseScaleFx", number(static_cast<double>(emitter.base_scale))},
            {"velocityFx",
             record({{"pos", number(static_cast<double>(emitter.initial_velocity))},
                     {"axis", number(static_cast<double>(emitter.initial_axis_velocity))}})},
            {"velRandom", number(emitter.random_init_velocity)},
            {"scaleRandom", number(emitter.random_base_scale)},
            {"lifeRandom", number(emitter.random_particle_life)},
            {"rotation", record({{"min", number(s16_number(emitter.rotation_min))},
                                 {"max", number(s16_number(emitter.rotation_max))}})},
            {"useRotationAnim", boolean(((emitter.flag / 4096U) % 2U) == 1U)},
            {"useInitRotationRandom", boolean(((emitter.flag / 8192U) % 2U) == 1U)},
            {"initRotation", number(emitter.init_rotation)},
            {"airResist", number(emitter.air_resist)},
            {"aspect", number(s16_fx(emitter.aspect))},
            {"loopFrame", number(emitter.loop_frame)},
            {"dbbScale", number(emitter.dbb_scale)},
            {"sclAnmDirect", number(emitter.scl_anm_direct)},
            {"texRepeat",
             record({{"s", number(emitter.tex_repeat_s)}, {"t", number(emitter.tex_repeat_t)}})},
            {"reverseTex",
             record({{"s", boolean(emitter.reverse_s)}, {"t", boolean(emitter.reverse_t)}})},
            {"polygonRotationAxis", text(rotation_axis == 1U ? "diagonal" : "y")},
            {"polygonPlane", text(emitter.polygon_plane_xz ? "xz" : "xy")},
            {"texture", number(texture_id)},
            {"animations", record(std::move(animation_fields))},
            {"fields", array(std::move(field_values))},
        };
        if (!embed_pixels)
            normalized.emplace_back("textureImage", text(active.image));
        if (emitter.random_loop_phase)
            normalized.emplace_back("randomLoopPhase", boolean(true));
        if (emitter.camera_offset)
            normalized.emplace_back("cameraOffset", boolean(true));
        if (emitter.fixed_polygon_id)
            normalized.emplace_back("fixedPolygonId", boolean(true));
        if (emitter.direction_from_center)
            normalized.emplace_back("directionFromCenter", boolean(true));
        if (has_texture_anim)
            normalized.emplace_back("textureAnim", std::move(texture_anim));
        if (emitter.offset_pos != 0U || emitter.offset_x != 0 || emitter.offset_y != 0)
            normalized.emplace_back("textureOffset",
                                    record({{"mode", number(emitter.offset_pos)},
                                            {"x", number(s16_fx(emitter.offset_x))},
                                            {"y", number(s16_fx(emitter.offset_y))}}));
        if (((emitter.flag / 2097152U) % 2U) == 1U)
            normalized.emplace_back("drawChildFirst", boolean(true));
        if (((emitter.flag / 32768U) % 2U) == 1U)
            normalized.emplace_back("followEmitter", boolean(true));
        if (((emitter.flag / 16384U) % 2U) != 1U)
            normalized.emplace_back("persistent", boolean(true));
        if (((emitter.flag / 4194304U) % 2U) == 1U)
            normalized.emplace_back("hideParent", boolean(true));
        if (has_child)
            normalized.emplace_back("child", std::move(child_value));
        emitter_values.push_back(record(std::move(normalized)));
    }
    compiled.emitters = array(std::move(emitter_values));
    compiled.textures = array(std::move(texture_values));
    return Result<CompiledParticles>::success(std::move(compiled));
}

Result<CompiledParticles> compile(std::span<const std::byte> member, std::uint32_t emitter_count,
                                  const std::function<std::string(std::uint32_t)>& texture_path) {
    return compile_impl(member, emitter_count, texture_path, false);
}

Result<CompiledParticles>
compile_staged(std::span<const std::byte> member, std::uint32_t emitter_count,
               const std::function<std::string(std::uint32_t)>& texture_path) {
    return compile_impl(member, emitter_count, texture_path, false, true);
}

Result<CompiledParticles> compile_embedded(std::span<const std::byte> member) {
    return compile_impl(member, 0U, std::function<std::string(std::uint32_t)>(), true);
}

} // namespace portemon::runtime::producer::particle
