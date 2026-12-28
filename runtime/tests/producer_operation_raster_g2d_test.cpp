// Raster and G2D operation decoding.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/audio/swar.hpp"
#include "runtime/src/producer/battle/effect_detail.hpp"
#include "runtime/src/producer/field/actors_operation.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/field/follower_operation.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/producer/ui/easy_chat_data.hpp"
#include "runtime/src/producer/ui/fonts.hpp"
#include "runtime/src/producer/ui/footprint_atlas.hpp"
#include "runtime/src/producer/ui/g2d_operation.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"
#include "runtime/src/producer/ui/picture_tracks.hpp"
#include "runtime/src/producer/ui/pokedex_data.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/test_support.hpp"

#include "runtime/tests/fixtures.hpp"
#include "runtime/tests/test_suites.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <new>
#include <numbers>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::tests {

namespace {

void raster_white_alpha_blend_tests() {
    {
        // UI-2 regression: white alpha-128 over white alpha-1 must stay
        // 255, not wrap the unclamped 256 result to 0.
        producer::raster::PlacedLayer under;
        under.image = producer::raster::Image{1U, 1U, {255U, 255U, 255U, 1U}};
        producer::raster::PlacedLayer over;
        over.image = producer::raster::Image{1U, 1U, {255U, 255U, 255U, 128U}};
        const std::array<producer::raster::PlacedLayer, 2> layers{under, over};
        auto blended = producer::raster::compose(1U, 1U, layers);
        PORTEMON_CHECK(blended && blended.value().pixels[0] == 255U &&
                       blended.value().pixels[1] == 255U && blended.value().pixels[2] == 255U);
    }
}

void raster_pack_auto_width_is_one_tight_row() {
    // Width zero keeps every frame on one row however wide the row gets.
    std::vector<producer::raster::Image> images;
    images.reserve(5U);
    for (std::uint32_t index = 0; index < 5U; ++index) {
        const std::size_t byte_count = static_cast<std::size_t>(2500U) * (2U + index) * 4U;
        images.push_back(producer::raster::Image{2500U, 2U + index,
                                                 std::vector<std::uint8_t>(byte_count, 255U)});
    }
    auto packed = producer::raster::pack(0U, images);
    PORTEMON_CHECK(packed);
    if (!packed)
        return;
    PORTEMON_CHECK(packed.value().image.width == 12500U && packed.value().image.height == 6U);
    PORTEMON_CHECK(packed.value().frames.size() == 5U);
    for (std::uint32_t index = 0; index < packed.value().frames.size(); ++index) {
        const auto& frame = packed.value().frames[index];
        PORTEMON_CHECK(frame.x == index * 2500U && frame.y == 0U && frame.width == 2500U &&
                       frame.height == 2U + index);
    }
    auto encoded = producer::raster::encode_g4im(packed.value().image);
    PORTEMON_CHECK(encoded);
    if (encoded) {
        auto decoded = producer::raster::decode_g4im(std::as_bytes(std::span(encoded.value())));
        PORTEMON_CHECK(decoded && decoded.value().width == 12500U);
    }
}

template <typename AssetLayer, typename ComposeWith, typename ReadRgba>
void raster_alpha_over_tests(const std::string& base_path, const std::string& wash_path,
                             const producer::JobRef& leaf, const AssetLayer& asset_layer,
                             const ComposeWith& compose_with, const ReadRgba& read_rgba) {
    // Alpha-over against the shared RgbaImage rounding: semi-transparent
    // black over opaque primaries halves each channel (255 -> 127).
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace),
                            asset_layer(wash_path, producer::raster::Composition::alpha_over)};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 1);
            PORTEMON_CHECK(artifact.value().outputs.front().path ==
                           "assets/generated/raster/out.g4im");
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                const std::vector<std::uint8_t> expected{127, 0, 0,   255, 0,   127, 0,   255,
                                                         0,   0, 127, 255, 127, 127, 127, 255};
                PORTEMON_CHECK(read_rgba(body.value()) == expected);
            }
            const auto* result =
                std::get_if<producer::RasterComposeResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->path == "assets/generated/raster/out.g4im");
                PORTEMON_CHECK(result->width == 2 && result->height == 2);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/out.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/other.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation},
                producer::OperationResult{
                    producer::RasterComposeResult{"assets/generated/raster/out.g4im", 3, 2}}));
        }
    }
}

template <typename AssetLayer, typename ComposeWith, typename ReadRgba>
void raster_replace_composition_tests(const std::string& base_path, const std::string& wash_path,
                                      const std::vector<std::uint8_t>& semi_pixels,
                                      const producer::JobRef& leaf, const AssetLayer& asset_layer,
                                      const ComposeWith& compose_with, const ReadRgba& read_rgba) {
    // Replace copies source pixels verbatim, including alpha.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace),
                            asset_layer(wash_path, producer::raster::Composition::replace)};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body)
                PORTEMON_CHECK(read_rgba(body.value()) == semi_pixels);
        }
    }
}

template <typename AssetLayer, typename ComposeWith, typename ReadRgba>
void raster_negative_offset_tests(const std::string& base_path, const producer::JobRef& leaf,
                                  const AssetLayer& asset_layer, const ComposeWith& compose_with,
                                  const ReadRgba& read_rgba) {
    // Signed negative offsets clip against the canvas.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::alpha_over,
                                        producer::RasterOffset{-1, -1})};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                const std::vector<std::uint8_t> expected{255, 255, 255, 255, 0, 0, 0, 0,
                                                         0,   0,   0,   0,   0, 0, 0, 0};
                PORTEMON_CHECK(read_rgba(body.value()) == expected);
            }
        }
    }
}

template <typename AssetLayer, typename ComposeWith, typename ReadRgba>
void raster_checked_crop_tests(const std::string& base_path, const producer::JobRef& leaf,
                               const AssetLayer& asset_layer, const ComposeWith& compose_with,
                               const ReadRgba& read_rgba) {
    // Checked crop inside a layer; escaping crops reject.
    {
        producer::RasterComposeOperation operation;
        operation.width = 1;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace,
                                        std::nullopt, producer::RasterCrop{1, 0, 1, 2})};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                const std::vector<std::uint8_t> expected{0, 255, 0, 255, 255, 255, 255, 255};
                PORTEMON_CHECK(read_rgba(body.value()) == expected);
            }
        }
        operation.layers.front().crop = producer::RasterCrop{1, 0, 2, 2};
        PORTEMON_CHECK(!compose_with(operation, {leaf}));
        operation.layers.front().crop = producer::RasterCrop{0, 0, 0, 2};
        PORTEMON_CHECK(!compose_with(operation, {leaf}));
    }
}

template <typename AssetLayer, typename ComposeWith>
void raster_undeclared_dependency_rejects_tests(const std::string& base_path,
                                                const producer::JobRef& leaf,
                                                const AssetLayer& asset_layer,
                                                const ComposeWith& compose_with) {
    // AssetRef to an undeclared dependency rejects at execution too.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace)};
        PORTEMON_CHECK(!compose_with(operation, {}));
        PORTEMON_CHECK(!compose_with(operation, {{"fixture.other", ""}}));
        auto& first_layer = operation.layers.front();
        if (first_layer.asset_ref)
            first_layer.asset_ref->path = "assets/generated/raster/absent.g4im";
        PORTEMON_CHECK(!compose_with(operation, {leaf}));
    }
}

template <typename AssetLayer>
void raster_zero_canvas_rejects_tests(const std::string& base_path, const AssetLayer& asset_layer) {
    // Zero canvas and empty layer lists reject in profile validation.
    {
        producer::RasterComposeOperation operation;
        operation.width = 0;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace)};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.width = 2;
        operation.layers.clear();
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
    }
}

template <typename AssetLayer, typename Dependency, typename G4imRgba, typename Packed>
void raster_metrics_tests(const std::vector<std::uint8_t>& wash_pixels,
                          const producer::JobRef& leaf, const AssetLayer& asset_layer,
                          const Dependency& dependency, const G4imRgba& g4im_rgba,
                          const Packed& packed) {
    // Metrics: union opaque bounds across ordered images plus the bottom
    // opaque row dominant color per image (mart semantics).
    {
        const std::vector<std::uint8_t> wide_pixels{
            0, 0, 0, 0, 9,  9,  9,  255, 0,  0,  0,  0,    // row 0: opaque at x=1
            0, 0, 0, 0, 10, 20, 30, 255, 10, 20, 30, 255}; // bottom row
        const std::vector<std::uint8_t> tall_pixels{
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 40, 50, 60, 255, 70, 80, 90, 255, 40, 50, 60, 255};
        const std::string wide_path = "assets/generated/raster/wide.g4im";
        const std::string tall_path = "assets/generated/raster/tall.g4im";
        const std::vector<producer::DependencyArtifact> metric_dependencies{
            producer::DependencyArtifact{
                leaf,
                std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
                {{wide_path, packed(g4im_rgba(3, 2, wide_pixels))},
                 {tall_path, packed(g4im_rgba(3, 2, tall_pixels))}}}};
        producer::RasterMetricsOperation operation;
        operation.images = {asset_layer(wide_path, producer::raster::Composition::alpha_over),
                            asset_layer(tall_path, producer::raster::Composition::alpha_over)};
        operation.opaque_bounds = true;
        operation.bottom_edge_colors = true;
        auto artifact = producer::execute_operation(
            producer::Operation{operation}, producer::JobRef{"fixture.metrics", ""}, {leaf},
            nullptr, metric_dependencies, nullptr, {}, {}, "");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.empty());
            const auto* result =
                std::get_if<producer::RasterMetricsResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->image_sizes.size() == 2);
                PORTEMON_CHECK(result->opaque_bounds.has_value());
                if (result->opaque_bounds)
                    PORTEMON_CHECK(result->opaque_bounds->x == 0 && result->opaque_bounds->y == 0 &&
                                   result->opaque_bounds->width == 3 &&
                                   result->opaque_bounds->height == 2);
                PORTEMON_CHECK(result->bottom_edge_colors.size() == 2);
                if (result->bottom_edge_colors.size() == 2) {
                    PORTEMON_CHECK(result->bottom_edge_colors[0].r == 10 &&
                                   result->bottom_edge_colors[0].g == 20 &&
                                   result->bottom_edge_colors[0].b == 30);
                    PORTEMON_CHECK(result->bottom_edge_colors[1].r == 40 &&
                                   result->bottom_edge_colors[1].g == 50 &&
                                   result->bottom_edge_colors[1].b == 60);
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
            PORTEMON_CHECK(!producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/out.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation},
                producer::OperationResult{producer::RasterMetricsResult{
                    {{3, 2}, {3, 2}}, std::nullopt, {{10, 20, 30}, {40, 50, 60}}}}));
        }
        // No opaque pixels anywhere cannot produce bounds.
        const std::string blank_path = "assets/generated/raster/blank.g4im";
        const std::vector<producer::DependencyArtifact> blank_dependencies{
            dependency(blank_path, g4im_rgba(2, 2, wash_pixels))};
        producer::RasterMetricsOperation blank;
        blank.images = {asset_layer(blank_path, producer::raster::Composition::alpha_over)};
        blank.opaque_bounds = true;
        PORTEMON_CHECK(!producer::execute_operation(
            producer::Operation{blank}, producer::JobRef{"fixture.metrics", ""}, {leaf}, nullptr,
            blank_dependencies, nullptr, {}, {}, ""));
        // Dimensions-only request needs no opaque pixels.
        blank.opaque_bounds = false;
        auto sized = producer::execute_operation(producer::Operation{blank},
                                                 producer::JobRef{"fixture.metrics", ""}, {leaf},
                                                 nullptr, blank_dependencies, nullptr, {}, {}, "");
        PORTEMON_CHECK(sized);
        if (sized)
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{blank},
                                                               sized.value().result));
    }
}

void raster_decode_tests(const std::string& base_path) {
    // Decode: closed fields, explicit composition, one input per layer.
    {
        const auto number = [](double value) {
            auto parsed = InputValue::number(value);
            PORTEMON_CHECK(parsed);
            return std::move(parsed).value();
        };
        const auto asset_value = [&base_path] {
            std::vector<InputValue> job_fields;
            job_fields.push_back(InputValue::string("fixture.leaf"));
            job_fields.push_back(InputValue::string(""));
            auto job =
                table({std::string("family"), std::string("selector")}, std::move(job_fields));
            std::vector<InputValue> fields;
            fields.push_back(std::move(job));
            fields.push_back(InputValue::string(base_path));
            return table({std::string("job"), std::string("path")}, std::move(fields));
        };
        const auto layer_value = [&asset_value, &number](bool with_offset, bool bad_mode,
                                                         bool extra_input) {
            std::vector<InputValue> fields;
            std::vector<InputKey> keys;
            keys.emplace_back(std::string("kind"));
            fields.push_back(InputValue::string("asset"));
            keys.emplace_back(std::string("asset"));
            fields.push_back(asset_value());
            keys.emplace_back(std::string("composition"));
            fields.push_back(InputValue::string(bad_mode ? "blend" : "alpha-over"));
            if (with_offset) {
                std::vector<InputValue> offset_fields;
                offset_fields.push_back(number(-1));
                offset_fields.push_back(number(2));
                keys.emplace_back(std::string("offset"));
                fields.push_back(
                    table({std::string("x"), std::string("y")}, std::move(offset_fields)));
            }
            if (extra_input) {
                keys.emplace_back(std::string("crop"));
                std::vector<InputValue> crop_fields;
                crop_fields.push_back(number(0));
                crop_fields.push_back(number(0));
                crop_fields.push_back(number(1));
                crop_fields.push_back(number(1));
                fields.push_back(table({std::string("x"), std::string("y"), std::string("width"),
                                        std::string("height")},
                                       std::move(crop_fields)));
            }
            return table(std::move(keys), std::move(fields));
        };
        const auto layers_value = [&layer_value](bool bad_mode) {
            std::vector<InputValue> layers;
            layers.push_back(layer_value(false, bad_mode, false));
            return table({InputKey{std::int64_t{1}}}, std::move(layers));
        };
        const auto parameters_value = [&layers_value, &number](bool bad_mode) {
            std::vector<InputValue> fields;
            fields.push_back(number(2));
            fields.push_back(number(2));
            fields.push_back(layers_value(bad_mode));
            return table({std::string("width"), std::string("height"), std::string("layers")},
                         std::move(fields));
        };
        const auto empty = table({}, {});
        std::vector<InputValue> output_fields;
        output_fields.push_back(InputValue::string("file"));
        output_fields.push_back(InputValue::string("assets/generated/raster/out.g4im"));
        auto image_output =
            table({std::string("kind"), std::string("path")}, std::move(output_fields));
        std::vector<InputValue> outputs_fields;
        outputs_fields.push_back(std::move(image_output));
        auto compose_outputs = table({std::string("image")}, std::move(outputs_fields));
        auto decoded = producer::decode_operation("raster.compose", empty, parameters_value(false),
                                                  compose_outputs);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::RasterComposeOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr);
            if (operation != nullptr) {
                PORTEMON_CHECK(operation->width == 2 && operation->layers.size() == 1);
                PORTEMON_CHECK(operation->layers.front().asset_ref.has_value());
                PORTEMON_CHECK(
                    producer::validate_profile(profile_with(producer::Operation{*operation})));
                PORTEMON_CHECK(producer::validate_selector(decoded.value(), empty));
            }
        }
        PORTEMON_CHECK(!producer::decode_operation("raster.compose", empty, parameters_value(true),
                                                   compose_outputs));
        PORTEMON_CHECK(!producer::decode_operation("raster.metrics", empty, parameters_value(false),
                                                   compose_outputs));
    }
}

template <typename AssetLayer>
void raster_profile_identity_tests(const std::string& base_path, const std::string& wash_path,
                                   const AssetLayer& asset_layer) {
    // Profile identity covers layer order, asset paths and composition.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace),
                            asset_layer(wash_path, producer::raster::Composition::alpha_over)};
        const auto forward =
            producer::validate_profile(profile_with(producer::Operation{operation}));
        PORTEMON_CHECK(forward);
        producer::RasterComposeOperation swapped = operation;
        std::swap(swapped.layers[0], swapped.layers[1]);
        const auto reversed =
            producer::validate_profile(profile_with(producer::Operation{swapped}));
        PORTEMON_CHECK(reversed);
        if (forward && reversed)
            PORTEMON_CHECK(forward.value().producer_id != reversed.value().producer_id);
        producer::RasterComposeOperation changed = operation;
        changed.layers[1].composition = producer::raster::Composition::replace;
        const auto altered = producer::validate_profile(profile_with(producer::Operation{changed}));
        PORTEMON_CHECK(altered);
        if (forward && altered)
            PORTEMON_CHECK(forward.value().producer_id != altered.value().producer_id);
    }
}

void raster_operation_tests() {
    // Independent mode-2 (raw RGBA) G4IM builder/parser: the committed
    // dependency bytes and the output assertions do not share code with the
    // raster owner under test.
    const auto g4im_rgba = [](std::uint32_t width, std::uint32_t height,
                              const std::vector<std::uint8_t>& pixels) {
        std::string encoded;
        encoded.append("G4IM", 4);
        const auto append_u16 = [&encoded](std::uint32_t value) {
            encoded.push_back(static_cast<char>(value & 0xffU));
            encoded.push_back(static_cast<char>((value >> 8U) & 0xffU));
        };
        const auto append_u32 = [&encoded](std::uint32_t value) {
            for (unsigned shift = 0U; shift < 32U; shift += 8U)
                encoded.push_back(static_cast<char>((value >> shift) & 0xffU));
        };
        append_u16(1U);
        append_u16(2U);
        append_u32(width);
        append_u32(height);
        append_u32(0U);
        append_u32(static_cast<std::uint32_t>(pixels.size()));
        encoded.append(static_cast<const char*>(static_cast<const void*>(pixels.data())),
                       pixels.size());
        return bytes(std::string_view(encoded.data(), encoded.size()));
    };
    const auto read_rgba = [](const storage::ImmutableBuffer& artifact) {
        const auto body = artifact->bytes();
        const auto byte_at = [&body](std::size_t offset) {
            return std::to_integer<unsigned>(body[offset]);
        };
        const auto u16_at = [&byte_at](std::size_t offset) {
            return byte_at(offset) | (byte_at(offset + 1U) << 8U);
        };
        const auto u32_at = [&byte_at](std::size_t offset) {
            return byte_at(offset) | (byte_at(offset + 1U) << 8U) | (byte_at(offset + 2U) << 16U) |
                   (byte_at(offset + 3U) << 24U);
        };
        std::vector<std::uint8_t> pixels;
        if (body.size() < 24U || byte_at(0) != 'G' || byte_at(1) != '4' || byte_at(2) != 'I' ||
            byte_at(3) != 'M')
            return pixels;
        const std::size_t count = static_cast<std::size_t>(u32_at(8U)) * u32_at(12U);
        pixels.assign(count * 4U, 0U);
        if (u16_at(6U) == 2U) {
            for (std::size_t index = 0; index < count * 4U; ++index)
                pixels[index] = static_cast<std::uint8_t>(byte_at(24U + index));
        } else if (u16_at(6U) == 1U) {
            const std::size_t colors = u32_at(16U);
            for (std::size_t index = 0; index < count; ++index) {
                const std::size_t slot = byte_at(24U + colors * 4U + index);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[index * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    raster_white_alpha_blend_tests();
    const std::vector<std::uint8_t> base_pixels{255, 0, 0,   255, 0,   255, 0,   255,
                                                0,   0, 255, 255, 255, 255, 255, 255};
    const std::vector<std::uint8_t> wash_pixels(16U, 0U);
    std::vector<std::uint8_t> semi_pixels;
    for (int pixel = 0; pixel < 4; ++pixel)
        semi_pixels.insert(semi_pixels.end(), {0, 0, 0, 128});
    const producer::JobRef leaf{"fixture.leaf", ""};
    const auto dependency = [&leaf](const std::string& path, storage::ImmutableBuffer body) {
        auto packed = storage::StoredBlob::pack(std::move(body));
        PORTEMON_CHECK(packed);
        return producer::DependencyArtifact{
            leaf,
            std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
            {{path, packed ? std::move(packed).value() : storage::StoredBlob{}}}};
    };
    const auto asset_layer = [](const std::string& path, producer::raster::Composition mode,
                                std::optional<producer::RasterOffset> offset = std::nullopt,
                                std::optional<producer::RasterCrop> crop = std::nullopt) {
        producer::RasterLayer layer;
        layer.asset_ref = producer::RasterAssetRef{"fixture.leaf", "", path};
        layer.composition = mode;
        layer.offset = offset;
        layer.crop = crop;
        return layer;
    };
    const std::string base_path = "assets/generated/raster/base.g4im";
    const std::string wash_path = "assets/generated/raster/wash.g4im";
    const auto packed = [](storage::ImmutableBuffer body) {
        auto blob = storage::StoredBlob::pack(std::move(body));
        PORTEMON_CHECK(blob);
        return blob ? std::move(blob).value() : storage::StoredBlob{};
    };
    const std::vector<producer::DependencyArtifact> dependencies{producer::DependencyArtifact{
        leaf,
        std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
        {{base_path, packed(g4im_rgba(2, 2, base_pixels))},
         {wash_path, packed(g4im_rgba(2, 2, semi_pixels))}}}};
    const auto compose_with = [&dependencies](producer::RasterComposeOperation operation,
                                              std::vector<producer::JobRef> depends) {
        return producer::execute_operation(
            producer::Operation{std::move(operation)}, producer::JobRef{"fixture.compose", ""},
            std::move(depends), nullptr, dependencies, nullptr, {}, {}, "");
    };
    raster_alpha_over_tests(base_path, wash_path, leaf, asset_layer, compose_with, read_rgba);
    raster_replace_composition_tests(base_path, wash_path, semi_pixels, leaf, asset_layer,
                                     compose_with, read_rgba);
    raster_negative_offset_tests(base_path, leaf, asset_layer, compose_with, read_rgba);
    raster_checked_crop_tests(base_path, leaf, asset_layer, compose_with, read_rgba);
    raster_undeclared_dependency_rejects_tests(base_path, leaf, asset_layer, compose_with);
    raster_zero_canvas_rejects_tests(base_path, asset_layer);
    raster_metrics_tests(wash_pixels, leaf, asset_layer, dependency, g4im_rgba, packed);
    raster_decode_tests(base_path);
    raster_profile_identity_tests(base_path, wash_path, asset_layer);
}

template <typename Execute, typename Pixel, typename ReadRgba, typename Source>
void g2d_cell_render_tests(const storage::ImmutableBuffer& palette,
                           const storage::ImmutableBuffer& character,
                           const storage::ImmutableBuffer& cells, const Execute& execute,
                           const Pixel& pixel, const ReadRgba& read_rgba, const Source& source) {
    // nitro.g2d.cell: render, origin, empty-cell policy, palette override.
    {
        producer::G2dCellOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.output = {"assets/generated/g2d/cell.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dCellResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr)
                PORTEMON_CHECK(result->path == "assets/generated/g2d/cell.g4im" &&
                               result->width == 8U && result->height == 8U &&
                               result->origin_x == 0 && result->origin_y == 0);
            PORTEMON_CHECK(pixel(read_rgba(artifact.value().outputs.front().blob), 8U, 3U, 3U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/g2d/cell.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.cell_id = 2U;
        auto shifted = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(shifted);
        if (shifted) {
            const auto* result = std::get_if<producer::G2dCellResult>(&shifted.value().result);
            PORTEMON_CHECK(result != nullptr && result->origin_x == -8 && result->width == 8U);
        }
        operation.cell_id = 1U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.cell"));
        operation.empty_cell = producer::G2dEmptyCellPolicy::transparent_pixel;
        auto transparent = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(transparent);
        if (transparent) {
            const auto* result = std::get_if<producer::G2dCellResult>(&transparent.value().result);
            PORTEMON_CHECK(result != nullptr && result->width == 1U && result->height == 1U &&
                           result->origin_x == 0 && result->origin_y == 0);
            PORTEMON_CHECK(pixel(read_rgba(transparent.value().outputs.front().blob), 1U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
        operation.empty_cell = producer::G2dEmptyCellPolicy::error;
        operation.cell_id = 0U;
        operation.palette_override = 1U;
        auto overridden = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(overridden);
        if (overridden)
            PORTEMON_CHECK(pixel(read_rgba(overridden.value().outputs.front().blob), 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
        operation.cell_id = 9U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.cell"));
    }
}

template <typename CellObject, typename Container, typename Execute, typename Source,
          typename U16le, typename U32le>
void g2d_cell_bank_tests(const storage::ImmutableBuffer& palette,
                         const storage::ImmutableBuffer& character,
                         const storage::ImmutableBuffer& cells, const CellObject& cell_object,
                         const Container& container, const Execute& execute, const Source& source,
                         const U16le& u16le, const U32le& u32le) {
    // nitro.g2d.cell_bank: every cell rendered in order at one palette
    // override; an empty cell in the bank fails the whole job.
    {
        const auto two_cells = bytes(container("RECN", "CEBK",
                                               u16le(2U) + u16le(0U) + u32le(0x18U) + u32le(0U) +
                                                   std::string(12U, '\0') + u16le(1U) + u16le(0U) +
                                                   u32le(0U) + u16le(1U) + u16le(0U) + u32le(6U) +
                                                   cell_object(0U) + cell_object(0x1f8U)));
        producer::G2dCellBankOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(two_cells);
        operation.palette_override = 1U;
        operation.cells_output = {"assets/generated/g2d/cells/", ".g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.cell-bank");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 2U);
            const auto* result = std::get_if<producer::G2dCellBankResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->cells.size() == 2U);
            if (result != nullptr && result->cells.size() == 2U) {
                PORTEMON_CHECK(result->cells[0].path == "assets/generated/g2d/cells/0.g4im" &&
                               result->cells[0].width == 8U && result->cells[0].height == 8U &&
                               result->cells[0].origin_x == 0);
                PORTEMON_CHECK(result->cells[1].path == "assets/generated/g2d/cells/1.g4im" &&
                               result->cells[1].origin_x == -8);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result,
                {"assets/generated/g2d/cells/0.g4im", "assets/generated/g2d/cells/1.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.cells = source(cells);
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.cell-bank"));
    }
}

void g2d_archive_scan_tests() {
    // nitro.g2d.archive_scan: supplied expectations agree with the
    // fabricated fact set; mismatched counts reject.
    {
        producer::G2dArchiveScanOperation operation;
        operation.archive_path = "a/0/6/8";
        operation.member_count = 3;
        operation.expected_characters = 1;
        operation.expected_palettes = 1;
        operation.expected_screens = 1;
        operation.expected_compressed = 1;
        operation.expected_raw = 2;
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        producer::G2dArchiveScanResult result;
        result.members = {{0U, "character", false}, {1U, "palette", true}, {2U, "screen", false}};
        PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                           producer::OperationResult{result}));
        PORTEMON_CHECK(
            producer::validate_operation_result_paths(producer::OperationResult{result}, {}));
        result.members[2].kind = "cell";
        PORTEMON_CHECK(!producer::validate_operation_result(producer::Operation{operation},
                                                            producer::OperationResult{result}));
        PORTEMON_CHECK(!producer::validate_operation_result_paths(producer::OperationResult{result},
                                                                  {"assets/generated/x.g4im"}));
    }
}

template <typename Execute, typename Pixel, typename ReadRgba, typename Source>
void g2d_tiles_arrangement_tests(const storage::ImmutableBuffer& palette,
                                 const storage::ImmutableBuffer& character, const Execute& execute,
                                 const Pixel& pixel, const ReadRgba& read_rgba,
                                 const Source& source) {
    // nitro.g2d.tiles: ordered arrangement with bank/flip, bounds rejects.
    {
        producer::G2dTilesOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.width_tiles = 2;
        operation.height_tiles = 2;
        operation.entries = {{2U, 1U, 0U, 0U, true, false, {}}, {0U, 0U, 1U, 1U, false, false, {}}};
        operation.output = {"assets/generated/g2d/tiles.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.tiles");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->width == 16U && result->height == 16U);
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            // Flipped tile 2 at dest (1,0): value 2 lands at local x=6.
            PORTEMON_CHECK(pixel(pixels, 16U, 14U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 15U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            // Tile 0 in bank 1 at dest (0,1): value 1 -> palette index 17.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 8U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
            // Unfilled cells stay transparent.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/g2d/tiles.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.entries.front().dest_x = 2U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.tiles"));
        operation.entries.front().dest_x = 1U;
        operation.entries.front().source_index = 9U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.tiles"));
    }
}

template <typename Container, typename Execute, typename Source, typename U16le, typename U32le>
void g2d_tiles_per_tile_bank_tests(const storage::ImmutableBuffer& palette,
                                   const storage::ImmutableBuffer& character,
                                   const Container& container, const Execute& execute,
                                   const Source& source, const U16le& u16le, const U32le& u32le) {
    // nitro.g2d.tiles per-tile source index: each tile renders under the
    // OBJ palette bank of the cell objects that reference it.
    const auto cell_bank = [&](const std::string& objects, std::uint16_t count) {
        return bytes(container("RECN", "CEBK",
                               u16le(1U) + u16le(0U) + u32le(0x18U) + u32le(0U) +
                                   std::string(12U, '\0') + u16le(count) + u16le(0U) + u32le(0U) +
                                   objects));
    };
    // Object attr2 = tile | bank << 12; attr1 = x.
    const auto object = [&](std::uint16_t x, std::uint16_t tile, std::uint16_t bank) {
        return u16le(0U) + u16le(x) + u16le(static_cast<std::uint16_t>(tile | (bank << 12U)));
    };
    producer::G2dTilesOperation operation;
    operation.character = source(character);
    operation.palette = source(palette);
    operation.all_tiles = true;
    operation.output = {"assets/generated/g2d/tiles.g4im"};
    operation.source_index_palette_base = 3U;
    operation.source_index_output = producer::FileOutput{"assets/generated/g2d/tiles.index.rgba8"};
    operation.source_index_per_tile = true;
    const auto sidecar = [](const producer::PreparedArtifact& artifact) {
        std::string raw;
        for (const auto& output : artifact.outputs) {
            if (output.path != "assets/generated/g2d/tiles.index.rgba8")
                continue;
            auto body = output.blob.materialize();
            if (body) {
                for (const std::byte value : body.value()->bytes())
                    raw.push_back(static_cast<char>(value));
            }
        }
        return raw;
    };
    operation.bank_cells = source(cell_bank(object(0U, 1U, 1U) + object(8U, 0U, 0U), 2U));
    auto artifact = execute(producer::Operation{operation}, "fixture.tiles-banks");
    PORTEMON_CHECK(artifact);
    if (artifact) {
        const std::string raw = sidecar(artifact.value());
        constexpr std::size_t sidecar_bytes = 768U;
        PORTEMON_CHECK(raw.size() == sidecar_bytes);
        if (raw.size() == sidecar_bytes) {
            const auto red = [&](std::size_t tile, std::size_t row, std::size_t column) {
                const std::size_t offset = tile * 256U + (row * 8U + column) * 4U;
                return static_cast<std::uint8_t>(raw[offset]);
            };
            // Tile 0: value 1 under bank 0; tile 1: value 2 under bank 1; tile 2 is
            // unreferenced (bank 0): value 1 then value 2.
            PORTEMON_CHECK(red(0U, 0U, 0U) == 3U + 1U);
            PORTEMON_CHECK(red(1U, 0U, 0U) == 3U + 16U + 2U);
            PORTEMON_CHECK(red(2U, 0U, 0U) == 3U + 1U && red(2U, 0U, 1U) == 3U + 2U);
        }
    }
    operation.bank_cells = source(cell_bank(object(0U, 1U, 1U) + object(8U, 1U, 0U), 2U));
    PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.tiles-banks"));
}

template <typename Execute, typename Source>
void g2d_animation_selection_tests(const storage::ImmutableBuffer& palette,
                                   const storage::ImmutableBuffer& character,
                                   const storage::ImmutableBuffer& cells,
                                   const storage::ImmutableBuffer& animation,
                                   const Execute& execute, const Source& source) {
    // nitro.g2d.animation: sequence/frame selection order and metadata.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.frame_ids = {1U, 0U};
        operation.frames_output = {"assets/generated/g2d/frames/", ".g4im", 1, 0, {}};
        auto artifact = execute(producer::Operation{operation}, "fixture.animation");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 2);
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->play_mode == "forward_loop" &&
                               result->loop_start_frame_idx == 1U);
                PORTEMON_CHECK(result->frames.size() == 2);
                if (result->frames.size() == 2) {
                    PORTEMON_CHECK(
                        result->frames[0].frame_id == 1U && result->frames[0].duration == 5U &&
                        result->frames[0].path == "assets/generated/g2d/frames/1.g4im" &&
                        result->frames[0].width == 8U && result->frames[0].origin_x == 0);
                    PORTEMON_CHECK(result->frames[1].frame_id == 0U &&
                                   result->frames[1].duration == 3U &&
                                   result->frames[1].path == "assets/generated/g2d/frames/0.g4im");
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result,
                {"assets/generated/g2d/frames/1.g4im", "assets/generated/g2d/frames/0.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/g2d/frames/1.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.frame_ids.clear();
        auto all = execute(producer::Operation{operation}, "fixture.animation");
        PORTEMON_CHECK(all);
        if (all) {
            const auto* result = std::get_if<producer::G2dAnimationResult>(&all.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 2 &&
                           result->frames[0].frame_id == 0U && result->frames[1].frame_id == 1U);
        }
        operation.frame_ids = {7U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation"));
        operation.frame_ids.clear();
        operation.sequence_id = 4U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation"));
    }
}

template <typename Execute, typename Source>
void g2d_animation_content_keyed_tests(const storage::ImmutableBuffer& palette,
                                       const storage::ImmutableBuffer& character,
                                       const storage::ImmutableBuffer& cells,
                                       const storage::ImmutableBuffer& animation,
                                       const Execute& execute, const Source& source) {
    // nitro.g2d.animation content-keyed frames: paths are sha1 of the
    // encoded frame bytes; both fixture frames render cell 0, so they
    // share one published output while keeping two result rows.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.sha1_frames_output =
            producer::Sha1FileOutput{"assets/generated/g2d/sha1-frames/", ".g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-sha1");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 1);
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 2);
            if (result != nullptr && result->frames.size() == 2) {
                const auto& frame = result->frames.front();
                PORTEMON_CHECK(producer::operation_detail::valid_sha1_file_path(
                                   frame.path, *operation.sha1_frames_output) &&
                               result->frames[1].path == frame.path &&
                               artifact.value().outputs.front().path == frame.path);
                PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                                   artifact.value().result));
                PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result,
                                                                         {frame.path}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        auto again = execute(producer::Operation{operation}, "fixture.animation-sha1");
        PORTEMON_CHECK(again && artifact &&
                       again.value().outputs.front().path == artifact.value().outputs.front().path);
        operation.sha1_frames_output->suffix = "g4im";
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.sha1_frames_output->suffix = ".g4im";
        operation.sha1_frames_output->directory = "assets/generated/../g2d/";
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.sha1_frames_output->directory = "assets/generated/g2d/sha1-frames/";
        operation.atlas_output = producer::FileOutput{"assets/generated/g2d/atlas.g4im"};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        // Admission rejects this combination (above), and central
        // result validation in execute_operation rejects the result
        // a direct call would produce, failing the job instead.
        auto invalid_combo = execute(producer::Operation{operation}, "fixture.animation-sha1");
        PORTEMON_CHECK(!invalid_combo);
    }
}

template <typename Execute, typename MakeScreen, typename Pixel, typename ReadRgba, typename Source>
void g2d_compose_palette_screen_tests(const storage::ImmutableBuffer& palette,
                                      const storage::ImmutableBuffer& character,
                                      const Execute& execute, const MakeScreen& make_screen,
                                      const Pixel& pixel, const ReadRgba& read_rgba,
                                      const Source& source) {
    // raster.compose palette copies + screen edits and frame-origin
    // placement: dest 0 <- bank 1 turns value 1 blue; an out-of-range or
    // alternate-reading screen copy fails.
    {
        producer::RasterComposeOperation operation;
        operation.width = 16;
        operation.height = 8;
        operation.output = {"assets/generated/g2d/copies.g4im"};
        producer::RasterLayer layer;
        layer.composition = producer::raster::Composition::replace;
        producer::RasterScreenLayer screen;
        screen.character = source(character);
        screen.palette = source(palette);
        screen.screen = source(make_screen(16U, 8U, {0U, 0U}));
        screen.transparent_zero = true;
        screen.palette_copies = {{0U, 1U, false}, {1U, 0U, false}};
        layer.screen = std::move(screen);
        operation.layers = {layer};
        auto artifact = execute(producer::Operation{operation}, "fixture.copies");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            // Tile 0 (value 1, bank 0) now reads copied bank 1 -> blue.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
        }
        auto& screen_ref = operation.layers.front().screen;
        if (screen_ref)
            screen_ref->palette_copies = {{0U, 1U, false}, {1U, 0U, false}, {0U, 0U, true}};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.copies"));
        if (screen_ref)
            screen_ref->palette_copies = {{5U, 0U, false}};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.copies"));
        // Screen-layer edits replay through the shared screen-edit owner.
        if (screen_ref) {
            screen_ref->palette_copies.clear();
            screen_ref->edits = {
                producer::G2dScreenEdit{1U, 1U, 1U, std::nullopt, std::nullopt, std::nullopt}};
        }
        auto edited = execute(producer::Operation{operation}, "fixture.copies");
        PORTEMON_CHECK(edited);
        if (edited) {
            const auto pixels = read_rgba(edited.value().outputs.front().blob);
            // Tile 1 solid value 2 at bank 1 -> index 18 (black in fixture).
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
        }
    }
}

template <typename Execute, typename Pixel, typename ReadRgba, typename Source>
void g2d_compose_animation_layer_tests(const storage::ImmutableBuffer& palette,
                                       const storage::ImmutableBuffer& character,
                                       const storage::ImmutableBuffer& cells,
                                       const storage::ImmutableBuffer& animation,
                                       const Execute& execute, const Pixel& pixel,
                                       const ReadRgba& read_rgba, const Source& source) {
    // raster.compose animation layer: sequence frame renders source-backed
    // and withOrigin sums the layer offset with the frame intrinsic origin
    // (cell layer with origin -8 placed at offset 8 lands at x=0).
    {
        producer::RasterComposeOperation operation;
        operation.width = 16;
        operation.height = 8;
        operation.output = {"assets/generated/g2d/anim-layer.g4im"};
        producer::RasterLayer animation_layer;
        animation_layer.composition = producer::raster::Composition::alpha_over;
        animation_layer.offset = producer::RasterOffset{8, 0};
        animation_layer.with_origin = true;
        producer::RasterAnimationLayer anim_layer;
        anim_layer.character = source(character);
        anim_layer.palette = source(palette);
        anim_layer.cell = source(cells);
        anim_layer.animation = source(animation);
        anim_layer.sequence_id = 0;
        anim_layer.frame_id = 0;
        animation_layer.animation = std::move(anim_layer);
        operation.layers = {animation_layer};
        auto artifact = execute(producer::Operation{operation}, "fixture.anim-layer");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
        }
        producer::RasterLayer cell_layer;
        cell_layer.composition = producer::raster::Composition::alpha_over;
        cell_layer.offset = producer::RasterOffset{8, 0};
        cell_layer.with_origin = true;
        producer::RasterCellLayer cell;
        cell.character = source(character);
        cell.palette = source(palette);
        cell.cell = source(cells);
        cell.cell_id = 2U;
        cell_layer.cell = std::move(cell);
        operation.layers = {cell_layer};
        auto shifted = execute(producer::Operation{operation}, "fixture.anim-layer");
        PORTEMON_CHECK(shifted);
        if (shifted) {
            const auto pixels = read_rgba(shifted.value().outputs.front().blob);
            // Offset 8 + intrinsic origin -8 = placement at x=0.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
        operation.layers.front().with_origin = false;
        auto absolute = execute(producer::Operation{operation}, "fixture.anim-layer");
        PORTEMON_CHECK(absolute);
        if (absolute) {
            const auto pixels = read_rgba(absolute.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
    }
}

template <typename Execute, typename Source>
void g2d_animation_file_binding_tests(const storage::ImmutableBuffer& palette,
                                      const storage::ImmutableBuffer& character,
                                      const storage::ImmutableBuffer& cells,
                                      const storage::ImmutableBuffer& animation,
                                      const Execute& execute, const Source& source) {
    // nitro.g2d.animation file binding: exactly one frame at a literal
    // path; empty-cell frames publish the transparent pixel and flag it.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.frame_ids = {1U};
        operation.frames_output = {"", "", 0, 0, "assets/generated/g2d/single.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-file");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 1 &&
                           result->frames[0].path == "assets/generated/g2d/single.g4im" &&
                           !result->frames[0].empty_cell);
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        operation.frame_ids = {0U, 1U};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation-file"));
    }
}

template <typename Execute, typename Pixel, typename ReadRgba, typename Source>
void g2d_frame_masks_tests(const storage::ImmutableBuffer& palette,
                           const storage::ImmutableBuffer& character,
                           const storage::ImmutableBuffer& cells,
                           const storage::ImmutableBuffer& animation, const Execute& execute,
                           const Pixel& pixel, const ReadRgba& read_rgba, const Source& source) {
    // G2D-1 regression: frameMasks renders through the slot-window
    // remap (owned palette entries); cell 0 draws palette slot 1, so
    // with window [1,2) every drawn pixel masks white.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.frame_ids = {0U};
        operation.frames_output = {"assets/generated/g2d/mask-frames/", ".g4im", 1, 0, {}};
        operation.mask_frames_output =
            producer::IdOutput{"assets/generated/g2d/mask-frames-mask/", ".g4im", 1, 0, ""};
        operation.mask_slot_offset = 1U;
        operation.mask_slot_count = 1U;
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-masks");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 1 &&
                           result->frames[0].mask_path ==
                               "assets/generated/g2d/mask-frames-mask/0.g4im");
            PORTEMON_CHECK(artifact.value().outputs.size() == 2U);
            if (artifact.value().outputs.size() == 2U)
                PORTEMON_CHECK(pixel(read_rgba(artifact.value().outputs[1].blob), 8U, 3U, 3U) ==
                               (std::array<std::uint8_t, 4>{255, 255, 255, 255}));
        }
        // Slot outside the window: drawn pixels stay transparent.
        operation.mask_slot_offset = 5U;
        auto outside = execute(producer::Operation{operation}, "fixture.animation-masks");
        PORTEMON_CHECK(outside);
        if (outside && outside.value().outputs.size() == 2U)
            PORTEMON_CHECK(pixel(read_rgba(outside.value().outputs[1].blob), 8U, 3U, 3U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
    }
}

template <typename Execute, typename Source>
void g2d_palette_operation_tests(const storage::ImmutableBuffer& palette, const Execute& execute,
                                 const Source& source) {
    // nitro.g2d.palette: ordered bank/entry selection, absolute indices.
    {
        producer::G2dPaletteOperation operation;
        operation.palette = source(palette);
        operation.banks = {1U, 0U};
        operation.entries = std::vector<std::uint32_t>{1U};
        auto artifact = execute(producer::Operation{operation}, "fixture.palette");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.empty());
            const auto* result = std::get_if<producer::G2dPaletteResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 2);
            if (result != nullptr && result->entries.size() == 2) {
                PORTEMON_CHECK(result->entries[0].bank == 1U && result->entries[0].index == 17U &&
                               result->entries[0].r == 0U && result->entries[0].g == 0U &&
                               result->entries[0].b == 255U && result->entries[0].a == 255U);
                PORTEMON_CHECK(result->entries[1].bank == 0U && result->entries[1].index == 1U &&
                               result->entries[1].r == 255U && result->entries[1].g == 0U);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.entries.reset();
        operation.banks = {0U};
        auto bank = execute(producer::Operation{operation}, "fixture.palette");
        PORTEMON_CHECK(bank);
        if (bank) {
            const auto* result = std::get_if<producer::G2dPaletteResult>(&bank.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 16);
        }
        operation.banks = {5U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.palette"));
    }
}

template <typename Execute, typename MakeScreen, typename Pixel, typename ReadRgba>
void g2d_screen_extension_tests(const storage::ImmutableBuffer& palette,
                                const storage::ImmutableBuffer& character, const Execute& execute,
                                const MakeScreen& make_screen, const Pixel& pixel,
                                const ReadRgba& read_rgba) {
    // nitro.g2d.screen extensions: checked edits plus tile region.
    {
        producer::G2dScreen operation;
        operation.layout = producer::g2d::ScreenLayout::linear;
        operation.character = character;
        operation.palette = palette;
        operation.screen = make_screen(16U, 16U, {0U, 0U, 0U, 0U});
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/g2d/screen.g4im"};
        operation.edits = {producer::G2dScreenEdit{1U, 2U, 0U, true, std::nullopt, std::nullopt}};
        operation.region = producer::G2dScreenRegion{1U, 0U, 1U, 2U};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixels.size() == std::size_t{8U} * 16U * 4U);
            if (pixels.size() == std::size_t{8U} * 16U * 4U) {
                // Edited tile 2 flipped at the top; plain tile 0 below.
                PORTEMON_CHECK(pixel(pixels, 8U, 6U, 0U) ==
                               (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 8U, 7U, 0U) ==
                               (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                               (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
                PORTEMON_CHECK(pixel(pixels, 8U, 0U, 8U) ==
                               (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.edits.front().index = 4U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.screen"));
        operation.edits.front().index = 1U;
        operation.region = producer::G2dScreenRegion{1U, 1U, 2U, 1U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.screen"));
    }
}

template <typename Execute, typename MakeScreen, typename Pixel, typename ReadRgba>
void g2d_screen_compose_tests(const storage::ImmutableBuffer& palette,
                              const storage::ImmutableBuffer& character, const Execute& execute,
                              const MakeScreen& make_screen, const Pixel& pixel,
                              const ReadRgba& read_rgba) {
    // nitro.g2d.screen compose: blank plane plus an overlay blit, then
    // a palette edit on the composed plane-linear entry.
    {
        producer::G2dScreen operation;
        operation.layout = producer::g2d::ScreenLayout::linear;
        operation.character = character;
        operation.palette = palette;
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/g2d/compose.g4im"};
        producer::G2dScreenCompose compose;
        compose.width_tiles = 2;
        compose.height_tiles = 2;
        compose.blank = true;
        producer::G2dScreenOverlay overlay;
        overlay.screen = make_screen(16U, 16U, {1U, 1U, 1U, 1U});
        overlay.x = 1;
        overlay.y = 0;
        compose.overlays = {overlay};
        operation.compose = compose;
        operation.edits = {producer::G2dScreenEdit{1U, std::nullopt, 1U, std::nullopt, std::nullopt,
                                                   std::nullopt}};
        auto artifact = execute(producer::Operation{operation}, "fixture.compose");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixels.size() == std::size_t{16U} * 16U * 4U);
            if (pixels.size() == std::size_t{16U} * 16U * 4U) {
                // Blank column stays transparent; edited entry draws
                // tile 1 through palette bank 1 (index 17 = blue).
                // Fixture tile 0 is solid value 1, so blank entries draw red.
                PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                               (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                               (std::array<std::uint8_t, 4>{0, 0, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 16U, 8U, 8U) ==
                               (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.edits.front().index = 4U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.compose"));
    }
}

template <typename Execute, typename MakeScreen>
void g2d_screen_content_keyed_tests(const storage::ImmutableBuffer& palette,
                                    const storage::ImmutableBuffer& character,
                                    const Execute& execute, const MakeScreen& make_screen) {
    // nitro.g2d.screen content-keyed output: path is sha1 of the
    // encoded bytes under the declared directory/suffix.
    {
        producer::G2dScreen operation;
        operation.layout = producer::g2d::ScreenLayout::linear;
        operation.character = character;
        operation.palette = palette;
        operation.screen = make_screen(16U, 16U, {0U, 0U, 0U, 0U});
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.sha1_output =
            producer::Sha1FileOutput{"assets/generated/field/effects/textures/", ".g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen-sha1");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dScreenResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(producer::operation_detail::valid_sha1_file_path(
                                   result->path, *operation.sha1_output) &&
                               result->width == 16U && result->height == 16U &&
                               artifact.value().outputs.front().path == result->path);
                PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                                   artifact.value().result));
                PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result,
                                                                         {result->path}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        auto again = execute(producer::Operation{operation}, "fixture.screen-sha1");
        PORTEMON_CHECK(again && artifact &&
                       again.value().outputs.front().path == artifact.value().outputs.front().path);
        operation.output = {"assets/generated/g2d/also-file.g4im"};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        auto invalid_combo = execute(producer::Operation{operation}, "fixture.screen-sha1");
        PORTEMON_CHECK(!invalid_combo);
    }
}

template <typename Execute, typename Source, typename U16le, typename U32le>
void g2d_message_entries_tests(const Execute& execute, const Source& source, const U16le& u16le,
                               const U32le& u32le) {
    // hgss.message_entries: MAT archive bytes and committed G4MSG.
    {
        std::vector<std::byte> member(16U);
        const auto put_u16 = [&member](std::size_t offset, std::uint16_t value) {
            member[offset] = static_cast<std::byte>(value & 0xffU);
            member[offset + 1U] = static_cast<std::byte>(value >> 8U);
        };
        const auto put_u32 = [&member](std::size_t offset, std::uint32_t value) {
            for (std::size_t index = 0; index < 4U; ++index)
                member[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
        };
        put_u16(0U, 1U);
        put_u16(2U, 0U);
        put_u32(4U, 12U);
        put_u32(8U, 2U);
        std::uint32_t seed = 596947U % 65536U;
        put_u16(12U, static_cast<std::uint16_t>(0x0041U ^ seed));
        seed = (seed + 18749U) % 65536U;
        put_u16(14U, static_cast<std::uint16_t>(0xffffU ^ seed));
        // Minimal one-member NARC around the MAT member.
        std::string narc = "NARC" + u16le(0xfffeU) + u16le(0x0100U);
        const std::string btaf = "BTAF" + u32le(20U) + u16le(1U) + u16le(0U) + u32le(0U) +
                                 u32le(static_cast<std::uint32_t>(member.size()));
        const std::string gmif =
            "GMIF" + u32le(static_cast<std::uint32_t>(8U + member.size())) +
            std::string(static_cast<const char*>(static_cast<const void*>(member.data())),
                        member.size());
        narc += u32le(static_cast<std::uint32_t>(16U + btaf.size() + gmif.size())) + u16le(16U) +
                u16le(2U) + btaf + gmif;
        producer::MessageEntriesOperation operation;
        operation.archive = source(bytes(narc));
        operation.bank_id = 0U;
        operation.message_ids = {0U};
        operation.charmap_version = "fixture-v1";
        operation.glyphs = {{0x0041U, "A"}};
        operation.control_names = {{0x0201U, "PAUSE"}};
        auto artifact = execute(producer::Operation{operation}, "fixture.messages");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::MessageEntriesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 1);
            if (result != nullptr && result->entries.size() == 1) {
                PORTEMON_CHECK(result->entries[0].id == 0U && result->entries[0].text == "A");
                PORTEMON_CHECK(result->entries[0].tokens ==
                               (std::vector<std::uint16_t>{0x0041U, 0xffffU, 1U}));
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.message_ids = {5U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.messages"));
        // Committed G4MSG through an explicit AssetRef dependency.
        auto compiled = producer::messages::compile_bank(member, 3U, {{0x0041U, "A"}});
        PORTEMON_CHECK(compiled);
        if (compiled) {
            const producer::JobRef leaf{"fixture.bank", ""};
            auto blob = storage::StoredBlob::pack(bytes(std::string_view(
                static_cast<const char*>(static_cast<const void*>(compiled.value().data())),
                compiled.value().size())));
            PORTEMON_CHECK(blob);
            std::vector<producer::DependencyArtifact> dependencies;
            if (blob)
                dependencies.push_back(producer::DependencyArtifact{
                    leaf,
                    std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
                    {{"assets/generated/fixture/bank.g4msg", std::move(blob).value()}}});
            producer::MessageEntriesOperation from_asset;
            from_asset.asset_ref =
                producer::RasterAssetRef{"fixture.bank", "", "assets/generated/fixture/bank.g4msg"};
            from_asset.message_ids = {0U};
            from_asset.charmap_version = "fixture-v1";
            from_asset.glyphs = operation.glyphs;
            from_asset.control_names = operation.control_names;
            auto via_asset = execute(producer::Operation{from_asset}, "fixture.messages", {leaf},
                                     std::move(dependencies));
            PORTEMON_CHECK(via_asset);
            if (via_asset) {
                const auto* result =
                    std::get_if<producer::MessageEntriesResult>(&via_asset.value().result);
                PORTEMON_CHECK(result != nullptr && result->entries.size() == 1 &&
                               result->entries[0].text == "A");
            }
            PORTEMON_CHECK(!execute(producer::Operation{from_asset}, "fixture.messages", {}, {}));
        }
    }
}

template <typename Execute, typename Pixel, typename ReadRgba, typename Source>
void g2d_tiles_entry_remap_tests(const storage::ImmutableBuffer& palette,
                                 const storage::ImmutableBuffer& character, const Execute& execute,
                                 const Pixel& pixel, const ReadRgba& read_rgba,
                                 const Source& source) {
    // nitro.g2d.tiles entry remap: listed values draw through the mapped
    // palette index; unlisted values stay transparent.
    {
        producer::G2dTilesOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.width_tiles = 1;
        operation.height_tiles = 1;
        producer::G2dTileEntry entry;
        entry.source_index = 2;
        entry.remap = {{1U, 2U}, {2U, 1U}};
        operation.entries = {entry};
        operation.output = {"assets/generated/g2d/remap.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.remap");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 1U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 2U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        entry.remap = {{1U, 2U}};
        operation.entries = {entry};
        auto partial = execute(producer::Operation{operation}, "fixture.remap");
        PORTEMON_CHECK(partial);
        if (partial) {
            const auto pixels = read_rgba(partial.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 1U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
        // A listed remap for value 0 draws through the mapped index
        // (the count-digit background class); unlisted zero stays
        // transparent.
        entry.remap = {{0U, 17U}, {1U, 2U}};
        operation.entries = {entry};
        auto zero_mapped = execute(producer::Operation{operation}, "fixture.remap");
        PORTEMON_CHECK(zero_mapped);
        if (zero_mapped) {
            const auto pixels = read_rgba(zero_mapped.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 2U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 1U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
    }
}

template <typename Execute, typename Pixel, typename ReadRgba, typename Source>
void g2d_compose_solid_layers_tests(const storage::ImmutableBuffer& palette, const Execute& execute,
                                    const Pixel& pixel, const ReadRgba& read_rgba,
                                    const Source& source) {
    // raster.compose solid layers: palette-entry fills at explicit offsets.
    {
        producer::RasterComposeOperation operation;
        operation.width = 8;
        operation.height = 4;
        producer::RasterLayer edge;
        edge.solid = producer::RasterSolidLayer{source(palette), 8U, 1U, 0U, 2U};
        edge.offset = producer::RasterOffset{0, 0};
        producer::RasterLayer body;
        body.solid = producer::RasterSolidLayer{source(palette), 8U, 2U, 0U, 1U};
        body.offset = producer::RasterOffset{0, 1};
        operation.layers = {edge, body};
        operation.output = {"assets/generated/g2d/solid.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.solid");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 7U, 1U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 3U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
    }
}

template <typename Execute, typename Source>
void g2d_animation_metadata_tests(const storage::ImmutableBuffer& animation, const Execute& execute,
                                  const Source& source) {
    // nitro.g2d.animation_metadata: sequence/frame timing projection.
    {
        producer::G2dAnimationMetadataOperation operation;
        operation.animation = source(animation);
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-metadata");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.empty());
            const auto* result =
                std::get_if<producer::G2dAnimationMetadataResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->sequences.size() == 1);
                if (result->sequences.size() == 1) {
                    const auto& sequence = result->sequences.front();
                    PORTEMON_CHECK(
                        sequence.sequence_id == 0U && sequence.play_mode == "forward_loop" &&
                        sequence.loop_start_frame_idx == 1U && sequence.frames.size() == 2);
                    if (sequence.frames.size() == 2)
                        PORTEMON_CHECK(
                            sequence.frames[0].frame_id == 0U && sequence.frames[0].cell == 0U &&
                            sequence.frames[0].duration == 3U &&
                            sequence.frames[0].element == "none" &&
                            sequence.frames[0].scale_x == 1.0 &&
                            sequence.frames[0].rotation == 0.0 &&
                            sequence.frames[1].frame_id == 1U && sequence.frames[1].duration == 5U);
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.sequence_ids = {7U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation-metadata"));
    }
}

template <typename Execute, typename Pixel, typename ReadRgba, typename Source>
void g2d_raster_pack_tests(const storage::ImmutableBuffer& palette, const Execute& execute,
                           const Pixel& pixel, const ReadRgba& read_rgba, const Source& source) {
    // raster.pack: ordered images packed left to right, wrapping at the
    // canvas width, with per-frame rects in input order.
    {
        const auto solid_layer = [&](std::uint32_t index) {
            producer::RasterLayer layer;
            layer.solid = producer::RasterSolidLayer{source(palette), 2U, 2U, 0U, index};
            return layer;
        };
        producer::RasterPackOperation operation;
        operation.width = 3;
        operation.output = {"assets/generated/raster/packed.g4im"};
        operation.images = {solid_layer(1U), solid_layer(2U)};
        auto artifact = execute(producer::Operation{operation}, "fixture.pack");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::RasterPackResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->path == "assets/generated/raster/packed.g4im" &&
                               result->width == 3U && result->height == 4U &&
                               result->frames.size() == 2);
                if (result->frames.size() == 2) {
                    PORTEMON_CHECK(result->frames[0].x == 0U && result->frames[0].y == 0U &&
                                   result->frames[0].width == 2U && result->frames[0].height == 2U);
                    PORTEMON_CHECK(result->frames[1].x == 0U && result->frames[1].y == 2U &&
                                   result->frames[1].width == 2U && result->frames[1].height == 2U);
                }
            }
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 3U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 3U, 2U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(pixel(pixels, 3U, 0U, 2U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/packed.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation},
                producer::OperationResult{producer::RasterPackResult{
                    "assets/generated/raster/packed.g4im",
                    3U,
                    4U,
                    {producer::RasterPackFrameResult{2U, 0U, 2U, 2U},
                     producer::RasterPackFrameResult{0U, 2U, 2U, 2U}}}}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.width = 1;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.pack"));
    }
}

void g2d_decode_rejects_tests(const storage::ImmutableBuffer& palette,
                              const storage::ImmutableBuffer& character,
                              const storage::ImmutableBuffer& cells) {
    // Decode: closed fields on the new operations, plus a valid cell.
    {
        const auto number = [](double value) {
            auto parsed = InputValue::number(value);
            PORTEMON_CHECK(parsed);
            return std::move(parsed).value();
        };
        const auto byte_source_value = [](const storage::ImmutableBuffer& body) {
            auto data = InputValue::bytes(body);
            PORTEMON_CHECK(data);
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("bytes"));
            fields.push_back(data ? std::move(data).value() : InputValue::string(""));
            return table({std::string("kind"), std::string("data")}, std::move(fields));
        };
        const auto empty = table({}, {});
        std::vector<InputValue> source_fields;
        source_fields.push_back(byte_source_value(character));
        source_fields.push_back(byte_source_value(palette));
        source_fields.push_back(byte_source_value(cells));
        auto cell_sources =
            table({std::string("character"), std::string("palette"), std::string("cells")},
                  std::move(source_fields));
        std::vector<InputValue> param_fields;
        param_fields.push_back(number(0));
        param_fields.push_back(InputValue::string("transparent_pixel"));
        auto cell_params =
            table({std::string("cellId"), std::string("emptyCell")}, std::move(param_fields));
        std::vector<InputValue> output_fields;
        output_fields.push_back(InputValue::string("file"));
        output_fields.push_back(InputValue::string("assets/generated/g2d/cell.g4im"));
        auto image_output =
            table({std::string("kind"), std::string("path")}, std::move(output_fields));
        std::vector<InputValue> outputs_fields;
        outputs_fields.push_back(std::move(image_output));
        auto cell_outputs = table({std::string("image")}, std::move(outputs_fields));
        auto decoded_cell =
            producer::decode_operation("nitro.g2d.cell", cell_sources, cell_params, cell_outputs);
        PORTEMON_CHECK(decoded_cell);
        if (decoded_cell) {
            const auto* operation = std::get_if<producer::G2dCellOperation>(&decoded_cell.value());
            PORTEMON_CHECK(operation != nullptr && operation->cell_id == 0U &&
                           operation->empty_cell ==
                               producer::G2dEmptyCellPolicy::transparent_pixel);
            PORTEMON_CHECK(producer::validate_selector(decoded_cell.value(), empty));
        }
        // Unknown empty-cell policy and unknown parameter reject.
        std::vector<InputValue> bad_fields;
        bad_fields.push_back(number(0));
        bad_fields.push_back(InputValue::string("hide"));
        auto bad_params =
            table({std::string("cellId"), std::string("emptyCell")}, std::move(bad_fields));
        PORTEMON_CHECK(
            !producer::decode_operation("nitro.g2d.cell", cell_sources, bad_params, cell_outputs));
        std::vector<InputValue> extra_fields;
        extra_fields.push_back(number(0));
        extra_fields.push_back(number(1));
        auto extra_params =
            table({std::string("cellId"), std::string("role")}, std::move(extra_fields));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.cell", cell_sources, extra_params,
                                                   cell_outputs));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.unknown", cell_sources, cell_params,
                                                   cell_outputs));
    }
}

void g2d_extension_operation_tests() {
    // Independent synthetic NCGR/NCLR/NSCR/NCER/NANR fixtures (container
    // bytes built here, not by the code under test) plus a local G4IM
    // reader, mirroring the raster tests' independence discipline.
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    // Palette: 4bpp, 32 colors. Index 1 = red word, 2 = green, 17 = blue.
    std::string palette_words;
    for (std::uint32_t index = 0; index < 32U; ++index) {
        std::uint16_t word = 0;
        if (index == 1U)
            word = 0x001fU;
        else if (index == 2U)
            word = 0x03e0U;
        else if (index == 17U)
            word = 0x7c00U;
        palette_words += u16le(word);
    }
    const auto palette = bytes(
        container("NCLR", "PLTT",
                  std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + palette_words));
    // Character: tile 0 solid value 1, tile 1 solid value 2, tile 2 has
    // value 1 at x=0 and value 2 at x=1 on every row.
    std::string tile2;
    for (int row = 0; row < 8; ++row)
        tile2 += std::string("\x21\0\0\0", 4);
    const auto character = bytes(container(
        "RGCN", "CHAR",
        u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) + u32le(96U) +
            u32le(0x18U) + std::string(32U, '\x11') + std::string(32U, '\x22') + tile2));
    const auto make_screen = [&](std::uint16_t width, std::uint16_t height,
                                 const std::vector<std::uint16_t>& entries) {
        std::string payload = u16le(width) + u16le(height) + u32le(0U) +
                              u32le(static_cast<std::uint32_t>(entries.size() * 2U));
        for (const std::uint16_t entry : entries)
            payload += u16le(entry);
        return bytes(container("RCSN", "SCRN", payload));
    };
    // NCER: cell 0 = one 8x8 object (tile 0, palette 0) at (0,0); cell 1 =
    // empty; cell 2 = one 8x8 object at (-8, 0).
    const auto cell_object = [&](std::uint16_t x_bits) {
        return u16le(0U) + u16le(x_bits) + u16le(0U);
    };
    const auto cells = bytes(
        container("RECN", "CEBK",
                  u16le(3U) + u16le(0U) + u32le(0x18U) + u32le(0U) + std::string(12U, '\0') +
                      u16le(1U) + u16le(0U) + u32le(0U) + u16le(0U) + u16le(0U) + u32le(0U) +
                      u16le(1U) + u16le(0U) + u32le(6U) + cell_object(0U) + cell_object(0x1f8U)));
    // NANR: one forward_loop sequence, loop start 1, frames cell 0 with
    // durations 3 and 5.
    const auto animation = bytes(container(
        "RNAN", "ABNK",
        u16le(1U) + u16le(2U) + u32le(0x18U) + u32le(0x28U) + u32le(0x38U) + std::string(8U, '\0') +
            u16le(2U) + u16le(1U) + u32le(0x00010000U) + u32le(2U) + u32le(0U) + u32le(0U) +
            u16le(3U) + u16le(0U) + u32le(2U) + u16le(5U) + u16le(0U) + u16le(0U) + u16le(0U)));
    const auto source = [](storage::ImmutableBuffer body) {
        return producer::RasterSourceInput{std::move(body), std::nullopt};
    };
    const auto read_rgba = [](const storage::StoredBlob& blob) {
        std::vector<std::uint8_t> pixels;
        auto body = blob.materialize();
        if (!body || body.value()->bytes().size() < 24U)
            return pixels;
        const auto raw = body.value()->bytes();
        const auto byte_at = [&raw](std::size_t offset) {
            return std::to_integer<unsigned>(raw[offset]);
        };
        const auto u32_at = [&byte_at](std::size_t offset) {
            return byte_at(offset) | (byte_at(offset + 1U) << 8U) | (byte_at(offset + 2U) << 16U) |
                   (byte_at(offset + 3U) << 24U);
        };
        const std::size_t width = u32_at(8U);
        const std::size_t height = u32_at(12U);
        const std::size_t mode = byte_at(6U);
        const std::size_t colors = u32_at(16U);
        pixels.assign(width * height * 4U, 0U);
        for (std::size_t pixel = 0; pixel < width * height; ++pixel) {
            if (mode == 2U) {
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + pixel * 4U + channel));
            } else {
                const std::size_t slot = byte_at(24U + colors * 4U + pixel);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    const auto pixel = [](const std::vector<std::uint8_t>& pixels, std::size_t width, std::size_t x,
                          std::size_t y) {
        const std::size_t at = (y * width + x) * 4U;
        return (std::array<std::uint8_t, 4>{pixels[at], pixels[at + 1U], pixels[at + 2U],
                                            pixels[at + 3U]});
    };
    const auto execute = [](const producer::Operation& operation, const std::string& family,
                            std::vector<producer::JobRef> depends = {},
                            std::vector<producer::DependencyArtifact> dependencies = {}) {
        return producer::execute_operation(operation, producer::JobRef{family, ""},
                                           std::move(depends), nullptr, std::move(dependencies),
                                           nullptr, {}, {}, "");
    };
    g2d_cell_render_tests(palette, character, cells, execute, pixel, read_rgba, source);
    g2d_cell_bank_tests(palette, character, cells, cell_object, container, execute, source, u16le,
                        u32le);
    g2d_archive_scan_tests();
    g2d_tiles_arrangement_tests(palette, character, execute, pixel, read_rgba, source);
    g2d_tiles_per_tile_bank_tests(palette, character, container, execute, source, u16le, u32le);
    g2d_animation_selection_tests(palette, character, cells, animation, execute, source);
    g2d_animation_content_keyed_tests(palette, character, cells, animation, execute, source);
    g2d_compose_palette_screen_tests(palette, character, execute, make_screen, pixel, read_rgba,
                                     source);
    g2d_compose_animation_layer_tests(palette, character, cells, animation, execute, pixel,
                                      read_rgba, source);
    g2d_animation_file_binding_tests(palette, character, cells, animation, execute, source);
    g2d_frame_masks_tests(palette, character, cells, animation, execute, pixel, read_rgba, source);
    g2d_palette_operation_tests(palette, execute, source);
    g2d_screen_extension_tests(palette, character, execute, make_screen, pixel, read_rgba);
    g2d_screen_compose_tests(palette, character, execute, make_screen, pixel, read_rgba);
    g2d_screen_content_keyed_tests(palette, character, execute, make_screen);
    g2d_message_entries_tests(execute, source, u16le, u32le);
    g2d_tiles_entry_remap_tests(palette, character, execute, pixel, read_rgba, source);
    g2d_compose_solid_layers_tests(palette, execute, pixel, read_rgba, source);
    g2d_animation_metadata_tests(animation, execute, source);
    g2d_raster_pack_tests(palette, execute, pixel, read_rgba, source);
    g2d_decode_rejects_tests(palette, character, cells);
}

// S1 model-extension fixtures (independent synthetic BMD0/TEX0/NSBCA builders).

void shared_g2d_screen_renderer_rejects_malformed_blocks() {
    const storage::ImmutableBuffer malformed = bytes("not-g2d");
    const auto rendered =
        producer::g2d::render_screen(malformed->bytes(), malformed->bytes(), malformed->bytes(),
                                     producer::g2d::ScreenLayout::linear, true, false, nullptr);
    PORTEMON_CHECK(!rendered);
}

void shared_g2d_renderer_uses_canonical_rgb555_expansion() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto palette = bytes(container("NCLR", "PLTT",
                                         std::string("\x03\0", 2) + u16le(3U) + u32le(0U) +
                                             u32le(12U) + u16le(0U) + u16le(3U) + u16le(31U)));
    const auto character = bytes(container("RGCN", "CHAR",
                                           u16le(8U) + u16le(0x20U) + u32le(3U) + u16le(0U) +
                                               u16le(0U) + u32le(0U) + u32le(32U) + u32le(0x18U) +
                                               std::string("\x21", 1) + std::string(31U, '\0')));
    const auto screen =
        bytes(container("RCSN", "SCRN", u16le(8U) + u16le(8U) + u32le(0U) + u32le(2U) + u16le(0U)));
    const auto rendered =
        producer::g2d::render_screen(character->bytes(), palette->bytes(), screen->bytes(),
                                     producer::g2d::ScreenLayout::linear, true, true, nullptr);
    PORTEMON_CHECK(rendered);
    if (!rendered)
        return;
    const auto raw = rendered.value()->bytes();
    PORTEMON_CHECK(raw.size() >= 24U + 3U * 4U + 64U);
    if (raw.size() < 24U + 3U * 4U + 64U)
        return;
    const auto channel = [&raw](std::size_t color, std::size_t component) {
        return std::to_integer<std::uint8_t>(raw[24U + color * 4U + component]);
    };
    PORTEMON_CHECK(channel(0U, 0U) == 25U && channel(0U, 3U) == 255U);
    PORTEMON_CHECK(channel(1U, 0U) == 255U && channel(1U, 3U) == 255U);
    PORTEMON_CHECK(channel(2U, 0U) == 0U && channel(2U, 3U) == 255U);
}

void shared_g2d_screen_layout_orders_512_wide_entries() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto palette = bytes(container("NCLR", "PLTT",
                                         std::string("\x03\0", 2) + u16le(3U) + u32le(0U) +
                                             u32le(12U) + u16le(0U) + u16le(3U) + u16le(31U)));
    // Tile 0 is blank, tile 1 is solid palette color 1.
    const auto character = bytes(container("RGCN", "CHAR",
                                           u16le(8U) + u16le(0x20U) + u32le(3U) + u16le(0U) +
                                               u16le(0U) + u32le(0U) + u32le(64U) + u32le(0x18U) +
                                               std::string(32U, '\0') + std::string(32U, '\x11')));
    // 512x256 text screen: the second stored 32x32-tile block starts at
    // entry 1024 and holds tile 1 first.
    std::string entries(4096U, '\0');
    entries[2048U] = '\x01';
    const auto screen = bytes(
        container("RCSN", "SCRN", u16le(512U) + u16le(256U) + u32le(0U) + u32le(4096U) + entries));
    const auto alpha_at = [](const producer::raster::Image& image, std::size_t x, std::size_t y) {
        return image.pixels[(y * static_cast<std::size_t>(image.width) + x) * 4U + 3U];
    };
    const auto blocked = producer::g2d::render_screen_image(
        character->bytes(), palette->bytes(), screen->bytes(),
        producer::g2d::ScreenLayout::hardware_blocks, true, false, nullptr);
    PORTEMON_CHECK(blocked);
    if (blocked) {
        PORTEMON_CHECK(blocked.value().width == 512U && blocked.value().height == 256U);
        PORTEMON_CHECK(alpha_at(blocked.value(), 256U, 0U) == 255U);
        PORTEMON_CHECK(alpha_at(blocked.value(), 0U, 128U) == 0U);
    }
    const auto linear = producer::g2d::render_screen_image(
        character->bytes(), palette->bytes(), screen->bytes(), producer::g2d::ScreenLayout::linear,
        true, false, nullptr);
    PORTEMON_CHECK(linear);
    if (linear) {
        PORTEMON_CHECK(alpha_at(linear.value(), 256U, 0U) == 0U);
        PORTEMON_CHECK(alpha_at(linear.value(), 0U, 128U) == 255U);
    }
}

void lz10_auto_operation_tests() {
    const auto as_string = [](const storage::ImmutableBuffer& buffer) {
        const auto raw = buffer->bytes();
        return std::string(static_cast<const char*>(static_cast<const void*>(raw.data())),
                           raw.size());
    };
    // Auto mode mirrors the oracle unwrap rule: a 0x10 lead byte always
    // attempts an LZ10 decode; any other lead byte stays raw.
    const std::string plain = "RGCN-fixture-bytes";
    const auto raw_result =
        producer::decompress_g2d_source(bytes(plain), producer::Lz10Mode::auto_detect);
    PORTEMON_CHECK(raw_result && as_string(raw_result.value()) == plain);
    PORTEMON_CHECK(!producer::decompress_g2d_source(bytes(plain), producer::Lz10Mode::strict));
    const auto none_result =
        producer::decompress_g2d_source(bytes(plain), producer::Lz10Mode::none);
    PORTEMON_CHECK(none_result && as_string(none_result.value()) == plain);
    std::string compressed;
    compressed.push_back('\x10');
    compressed.push_back(static_cast<char>(plain.size()));
    compressed.push_back('\0');
    compressed.push_back('\0');
    std::size_t offset = 0;
    while (offset < plain.size()) {
        compressed.push_back('\0');
        compressed += plain.substr(offset, 8);
        offset += 8;
    }
    const auto auto_result =
        producer::decompress_g2d_source(bytes(compressed), producer::Lz10Mode::auto_detect);
    PORTEMON_CHECK(auto_result && as_string(auto_result.value()) == plain);
    const auto strict_result =
        producer::decompress_g2d_source(bytes(compressed), producer::Lz10Mode::strict);
    PORTEMON_CHECK(strict_result && as_string(strict_result.value()) == plain);
    const auto identity_result =
        producer::decompress_g2d_source(bytes(compressed), producer::Lz10Mode::none);
    PORTEMON_CHECK(identity_result && as_string(identity_result.value()) == compressed);
    // A raw member that merely starts with 0x10 but is not a valid LZ10
    // stream fails under auto exactly as the oracle unwrap fails.
    std::string bogus = "\x10";
    bogus += "not-a-valid-lz10-stream-at-all";
    PORTEMON_CHECK(!producer::decompress_g2d_source(bytes(bogus), producer::Lz10Mode::auto_detect));
    PORTEMON_CHECK(!producer::decompress_g2d_source(bytes(bogus), producer::Lz10Mode::strict));
    const auto bogus_raw = producer::decompress_g2d_source(bytes(bogus), producer::Lz10Mode::none);
    PORTEMON_CHECK(bogus_raw && as_string(bogus_raw.value()) == bogus);
}

} // namespace

void producer_operation_raster_g2d_tests() {
    raster_operation_tests();
    raster_pack_auto_width_is_one_tight_row();
    g2d_extension_operation_tests();
    shared_g2d_screen_renderer_rejects_malformed_blocks();
    shared_g2d_renderer_uses_canonical_rgb555_expansion();
    shared_g2d_screen_layout_orders_512_wide_entries();
    lz10_auto_operation_tests();
}

} // namespace portemon::runtime::tests
