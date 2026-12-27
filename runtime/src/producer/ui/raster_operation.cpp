// Raster compose/metrics/pack/indexed-highlights operation arms.
#include "runtime/src/producer/ui/raster_operation.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/g2d.hpp"

#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

Result<Operation> decode_raster_compose(const InputValue& sources, const InputValue& parameters,
                                        const InputValue& outputs) {
    auto output = decode_output(outputs, "image");
    if (!output)
        return Result<Operation>::failure(output.error());
    if (!empty_record(sources) || !exact_fields(parameters, {"width", "height", "layers"}))
        return Result<Operation>::failure(
            invalid("raster.compose sources or parameters are invalid"));
    const auto& parameter_table = parameters.as_table();
    RasterComposeOperation operation;
    if (!input_u32(field(parameter_table, "width"), operation.width) || operation.width == 0U ||
        operation.width > 4096U || !input_u32(field(parameter_table, "height"), operation.height) ||
        operation.height == 0U || operation.height > 4096U)
        return Result<Operation>::failure(invalid("raster.compose canvas is invalid"));
    std::vector<const InputValue*> layers;
    if (!input_array(field(parameter_table, "layers"), layers) || layers.empty() ||
        layers.size() > 512U)
        return Result<Operation>::failure(invalid("raster.compose layers are invalid"));
    for (const InputValue* layer_value : layers) {
        auto layer = decode_raster_layer(*layer_value, true);
        if (!layer)
            return Result<Operation>::failure(layer.error());
        operation.layers.push_back(std::move(layer).value());
    }
    operation.output = std::move(output).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_raster_metrics(const InputValue& sources, const InputValue& parameters,
                                        const InputValue& outputs) {
    if (!empty_record(sources) || !empty_record(outputs) ||
        !optional_fields(parameters, {"images", "opaqueBounds", "bottomEdgeColors"}, {"images"}))
        return Result<Operation>::failure(
            invalid("raster.metrics sources, parameters or outputs are invalid"));
    const auto& parameter_table = parameters.as_table();
    RasterMetricsOperation operation;
    std::vector<const InputValue*> images;
    if (!input_array(field(parameter_table, "images"), images) || images.empty() ||
        images.size() > 64U)
        return Result<Operation>::failure(invalid("raster.metrics images are invalid"));
    for (const InputValue* image_value : images) {
        auto layer = decode_raster_layer(*image_value, false);
        if (!layer)
            return Result<Operation>::failure(layer.error());
        operation.images.push_back(std::move(layer).value());
    }
    const InputValue* bounds = field(parameter_table, "opaqueBounds");
    const InputValue* edges = field(parameter_table, "bottomEdgeColors");
    if ((bounds != nullptr && (!input_boolean(bounds, operation.opaque_bounds))) ||
        (edges != nullptr && (!input_boolean(edges, operation.bottom_edge_colors))))
        return Result<Operation>::failure(invalid("raster.metrics requests are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_raster_pack(const InputValue& sources, const InputValue& parameters,
                                     const InputValue& outputs) {
    auto output = decode_output(outputs, "image");
    if (!output)
        return Result<Operation>::failure(output.error());
    if (!empty_record(sources) || !exact_fields(parameters, {"width", "images"}))
        return Result<Operation>::failure(invalid("raster.pack sources or parameters are invalid"));
    const auto& parameter_table = parameters.as_table();
    RasterPackOperation operation;
    if (!input_u32(field(parameter_table, "width"), operation.width) || operation.width > 4096U)
        return Result<Operation>::failure(invalid("raster.pack canvas width is invalid"));
    std::vector<const InputValue*> images;
    if (!input_array(field(parameter_table, "images"), images) || images.empty() ||
        images.size() > 64U)
        return Result<Operation>::failure(invalid("raster.pack images are invalid"));
    for (const InputValue* image_value : images) {
        auto layer = decode_raster_layer(*image_value, false);
        if (!layer)
            return Result<Operation>::failure(layer.error());
        operation.images.push_back(std::move(layer).value());
    }
    operation.output = std::move(output).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_raster_indexed_highlights(const InputValue& sources,
                                                   const InputValue& parameters,
                                                   const InputValue& outputs) {
    if (!exact_fields(outputs, {"frames"}) ||
        !exact_fields(sources, {"character", "palette", "baseScreen", "overlayScreen"}) ||
        !optional_fields(parameters,
                         {"paletteCopies", "entryBase", "entryCount", "levelMax", "blendEvA",
                          "blendEvB", "blendDivisor", "touchRejectIndex", "controls"},
                         {"entryBase", "entryCount", "levelMax", "blendEvA", "blendEvB",
                          "blendDivisor", "touchRejectIndex", "controls"}))
        return Result<Operation>::failure(
            invalid("indexed highlights inputs or parameters are invalid"));
    const InputValue* frames_binding = field(outputs.as_table(), "frames");
    if (!optional_fields(*frames_binding,
                         {"kind", "directory", "separator", "suffix", "minDigits", "idBase"},
                         {"kind", "directory", "separator", "suffix", "minDigits"}))
        return Result<Operation>::failure(invalid("indexed highlights frames binding is invalid"));
    const auto& binding_table = frames_binding->as_table();
    const InputValue* kind = field(binding_table, "kind");
    RasterIndexedHighlightsOperation operation;
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "pair" ||
        !input_string(field(binding_table, "directory"), operation.frames_directory) ||
        !input_string(field(binding_table, "separator"), operation.frames_separator) ||
        !input_string(field(binding_table, "suffix"), operation.frames_suffix))
        return Result<Operation>::failure(invalid("indexed highlights frames binding is invalid"));
    std::uint32_t min_digits = 0;
    if (!input_u32(field(binding_table, "minDigits"), min_digits) || min_digits > 10U)
        return Result<Operation>::failure(invalid("indexed highlights frames binding is invalid"));
    operation.frames_min_digits = static_cast<std::uint8_t>(min_digits);
    if (const InputValue* base_value = field(binding_table, "idBase")) {
        if (!input_u32(base_value, operation.frames_id_base) || operation.frames_id_base > 4096U)
            return Result<Operation>::failure(
                invalid("indexed highlights frames binding is invalid"));
    }
    if (!valid_generated_file_path(operation.frames_directory + "0" + operation.frames_separator +
                                   "0" + operation.frames_suffix))
        return Result<Operation>::failure(invalid("indexed highlights frames binding is invalid"));
    const auto& source_table = sources.as_table();
    const auto& parameter_table = parameters.as_table();
    if (!input_u32(field(parameter_table, "entryBase"), operation.entry_base) ||
        operation.entry_base > 65535U ||
        !input_u32(field(parameter_table, "entryCount"), operation.entry_count) ||
        operation.entry_count == 0U || operation.entry_count > 64U ||
        !input_u32(field(parameter_table, "levelMax"), operation.level_max) ||
        operation.level_max > 255U ||
        !input_u32(field(parameter_table, "blendEvA"), operation.blend_ev_a) ||
        operation.blend_ev_a > 255U ||
        !input_u32(field(parameter_table, "blendEvB"), operation.blend_ev_b) ||
        operation.blend_ev_b > 255U ||
        !input_u32(field(parameter_table, "blendDivisor"), operation.blend_divisor) ||
        operation.blend_divisor == 0U || operation.blend_divisor > 255U ||
        !input_u32(field(parameter_table, "touchRejectIndex"), operation.touch_reject_index) ||
        operation.touch_reject_index > 255U)
        return Result<Operation>::failure(invalid("indexed highlights parameters are invalid"));
    if (const InputValue* copies = field(parameter_table, "paletteCopies")) {
        if (!decode_palette_copies(*copies, operation.palette_copies) ||
            std::any_of(operation.palette_copies.begin(), operation.palette_copies.end(),
                        [](const PaletteBankCopy& copy) { return copy.from_alternate; }))
            return Result<Operation>::failure(
                invalid("indexed highlights palette copies are invalid"));
    }
    std::vector<const InputValue*> control_values;
    if (!input_array(field(parameter_table, "controls"), control_values) ||
        control_values.empty() || control_values.size() > 64U)
        return Result<Operation>::failure(invalid("indexed highlights controls are invalid"));
    for (const InputValue* control_value : control_values) {
        if (!exact_fields(*control_value, {"x", "y", "width", "height"}))
            return Result<Operation>::failure(
                invalid("indexed highlights control fields are invalid"));
        RasterHighlightControl control;
        const auto& control_table = control_value->as_table();
        if (!input_u32(field(control_table, "x"), control.x) || control.x > 4096U ||
            !input_u32(field(control_table, "y"), control.y) || control.y > 4096U ||
            !input_u32(field(control_table, "width"), control.width) || control.width == 0U ||
            control.width > 4096U || !input_u32(field(control_table, "height"), control.height) ||
            control.height == 0U || control.height > 4096U)
            return Result<Operation>::failure(invalid("indexed highlights control is invalid"));
        operation.controls.push_back(control);
    }
    auto character = decode_raster_source(*field(source_table, "character"));
    auto palette = decode_raster_source(*field(source_table, "palette"));
    auto base_screen = decode_raster_source(*field(source_table, "baseScreen"));
    auto overlay_screen = decode_raster_source(*field(source_table, "overlayScreen"));
    if (!character || !palette || !base_screen || !overlay_screen)
        return Result<Operation>::failure(!character     ? character.error()
                                          : !palette     ? palette.error()
                                          : !base_screen ? base_screen.error()
                                                         : overlay_screen.error());
    operation.character = std::move(character).value();
    operation.palette = std::move(palette).value();
    operation.base_screen = std::move(base_screen).value();
    operation.overlay_screen = std::move(overlay_screen).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate>
validate_raster_compose_result(const RasterComposeOperation& compose_operation,
                               const OperationResult& result) {
    const auto* compose_result = std::get_if<RasterComposeResult>(&result);
    if (compose_result == nullptr || compose_result->path != compose_operation.output.path ||
        compose_result->width != compose_operation.width ||
        compose_result->height != compose_operation.height)
        return Result<std::monostate>::failure(invalid("raster compose result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_raster_metrics_result(const RasterMetricsOperation& metrics_operation,
                               const OperationResult& result) {
    const auto* metrics_result = std::get_if<RasterMetricsResult>(&result);
    bool valid = metrics_result != nullptr &&
                 metrics_result->image_sizes.size() == metrics_operation.images.size() &&
                 !metrics_result->image_sizes.empty() &&
                 std::all_of(metrics_result->image_sizes.begin(), metrics_result->image_sizes.end(),
                             [](const RasterImageSize& size) {
                                 return size.width > 0U && size.width <= 4096U &&
                                        size.height > 0U && size.height <= 4096U;
                             });
    if (valid && metrics_operation.opaque_bounds && !metrics_result->opaque_bounds)
        valid = false;
    if (valid && metrics_result->opaque_bounds &&
        (metrics_result->opaque_bounds->width == 0U || metrics_result->opaque_bounds->height == 0U))
        valid = false;
    if (valid && metrics_operation.bottom_edge_colors &&
        metrics_result->bottom_edge_colors.size() != metrics_result->image_sizes.size())
        valid = false;
    if (valid && !metrics_operation.bottom_edge_colors &&
        !metrics_result->bottom_edge_colors.empty())
        valid = false;
    if (!valid)
        return Result<std::monostate>::failure(invalid("raster metrics result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_raster_pack_result(const RasterPackOperation& pack_operation,
                                                   const OperationResult& result) {
    const auto* pack_result = std::get_if<RasterPackResult>(&result);
    bool valid = pack_result != nullptr && pack_result->path == pack_operation.output.path &&
                 pack_result->width > 0U && pack_result->width <= 4096U &&
                 pack_result->height > 0U && pack_result->height <= 4096U &&
                 pack_result->frames.size() == pack_operation.images.size();
    if (valid) {
        for (const RasterPackFrameResult& frame : pack_result->frames) {
            if (frame.width == 0U || frame.height == 0U ||
                frame.x + frame.width > pack_result->width ||
                frame.y + frame.height > pack_result->height)
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("raster pack result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_raster_indexed_highlights_result(const OperationResult& result) {
    const auto* highlights_result = std::get_if<RasterIndexedHighlightsResult>(&result);
    bool valid = highlights_result != nullptr && !highlights_result->highlights.empty() &&
                 highlights_result->highlights.size() == highlights_result->hit_masks.size();
    if (!valid)
        return Result<std::monostate>::failure(
            invalid("raster indexed highlights result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_raster_indexed_highlights_result_paths(const OperationResult& result,
                                                const std::vector<std::string>& output_paths) {
    const auto* highlights_result = std::get_if<RasterIndexedHighlightsResult>(&result);
    std::set<std::string> expected;
    for (const RasterHighlightSetResult& highlight : highlights_result->highlights)
        for (const RasterHighlightFrameResult& frame : highlight.frames)
            expected.insert(frame.path);
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == expected.size() && actual == expected &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid("indexed highlights output paths are invalid"));
}

Result<std::monostate>
validate_raster_compose_result_paths(const OperationResult& result,
                                     const std::vector<std::string>& output_paths) {
    const auto* compose_result = std::get_if<RasterComposeResult>(&result);
    return output_paths.size() == 1U && output_paths.front() == compose_result->path &&
                   valid_generated_file_path(output_paths.front())
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("raster compose output path is invalid"));
}

Result<std::monostate>
validate_raster_pack_result_paths(const OperationResult& result,
                                  const std::vector<std::string>& output_paths) {
    const auto* pack_result = std::get_if<RasterPackResult>(&result);
    return output_paths.size() == 1U && output_paths.front() == pack_result->path &&
                   valid_generated_file_path(output_paths.front())
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("raster pack output path is invalid"));
}

Result<std::monostate>
validate_raster_metrics_result_paths(const OperationResult&,
                                     const std::vector<std::string>& output_paths) {
    return output_paths.empty()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("raster metrics publishes no files"));
}

namespace {
struct RasterRenderedImage final {
    raster::Image image;
    std::optional<RasterOffset> intrinsic_offset;
};
// Converts recipe palette copies to the renderer's remap view; the
// caller owns `storage` for the duration of the render call.
std::optional<g2d::PaletteRemap> make_palette_remap(const std::vector<PaletteBankCopy>& copies,
                                                    std::span<const std::byte> alternate,
                                                    std::vector<g2d::PaletteBankCopy>& storage) {
    if (copies.empty())
        return std::nullopt;
    storage.reserve(copies.size());
    for (const PaletteBankCopy& copy : copies)
        storage.push_back(
            g2d::PaletteBankCopy{copy.dest_bank, copy.source_bank, copy.from_alternate});
    g2d::PaletteRemap remap{};
    remap.copies = storage;
    remap.alternate.assign(alternate.begin(), alternate.end());
    return remap;
}
static Result<RasterRenderedImage>
render_raster_asset_layer(const RasterAssetRef& asset_ref,
                          const std::vector<DependencyArtifact>& dependencies) {
    RasterRenderedImage rendered;
    auto body = resolve_asset_ref(dependencies,
                                  AssetRef{{asset_ref.family, asset_ref.selector}, asset_ref.path});
    if (!body)
        return Result<RasterRenderedImage>::failure(body.error());
    auto image = raster::decode_g4im(body.value()->bytes());
    if (!image)
        return Result<RasterRenderedImage>::failure(image.error());
    rendered.image = std::move(image).value();
    return Result<RasterRenderedImage>::success(std::move(rendered));
}

static Result<RasterRenderedImage>
render_raster_screen_layer(const RasterScreenLayer& screen_layer,
                           const rom::SourceOwner& source_owner,
                           const std::shared_ptr<storage::ByteAccounting>& accounting) {
    RasterRenderedImage rendered;
    auto character = resolve_raster_source(screen_layer.character, source_owner, accounting);
    auto palette = resolve_raster_source(screen_layer.palette, source_owner, accounting);
    auto screen = resolve_raster_source(screen_layer.screen, source_owner, accounting);
    if (!character || !palette || !screen)
        return Result<RasterRenderedImage>::failure(!character ? character.error()
                                                    : !palette ? palette.error()
                                                               : screen.error());
    std::vector<g2d::PaletteBankCopy> remap_storage;
    auto remap = make_palette_remap(screen_layer.palette_copies, {}, remap_storage);
    std::span<const std::byte> screen_bytes = screen.value()->bytes();
    g2d::ScreenLayout layout = g2d::ScreenLayout::hardware_blocks;
    std::vector<g2d::ScreenEdit> edits;
    edits.reserve(screen_layer.edits.size());
    for (const G2dScreenEdit& edit : screen_layer.edits)
        edits.push_back(g2d::ScreenEdit{edit.index, edit.tile, edit.palette, edit.flip_h,
                                        edit.flip_v, edit.source_index, edit.add_offset});
    storage::ImmutableBuffer edited_screen;
    if (!edits.empty()) {
        auto applied = g2d::apply_screen_edits(screen_bytes, edits, std::nullopt,
                                               g2d::ScreenLayout::hardware_blocks, accounting);
        if (!applied)
            return Result<RasterRenderedImage>::failure(applied.error());
        edited_screen = std::move(applied).value();
        screen_bytes = edited_screen->bytes();
        layout = g2d::ScreenLayout::linear;
    }
    auto image =
        g2d::render_screen_image(character.value()->bytes(), palette.value()->bytes(), screen_bytes,
                                 layout, screen_layer.transparent_zero, screen_layer.backdrop,
                                 accounting, false, screen_layer.palette_bank, remap);
    if (!image)
        return Result<RasterRenderedImage>::failure(image.error());
    rendered.image = std::move(image).value();
    return Result<RasterRenderedImage>::success(std::move(rendered));
}

static Result<RasterRenderedImage>
render_raster_cell_layer(const RasterCellLayer& cell_layer, const rom::SourceOwner& source_owner,
                         const std::shared_ptr<storage::ByteAccounting>& accounting) {
    RasterRenderedImage rendered;
    auto character = resolve_raster_source(cell_layer.character, source_owner, accounting);
    auto palette = resolve_raster_source(cell_layer.palette, source_owner, accounting);
    auto cell_bytes = resolve_raster_source(cell_layer.cell, source_owner, accounting);
    if (!character || !palette || !cell_bytes)
        return Result<RasterRenderedImage>::failure(!character ? character.error()
                                                    : !palette ? palette.error()
                                                               : cell_bytes.error());
    auto bank = g2d::decode_cell_bank(cell_bytes.value()->bytes());
    if (!bank)
        return Result<RasterRenderedImage>::failure(bank.error());
    if (cell_layer.cell_id >= bank.value().cells.size())
        return Result<RasterRenderedImage>::failure(invalid("raster cell id is out of range"));
    auto sprite = g2d::render_cell_image(character.value()->bytes(), palette.value()->bytes(),
                                         bank.value().cells[cell_layer.cell_id],
                                         bank.value().mapping, cell_layer.palette_bank);
    if (!sprite)
        return Result<RasterRenderedImage>::failure(sprite.error());
    rendered.intrinsic_offset = RasterOffset{sprite.value().offset_x, sprite.value().offset_y};
    rendered.image = std::move(sprite).value().image;
    return Result<RasterRenderedImage>::success(std::move(rendered));
}

static Result<RasterRenderedImage>
render_raster_solid_layer(const RasterSolidLayer& solid_layer, const rom::SourceOwner& source_owner,
                          const std::shared_ptr<storage::ByteAccounting>& accounting) {
    RasterRenderedImage rendered;
    auto palette = resolve_raster_source(solid_layer.palette, source_owner, accounting);
    if (!palette)
        return Result<RasterRenderedImage>::failure(palette.error());
    auto decoded = g2d::decode_palette_colors(palette.value()->bytes());
    if (!decoded)
        return Result<RasterRenderedImage>::failure(decoded.error());
    const std::uint32_t per_bank = decoded.value().depth == 3U ? 16U : 256U;
    const std::uint64_t absolute =
        static_cast<std::uint64_t>(solid_layer.bank) * per_bank + solid_layer.index;
    if (absolute >= decoded.value().colors.size())
        return Result<RasterRenderedImage>::failure(
            invalid("raster solid layer palette selection is out of range"));
    const g2d::PaletteColor& color = decoded.value().colors[static_cast<std::size_t>(absolute)];
    raster::Image image{solid_layer.width, solid_layer.height,
                        std::vector<std::uint8_t>(static_cast<std::size_t>(solid_layer.width) *
                                                      solid_layer.height * 4U,
                                                  0U)};
    for (std::size_t at = 0; at + 3U < image.pixels.size(); at += 4U) {
        image.pixels[at] = color.r;
        image.pixels[at + 1U] = color.g;
        image.pixels[at + 2U] = color.b;
        image.pixels[at + 3U] = color.a;
    }
    rendered.image = std::move(image);
    return Result<RasterRenderedImage>::success(std::move(rendered));
}

static Result<RasterRenderedImage> render_raster_ink_layer(const RasterInkLayer& ink_layer) {
    RasterRenderedImage rendered;
    auto image =
        raster::render_ink_key(ink_layer.rows, ink_layer.ink, ink_layer.shadow, ink_layer.trim);
    if (!image)
        return Result<RasterRenderedImage>::failure(image.error());
    rendered.image = std::move(image).value();
    return Result<RasterRenderedImage>::success(std::move(rendered));
}

static Result<RasterRenderedImage>
render_raster_animation_layer(const RasterAnimationLayer& animation_layer,
                              const rom::SourceOwner& source_owner,
                              const std::shared_ptr<storage::ByteAccounting>& accounting) {
    RasterRenderedImage rendered;
    auto character = resolve_raster_source(animation_layer.character, source_owner, accounting);
    auto palette = resolve_raster_source(animation_layer.palette, source_owner, accounting);
    auto cell_bytes = resolve_raster_source(animation_layer.cell, source_owner, accounting);
    auto animation_bytes =
        resolve_raster_source(animation_layer.animation, source_owner, accounting);
    if (!character || !palette || !cell_bytes || !animation_bytes)
        return Result<RasterRenderedImage>::failure(!character    ? character.error()
                                                    : !palette    ? palette.error()
                                                    : !cell_bytes ? cell_bytes.error()
                                                                  : animation_bytes.error());
    auto bank = g2d::decode_cell_bank(cell_bytes.value()->bytes());
    if (!bank)
        return Result<RasterRenderedImage>::failure(bank.error());
    auto sequences = g2d::decode_animation_bank(animation_bytes.value()->bytes());
    if (!sequences)
        return Result<RasterRenderedImage>::failure(sequences.error());
    if (animation_layer.sequence_id >= sequences.value().size() ||
        animation_layer.frame_id >= sequences.value()[animation_layer.sequence_id].frames.size())
        return Result<RasterRenderedImage>::failure(
            invalid("raster animation layer frame is out of range"));
    storage::ImmutableBuffer state_palette;
    std::span<const std::byte> alternate;
    const bool needs_alternate =
        std::any_of(animation_layer.palette_copies.begin(), animation_layer.palette_copies.end(),
                    [](const PaletteBankCopy& copy) { return copy.from_alternate; });
    if (needs_alternate) {
        auto resolved =
            resolve_raster_source(animation_layer.state_palette, source_owner, accounting);
        if (!resolved)
            return Result<RasterRenderedImage>::failure(resolved.error());
        state_palette = std::move(resolved).value();
        alternate = state_palette->bytes();
    }
    std::vector<g2d::PaletteBankCopy> remap_storage;
    auto remap = make_palette_remap(animation_layer.palette_copies, alternate, remap_storage);
    auto sprite = g2d::render_animation_frame_image(
        character.value()->bytes(), palette.value()->bytes(), bank.value(),
        sequences.value()[animation_layer.sequence_id], animation_layer.frame_id,
        animation_layer.palette_override, animation_layer.mapping, remap);
    if (!sprite)
        return Result<RasterRenderedImage>::failure(sprite.error());
    rendered.intrinsic_offset =
        RasterOffset{sprite.value().sprite.offset_x, sprite.value().sprite.offset_y};
    rendered.image = std::move(sprite).value().sprite.image;
    return Result<RasterRenderedImage>::success(std::move(rendered));
}

static Result<RasterRenderedImage>
render_raster_tiles_layer(const RasterTilesLayer& tiles_layer, const rom::SourceOwner& source_owner,
                          const std::shared_ptr<storage::ByteAccounting>& accounting) {
    RasterRenderedImage rendered;
    auto character = resolve_raster_source(tiles_layer.character, source_owner, accounting);
    auto palette = resolve_raster_source(tiles_layer.palette, source_owner, accounting);
    if (!character || !palette)
        return Result<RasterRenderedImage>::failure(!character ? character.error()
                                                               : palette.error());
    auto image = g2d::render_tile_grid_image(character.value()->bytes(), palette.value()->bytes(),
                                             tiles_layer.first_tile, tiles_layer.columns,
                                             tiles_layer.rows, tiles_layer.palette_bank);
    if (!image)
        return Result<RasterRenderedImage>::failure(image.error());
    rendered.image = std::move(image).value();
    return Result<RasterRenderedImage>::success(std::move(rendered));
}

Result<RasterRenderedImage>
render_raster_layer(const RasterLayer& layer, const std::vector<DependencyArtifact>& dependencies,
                    const rom::SourceOwner& source_owner,
                    const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (layer.asset_ref)
        return render_raster_asset_layer(*layer.asset_ref, dependencies);
    if (layer.screen)
        return render_raster_screen_layer(*layer.screen, source_owner, accounting);
    if (layer.cell)
        return render_raster_cell_layer(*layer.cell, source_owner, accounting);
    if (layer.solid)
        return render_raster_solid_layer(*layer.solid, source_owner, accounting);
    if (layer.ink)
        return render_raster_ink_layer(*layer.ink);
    if (layer.animation)
        return render_raster_animation_layer(*layer.animation, source_owner, accounting);
    if (layer.tiles)
        return render_raster_tiles_layer(*layer.tiles, source_owner, accounting);
    return Result<RasterRenderedImage>::failure(invalid("raster layer has no input"));
}
Result<raster::Color>
resolve_raster_key_color(const RasterKeyColor& key_color, const rom::SourceOwner& source_owner,
                         const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto palette = resolve_raster_source(key_color.palette, source_owner, accounting);
    if (!palette)
        return Result<raster::Color>::failure(palette.error());
    auto decoded = g2d::decode_palette_colors(palette.value()->bytes());
    if (!decoded)
        return Result<raster::Color>::failure(decoded.error());
    const std::uint32_t per_bank = decoded.value().depth == 3U ? 16U : 256U;
    const std::uint64_t absolute =
        static_cast<std::uint64_t>(key_color.bank) * per_bank + key_color.index;
    if (absolute >= decoded.value().colors.size())
        return Result<raster::Color>::failure(
            invalid("raster key palette selection is out of range"));
    const g2d::PaletteColor& color = decoded.value().colors[static_cast<std::size_t>(absolute)];
    return Result<raster::Color>::success(raster::Color{color.r, color.g, color.b});
}
static Result<std::monostate> apply_raster_crop(const RasterLayer& layer,
                                                const std::vector<DependencyArtifact>& dependencies,
                                                raster::Image& image) {
    if (layer.crop_to) {
        auto dependency = find_dependency_artifact(
            dependencies, JobRef{layer.crop_to->asset.family, layer.crop_to->asset.selector});
        if (!dependency || dependency.value()->result == nullptr)
            return Result<std::monostate>::failure(
                dependency ? invalid("raster cropTo dependency carries no animation result")
                           : dependency.error());
        const auto* animation_result =
            std::get_if<G2dAnimationResult>(dependency.value()->result.get());
        const G2dAnimationFrameResult* frame = nullptr;
        if (animation_result != nullptr) {
            for (const G2dAnimationFrameResult& candidate : animation_result->frames) {
                if (candidate.frame_id == layer.crop_to->frame_id)
                    frame = &candidate;
            }
        }
        if (frame == nullptr)
            return Result<std::monostate>::failure(
                invalid("raster cropTo frame is absent from its dependency result"));
        auto sized = raster::crop(
            image, raster::Rect{layer.crop_to->x, layer.crop_to->y, frame->width, frame->height});
        if (!sized)
            return Result<std::monostate>::failure(sized.error());
        image = std::move(sized).value();
    } else if (layer.crop) {
        auto cropped = raster::crop(image, raster::Rect{layer.crop->x, layer.crop->y,
                                                        layer.crop->width, layer.crop->height});
        if (!cropped)
            return Result<std::monostate>::failure(cropped.error());
        image = std::move(cropped).value();
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
apply_raster_key(const RasterLayer& layer, const rom::SourceOwner& source_owner,
                 const std::shared_ptr<storage::ByteAccounting>& accounting, raster::Image& image) {
    if (layer.key) {
        raster::Color color{0, 0, 0};
        if (layer.key->from_sample) {
            const std::int32_t sample_x =
                layer.key->sample_x < 0
                    ? static_cast<std::int32_t>(image.width) + layer.key->sample_x
                    : layer.key->sample_x;
            const std::int32_t sample_y = layer.key->sample_y;
            if (sample_x < 0 || sample_y < 0 ||
                static_cast<std::uint32_t>(sample_x) >= image.width ||
                static_cast<std::uint32_t>(sample_y) >= image.height)
                return Result<std::monostate>::failure(
                    invalid("raster key sample leaves its image"));
            const std::size_t at = (static_cast<std::size_t>(sample_y) * image.width +
                                    static_cast<std::uint32_t>(sample_x)) *
                                   4U;
            color = raster::Color{image.pixels[at], image.pixels[at + 1U], image.pixels[at + 2U]};
        } else {
            const auto palette_color = layer.key->palette_color;
            if (!palette_color)
                return Result<std::monostate>::failure(
                    invalid("raster key palette color is missing"));
            auto resolved = resolve_raster_key_color(*palette_color, source_owner, accounting);
            if (!resolved)
                return Result<std::monostate>::failure(resolved.error());
            color = resolved.value();
        }
        raster::key_out(image, color);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
apply_raster_stamp(const RasterLayer& layer, const rom::SourceOwner& source_owner,
                   const std::shared_ptr<storage::ByteAccounting>& accounting,
                   raster::Image& image) {
    if (layer.stamp) {
        auto fill = resolve_raster_key_color(layer.stamp->fill, source_owner, accounting);
        if (!fill)
            return Result<std::monostate>::failure(fill.error());
        std::array<raster::Color, 3> bevels{};
        for (std::size_t index = 0; index < layer.stamp->bevels.size(); ++index) {
            auto resolved =
                resolve_raster_key_color(layer.stamp->bevels[index], source_owner, accounting);
            if (!resolved)
                return Result<std::monostate>::failure(resolved.error());
            bevels[index] = resolved.value();
        }
        auto stamped = raster::stamp_ink(
            image, layer.stamp->rows,
            raster::Rect{layer.stamp->interior.x, layer.stamp->interior.y,
                         layer.stamp->interior.width, layer.stamp->interior.height},
            fill.value(), bevels);
        if (!stamped)
            return Result<std::monostate>::failure(stamped.error());
    }
    return Result<std::monostate>::success();
}

Result<raster::Image> raster_layer_image(const RasterLayer& layer,
                                         const std::vector<DependencyArtifact>& dependencies,
                                         const rom::SourceOwner& source_owner,
                                         const std::shared_ptr<storage::ByteAccounting>& accounting,
                                         std::optional<RasterOffset>& intrinsic_offset) {
    auto rendered = render_raster_layer(layer, dependencies, source_owner, accounting);
    if (!rendered)
        return Result<raster::Image>::failure(rendered.error());
    intrinsic_offset = rendered.value().intrinsic_offset;
    raster::Image image = std::move(rendered).value().image;
    if (auto step = apply_raster_crop(layer, dependencies, image); !step)
        return Result<raster::Image>::failure(step.error());
    if (auto step = apply_raster_key(layer, source_owner, accounting, image); !step)
        return Result<raster::Image>::failure(step.error());
    if (auto step = apply_raster_stamp(layer, source_owner, accounting, image); !step)
        return Result<raster::Image>::failure(step.error());
    if (layer.flatten) {
        auto flattened = raster::flatten_interior(
            image, layer.flatten->inset_left, layer.flatten->inset_top, layer.flatten->inset_right,
            layer.flatten->inset_bottom, layer.flatten->sample_x, layer.flatten->sample_y);
        if (!flattened)
            return Result<raster::Image>::failure(flattened.error());
    }
    return Result<raster::Image>::success(std::move(image));
}
} // namespace

Result<PreparedArtifact> execute_raster_compose(const RasterComposeOperation& raster_compose,
                                                OperationExecutionContext context) {
    std::vector<AssetRef> asset_refs;
    collect_asset_refs(context.operation, asset_refs);
    auto refs_valid = validate_asset_refs(asset_refs, context.depends);
    if (!refs_valid)
        return Result<PreparedArtifact>::failure(refs_valid.error());
    std::vector<raster::PlacedLayer> placed;
    placed.reserve(raster_compose.layers.size());
    for (const RasterLayer& layer : raster_compose.layers) {
        std::optional<RasterOffset> intrinsic_offset;
        auto image = raster_layer_image(layer, context.dependency_artifacts, context.source_owner,
                                        context.accounting, intrinsic_offset);
        if (!image)
            return Result<PreparedArtifact>::failure(image.error());
        RasterOffset offset = layer.offset.value_or(intrinsic_offset.value_or(RasterOffset{0, 0}));
        if (layer.with_origin && layer.offset && intrinsic_offset)
            offset = RasterOffset{layer.offset->x + intrinsic_offset->x,
                                  layer.offset->y + intrinsic_offset->y};
        placed.push_back(raster::PlacedLayer{std::move(image).value(), offset.x, offset.y,
                                             layer.composition, layer.blend_a, layer.blend_b,
                                             layer.blend_divisor});
    }
    auto composed = raster::compose(raster_compose.width, raster_compose.height, placed);
    if (!composed)
        return Result<PreparedArtifact>::failure(composed.error());
    auto encoded = raster::encode_g4im(composed.value());
    if (!encoded)
        return Result<PreparedArtifact>::failure(encoded.error());
    auto logical = make_buffer(encoded.value(), context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto blob = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!blob)
        return Result<PreparedArtifact>::failure(blob.error());
    OperationResult raster_result{RasterComposeResult{raster_compose.output.path,
                                                      raster_compose.width, raster_compose.height}};
    auto valid_paths = validate_operation_result_paths(raster_result, {raster_compose.output.path});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job,
                         std::move(context.depends),
                         {PreparedOutput{raster_compose.output.path, std::move(blob).value()}},
                         std::move(raster_result)});
}

Result<PreparedArtifact> execute_raster_metrics(const RasterMetricsOperation& raster_metrics,
                                                OperationExecutionContext context) {
    std::vector<AssetRef> asset_refs;
    collect_asset_refs(context.operation, asset_refs);
    auto refs_valid = validate_asset_refs(asset_refs, context.depends);
    if (!refs_valid)
        return Result<PreparedArtifact>::failure(refs_valid.error());
    std::vector<raster::Image> images;
    images.reserve(raster_metrics.images.size());
    for (const RasterLayer& layer : raster_metrics.images) {
        std::optional<RasterOffset> intrinsic_offset;
        auto image = raster_layer_image(layer, context.dependency_artifacts, context.source_owner,
                                        context.accounting, intrinsic_offset);
        if (!image)
            return Result<PreparedArtifact>::failure(image.error());
        images.push_back(std::move(image).value());
    }
    RasterMetricsResult metrics_result;
    for (const raster::Image& image : images)
        metrics_result.image_sizes.push_back({image.width, image.height});
    if (raster_metrics.opaque_bounds) {
        auto bounds = raster::union_opaque_bounds(images);
        if (!bounds)
            return Result<PreparedArtifact>::failure(bounds.error());
        metrics_result.opaque_bounds = bounds.value();
    }
    if (raster_metrics.bottom_edge_colors) {
        for (const raster::Image& image : images) {
            auto color = raster::bottom_edge_color(image);
            if (!color)
                return Result<PreparedArtifact>::failure(color.error());
            metrics_result.bottom_edge_colors.push_back(color.value());
        }
    }
    OperationResult raster_result{std::move(metrics_result)};
    auto valid_paths = validate_operation_result_paths(raster_result, {});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(raster_result)});
}

static Result<std::monostate> decode_highlights_inputs(
    const RasterIndexedHighlightsOperation& highlights_op, const OperationExecutionContext& context,
    nitro::g2d::NcgrCharacter& decoded_character, g2d::DecodedPalette& view,
    nitro::g2d::NscrScreen& base_screen, nitro::g2d::NscrScreen& overlay_screen,
    std::uint32_t& surface_width, std::uint32_t& surface_height,
    std::optional<storage::ImmutableBuffer>& character_owner) {
    auto character =
        resolve_raster_source(highlights_op.character, context.source_owner, context.accounting);
    auto palette =
        resolve_raster_source(highlights_op.palette, context.source_owner, context.accounting);
    auto base_screen_bytes =
        resolve_raster_source(highlights_op.base_screen, context.source_owner, context.accounting);
    auto overlay_screen_bytes = resolve_raster_source(highlights_op.overlay_screen,
                                                      context.source_owner, context.accounting);
    if (!character || !palette || !base_screen_bytes || !overlay_screen_bytes)
        return Result<std::monostate>::failure(!character           ? character.error()
                                               : !palette           ? palette.error()
                                               : !base_screen_bytes ? base_screen_bytes.error()
                                                                    : overlay_screen_bytes.error());
    auto decoded_character_result = nitro::g2d::decode_ncgr(character.value()->bytes());
    if (!decoded_character_result || decoded_character_result.value().depth != 3U)
        return Result<std::monostate>::failure(
            invalid("indexed highlights need a 4bpp character set"));
    auto decoded_palette = g2d::decode_palette_colors(palette.value()->bytes());
    if (!decoded_palette)
        return Result<std::monostate>::failure(decoded_palette.error());
    std::vector<g2d::PaletteBankCopy> remap_copies;
    remap_copies.reserve(highlights_op.palette_copies.size());
    for (const PaletteBankCopy& copy : highlights_op.palette_copies)
        remap_copies.push_back(
            g2d::PaletteBankCopy{copy.dest_bank, copy.source_bank, copy.from_alternate});
    auto view_result = g2d::apply_palette_bank_copies(std::move(decoded_palette).value(),
                                                      g2d::PaletteRemap{remap_copies, {}, {}});
    if (!view_result)
        return Result<std::monostate>::failure(view_result.error());
    auto base_screen_result = nitro::g2d::decode_nscr(base_screen_bytes.value()->bytes());
    auto overlay_screen_result = nitro::g2d::decode_nscr(overlay_screen_bytes.value()->bytes());
    if (!base_screen_result || !overlay_screen_result)
        return Result<std::monostate>::failure(invalid("indexed highlights screens are invalid"));
    surface_width = base_screen_result.value().width;
    surface_height = base_screen_result.value().height;
    if (overlay_screen_result.value().width != surface_width ||
        overlay_screen_result.value().height != surface_height || surface_width == 0U ||
        surface_width % 8U != 0U || surface_height % 8U != 0U ||
        base_screen_result.value().entries.size() !=
            static_cast<std::size_t>(surface_width / 8U) * (surface_height / 8U) ||
        overlay_screen_result.value().entries.size() != base_screen_result.value().entries.size())
        return Result<std::monostate>::failure(
            invalid("indexed highlights screens do not share one surface"));
    decoded_character = std::move(decoded_character_result).value();
    character_owner = std::move(character).value();
    view = std::move(view_result).value();
    base_screen = std::move(base_screen_result).value();
    overlay_screen = std::move(overlay_screen_result).value();
    return Result<std::monostate>::success();
}

template <typename CharIndex, typename ScreenEntry>
static Result<std::monostate>
build_highlights_hit_masks(const RasterIndexedHighlightsOperation& highlights_op,
                           const nitro::g2d::NscrScreen& overlay_screen,
                           std::uint32_t surface_width, std::uint32_t surface_height,
                           CharIndex char_index, ScreenEntry screen_entry,
                           RasterIndexedHighlightsResult& highlights_result) {
    std::vector<PreparedOutput> outputs;
    for (const RasterHighlightControl& control : highlights_op.controls) {
        if (control.x + control.width > surface_width ||
            control.y + control.height > surface_height)
            return Result<std::monostate>::failure(
                invalid("indexed highlights control escapes its surface"));
        RasterHitMaskResult mask{control.x, control.y, control.width, control.height, {}};
        for (std::uint32_t row = 0; row < control.height; ++row) {
            std::string bits;
            bits.reserve(control.width);
            for (std::uint32_t column = 0; column < control.width; ++column) {
                const std::uint32_t gx = control.x + column;
                const std::uint32_t gy = control.y + row;
                auto index = char_index(screen_entry(overlay_screen, gx, gy), gx % 8U, gy % 8U);
                if (!index)
                    return Result<std::monostate>::failure(index.error());
                bits.push_back(index.value() == highlights_op.touch_reject_index ? '0' : '1');
            }
            mask.rows.push_back(std::move(bits));
        }
        highlights_result.hit_masks.push_back(std::move(mask));
    }
    return Result<std::monostate>::success();
}

// Entry rendering runs while decoded_character and character_owner stay alive in
// the caller: its tiles span points into that buffer, reached only through the
// CharIndex callable captured there. Nothing here outlives the call.
template <typename LayerColor, typename BlendChannel, typename BlendToWhite>
static Result<std::monostate> append_highlight_level_frames(
    const RasterIndexedHighlightsOperation& highlights_op, const OperationExecutionContext& context,
    const g2d::DecodedPalette& view, const nitro::g2d::NscrScreen& base_screen,
    std::uint32_t position, std::uint32_t entry_index, const std::vector<char>& changed,
    std::uint32_t min_x, std::uint32_t min_y, std::uint32_t width, std::uint32_t height,
    std::uint32_t surface_width, LayerColor layer_color, BlendChannel blend_channel,
    BlendToWhite blend_to_white, RasterHighlightSetResult& highlight,
    std::vector<PreparedOutput>& outputs) {
    for (std::uint32_t level = 0; level <= highlights_op.level_max; ++level) {
        const g2d::PaletteColor& entry_color = view.colors[entry_index];
        const g2d::PaletteColor blended{blend_to_white(entry_color.r, level),
                                        blend_to_white(entry_color.g, level),
                                        blend_to_white(entry_color.b, level), 255};
        raster::Image frame{
            width, height,
            std::vector<std::uint8_t>(static_cast<std::size_t>(width) * height * 4U, 0U)};
        for (std::uint32_t fy = 0; fy < height; ++fy) {
            for (std::uint32_t fx = 0; fx < width; ++fx) {
                const std::uint32_t gx = min_x + fx;
                const std::uint32_t gy = min_y + fy;
                if (!changed[static_cast<std::size_t>(gy) * surface_width + gx])
                    continue;
                auto bottom = layer_color(base_screen, gx, gy);
                if (!bottom)
                    return Result<std::monostate>::failure(bottom.error());
                const g2d::PaletteColor base_color =
                    bottom.value().color.value_or(view.colors.front());
                const std::size_t at = (static_cast<std::size_t>(fy) * width + fx) * 4U;
                frame.pixels[at] = blend_channel(blended.r, base_color.r);
                frame.pixels[at + 1U] = blend_channel(blended.g, base_color.g);
                frame.pixels[at + 2U] = blend_channel(blended.b, base_color.b);
                frame.pixels[at + 3U] = 255U;
            }
        }
        const std::string path =
            highlights_op.frames_directory + std::to_string(position) +
            highlights_op.frames_separator +
            zero_padded(level + highlights_op.frames_id_base, highlights_op.frames_min_digits) +
            highlights_op.frames_suffix;
        if (!valid_generated_file_path(path))
            return Result<std::monostate>::failure(
                invalid("indexed highlights frame path is invalid"));
        auto encoded = raster::encode_g4im(frame);
        if (!encoded)
            return Result<std::monostate>::failure(encoded.error());
        auto logical = make_buffer(encoded.value(), context.accounting);
        if (!logical)
            return Result<std::monostate>::failure(logical.error());
        auto blob = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        highlight.frames.push_back(
            RasterHighlightFrameResult{path, position, level, width, height});
    }
    return Result<std::monostate>::success();
}

template <typename CharIndex, typename ScreenEntry, typename LayerColor, typename BlendChannel,
          typename BlendToWhite>
static Result<std::monostate> build_highlights_entries(
    const RasterIndexedHighlightsOperation& highlights_op, const OperationExecutionContext& context,
    const g2d::DecodedPalette& view, const nitro::g2d::NscrScreen& base_screen,
    const nitro::g2d::NscrScreen& overlay_screen, std::uint32_t surface_width,
    std::uint32_t surface_height, CharIndex char_index, ScreenEntry screen_entry,
    LayerColor layer_color, BlendChannel blend_channel, BlendToWhite blend_to_white,
    RasterIndexedHighlightsResult& highlights_result, std::vector<PreparedOutput>& outputs) {
    for (std::uint32_t position = 0; position < highlights_op.entry_count; ++position) {
        const std::uint32_t entry_index = highlights_op.entry_base + position;
        if (entry_index >= view.colors.size())
            return Result<std::monostate>::failure(
                invalid("indexed highlights entry is uncovered"));
        const std::uint32_t bank = entry_index / 16U;
        const std::uint32_t value = entry_index % 16U;
        std::vector<char> changed(static_cast<std::size_t>(surface_width) * surface_height, 0);
        std::uint32_t min_x = surface_width;
        std::uint32_t min_y = surface_height;
        std::int32_t max_x = -1;
        std::int32_t max_y = -1;
        for (std::uint32_t y = 0; y < surface_height; ++y) {
            for (std::uint32_t x = 0; x < surface_width; ++x) {
                const auto& entry = screen_entry(overlay_screen, x, y);
                if (entry.palette != bank)
                    continue;
                auto index = char_index(entry, x % 8U, y % 8U);
                if (!index)
                    return Result<std::monostate>::failure(index.error());
                if (index.value() == value && index.value() != 0U) {
                    changed[static_cast<std::size_t>(y) * surface_width + x] = 1;
                    min_x = std::min(min_x, x);
                    min_y = std::min(min_y, y);
                    max_x = std::max<std::int32_t>(max_x, static_cast<std::int32_t>(x));
                    max_y = std::max<std::int32_t>(max_y, static_cast<std::int32_t>(y));
                }
            }
        }
        if (max_x < 0)
            return Result<std::monostate>::failure(
                invalid("indexed highlights entry has no source pixels"));
        const std::uint32_t width = static_cast<std::uint32_t>(max_x) - min_x + 1U;
        const std::uint32_t height = static_cast<std::uint32_t>(max_y) - min_y + 1U;
        RasterHighlightSetResult highlight{min_x, min_y, width, height, {}};
        if (auto step = append_highlight_level_frames(
                highlights_op, context, view, base_screen, position, entry_index, changed, min_x,
                min_y, width, height, surface_width, layer_color, blend_channel, blend_to_white,
                highlight, outputs);
            !step)
            return Result<std::monostate>::failure(step.error());
        highlights_result.highlights.push_back(std::move(highlight));
    }
    return Result<std::monostate>::success();
}

Result<PreparedArtifact>
execute_raster_indexed_highlights(const RasterIndexedHighlightsOperation& highlights_op,
                                  OperationExecutionContext context) {
    nitro::g2d::NcgrCharacter decoded_character{};
    std::optional<storage::ImmutableBuffer> character_owner;
    g2d::DecodedPalette view{};
    nitro::g2d::NscrScreen base_screen{};
    nitro::g2d::NscrScreen overlay_screen{};
    std::uint32_t surface_width = 0;
    std::uint32_t surface_height = 0;
    if (auto step = decode_highlights_inputs(highlights_op, context, decoded_character, view,
                                             base_screen, overlay_screen, surface_width,
                                             surface_height, character_owner);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    const auto& tiles = decoded_character.tiles;
    const std::size_t tile_count = tiles.size() / 32U;
    const auto char_index = [&](const nitro::g2d::NscrEntry& entry, std::uint32_t x,
                                std::uint32_t y) -> Result<std::uint32_t> {
        if (entry.tile >= tile_count)
            return Result<std::uint32_t>::failure(
                invalid("indexed highlights tile is out of range"));
        const std::uint32_t lx = entry.flip_h ? 7U - x : x;
        const std::uint32_t ly = entry.flip_v ? 7U - y : y;
        const std::size_t at = static_cast<std::size_t>(entry.tile) * 32U +
                               static_cast<std::size_t>(ly) * 4U + lx / 2U;
        const std::uint32_t byte = std::to_integer<std::uint32_t>(tiles[at]);
        return Result<std::uint32_t>::success(lx % 2U == 0U ? byte % 16U : byte / 16U);
    };
    const auto screen_entry = [&](const nitro::g2d::NscrScreen& screen, std::uint32_t x,
                                  std::uint32_t y) -> const nitro::g2d::NscrEntry& {
        return screen.entries[(y / 8U) * (surface_width / 8U) + x / 8U];
    };
    struct LayerPixel final {
        std::optional<g2d::PaletteColor> color;
        std::uint32_t index = 0;
    };
    const auto layer_color = [&](const nitro::g2d::NscrScreen& screen, std::uint32_t x,
                                 std::uint32_t y) -> Result<LayerPixel> {
        const auto& entry = screen_entry(screen, x, y);
        auto index = char_index(entry, x % 8U, y % 8U);
        if (!index)
            return Result<LayerPixel>::failure(index.error());
        LayerPixel pixel{};
        pixel.index = index.value();
        if (index.value() == 0U)
            return Result<LayerPixel>::success(pixel);
        const std::size_t at = static_cast<std::size_t>(entry.palette) * 16U + index.value();
        if (at >= view.colors.size())
            return Result<LayerPixel>::failure(invalid("indexed highlights palette is uncovered"));
        pixel.color = view.colors[at];
        return Result<LayerPixel>::success(pixel);
    };
    const auto blend_channel = [&](std::uint32_t top, std::uint32_t bottom) {
        const std::uint32_t blended =
            (top * highlights_op.blend_ev_a + bottom * highlights_op.blend_ev_b) /
            highlights_op.blend_divisor;
        return static_cast<std::uint8_t>(std::min<std::uint32_t>(blended, 255U));
    };
    const auto blend_to_white = [](std::uint8_t channel, std::uint32_t level) {
        std::int64_t channel5 = (static_cast<std::int64_t>(channel) * 31 + 127) / 255;
        channel5 = std::clamp<std::int64_t>(channel5, 0, 31);
        std::int64_t blended5 = channel5 + (31 - channel5) * static_cast<std::int64_t>(level) / 16;
        blended5 = std::clamp<std::int64_t>(blended5, 0, 31);
        return static_cast<std::uint8_t>((blended5 * 255 + 15) / 31);
    };
    RasterIndexedHighlightsResult highlights_result;
    std::vector<PreparedOutput> outputs;
    if (auto step =
            build_highlights_hit_masks(highlights_op, overlay_screen, surface_width, surface_height,
                                       char_index, screen_entry, highlights_result);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    if (auto step = build_highlights_entries(highlights_op, context, view, base_screen,
                                             overlay_screen, surface_width, surface_height,
                                             char_index, screen_entry, layer_color, blend_channel,
                                             blend_to_white, highlights_result, outputs);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    OperationResult highlights_outcome{std::move(highlights_result)};
    std::vector<std::string> output_paths;
    output_paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        output_paths.push_back(output.path);
    auto valid_paths = validate_operation_result_paths(highlights_outcome, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         std::move(highlights_outcome)});
}

Result<PreparedArtifact> execute_raster_pack(const RasterPackOperation& raster_pack,
                                             OperationExecutionContext context) {
    std::vector<AssetRef> asset_refs;
    collect_asset_refs(context.operation, asset_refs);
    auto refs_valid = validate_asset_refs(asset_refs, context.depends);
    if (!refs_valid)
        return Result<PreparedArtifact>::failure(refs_valid.error());
    std::vector<raster::Image> images;
    images.reserve(raster_pack.images.size());
    for (const RasterLayer& layer : raster_pack.images) {
        std::optional<RasterOffset> intrinsic_offset;
        auto image = raster_layer_image(layer, context.dependency_artifacts, context.source_owner,
                                        context.accounting, intrinsic_offset);
        if (!image)
            return Result<PreparedArtifact>::failure(image.error());
        images.push_back(std::move(image).value());
    }
    auto packed = raster::pack(raster_pack.width, images);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    auto encoded = raster::encode_g4im(packed.value().image);
    if (!encoded)
        return Result<PreparedArtifact>::failure(encoded.error());
    auto logical = make_buffer(encoded.value(), context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto blob = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!blob)
        return Result<PreparedArtifact>::failure(blob.error());
    RasterPackResult pack_result;
    pack_result.path = raster_pack.output.path;
    pack_result.width = packed.value().image.width;
    pack_result.height = packed.value().image.height;
    for (const raster::Rect& frame : packed.value().frames)
        pack_result.frames.push_back(
            RasterPackFrameResult{frame.x, frame.y, frame.width, frame.height});
    OperationResult raster_result{std::move(pack_result)};
    auto valid_paths = validate_operation_result_paths(raster_result, {raster_pack.output.path});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job,
                         std::move(context.depends),
                         {PreparedOutput{raster_pack.output.path, std::move(blob).value()}},
                         std::move(raster_result)});
}

} // namespace portemon::runtime::producer::operation_detail
