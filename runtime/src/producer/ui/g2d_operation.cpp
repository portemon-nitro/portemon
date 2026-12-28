// G2D screen/cell/tiles/animation/palette/resdat operation arms.
#include "runtime/src/producer/ui/g2d_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/ui/picture_tracks.hpp"

#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

// Content-keyed binding confinement: literal suffix, probe path valid.
bool valid_sha1_file_output(const Sha1FileOutput& output) {
    if (output.suffix.empty() || output.suffix.front() != '.' || output.suffix.size() > 16U ||
        output.suffix.find("..") != std::string::npos)
        return false;
    for (const char character : output.suffix) {
        const bool valid = (character >= 'a' && character <= 'z') ||
                           (character >= 'A' && character <= 'Z') ||
                           (character >= '0' && character <= '9') || character == '.' ||
                           character == '_' || character == '-';
        if (!valid)
            return false;
    }
    return valid_generated_file_path(output.directory + std::string(40U, '0') + output.suffix);
}

// Pixel-content-keyed binding confinement: literal suffix, safe stem
// component, probe path valid.
bool valid_pixels_file_output(const PixelsFileOutput& output) {
    if (output.stem.empty() || output.stem.size() > 128U ||
        output.stem.find("..") != std::string::npos)
        return false;
    for (const char character : output.stem) {
        const bool valid =
            (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z') ||
            (character >= '0' && character <= '9') || character == '_' || character == '-';
        if (!valid)
            return false;
    }
    if (output.suffix.empty() || output.suffix.front() != '.' || output.suffix.size() > 16U ||
        output.suffix.find("..") != std::string::npos)
        return false;
    for (const char character : output.suffix) {
        const bool valid = (character >= 'a' && character <= 'z') ||
                           (character >= 'A' && character <= 'Z') ||
                           (character >= '0' && character <= '9') || character == '.' ||
                           character == '_' || character == '-';
        if (!valid)
            return false;
    }
    return valid_generated_file_path(output.directory + output.stem + "-" + std::string(12U, '0') +
                                     output.suffix);
}

bool valid_pixels_file_path(std::string_view path, const PixelsFileOutput& output) {
    const std::string prefix = output.directory + output.stem + "-";
    if (!path.starts_with(prefix) || !path.ends_with(output.suffix) ||
        path.size() != prefix.size() + 12U + output.suffix.size())
        return false;
    for (std::size_t index = prefix.size(); index < prefix.size() + 12U; ++index) {
        const char character = path[index];
        if (!((character >= '0' && character <= '9') || (character >= 'a' && character <= 'f')))
            return false;
    }
    return valid_generated_file_path(path);
}

bool valid_sha1_file_path(std::string_view path, const Sha1FileOutput& output) {
    if (!path.starts_with(output.directory) || !path.ends_with(output.suffix) ||
        path.size() != output.directory.size() + 40U + output.suffix.size())
        return false;
    for (std::size_t index = output.directory.size(); index < output.directory.size() + 40U;
         ++index) {
        const char character = path[index];
        if (!((character >= '0' && character <= '9') || (character >= 'a' && character <= 'f')))
            return false;
    }
    return valid_generated_file_path(path);
}

std::string pixels_file_path(const PixelsFileOutput& output, std::uint32_t width,
                             std::uint32_t height, std::span<const std::uint8_t> pixels) {
    const std::string key =
        std::to_string(width) + "x" + std::to_string(height) + ":" +
        std::string(static_cast<const char*>(static_cast<const void*>(pixels.data())),
                    pixels.size());
    const std::string digest = codec::sha1_hex(std::as_bytes(std::span(key)));
    return output.directory + output.stem + "-" + digest.substr(0U, 12U) + output.suffix;
}

static std::optional<SelectorIdOutput> read_g2d_screen_key_binding(const InputValue& outputs,
                                                                   const char* role) {
    const InputValue* binding = field(outputs.as_table(), role);
    if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix"}))
        return std::nullopt;
    const auto& binding_table = binding->as_table();
    const InputValue* kind = field(binding_table, "kind");
    SelectorIdOutput parsed;
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" ||
        !input_string(field(binding_table, "directory"), parsed.directory) ||
        !input_string(field(binding_table, "suffix"), parsed.suffix) ||
        !(parsed.directory.starts_with("assets/generated/") ||
          parsed.directory.starts_with("data/generated/")) ||
        !parsed.directory.ends_with('/') || parsed.suffix.empty() || parsed.suffix.front() != '.' ||
        parsed.suffix.find('/') != std::string::npos ||
        !valid_generated_file_path(parsed.directory + "key" + parsed.suffix))
        return std::nullopt;
    return std::optional<SelectorIdOutput>{std::move(parsed)};
}

static Result<FileOutput> decode_g2d_screen_file(const InputValue& outputs, const char* role) {
    const InputValue* binding = field(outputs.as_table(), role);
    if (binding == nullptr || !exact_fields(*binding, {"kind", "path"}))
        return Result<FileOutput>::failure(invalid("G2D screen output binding is invalid"));
    const auto& binding_table = binding->as_table();
    const InputValue* kind = field(binding_table, "kind");
    std::string path;
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "file" ||
        !input_string(field(binding_table, "path"), path) || !valid_generated_file_path(path))
        return Result<FileOutput>::failure(invalid("G2D screen output binding is invalid"));
    return Result<FileOutput>::success(FileOutput{std::move(path)});
}

static Result<std::monostate>
decode_g2d_screen_frames_output(const InputValue& outputs, std::optional<IdOutput>& frames_output) {
    if (field(outputs.as_table(), "frames") != nullptr) {
        const InputValue* binding = field(outputs.as_table(), "frames");
        if (!optional_fields(*binding, {"kind", "directory", "suffix", "minDigits", "idBase"},
                             {"kind", "directory", "suffix", "minDigits"}))
            return Result<std::monostate>::failure(invalid("G2D screen frames binding is invalid"));
        const InputValue* kind = field(binding->as_table(), "kind");
        std::uint32_t min_digits = 0;
        std::uint32_t id_base = 0;
        std::string directory;
        std::string suffix;
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "id" ||
            (field(binding->as_table(), "idBase") != nullptr &&
             (!input_u32(field(binding->as_table(), "idBase"), id_base) || id_base > 4096U)) ||
            !input_string(field(binding->as_table(), "directory"), directory) ||
            !input_string(field(binding->as_table(), "suffix"), suffix) ||
            !input_u32(field(binding->as_table(), "minDigits"), min_digits) || min_digits > 10U ||
            !valid_generated_file_path(directory + std::to_string(id_base) + suffix))
            return Result<std::monostate>::failure(invalid("G2D screen frames binding is invalid"));
        frames_output =
            IdOutput{directory, suffix, static_cast<std::uint8_t>(min_digits), id_base, ""};
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_screen_image(const InputValue& outputs, const std::optional<IdOutput>& frames_output,
                        const std::optional<SelectorIdOutput>& renders_output,
                        std::optional<Sha1FileOutput>& sha1_output,
                        std::optional<PixelsFileOutput>& pixels_output, FileOutput& output) {
    if (!frames_output && !renders_output) {
        const InputValue* binding = field(outputs.as_table(), "image");
        const InputValue* kind = binding != nullptr && binding->is_table()
                                     ? field(binding->as_table(), "kind")
                                     : nullptr;
        if (binding != nullptr && kind != nullptr && kind->is_string() &&
            kind->as_string() == "sha1_file") {
            if (!exact_fields(*binding, {"kind", "directory", "suffix"}))
                return Result<std::monostate>::failure(
                    invalid("G2D screen output binding is invalid"));
            Sha1FileOutput parsed;
            if (!input_string(field(binding->as_table(), "directory"), parsed.directory) ||
                !input_string(field(binding->as_table(), "suffix"), parsed.suffix) ||
                !valid_sha1_file_output(parsed))
                return Result<std::monostate>::failure(
                    invalid("G2D screen output binding is invalid"));
            sha1_output = std::move(parsed);
        } else if (binding != nullptr && kind != nullptr && kind->is_string() &&
                   kind->as_string() == "pixels_file") {
            if (!exact_fields(*binding, {"kind", "directory", "stem", "suffix"}))
                return Result<std::monostate>::failure(
                    invalid("G2D screen output binding is invalid"));
            PixelsFileOutput parsed;
            if (!input_string(field(binding->as_table(), "directory"), parsed.directory) ||
                !input_string(field(binding->as_table(), "stem"), parsed.stem) ||
                !input_string(field(binding->as_table(), "suffix"), parsed.suffix) ||
                !valid_pixels_file_output(parsed))
                return Result<std::monostate>::failure(
                    invalid("G2D screen output binding is invalid"));
            pixels_output = std::move(parsed);
        } else {
            auto decoded = decode_g2d_screen_file(outputs, "image");
            if (!decoded)
                return Result<std::monostate>::failure(decoded.error());
            output = std::move(decoded).value();
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_screen_optional_file(const InputValue& outputs,
                                                              const char* role,
                                                              std::optional<FileOutput>& target) {
    if (field(outputs.as_table(), role) == nullptr)
        return Result<std::monostate>::success();
    auto decoded = decode_g2d_screen_file(outputs, role);
    if (!decoded)
        return Result<std::monostate>::failure(decoded.error());
    target = std::move(decoded).value();
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_screen_sidecar_parameters(
    const InputValue& parameters, bool frames_mode, bool& alpha_crop_union, bool& gradient_reduce,
    std::optional<std::uint32_t>& source_index_palette_base,
    std::optional<std::uint32_t>& mask_entry,
    std::optional<G2dOverlayPaletteScan>& overlay_palette_scan, bool& dedupe_renders) {
    if (const InputValue* crop_value = field(parameters.as_table(), "alphaCropUnion")) {
        if (!input_boolean(crop_value, alpha_crop_union) || (alpha_crop_union && !frames_mode))
            return Result<std::monostate>::failure(
                invalid("G2D screen alpha crop inputs are invalid"));
    }
    if (const InputValue* gradient_value = field(parameters.as_table(), "gradientReduce")) {
        if (!input_boolean(gradient_value, gradient_reduce) || (gradient_reduce && frames_mode))
            return Result<std::monostate>::failure(
                invalid("G2D screen gradient inputs are invalid"));
    }
    if (const InputValue* sidecar_value = field(parameters.as_table(), "sourceIndex")) {
        std::uint32_t palette_base = 0;
        if (!exact_fields(*sidecar_value, {"paletteBase"}) ||
            !input_u32(field(sidecar_value->as_table(), "paletteBase"), palette_base) ||
            palette_base > 255U)
            return Result<std::monostate>::failure(invalid("G2D screen source index is invalid"));
        source_index_palette_base = palette_base;
    }
    if (const InputValue* mask_value = field(parameters.as_table(), "maskEntry")) {
        std::uint32_t entry = 0;
        if (!input_u32(mask_value, entry) || entry > 255U)
            return Result<std::monostate>::failure(invalid("G2D screen mask entry is invalid"));
        mask_entry = entry;
    }
    if (const InputValue* scan_value = field(parameters.as_table(), "overlayPaletteScan")) {
        if (!exact_fields(*scan_value, {"cpu", "overlayId", "count"}))
            return Result<std::monostate>::failure(
                invalid("G2D screen overlay palette scan is invalid"));
        const auto& scan_table = scan_value->as_table();
        G2dOverlayPaletteScan scan;
        if (!input_string(field(scan_table, "cpu"), scan.cpu) ||
            (scan.cpu != "arm9" && scan.cpu != "arm7") ||
            !input_u32(field(scan_table, "overlayId"), scan.overlay_id) ||
            scan.overlay_id > 4096U || !input_u32(field(scan_table, "count"), scan.count) ||
            scan.count == 0U || scan.count > 64U)
            return Result<std::monostate>::failure(
                invalid("G2D screen overlay palette scan is invalid"));
        overlay_palette_scan = std::move(scan);
    }
    if (const InputValue* dedupe_value = field(parameters.as_table(), "dedupeRenders")) {
        if (!input_boolean(dedupe_value, dedupe_renders))
            return Result<std::monostate>::failure(invalid("G2D screen renders dedupe is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_screen_render_palette_loads(
    const InputValue& sources, const InputValue::Table& render_table, G2dScreenRender& render) {
    if (const InputValue* loads_value = field(render_table, "paletteLoads")) {
        std::vector<const InputValue*> load_values;
        if (!input_array(loads_value, load_values) || load_values.empty() ||
            load_values.size() > 64U)
            return Result<std::monostate>::failure(
                invalid("G2D screen render palette loads are invalid"));
        for (const InputValue* load_value : load_values) {
            if (!optional_fields(*load_value, {"source", "colors", "dest", "fromAlternate"},
                                 {"source", "colors"}))
                return Result<std::monostate>::failure(
                    invalid("G2D screen render palette load fields are invalid"));
            const auto& load_table = load_value->as_table();
            G2dPaletteLoad load;
            if (!input_u32(field(load_table, "source"), load.source_color) ||
                !input_u32(field(load_table, "colors"), load.color_count) ||
                load.color_count == 0U || load.color_count > 65536U || load.source_color > 65536U)
                return Result<std::monostate>::failure(
                    invalid("G2D screen render palette load is invalid"));
            if (const InputValue* dest_value = field(load_table, "dest")) {
                if (!input_u32(dest_value, load.dest_color) || load.dest_color > 65536U)
                    return Result<std::monostate>::failure(
                        invalid("G2D screen render palette load is invalid"));
            }
            if (const InputValue* alt_value = field(load_table, "fromAlternate")) {
                if (!input_boolean(alt_value, load.from_alternate) ||
                    (load.from_alternate && !render.palette_overlay &&
                     field(sources.as_table(), "paletteOverlay") == nullptr))
                    return Result<std::monostate>::failure(
                        invalid("G2D screen render palette load is invalid"));
            }
            render.palette_loads.push_back(load);
        }
    }
    return Result<std::monostate>::success();
}

static Result<G2dScreenRender>
decode_g2d_screen_render(const InputValue& sources, const InputValue* render_value,
                         const std::optional<G2dOverlayPaletteScan>& overlay_palette_scan,
                         const std::optional<SelectorIdOutput>& source_indices_output,
                         std::set<std::string>& render_keys) {
    if (!optional_fields(*render_value,
                         {"key", "screen", "paletteOverlay", "edits", "region", "paletteLoads",
                          "paletteCopies", "bankPalette", "sourceIndex"},
                         {"key"}))
        return Result<G2dScreenRender>::failure(invalid("G2D screen render fields are invalid"));
    const auto& render_table = render_value->as_table();
    G2dScreenRender render;
    const InputValue* key_value = field(render_table, "key");
    if (key_value == nullptr || !key_value->is_string() || key_value->as_string().empty() ||
        key_value->as_string().size() > 128U ||
        key_value->as_string().find('/') != std::string::npos ||
        key_value->as_string().find('\\') != std::string::npos ||
        key_value->as_string().find("..") != std::string::npos ||
        key_value->as_string().front() == '.' || !render_keys.insert(key_value->as_string()).second)
        return Result<G2dScreenRender>::failure(invalid("G2D screen render key is invalid"));
    render.key = key_value->as_string();
    if (const InputValue* screen_value = field(render_table, "screen")) {
        auto render_screen = decode_raster_source(*screen_value);
        if (!render_screen)
            return Result<G2dScreenRender>::failure(render_screen.error());
        render.screen = std::move(render_screen).value();
    }
    if (const InputValue* overlay_value = field(render_table, "paletteOverlay")) {
        auto render_overlay = decode_raster_source(*overlay_value);
        if (!render_overlay)
            return Result<G2dScreenRender>::failure(render_overlay.error());
        render.palette_overlay = std::move(render_overlay).value();
    }
    if (const InputValue* edits_value = field(render_table, "edits")) {
        if (!decode_screen_edits(*edits_value, render.edits))
            return Result<G2dScreenRender>::failure(invalid("G2D screen render edits are invalid"));
    }
    if (const InputValue* region_value = field(render_table, "region")) {
        if (!exact_fields(*region_value, {"x", "y", "widthTiles", "heightTiles"}))
            return Result<G2dScreenRender>::failure(invalid("G2D screen render region is invalid"));
        const auto& region_table = region_value->as_table();
        G2dScreenRegion parsed;
        if (!input_u32(field(region_table, "x"), parsed.x) ||
            !input_u32(field(region_table, "y"), parsed.y) ||
            !input_u32(field(region_table, "widthTiles"), parsed.width_tiles) ||
            parsed.width_tiles == 0U ||
            !input_u32(field(region_table, "heightTiles"), parsed.height_tiles) ||
            parsed.height_tiles == 0U)
            return Result<G2dScreenRender>::failure(invalid("G2D screen render region is invalid"));
        render.region = parsed;
    }
    {
        auto decode_g2d_screen_render_palette_loads_result =
            decode_g2d_screen_render_palette_loads(sources, render_table, render);
        if (!decode_g2d_screen_render_palette_loads_result)
            return Result<G2dScreenRender>::failure(
                decode_g2d_screen_render_palette_loads_result.error());
    }
    if (const InputValue* copies_value = field(render_table, "paletteCopies")) {
        const bool overlay_declared = render.palette_overlay.has_value() ||
                                      field(sources.as_table(), "paletteOverlay") != nullptr;
        if (!decode_palette_copies(*copies_value, render.palette_copies) ||
            (!overlay_declared &&
             std::any_of(render.palette_copies.begin(), render.palette_copies.end(),
                         [](const PaletteBankCopy& copy) { return copy.from_alternate; })))
            return Result<G2dScreenRender>::failure(
                invalid("G2D screen render palette copies are invalid"));
    }
    if (const InputValue* bank_value = field(render_table, "bankPalette")) {
        if (!overlay_palette_scan || !exact_fields(*bank_value, {"typeIndex", "bank"}))
            return Result<G2dScreenRender>::failure(
                invalid("G2D screen render bank palette is invalid"));
        const auto& bank_table = bank_value->as_table();
        G2dScreenBankPalette bank_palette;
        if (!input_u32(field(bank_table, "typeIndex"), bank_palette.type_index) ||
            bank_palette.type_index >= overlay_palette_scan->count ||
            !input_u32(field(bank_table, "bank"), bank_palette.bank) || bank_palette.bank > 15U)
            return Result<G2dScreenRender>::failure(
                invalid("G2D screen render bank palette is invalid"));
        render.bank_palette = bank_palette;
    }
    if (const InputValue* sidecar_value = field(render_table, "sourceIndex")) {
        std::uint32_t palette_base = 0;
        if (!source_indices_output || !exact_fields(*sidecar_value, {"paletteBase"}) ||
            !input_u32(field(sidecar_value->as_table(), "paletteBase"), palette_base) ||
            palette_base > 255U)
            return Result<G2dScreenRender>::failure(
                invalid("G2D screen render source index is invalid"));
        render.source_index_palette_base = palette_base;
    }
    return Result<G2dScreenRender>::success(std::move(render));
}

static Result<std::monostate>
decode_g2d_screen_frame_characters(const InputValue& sources, bool has_characters,
                                   std::vector<RasterSourceInput>& frame_characters) {
    if (has_characters) {
        std::vector<const InputValue*> character_values;
        if (!input_array(field(sources.as_table(), "characters"), character_values) ||
            character_values.empty() || character_values.size() > 64U)
            return Result<std::monostate>::failure(
                invalid("G2D screen frame characters are invalid"));
        for (const InputValue* character_value : character_values) {
            auto character = decode_raster_source(*character_value);
            if (!character)
                return Result<std::monostate>::failure(character.error());
            frame_characters.push_back(std::move(character).value());
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_screen_compose(const InputValue::Table& parameter_table,
                                                        std::uint32_t entry_bytes,
                                                        std::optional<G2dScreenCompose>& compose) {
    if (const InputValue* compose_value = field(parameter_table, "compose")) {
        if (!exact_fields(*compose_value, {"widthTiles", "heightTiles", "blank", "overlays"}))
            return Result<std::monostate>::failure(
                invalid("G2D screen compose fields are invalid"));
        const auto& compose_table = compose_value->as_table();
        G2dScreenCompose parsed;
        const InputValue* blank_value = field(compose_table, "blank");
        std::vector<const InputValue*> overlay_values;
        if (!input_u32(field(compose_table, "widthTiles"), parsed.width_tiles) ||
            parsed.width_tiles == 0U || parsed.width_tiles > 512U ||
            !input_u32(field(compose_table, "heightTiles"), parsed.height_tiles) ||
            parsed.height_tiles == 0U || parsed.height_tiles > 512U ||
            static_cast<std::uint64_t>(parsed.width_tiles) * parsed.height_tiles > 262144U ||
            blank_value == nullptr || !blank_value->is_boolean() ||
            !input_array(field(compose_table, "overlays"), overlay_values) ||
            overlay_values.size() > 64U)
            return Result<std::monostate>::failure(invalid("G2D screen compose is invalid"));
        parsed.blank = blank_value->as_boolean();
        for (const InputValue* overlay_value : overlay_values) {
            if (overlay_value == nullptr || !exact_fields(*overlay_value, {"screen", "x", "y"}))
                return Result<std::monostate>::failure(
                    invalid("G2D screen compose overlay is invalid"));
            auto overlay_source = decode_g2d_source(*field(overlay_value->as_table(), "screen"));
            G2dScreenOverlay overlay;
            if (!overlay_source || !input_u32(field(overlay_value->as_table(), "x"), overlay.x) ||
                !input_u32(field(overlay_value->as_table(), "y"), overlay.y))
                return Result<std::monostate>::failure(
                    invalid("G2D screen compose overlay is invalid"));
            overlay.screen = std::move(overlay_source.value().bytes);
            overlay.screen_path = std::move(overlay_source.value().rom_source);
            parsed.overlays.push_back(std::move(overlay));
        }
        if (entry_bytes != 2U)
            return Result<std::monostate>::failure(
                invalid("G2D screen compose cannot carry affine entries"));
        compose = std::move(parsed);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_screen_palette_loads(const InputValue::Table& parameter_table,
                                const InputValue::Table& source_table,
                                std::vector<G2dPaletteLoad>& palette_loads) {
    if (const InputValue* loads_value = field(parameter_table, "paletteLoads")) {
        std::vector<const InputValue*> load_values;
        if (!input_array(loads_value, load_values) || load_values.empty() ||
            load_values.size() > 64U)
            return Result<std::monostate>::failure(invalid("G2D screen palette loads are invalid"));
        for (const InputValue* load_value : load_values) {
            if (!optional_fields(*load_value, {"source", "colors", "dest", "fromAlternate"},
                                 {"source", "colors"}))
                return Result<std::monostate>::failure(
                    invalid("G2D screen palette load fields are invalid"));
            const auto& load_table = load_value->as_table();
            G2dPaletteLoad load;
            if (!input_u32(field(load_table, "source"), load.source_color) ||
                !input_u32(field(load_table, "colors"), load.color_count) ||
                load.color_count == 0U || load.color_count > 65536U || load.source_color > 65536U)
                return Result<std::monostate>::failure(
                    invalid("G2D screen palette load is invalid"));
            if (const InputValue* dest_value = field(load_table, "dest")) {
                if (!input_u32(dest_value, load.dest_color) || load.dest_color > 65536U)
                    return Result<std::monostate>::failure(
                        invalid("G2D screen palette load is invalid"));
            }
            if (const InputValue* alt_value = field(load_table, "fromAlternate")) {
                if (!input_boolean(alt_value, load.from_alternate) ||
                    (load.from_alternate && field(source_table, "paletteOverlay") == nullptr))
                    return Result<std::monostate>::failure(
                        invalid("G2D screen palette load is invalid"));
            }
            palette_loads.push_back(load);
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
validate_g2d_screen_modes(const InputValue& sources, const InputValue& parameters,
                          const InputValue& outputs, const std::optional<IdOutput>& frames_output,
                          const std::optional<SelectorIdOutput>& renders_output,
                          bool& has_characters, bool& frames_mode) {
    const bool parameters_valid = optional_fields(
        parameters, {"transparentZero", "backdrop",       "paletteBank",      "edits",
                     "region",          "paletteDim",     "forcePaletteZero", "paletteCopies",
                     "entryBytes",      "paletteLoads",   "pixelsSha1",       "layout",
                     "compose",         "alphaCropUnion", "gradientReduce",   "sourceIndex",
                     "maskEntry",       "renders",        "dedupeRenders",    "overlayPaletteScan"},
        {"transparentZero", "backdrop"});
    if (!optional_fields(sources,
                         {"character", "characters", "palette", "screen", "paletteOverlay"},
                         {"palette"}) ||
        !parameters_valid) {
        return Result<std::monostate>::failure(
            invalid("G2D screen inputs or parameters are invalid"));
    }
    has_characters = field(sources.as_table(), "characters") != nullptr;
    frames_mode = has_characters;
    if (has_characters && field(sources.as_table(), "character") != nullptr)
        return Result<std::monostate>::failure(invalid("G2D screen character inputs are invalid"));
    if (frames_mode != frames_output.has_value() ||
        (frames_mode && field(outputs.as_table(), "image") != nullptr) ||
        (!frames_mode && !renders_output && field(outputs.as_table(), "image") == nullptr) ||
        (renders_output && (frames_output || field(outputs.as_table(), "image") != nullptr)))
        return Result<std::monostate>::failure(
            invalid("G2D screen inputs or parameters are invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_screen_parameters(
    const InputValue::Table& parameter_table, const InputValue::Table& source_table,
    const InputValue* palette_bank_value, std::optional<std::uint8_t>& palette_bank,
    std::vector<G2dScreenEdit>& edits, std::optional<PaletteDim>& palette_dim,
    bool& force_palette_zero, bool& project_pixels_sha1,
    std::vector<PaletteBankCopy>& palette_copies, std::vector<G2dPaletteLoad>& palette_loads,
    std::uint32_t& entry_bytes, g2d::ScreenLayout& layout) {
    if (palette_bank_value != nullptr) {
        std::uint32_t parsed_bank = 0;
        if (!input_u32(palette_bank_value, parsed_bank) || parsed_bank > 15U)
            return Result<std::monostate>::failure(invalid("G2D palette bank is invalid"));
        palette_bank = static_cast<std::uint8_t>(parsed_bank);
    }
    if (const InputValue* edits_value = field(parameter_table, "edits")) {
        if (!decode_screen_edits(*edits_value, edits))
            return Result<std::monostate>::failure(invalid("G2D screen tile edits are invalid"));
    }
    if (const InputValue* sha_value = field(parameter_table, "pixelsSha1")) {
        if (!sha_value->is_boolean())
            return Result<std::monostate>::failure(
                invalid("G2D screen pixelsSha1 must be a boolean"));
        project_pixels_sha1 = sha_value->as_boolean();
    }
    if (const InputValue* force_value = field(parameter_table, "forcePaletteZero")) {
        if (!force_value->is_boolean())
            return Result<std::monostate>::failure(
                invalid("G2D screen forcePaletteZero must be a boolean"));
        force_palette_zero = force_value->as_boolean();
    }
    if (const InputValue* dim_value = field(parameter_table, "paletteDim")) {
        PaletteDim parsed;
        if (!decode_palette_dim(*dim_value, parsed))
            return Result<std::monostate>::failure(invalid("G2D screen palette dim is invalid"));
        palette_dim = std::move(parsed);
    }
    if (const InputValue* copies_value = field(parameter_table, "paletteCopies")) {
        const bool overlay_declared = field(source_table, "paletteOverlay") != nullptr;
        if (!decode_palette_copies(*copies_value, palette_copies) ||
            (!overlay_declared &&
             std::any_of(palette_copies.begin(), palette_copies.end(),
                         [](const PaletteBankCopy& copy) { return copy.from_alternate; })))
            return Result<std::monostate>::failure(
                invalid("G2D screen palette copies are invalid"));
    }
    auto decode_g2d_screen_palette_loads_result =
        decode_g2d_screen_palette_loads(parameter_table, source_table, palette_loads);
    if (!decode_g2d_screen_palette_loads_result)
        return Result<std::monostate>::failure(decode_g2d_screen_palette_loads_result.error());
    if (const InputValue* entry_value = field(parameter_table, "entryBytes")) {
        if (!input_u32(entry_value, entry_bytes) || (entry_bytes != 1U && entry_bytes != 2U))
            return Result<std::monostate>::failure(invalid("G2D screen entry width is invalid"));
    }
    // Hardware screen blocks are the default layout: a 512-pixel-wide
    // two-byte-entry screen stores entries as consecutive 32x32-tile
    // blocks. `layout = "linear"` is the opt-out for screens retail
    // reads row-major instead of uploading as a VRAM hardware image.
    if (const InputValue* layout_value = field(parameter_table, "layout")) {
        if (!layout_value->is_string() || (layout_value->as_string() != "linear" &&
                                           layout_value->as_string() != "hardware-blocks"))
            return Result<std::monostate>::failure(invalid("G2D screen layout is invalid"));
        layout = layout_value->as_string() == "linear" ? g2d::ScreenLayout::linear
                                                       : g2d::ScreenLayout::hardware_blocks;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_screen_region(const InputValue::Table& parameter_table,
                                                       std::optional<G2dScreenRegion>& region) {
    if (const InputValue* region_value = field(parameter_table, "region")) {
        if (!exact_fields(*region_value, {"x", "y", "widthTiles", "heightTiles"}))
            return Result<std::monostate>::failure(invalid("G2D screen region fields are invalid"));
        G2dScreenRegion parsed;
        const auto& region_table = region_value->as_table();
        if (!input_u32(field(region_table, "x"), parsed.x) ||
            !input_u32(field(region_table, "y"), parsed.y) ||
            !input_u32(field(region_table, "widthTiles"), parsed.width_tiles) ||
            parsed.width_tiles == 0U ||
            !input_u32(field(region_table, "heightTiles"), parsed.height_tiles) ||
            parsed.height_tiles == 0U)
            return Result<std::monostate>::failure(invalid("G2D screen region is invalid"));
        region = parsed;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> validate_g2d_screen_combinations(
    const InputValue& outputs, bool frames_mode, std::uint32_t entry_bytes,
    const std::vector<G2dScreenEdit>& edits, const std::optional<G2dScreenRegion>& region,
    const std::optional<std::uint32_t>& source_index_palette_base,
    const std::optional<FileOutput>& source_index_output,
    const std::optional<std::uint32_t>& mask_entry, const std::optional<FileOutput>& mask_output,
    const std::optional<G2dScreenCompose>& compose, bool gradient_reduce,
    const std::optional<Sha1FileOutput>& sha1_output,
    const std::optional<PixelsFileOutput>& pixels_output,
    const std::optional<FileOutput>& indices_output, bool alpha_crop_union,
    const std::vector<G2dScreenRender>& renders, const std::optional<PaletteDim>& palette_dim,
    bool force_palette_zero, const std::vector<PaletteBankCopy>& palette_copies,
    const std::vector<G2dPaletteLoad>& palette_loads,
    const std::optional<std::uint8_t>& palette_bank, bool project_pixels_sha1,
    const InputValue* character_value, const InputValue* palette_value,
    const InputValue* screen_value, const InputValue* transparent_zero,
    const InputValue* backdrop) {
    if (entry_bytes == 1U && (!edits.empty() || region.has_value()))
        return Result<std::monostate>::failure(
            invalid("G2D affine screen entries cannot carry edits or a region"));
    if ((source_index_palette_base || source_index_output) &&
        (!source_index_palette_base || !source_index_output || frames_mode || compose ||
         gradient_reduce || sha1_output || pixels_output || indices_output || mask_entry))
        return Result<std::monostate>::failure(
            invalid("G2D screen source index inputs are invalid"));
    if ((mask_entry || mask_output) &&
        (!mask_entry || !mask_output || frames_mode || compose || gradient_reduce || sha1_output ||
         pixels_output || indices_output || source_index_palette_base))
        return Result<std::monostate>::failure(invalid("G2D screen mask inputs are invalid"));
    if (frames_mode &&
        (indices_output || compose || !edits.empty() || region || entry_bytes != 2U ||
         field(outputs.as_table(), "indices") != nullptr || source_index_output || mask_output))
        return Result<std::monostate>::failure(invalid("G2D screen frames inputs are invalid"));
    if (gradient_reduce && (sha1_output || pixels_output || indices_output))
        return Result<std::monostate>::failure(invalid("G2D screen gradient inputs are invalid"));
    if (!renders.empty() &&
        (compose || gradient_reduce || alpha_crop_union || entry_bytes != 2U || !edits.empty() ||
         region || palette_dim || force_palette_zero || !palette_copies.empty() ||
         !palette_loads.empty() || source_index_palette_base || mask_entry || indices_output ||
         mask_output || sha1_output || pixels_output || palette_bank || project_pixels_sha1))
        return Result<std::monostate>::failure(invalid("G2D screen renders inputs are invalid"));
    const bool blank_compose = compose && compose->blank;
    if ((character_value == nullptr && !frames_mode) || palette_value == nullptr ||
        (screen_value == nullptr && !blank_compose) || (screen_value != nullptr && blank_compose) ||
        transparent_zero == nullptr || backdrop == nullptr || !transparent_zero->is_boolean() ||
        !backdrop->is_boolean()) {
        return Result<std::monostate>::failure(invalid("G2D screen inputs are incomplete"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_screen_key_outputs(const InputValue& outputs,
                              std::optional<SelectorIdOutput>& renders_output,
                              std::optional<SelectorIdOutput>& source_indices_output) {
    if (field(outputs.as_table(), "renders") != nullptr) {
        renders_output = read_g2d_screen_key_binding(outputs, "renders");
        if (!renders_output)
            return Result<std::monostate>::failure(
                invalid("G2D screen renders binding is invalid"));
    }
    if (field(outputs.as_table(), "sourceIndices") != nullptr) {
        source_indices_output = read_g2d_screen_key_binding(outputs, "sourceIndices");
        if (!source_indices_output)
            return Result<std::monostate>::failure(
                invalid("G2D screen renders binding is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_screen_renders_list(const InputValue& sources, const InputValue& parameters,
                               bool frames_mode,
                               const std::optional<SelectorIdOutput>& renders_output,
                               const std::optional<SelectorIdOutput>& source_indices_output,
                               const std::optional<G2dOverlayPaletteScan>& overlay_palette_scan,
                               bool dedupe_renders, std::vector<G2dScreenRender>& renders) {
    if (const InputValue* renders_value = field(parameters.as_table(), "renders")) {
        if (frames_mode || !renders_output)
            return Result<std::monostate>::failure(
                invalid("G2D screen renders inputs are invalid"));
        std::vector<const InputValue*> render_values;
        if (!input_array(renders_value, render_values) || render_values.empty() ||
            render_values.size() > 1024U)
            return Result<std::monostate>::failure(invalid("G2D screen renders are invalid"));
        std::set<std::string> render_keys;
        for (const InputValue* render_value : render_values) {
            auto render_result = decode_g2d_screen_render(
                sources, render_value, overlay_palette_scan, source_indices_output, render_keys);
            if (!render_result)
                return Result<std::monostate>::failure(render_result.error());
            renders.push_back(std::move(render_result).value());
        }
    }
    if (renders_output && renders.empty())
        return Result<std::monostate>::failure(invalid("G2D screen renders inputs are invalid"));
    if (!renders_output && (!renders.empty() || dedupe_renders || overlay_palette_scan))
        return Result<std::monostate>::failure(invalid("G2D screen renders inputs are invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_screen_sources(const InputValue::Table& source_table, bool frames_mode,
                          const InputValue* character_value, const InputValue* palette_value,
                          const InputValue* screen_value, DecodedG2dSource& character_source,
                          DecodedG2dSource& palette_source, DecodedG2dSource& screen_source,
                          DecodedG2dSource& overlay_source) {
    auto character = frames_mode
                         ? Result<DecodedG2dSource>::success(DecodedG2dSource{{}, std::nullopt})
                         : decode_g2d_source(*character_value);
    auto palette = decode_g2d_source(*palette_value);
    auto screen = screen_value
                      ? decode_g2d_source(*screen_value)
                      : Result<DecodedG2dSource>::success(DecodedG2dSource{{}, std::nullopt});
    overlay_source = DecodedG2dSource{{}, std::nullopt};
    if (const InputValue* overlay_value = field(source_table, "paletteOverlay")) {
        auto overlay = decode_g2d_source(*overlay_value);
        if (!overlay)
            return Result<std::monostate>::failure(overlay.error());
        overlay_source = std::move(overlay).value();
    }
    if (!character || !palette || !screen)
        return Result<std::monostate>::failure(!character ? character.error()
                                               : !palette ? palette.error()
                                                          : screen.error());
    character_source = std::move(character).value();
    palette_source = std::move(palette).value();
    screen_source = std::move(screen).value();
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_screen_bindings(
    const InputValue& outputs, std::optional<IdOutput>& frames_output,
    std::optional<SelectorIdOutput>& renders_output,
    std::optional<SelectorIdOutput>& source_indices_output,
    std::optional<Sha1FileOutput>& sha1_output, std::optional<PixelsFileOutput>& pixels_output,
    FileOutput& output, std::optional<FileOutput>& indices_output,
    std::optional<FileOutput>& source_index_output, std::optional<FileOutput>& mask_output) {
    if (!optional_fields(
            outputs,
            {"image", "indices", "frames", "sourceIndex", "mask", "renders", "sourceIndices"}, {}))
        return Result<std::monostate>::failure(invalid("G2D screen outputs are invalid"));
    auto decode_g2d_screen_frames_output_result =
        decode_g2d_screen_frames_output(outputs, frames_output);
    if (!decode_g2d_screen_frames_output_result)
        return Result<std::monostate>::failure(decode_g2d_screen_frames_output_result.error());
    auto decode_g2d_screen_key_outputs_result =
        decode_g2d_screen_key_outputs(outputs, renders_output, source_indices_output);
    if (!decode_g2d_screen_key_outputs_result)
        return Result<std::monostate>::failure(decode_g2d_screen_key_outputs_result.error());
    auto decode_g2d_screen_image_result = decode_g2d_screen_image(
        outputs, frames_output, renders_output, sha1_output, pixels_output, output);
    if (!decode_g2d_screen_image_result)
        return Result<std::monostate>::failure(decode_g2d_screen_image_result.error());
    auto decode_g2d_screen_optional_file_result =
        decode_g2d_screen_optional_file(outputs, "indices", indices_output);
    if (!decode_g2d_screen_optional_file_result)
        return Result<std::monostate>::failure(decode_g2d_screen_optional_file_result.error());
    auto decode_g2d_screen_optional_file_2_result =
        decode_g2d_screen_optional_file(outputs, "sourceIndex", source_index_output);
    if (!decode_g2d_screen_optional_file_2_result)
        return Result<std::monostate>::failure(decode_g2d_screen_optional_file_2_result.error());
    auto decode_g2d_screen_optional_file_3_result =
        decode_g2d_screen_optional_file(outputs, "mask", mask_output);
    if (!decode_g2d_screen_optional_file_3_result)
        return Result<std::monostate>::failure(decode_g2d_screen_optional_file_3_result.error());
    return Result<std::monostate>::success();
}

Result<Operation> decode_g2d_screen(const InputValue& sources, const InputValue& parameters,
                                    const InputValue& outputs) {
    std::optional<IdOutput> frames_output;
    std::optional<SelectorIdOutput> renders_output;
    std::optional<SelectorIdOutput> source_indices_output;
    std::optional<Sha1FileOutput> sha1_output;
    std::optional<PixelsFileOutput> pixels_output;
    FileOutput output;
    std::optional<FileOutput> indices_output;
    std::optional<FileOutput> source_index_output;
    std::optional<FileOutput> mask_output;
    auto decode_g2d_screen_bindings_result = decode_g2d_screen_bindings(
        outputs, frames_output, renders_output, source_indices_output, sha1_output, pixels_output,
        output, indices_output, source_index_output, mask_output);
    if (!decode_g2d_screen_bindings_result)
        return Result<Operation>::failure(decode_g2d_screen_bindings_result.error());
    bool has_characters = false;
    bool frames_mode = false;
    auto validate_g2d_screen_modes_result = validate_g2d_screen_modes(
        sources, parameters, outputs, frames_output, renders_output, has_characters, frames_mode);
    if (!validate_g2d_screen_modes_result)
        return Result<Operation>::failure(validate_g2d_screen_modes_result.error());
    bool alpha_crop_union = false;
    bool gradient_reduce = false;
    std::optional<std::uint32_t> source_index_palette_base;
    std::optional<std::uint32_t> mask_entry;
    std::optional<G2dOverlayPaletteScan> overlay_palette_scan;
    bool dedupe_renders = false;
    auto decode_g2d_screen_sidecar_parameters_result = decode_g2d_screen_sidecar_parameters(
        parameters, frames_mode, alpha_crop_union, gradient_reduce, source_index_palette_base,
        mask_entry, overlay_palette_scan, dedupe_renders);
    if (!decode_g2d_screen_sidecar_parameters_result)
        return Result<Operation>::failure(decode_g2d_screen_sidecar_parameters_result.error());
    std::vector<G2dScreenRender> renders;
    auto decode_g2d_screen_renders_list_result = decode_g2d_screen_renders_list(
        sources, parameters, frames_mode, renders_output, source_indices_output,
        overlay_palette_scan, dedupe_renders, renders);
    if (!decode_g2d_screen_renders_list_result)
        return Result<Operation>::failure(decode_g2d_screen_renders_list_result.error());
    std::vector<RasterSourceInput> frame_characters;
    auto decode_g2d_screen_frame_characters_result =
        decode_g2d_screen_frame_characters(sources, has_characters, frame_characters);
    if (!decode_g2d_screen_frame_characters_result)
        return Result<Operation>::failure(decode_g2d_screen_frame_characters_result.error());
    const auto& source_table = sources.as_table();
    const auto* character_value = field(source_table, "character");
    const auto* palette_value = field(source_table, "palette");
    const auto* screen_value = field(source_table, "screen");
    const auto& parameter_table = parameters.as_table();
    const auto* transparent_zero = field(parameter_table, "transparentZero");
    const auto* backdrop = field(parameter_table, "backdrop");
    const auto* palette_bank_value = field(parameter_table, "paletteBank");
    std::optional<std::uint8_t> palette_bank;
    std::vector<G2dScreenEdit> edits;
    std::optional<G2dScreenRegion> region;
    std::optional<PaletteDim> palette_dim;
    bool force_palette_zero = false;
    bool project_pixels_sha1 = false;
    std::vector<PaletteBankCopy> palette_copies;
    std::uint32_t entry_bytes = 2U;
    g2d::ScreenLayout layout = g2d::ScreenLayout::hardware_blocks;
    std::vector<G2dPaletteLoad> palette_loads;
    auto decode_g2d_screen_parameters_result = decode_g2d_screen_parameters(
        parameter_table, source_table, palette_bank_value, palette_bank, edits, palette_dim,
        force_palette_zero, project_pixels_sha1, palette_copies, palette_loads, entry_bytes,
        layout);
    if (!decode_g2d_screen_parameters_result)
        return Result<Operation>::failure(decode_g2d_screen_parameters_result.error());
    std::optional<G2dScreenCompose> compose;
    auto decode_g2d_screen_compose_result =
        decode_g2d_screen_compose(parameter_table, entry_bytes, compose);
    if (!decode_g2d_screen_compose_result)
        return Result<Operation>::failure(decode_g2d_screen_compose_result.error());
    auto decode_g2d_screen_region_result = decode_g2d_screen_region(parameter_table, region);
    if (!decode_g2d_screen_region_result)
        return Result<Operation>::failure(decode_g2d_screen_region_result.error());
    auto validate_g2d_screen_combinations_result = validate_g2d_screen_combinations(
        outputs, frames_mode, entry_bytes, edits, region, source_index_palette_base,
        source_index_output, mask_entry, mask_output, compose, gradient_reduce, sha1_output,
        pixels_output, indices_output, alpha_crop_union, renders, palette_dim, force_palette_zero,
        palette_copies, palette_loads, palette_bank, project_pixels_sha1, character_value,
        palette_value, screen_value, transparent_zero, backdrop);
    if (!validate_g2d_screen_combinations_result)
        return Result<Operation>::failure(validate_g2d_screen_combinations_result.error());
    DecodedG2dSource character_source;
    DecodedG2dSource palette_source;
    DecodedG2dSource screen_source;
    DecodedG2dSource overlay_source{{}, std::nullopt};
    auto decode_g2d_screen_sources_result = decode_g2d_screen_sources(
        source_table, frames_mode, character_value, palette_value, screen_value, character_source,
        palette_source, screen_source, overlay_source);
    if (!decode_g2d_screen_sources_result)
        return Result<Operation>::failure(decode_g2d_screen_sources_result.error());
    return Result<Operation>::success(Operation{G2dScreen{std::move(character_source.bytes),
                                                          std::move(palette_source.bytes),
                                                          std::move(screen_source.bytes),
                                                          std::move(overlay_source.bytes),
                                                          std::move(edits),
                                                          std::move(palette_copies),
                                                          std::move(palette_loads),
                                                          std::move(frame_characters),
                                                          std::move(renders),
                                                          std::move(output),
                                                          palette_dim,
                                                          std::move(indices_output),
                                                          std::move(source_index_output),
                                                          std::move(mask_output),
                                                          std::move(compose),
                                                          std::move(overlay_palette_scan),
                                                          std::move(character_source.rom_source),
                                                          std::move(palette_source.rom_source),
                                                          std::move(screen_source.rom_source),
                                                          std::move(overlay_source.rom_source),
                                                          std::move(sha1_output),
                                                          std::move(renders_output),
                                                          std::move(source_indices_output),
                                                          std::move(pixels_output),
                                                          std::move(frames_output),
                                                          entry_bytes,
                                                          source_index_palette_base,
                                                          mask_entry,
                                                          region,
                                                          transparent_zero->as_boolean(),
                                                          backdrop->as_boolean(),
                                                          force_palette_zero,
                                                          project_pixels_sha1,
                                                          layout,
                                                          alpha_crop_union,
                                                          gradient_reduce,
                                                          dedupe_renders,
                                                          palette_bank}});
}

Result<Operation> decode_g2d_tile_grid(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    auto output = decode_output(outputs, "image");
    if (!output)
        return Result<Operation>::failure(output.error());
    if (!exact_fields(sources, {"character", "palette"}) ||
        !optional_fields(parameters,
                         {"firstTile", "firstTileByteOffset", "columns", "rows", "paletteBank",
                          "paletteRecolor"},
                         {"columns", "rows", "paletteBank"}))
        return Result<Operation>::failure(
            invalid("G2D tile grid inputs or parameters are invalid"));
    const auto& source_table = sources.as_table();
    const auto* character_value = field(source_table, "character");
    const auto* palette_value = field(source_table, "palette");
    const auto& parameter_table = parameters.as_table();
    G2dTileGrid grid{};
    const bool has_first_tile = field(parameter_table, "firstTile") != nullptr;
    const bool has_byte_offset = field(parameter_table, "firstTileByteOffset") != nullptr;
    if (has_first_tile == has_byte_offset ||
        (has_first_tile && !input_u32(field(parameter_table, "firstTile"), grid.first_tile)) ||
        (has_byte_offset && !input_u32(field(parameter_table, "firstTileByteOffset"),
                                       grid.first_tile_byte_offset.emplace(0U))) ||
        !input_u32(field(parameter_table, "columns"), grid.columns) || grid.columns == 0 ||
        !input_u32(field(parameter_table, "rows"), grid.rows) || grid.rows == 0 ||
        !input_u32(field(parameter_table, "paletteBank"), grid.palette_bank) ||
        grid.palette_bank > 15U || character_value == nullptr || palette_value == nullptr)
        return Result<Operation>::failure(invalid("G2D tile grid parameters are invalid"));
    if (const InputValue* recolor_value = field(parameter_table, "paletteRecolor")) {
        PaletteBandRecolor recolor;
        if (!decode_palette_recolor(*recolor_value, recolor))
            return Result<Operation>::failure(invalid("G2D tile grid palette recolor is invalid"));
        grid.palette_recolor = std::move(recolor);
    }
    auto character = decode_g2d_source(*character_value);
    auto palette = decode_g2d_source(*palette_value);
    if (!character || !palette)
        return Result<Operation>::failure(!character ? character.error() : palette.error());
    auto character_source = std::move(character).value();
    auto palette_source = std::move(palette).value();
    grid.character = std::move(character_source.bytes);
    grid.palette = std::move(palette_source.bytes);
    grid.output = std::move(output).value();
    grid.character_path = std::move(character_source.rom_source);
    grid.palette_path = std::move(palette_source.rom_source);
    return Result<Operation>::success(Operation{std::move(grid)});
}

Result<Operation> decode_g2d_cell(const InputValue& sources, const InputValue& parameters,
                                  const InputValue& outputs) {
    std::optional<Sha1FileOutput> cell_sha1_output;
    FileOutput cell_output;
    {
        const InputValue* binding = field(outputs.as_table(), "image");
        const InputValue* kind = binding != nullptr && binding->is_table()
                                     ? field(binding->as_table(), "kind")
                                     : nullptr;
        if (binding != nullptr && kind != nullptr && kind->is_string() &&
            kind->as_string() == "sha1_file") {
            if (!exact_fields(*binding, {"kind", "directory", "suffix"}))
                return Result<Operation>::failure(invalid("G2D cell output binding is invalid"));
            Sha1FileOutput parsed;
            if (!input_string(field(binding->as_table(), "directory"), parsed.directory) ||
                !input_string(field(binding->as_table(), "suffix"), parsed.suffix) ||
                !valid_sha1_file_output(parsed))
                return Result<Operation>::failure(invalid("G2D cell output binding is invalid"));
            cell_sha1_output = std::move(parsed);
        } else {
            auto decoded = decode_output(outputs, "image");
            if (!decoded)
                return Result<Operation>::failure(decoded.error());
            cell_output = std::move(decoded).value();
        }
    }
    if (!exact_fields(sources, {"character", "palette", "cells"}) ||
        !optional_fields(parameters,
                         {"cellId", "paletteOverride", "mapping", "emptyCell", "paletteRecolor"},
                         {"cellId"}))
        return Result<Operation>::failure(invalid("G2D cell inputs or parameters are invalid"));
    const auto& source_table = sources.as_table();
    const auto& parameter_table = parameters.as_table();
    G2dCellOperation operation;
    operation.output = std::move(cell_output);
    operation.sha1_output = std::move(cell_sha1_output);
    if (!input_u32(field(parameter_table, "cellId"), operation.cell_id))
        return Result<Operation>::failure(invalid("G2D cell id is invalid"));
    if (const InputValue* override_value = field(parameter_table, "paletteOverride")) {
        std::uint32_t parsed = 0;
        if (!input_u32(override_value, parsed) || parsed > 15U)
            return Result<Operation>::failure(invalid("G2D cell palette override is invalid"));
        operation.palette_override = static_cast<std::uint8_t>(parsed);
    }
    if (const InputValue* mapping_value = field(parameter_table, "mapping")) {
        std::uint32_t parsed = 0;
        if (!input_u32(mapping_value, parsed) || parsed > 3U)
            return Result<Operation>::failure(invalid("G2D cell mapping is invalid"));
        operation.mapping = parsed;
    }
    if (const InputValue* policy = field(parameter_table, "emptyCell")) {
        if (!policy->is_string())
            return Result<Operation>::failure(invalid("G2D cell empty policy is invalid"));
        if (policy->as_string() == "error")
            operation.empty_cell = G2dEmptyCellPolicy::error;
        else if (policy->as_string() == "transparent_pixel")
            operation.empty_cell = G2dEmptyCellPolicy::transparent_pixel;
        else
            return Result<Operation>::failure(invalid("G2D cell empty policy is invalid"));
    }
    if (const InputValue* recolor_value = field(parameter_table, "paletteRecolor")) {
        PaletteBandRecolor recolor;
        if (!decode_palette_recolor(*recolor_value, recolor))
            return Result<Operation>::failure(invalid("G2D cell palette recolor is invalid"));
        operation.palette_recolor = std::move(recolor);
    }
    auto character = decode_raster_source(*field(source_table, "character"));
    auto palette = decode_raster_source(*field(source_table, "palette"));
    auto cells = decode_raster_source(*field(source_table, "cells"));
    if (!character || !palette || !cells)
        return Result<Operation>::failure(!character ? character.error()
                                          : !palette ? palette.error()
                                                     : cells.error());
    operation.character = std::move(character).value();
    operation.palette = std::move(palette).value();
    operation.cells = std::move(cells).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_g2d_cell_bank(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    SelectorIdOutput cells_output;
    {
        const InputValue* binding = field(outputs.as_table(), "cells");
        std::string binding_kind;
        if (binding == nullptr || outputs.as_table().keys.size() != 1U ||
            !optional_fields(*binding, {"kind", "directory", "suffix", "idBase"},
                             {"kind", "directory", "suffix"}) ||
            !input_string(field(binding->as_table(), "kind"), binding_kind) ||
            binding_kind != "id" ||
            !input_string(field(binding->as_table(), "directory"), cells_output.directory) ||
            !input_string(field(binding->as_table(), "suffix"), cells_output.suffix) ||
            !(cells_output.directory.starts_with("assets/generated/") ||
              cells_output.directory.starts_with("data/generated/")) ||
            cells_output.suffix.empty() || cells_output.suffix.find('/') != std::string::npos)
            return Result<Operation>::failure(invalid("G2D cell bank output binding is invalid"));
        if (const InputValue* base_value = field(binding->as_table(), "idBase")) {
            if (!input_u32(base_value, cells_output.id_base) || cells_output.id_base > 4096U)
                return Result<Operation>::failure(
                    invalid("G2D cell bank output binding is invalid"));
        }
    }
    if (!exact_fields(sources, {"character", "palette", "cells"}) ||
        !optional_fields(parameters, {"paletteOverride", "mapping"}, {}))
        return Result<Operation>::failure(
            invalid("G2D cell bank inputs or parameters are invalid"));
    const auto& source_table = sources.as_table();
    const auto& parameter_table = parameters.as_table();
    G2dCellBankOperation operation;
    operation.cells_output = std::move(cells_output);
    if (const InputValue* override_value = field(parameter_table, "paletteOverride")) {
        std::uint32_t parsed = 0;
        if (!input_u32(override_value, parsed) || parsed > 15U)
            return Result<Operation>::failure(invalid("G2D cell bank palette override is invalid"));
        operation.palette_override = static_cast<std::uint8_t>(parsed);
    }
    if (const InputValue* mapping_value = field(parameter_table, "mapping")) {
        std::uint32_t parsed = 0;
        if (!input_u32(mapping_value, parsed) || parsed > 3U)
            return Result<Operation>::failure(invalid("G2D cell bank mapping is invalid"));
        operation.mapping = parsed;
    }
    auto character = decode_raster_source(*field(source_table, "character"));
    auto palette = decode_raster_source(*field(source_table, "palette"));
    auto cells = decode_raster_source(*field(source_table, "cells"));
    if (!character || !palette || !cells)
        return Result<Operation>::failure(!character ? character.error()
                                          : !palette ? palette.error()
                                                     : cells.error());
    operation.character = std::move(character).value();
    operation.palette = std::move(palette).value();
    operation.cells = std::move(cells).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_g2d_archive_scan(const InputValue& sources, const InputValue& parameters,
                                          const InputValue& outputs) {
    if (!exact_fields(sources, {"archive"}) ||
        !optional_fields(parameters,
                         {"memberCount", "expectedCharacters", "expectedPalettes", "expectedCells",
                          "expectedAnimations", "expectedScreens", "expectedCompressed",
                          "expectedRaw"},
                         {"memberCount", "expectedCharacters", "expectedCells",
                          "expectedAnimations", "expectedScreens"}) ||
        !empty_record(outputs))
        return Result<Operation>::failure(
            invalid("G2D archive scan inputs or parameters are invalid"));
    G2dArchiveScanOperation operation;
    const auto& parameter_table = parameters.as_table();
    if (!input_source_path(field(sources.as_table(), "archive"), operation.archive_path) ||
        operation.archive_path.empty() ||
        !input_u32(field(parameter_table, "memberCount"), operation.member_count) ||
        operation.member_count == 0U || operation.member_count > 65536U ||
        !input_u32(field(parameter_table, "expectedCharacters"), operation.expected_characters) ||
        (field(parameter_table, "expectedPalettes") != nullptr &&
         !input_u32(field(parameter_table, "expectedPalettes"),
                    operation.expected_palettes.emplace(0U))) ||
        !input_u32(field(parameter_table, "expectedCells"), operation.expected_cells) ||
        !input_u32(field(parameter_table, "expectedAnimations"), operation.expected_animations) ||
        !input_u32(field(parameter_table, "expectedScreens"), operation.expected_screens) ||
        (field(parameter_table, "expectedCompressed") != nullptr &&
         !input_u32(field(parameter_table, "expectedCompressed"),
                    operation.expected_compressed.emplace(0U))) ||
        (field(parameter_table, "expectedRaw") != nullptr &&
         !input_u32(field(parameter_table, "expectedRaw"), operation.expected_raw.emplace(0U))) ||
        (operation.expected_compressed && operation.expected_raw &&
         *operation.expected_compressed + *operation.expected_raw != operation.member_count))
        return Result<Operation>::failure(invalid("G2D archive scan expectations are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

static Result<std::monostate>
decode_g2d_tiles_shadow_unscan(const InputValue::Table& parameter_table,
                               G2dTilesOperation& operation) {
    if (const InputValue* shadow_value = field(parameter_table, "shadowUnscan")) {
        if (operation.all_tiles || field(parameter_table, "paletteBank") != nullptr ||
            !exact_fields(*shadow_value,
                          {"textureWidth", "textureHeight", "textureRowBytes", "sourceRowBytes",
                           "sourceRows", "copiedRowBytes", "textureOriginByteOffset", "regions"}))
            return Result<std::monostate>::failure(invalid("G2D tiles shadow unscan is invalid"));
        const auto& shadow_table = shadow_value->as_table();
        G2dTilesShadowUnscan shadow;
        const auto read_field = [&shadow_table](const char* name, std::uint32_t& out) {
            return input_u32(field(shadow_table, name), out);
        };
        if (!read_field("textureWidth", shadow.texture_width) ||
            !read_field("textureHeight", shadow.texture_height) ||
            !read_field("textureRowBytes", shadow.texture_row_bytes) ||
            !read_field("sourceRowBytes", shadow.source_row_bytes) ||
            !read_field("sourceRows", shadow.source_rows) ||
            !read_field("copiedRowBytes", shadow.copied_row_bytes) ||
            !read_field("textureOriginByteOffset", shadow.texture_origin_byte_offset) ||
            shadow.texture_width == 0U || shadow.texture_width > 1024U ||
            shadow.texture_height == 0U || shadow.texture_height > 1024U ||
            shadow.texture_width % 2U != 0U ||
            shadow.texture_row_bytes != shadow.texture_width / 2U ||
            shadow.source_row_bytes == 0U || shadow.source_row_bytes > 4096U ||
            shadow.source_rows == 0U || shadow.source_rows > 1024U ||
            shadow.copied_row_bytes == 0U || shadow.copied_row_bytes > shadow.source_row_bytes ||
            static_cast<std::uint64_t>(shadow.texture_origin_byte_offset) +
                    static_cast<std::uint64_t>(shadow.source_rows - 1U) * shadow.texture_row_bytes +
                    shadow.copied_row_bytes >
                static_cast<std::uint64_t>(shadow.texture_row_bytes) * shadow.texture_height)
            return Result<std::monostate>::failure(invalid("G2D tiles shadow unscan is invalid"));
        std::vector<const InputValue*> region_values;
        if (!input_array(field(shadow_table, "regions"), region_values) || region_values.empty() ||
            region_values.size() > 16U)
            return Result<std::monostate>::failure(
                invalid("G2D tiles shadow unscan regions are invalid"));
        for (const InputValue* region_value : region_values) {
            if (!exact_fields(*region_value, {"x", "y", "width", "height"}))
                return Result<std::monostate>::failure(
                    invalid("G2D tiles shadow unscan regions are invalid"));
            const auto& region_table = region_value->as_table();
            G2dTilesRegion region;
            if (!input_u32(field(region_table, "x"), region.x) ||
                !input_u32(field(region_table, "y"), region.y) ||
                !input_u32(field(region_table, "width"), region.width) ||
                !input_u32(field(region_table, "height"), region.height) || region.width == 0U ||
                region.height == 0U ||
                static_cast<std::uint64_t>(region.x) + region.width > shadow.texture_width ||
                static_cast<std::uint64_t>(region.y) + region.height > shadow.texture_height ||
                (!shadow.regions.empty() && region.width != shadow.regions.front().width))
                return Result<std::monostate>::failure(
                    invalid("G2D tiles shadow unscan regions are invalid"));
            shadow.regions.push_back(region);
        }
        operation.shadow_unscan = std::move(shadow);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_tiles_entries(const InputValue::Table& parameter_table,
                                                       G2dTilesOperation& operation) {
    std::vector<const InputValue*> entry_values;
    if (!operation.all_tiles && !operation.shadow_unscan &&
        (!input_array(field(parameter_table, "entries"), entry_values) || entry_values.empty() ||
         entry_values.size() > 8192U))
        return Result<std::monostate>::failure(invalid("G2D tile entries are invalid"));
    for (const InputValue* entry_value : entry_values) {
        if (!optional_fields(*entry_value,
                             {"sourceIndex", "destX", "destY", "bank", "flipH", "flipV", "remap"},
                             {"sourceIndex", "destX", "destY"}))
            return Result<std::monostate>::failure(invalid("G2D tile entry fields are invalid"));
        const auto& entry_table = entry_value->as_table();
        G2dTileEntry entry;
        if (!input_u32(field(entry_table, "sourceIndex"), entry.source_index) ||
            !input_u32(field(entry_table, "destX"), entry.dest_x) ||
            entry.dest_x >= operation.width_tiles ||
            !input_u32(field(entry_table, "destY"), entry.dest_y) ||
            entry.dest_y >= operation.height_tiles)
            return Result<std::monostate>::failure(invalid("G2D tile entry placement is invalid"));
        if (const InputValue* bank = field(entry_table, "bank")) {
            if (!input_u32(bank, entry.bank) || entry.bank > 15U)
                return Result<std::monostate>::failure(invalid("G2D tile entry bank is invalid"));
        }
        if (const InputValue* flip = field(entry_table, "flipH"))
            if (!input_boolean(flip, entry.flip_h))
                return Result<std::monostate>::failure(invalid("G2D tile entry flip is invalid"));
        if (const InputValue* flip = field(entry_table, "flipV"))
            if (!input_boolean(flip, entry.flip_v))
                return Result<std::monostate>::failure(invalid("G2D tile entry flip is invalid"));
        if (const InputValue* remap = field(entry_table, "remap")) {
            std::vector<const InputValue*> remap_values;
            if (!input_array(remap, remap_values) || remap_values.empty() ||
                remap_values.size() > 256U)
                return Result<std::monostate>::failure(invalid("G2D tile remap is invalid"));
            std::set<std::uint32_t> seen_values;
            for (const InputValue* remap_value : remap_values) {
                if (!exact_fields(*remap_value, {"value", "mapped"}))
                    return Result<std::monostate>::failure(
                        invalid("G2D tile remap fields are invalid"));
                G2dTileRemap mapping;
                if (!input_u32(field(remap_value->as_table(), "value"), mapping.value) ||
                    mapping.value > 255U ||
                    !input_u32(field(remap_value->as_table(), "mapped"), mapping.mapped) ||
                    mapping.mapped > 255U || !seen_values.insert(mapping.value).second)
                    return Result<std::monostate>::failure(
                        invalid("G2D tile remap entry is invalid"));
                entry.remap.push_back(mapping);
            }
        }
        operation.entries.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_tiles_appends(const InputValue::Table& parameter_table,
                                                       G2dTilesOperation& operation) {
    if (const InputValue* appends_value = field(parameter_table, "appendTiles")) {
        std::vector<const InputValue*> append_values;
        if (!input_array(appends_value, append_values) || append_values.empty() ||
            append_values.size() > 16U)
            return Result<std::monostate>::failure(invalid("G2D tiles appends are invalid"));
        for (const InputValue* append_value : append_values) {
            if (!optional_fields(*append_value, {"source", "form", "nibbleMap", "byteLimit"},
                                 {"source", "form"}))
                return Result<std::monostate>::failure(
                    invalid("G2D tiles append fields are invalid"));
            const auto& append_table = append_value->as_table();
            G2dTilesAppend append;
            const InputValue* form_value = field(append_table, "form");
            if (form_value == nullptr || !form_value->is_string() ||
                (form_value->as_string() != "character" && form_value->as_string() != "rawTiles"))
                return Result<std::monostate>::failure(invalid("G2D tiles append form is invalid"));
            append.character_form = form_value->as_string() == "character";
            auto append_source = decode_raster_source(*field(append_table, "source"));
            if (!append_source)
                return Result<std::monostate>::failure(append_source.error());
            append.source = std::move(append_source).value();
            if (const InputValue* map_value = field(append_table, "nibbleMap")) {
                if (!input_u32_array(map_value, append.nibble_map) ||
                    append.nibble_map.size() != 16U ||
                    std::any_of(append.nibble_map.begin(), append.nibble_map.end(),
                                [](std::uint32_t value) { return value > 15U; }))
                    return Result<std::monostate>::failure(
                        invalid("G2D tiles append nibble map is invalid"));
            }
            if (const InputValue* limit_value = field(append_table, "byteLimit")) {
                std::uint32_t limit = 0;
                if (!input_u32(limit_value, limit) || limit == 0U || limit > 1048576U)
                    return Result<std::monostate>::failure(
                        invalid("G2D tiles append byte limit is invalid"));
                append.byte_limit = limit;
            }
            operation.appends.push_back(std::move(append));
        }
    }
    return Result<std::monostate>::success();
}

static Result<FileOutput> decode_g2d_tiles_file(const InputValue& outputs, const char* role) {
    const InputValue* binding = field(outputs.as_table(), role);
    if (binding == nullptr || !exact_fields(*binding, {"kind", "path"}))
        return Result<FileOutput>::failure(invalid("G2D tiles output binding is invalid"));
    const auto& binding_table = binding->as_table();
    const InputValue* kind = field(binding_table, "kind");
    std::string path;
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "file" ||
        !input_string(field(binding_table, "path"), path) || !valid_generated_file_path(path))
        return Result<FileOutput>::failure(invalid("G2D tiles output binding is invalid"));
    return Result<FileOutput>::success(FileOutput{std::move(path)});
}

static Result<std::monostate>
decode_g2d_tiles_source_index(const InputValue::Table& parameter_table,
                              G2dTilesOperation& operation) {
    if (const InputValue* sidecar_value = field(parameter_table, "sourceIndex")) {
        std::uint32_t palette_base = 0;
        if (!optional_fields(*sidecar_value, {"paletteBase", "perTile"}, {"paletteBase"}) ||
            !input_u32(field(sidecar_value->as_table(), "paletteBase"), palette_base) ||
            palette_base > 255U)
            return Result<std::monostate>::failure(invalid("G2D tiles source index is invalid"));
        operation.source_index_palette_base = palette_base;
        if (const InputValue* per_tile_value = field(sidecar_value->as_table(), "perTile")) {
            if (!per_tile_value->is_boolean())
                return Result<std::monostate>::failure(
                    invalid("G2D tiles source index is invalid"));
            operation.source_index_per_tile = per_tile_value->as_boolean();
            if (operation.source_index_per_tile && !operation.entries.empty())
                return Result<std::monostate>::failure(
                    invalid("G2D tiles source index inputs are invalid"));
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_tiles_append_fill(const InputValue::Table& parameter_table,
                                                           G2dTilesOperation& operation) {
    if (const InputValue* fill_value = field(parameter_table, "appendFillTile")) {
        if (!exact_fields(*fill_value, {"byte", "bytes"}))
            return Result<std::monostate>::failure(invalid("G2D tiles append fill is invalid"));
        G2dTilesFill fill;
        if (!input_u32(field(fill_value->as_table(), "byte"), fill.byte) || fill.byte > 255U ||
            !input_u32(field(fill_value->as_table(), "bytes"), fill.bytes) || fill.bytes == 0U ||
            fill.bytes > 8192U)
            return Result<std::monostate>::failure(invalid("G2D tiles append fill is invalid"));
        operation.append_fill = fill;
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_g2d_tiles(const InputValue& sources, const InputValue& parameters,
                                   const InputValue& outputs) {
    if (!optional_fields(outputs, {"image", "sourceIndex"}, {"image"}))
        return Result<Operation>::failure(invalid("G2D tiles outputs are invalid"));
    auto output = decode_g2d_tiles_file(outputs, "image");
    if (!output)
        return Result<Operation>::failure(output.error());
    std::optional<FileOutput> source_index_output;
    if (field(outputs.as_table(), "sourceIndex") != nullptr) {
        auto sidecar = decode_g2d_tiles_file(outputs, "sourceIndex");
        if (!sidecar)
            return Result<Operation>::failure(sidecar.error());
        source_index_output = std::move(sidecar).value();
    }
    if (!optional_fields(sources, {"character", "palette", "cells"}, {"character", "palette"}) ||
        !optional_fields(parameters,
                         {"widthTiles", "heightTiles", "entries", "allTiles", "paletteBank",
                          "sourceIndex", "pixelsSha1", "appendTiles", "appendFillTile",
                          "shadowUnscan", "backdrop"},
                         {}))
        return Result<Operation>::failure(invalid("G2D tiles inputs or parameters are invalid"));
    const auto& source_table = sources.as_table();
    const auto& parameter_table = parameters.as_table();
    G2dTilesOperation operation;
    operation.output = std::move(output).value();
    if (const InputValue* all_tiles_value = field(parameter_table, "allTiles")) {
        if (!input_boolean(all_tiles_value, operation.all_tiles) || !operation.all_tiles ||
            field(parameter_table, "widthTiles") != nullptr ||
            field(parameter_table, "heightTiles") != nullptr ||
            field(parameter_table, "entries") != nullptr)
            return Result<Operation>::failure(invalid("G2D tiles canvas is invalid"));
        if (const InputValue* bank_value = field(parameter_table, "paletteBank")) {
            if (!input_u32(bank_value, operation.palette_bank) || operation.palette_bank > 15U)
                return Result<Operation>::failure(invalid("G2D tiles palette bank is invalid"));
        }
    }
    if (!operation.all_tiles && field(parameter_table, "paletteBank") != nullptr)
        return Result<Operation>::failure(invalid("G2D tiles palette bank requires allTiles"));
    auto decode_g2d_tiles_shadow_unscan_result =
        decode_g2d_tiles_shadow_unscan(parameter_table, operation);
    if (!decode_g2d_tiles_shadow_unscan_result)
        return Result<Operation>::failure(decode_g2d_tiles_shadow_unscan_result.error());
    if (const InputValue* backdrop_value = field(parameter_table, "backdrop")) {
        if (operation.all_tiles || operation.shadow_unscan || source_index_output ||
            field(parameter_table, "sourceIndex") != nullptr ||
            !input_boolean(backdrop_value, operation.backdrop))
            return Result<Operation>::failure(invalid("G2D tiles backdrop is invalid"));
    }
    if (!operation.all_tiles && !operation.shadow_unscan &&
        (!input_u32(field(parameter_table, "widthTiles"), operation.width_tiles) ||
         operation.width_tiles == 0U || operation.width_tiles > 512U ||
         !input_u32(field(parameter_table, "heightTiles"), operation.height_tiles) ||
         operation.height_tiles == 0U || operation.height_tiles > 512U ||
         static_cast<std::uint64_t>(operation.width_tiles) * operation.height_tiles > 262144U))
        return Result<Operation>::failure(invalid("G2D tiles canvas is invalid"));
    auto decode_g2d_tiles_entries_result = decode_g2d_tiles_entries(parameter_table, operation);
    if (!decode_g2d_tiles_entries_result)
        return Result<Operation>::failure(decode_g2d_tiles_entries_result.error());
    auto decode_g2d_tiles_source_index_result =
        decode_g2d_tiles_source_index(parameter_table, operation);
    if (!decode_g2d_tiles_source_index_result)
        return Result<Operation>::failure(decode_g2d_tiles_source_index_result.error());
    if (operation.source_index_palette_base.has_value() != source_index_output.has_value())
        return Result<Operation>::failure(invalid("G2D tiles source index inputs are invalid"));
    operation.source_index_output = std::move(source_index_output);
    if (const InputValue* sha_value = field(parameter_table, "pixelsSha1")) {
        if (!input_boolean(sha_value, operation.project_pixels_sha1))
            return Result<Operation>::failure(invalid("G2D tiles pixelsSha1 must be a boolean"));
    }
    auto decode_g2d_tiles_appends_result = decode_g2d_tiles_appends(parameter_table, operation);
    if (!decode_g2d_tiles_appends_result)
        return Result<Operation>::failure(decode_g2d_tiles_appends_result.error());
    auto decode_g2d_tiles_append_fill_result =
        decode_g2d_tiles_append_fill(parameter_table, operation);
    if (!decode_g2d_tiles_append_fill_result)
        return Result<Operation>::failure(decode_g2d_tiles_append_fill_result.error());
    if (operation.shadow_unscan && (operation.source_index_output.has_value() ||
                                    field(parameter_table, "sourceIndex") != nullptr ||
                                    field(parameter_table, "appendTiles") != nullptr ||
                                    field(parameter_table, "appendFillTile") != nullptr ||
                                    field(parameter_table, "widthTiles") != nullptr ||
                                    field(parameter_table, "heightTiles") != nullptr ||
                                    field(parameter_table, "entries") != nullptr))
        return Result<Operation>::failure(invalid("G2D tiles shadow unscan inputs are invalid"));
    auto character = decode_raster_source(*field(source_table, "character"));
    auto palette = decode_raster_source(*field(source_table, "palette"));
    if (!character || !palette)
        return Result<Operation>::failure(!character ? character.error() : palette.error());
    operation.character = std::move(character).value();
    operation.palette = std::move(palette).value();
    if (const InputValue* cells_value = field(source_table, "cells")) {
        if (!operation.source_index_per_tile)
            return Result<Operation>::failure(
                invalid("G2D tiles cells require a per-tile source index"));
        auto cells = decode_raster_source(*cells_value);
        if (!cells)
            return Result<Operation>::failure(cells.error());
        operation.bank_cells = std::move(cells).value();
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}

static Result<std::monostate> decode_g2d_animation_id_frames_binding(
    const InputValue* frames_binding, const InputValue::Table& binding_table,
    std::string& directory, std::string& suffix, std::string& sequence_separator,
    std::uint32_t& sequence_id_base, std::uint32_t& sequence_min_digits, std::uint32_t& min_digits,
    std::uint32_t& id_base) {
    if (!optional_fields(*frames_binding,
                         {"kind", "directory", "suffix", "minDigits", "idBase", "sequenceSeparator",
                          "sequenceIdBase", "sequenceMinDigits"},
                         {"kind", "directory", "suffix", "minDigits"}))
        return Result<std::monostate>::failure(invalid("G2D animation frames binding is invalid"));
    if (const InputValue* base_value = field(binding_table, "idBase")) {
        if (!input_u32(base_value, id_base) || id_base > 4096U)
            return Result<std::monostate>::failure(
                invalid("G2D animation frames binding is invalid"));
    }
    if (!input_string(field(binding_table, "directory"), directory) ||
        !input_string(field(binding_table, "suffix"), suffix) ||
        !input_u32(field(binding_table, "minDigits"), min_digits) || min_digits > 10U ||
        !valid_generated_file_path(directory + std::to_string(id_base) + suffix))
        return Result<std::monostate>::failure(invalid("G2D animation frames binding is invalid"));
    if (const InputValue* separator_value = field(binding_table, "sequenceSeparator")) {
        if (!input_string(separator_value, sequence_separator) || sequence_separator.empty())
            return Result<std::monostate>::failure(
                invalid("G2D animation frames binding is invalid"));
        if (const InputValue* base_value = field(binding_table, "sequenceIdBase")) {
            if (!input_u32(base_value, sequence_id_base) || sequence_id_base > 4096U)
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
        }
        if (const InputValue* digits_value = field(binding_table, "sequenceMinDigits")) {
            if (!input_u32(digits_value, sequence_min_digits) || sequence_min_digits > 10U)
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
        }
        if (!valid_generated_file_path(directory + std::to_string(sequence_id_base) +
                                       sequence_separator + "0" + suffix))
            return Result<std::monostate>::failure(
                invalid("G2D animation frames binding is invalid"));
    } else if (field(binding_table, "sequenceIdBase") != nullptr ||
               field(binding_table, "sequenceMinDigits") != nullptr) {
        return Result<std::monostate>::failure(invalid("G2D animation frames binding is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_animation_frames_binding(
    const InputValue* frames_binding, std::string& directory, std::string& suffix,
    std::string& file, std::string& sequence_separator, std::uint32_t& sequence_id_base,
    std::uint32_t& sequence_min_digits, std::uint32_t& min_digits, std::uint32_t& id_base,
    bool& frames_stem, std::optional<Sha1FileOutput>& sha1_frames_output,
    std::optional<PixelsFileOutput>& pixels_frames_output) {
    if (frames_binding != nullptr &&
        !optional_fields(*frames_binding,
                         {"kind", "directory", "suffix", "minDigits", "idBase", "file",
                          "sequenceSeparator", "sequenceIdBase", "sequenceMinDigits", "stem"},
                         {"kind"}))
        return Result<std::monostate>::failure(invalid("G2D animation frames binding is invalid"));
    if (frames_binding != nullptr) {
        const auto& binding_table = frames_binding->as_table();
        const InputValue* kind = field(binding_table, "kind");
        if (kind == nullptr || !kind->is_string())
            return Result<std::monostate>::failure(
                invalid("G2D animation frames binding is invalid"));
        if (kind->as_string() == "file") {
            if (!exact_fields(*frames_binding, {"kind", "file"}) ||
                !input_string(field(binding_table, "file"), file) ||
                !valid_generated_file_path(file))
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
        } else if (kind->as_string() == "stem") {
            if (!exact_fields(*frames_binding, {"kind", "directory", "suffix"}) ||
                !input_string(field(binding_table, "directory"), directory) ||
                !input_string(field(binding_table, "suffix"), suffix) ||
                !valid_generated_file_path(directory + suffix))
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
            frames_stem = true;
        } else if (kind->as_string() == "id") {
            auto id_result = decode_g2d_animation_id_frames_binding(
                frames_binding, binding_table, directory, suffix, sequence_separator,
                sequence_id_base, sequence_min_digits, min_digits, id_base);
            if (!id_result)
                return Result<std::monostate>::failure(id_result.error());
        } else if (kind->as_string() == "sha1_file") {
            if (!exact_fields(*frames_binding, {"kind", "directory", "suffix"}))
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
            Sha1FileOutput parsed;
            if (!input_string(field(binding_table, "directory"), parsed.directory) ||
                !input_string(field(binding_table, "suffix"), parsed.suffix) ||
                !valid_sha1_file_output(parsed))
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
            sha1_frames_output = std::move(parsed);
        } else if (kind->as_string() == "pixels_file") {
            if (!exact_fields(*frames_binding, {"kind", "directory", "stem", "suffix"}))
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
            PixelsFileOutput parsed;
            if (!input_string(field(binding_table, "directory"), parsed.directory) ||
                !input_string(field(binding_table, "stem"), parsed.stem) ||
                !input_string(field(binding_table, "suffix"), parsed.suffix) ||
                !valid_pixels_file_output(parsed))
                return Result<std::monostate>::failure(
                    invalid("G2D animation frames binding is invalid"));
            pixels_frames_output = std::move(parsed);
        } else {
            return Result<std::monostate>::failure(
                invalid("G2D animation frames binding is invalid"));
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_animation_mask_frames(const InputValue& outputs,
                                                               IdOutput& mask_frames_output,
                                                               bool& has_mask_frames) {
    if (const InputValue* masks_binding = field(outputs.as_table(), "frameMasks")) {
        if (!optional_fields(*masks_binding, {"kind", "directory", "suffix", "minDigits", "idBase"},
                             {"kind", "directory", "suffix", "minDigits"}))
            return Result<std::monostate>::failure(
                invalid("G2D animation mask frames binding is invalid"));
        const auto& masks_table = masks_binding->as_table();
        const InputValue* masks_kind = field(masks_table, "kind");
        std::uint32_t masks_base = 0;
        if (masks_kind == nullptr || !masks_kind->is_string() || masks_kind->as_string() != "id" ||
            !input_string(field(masks_table, "directory"), mask_frames_output.directory) ||
            !input_string(field(masks_table, "suffix"), mask_frames_output.suffix) ||
            !input_u32(field(masks_table, "minDigits"), masks_base) || masks_base > 10U ||
            !valid_generated_file_path(mask_frames_output.directory + "0" +
                                       mask_frames_output.suffix))
            return Result<std::monostate>::failure(
                invalid("G2D animation mask frames binding is invalid"));
        mask_frames_output.min_digits = static_cast<std::uint8_t>(masks_base);
        if (const InputValue* base_value = field(masks_table, "idBase")) {
            if (!input_u32(base_value, mask_frames_output.id_base) ||
                mask_frames_output.id_base > 4096U)
                return Result<std::monostate>::failure(
                    invalid("G2D animation mask frames binding is invalid"));
        }
        has_mask_frames = true;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_animation_sequence_palettes(const InputValue::Table& parameter_table,
                                       G2dAnimationOperation& operation) {
    if (const InputValue* palettes = field(parameter_table, "sequencePalettes")) {
        std::vector<const InputValue*> palette_values;
        if (!operation.all_sequences || !input_array(palettes, palette_values) ||
            palette_values.empty() || palette_values.size() > 4096U)
            return Result<std::monostate>::failure(
                invalid("G2D animation bank inputs are invalid"));
        std::set<std::uint32_t> seen_sequences;
        for (const InputValue* palette_value : palette_values) {
            if (!optional_fields(*palette_value, {"sequenceId", "paletteOverride"}, {"sequenceId"}))
                return Result<std::monostate>::failure(
                    invalid("G2D animation bank inputs are invalid"));
            G2dAnimationSequencePalette selection;
            if (!input_u32(field(palette_value->as_table(), "sequenceId"), selection.sequence_id) ||
                !seen_sequences.insert(selection.sequence_id).second)
                return Result<std::monostate>::failure(
                    invalid("G2D animation bank inputs are invalid"));
            if (const InputValue* override_value =
                    field(palette_value->as_table(), "paletteOverride")) {
                std::uint32_t parsed = 0;
                if (!input_u32(override_value, parsed) || parsed > 15U)
                    return Result<std::monostate>::failure(
                        invalid("G2D animation bank inputs are invalid"));
                selection.palette_override = static_cast<std::uint8_t>(parsed);
            }
            operation.sequence_palettes.push_back(selection);
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_animation_selection_parameters(const InputValue::Table& parameter_table,
                                          G2dAnimationOperation& operation, bool has_mask_frames) {
    if (const InputValue* frames = field(parameter_table, "frameIds")) {
        if (!input_u32_array(frames, operation.frame_ids) || operation.frame_ids.empty() ||
            operation.frame_ids.size() > 4096U)
            return Result<std::monostate>::failure(invalid("G2D animation frame ids are invalid"));
        std::vector<std::uint32_t> sorted = operation.frame_ids;
        std::sort(sorted.begin(), sorted.end());
        if (std::adjacent_find(sorted.begin(), sorted.end()) != sorted.end())
            return Result<std::monostate>::failure(
                invalid("G2D animation frame ids must be unique"));
    }
    if (const InputValue* override_value = field(parameter_table, "paletteOverride")) {
        std::uint32_t parsed = 0;
        if (!input_u32(override_value, parsed) || parsed > 15U)
            return Result<std::monostate>::failure(
                invalid("G2D animation palette override is invalid"));
        operation.palette_override = static_cast<std::uint8_t>(parsed);
    }
    if (const InputValue* mapping_value = field(parameter_table, "mapping")) {
        std::uint32_t parsed = 0;
        if (!input_u32(mapping_value, parsed) || parsed > 3U)
            return Result<std::monostate>::failure(invalid("G2D animation mapping is invalid"));
        operation.mapping = parsed;
    }
    if (const InputValue* sha_value = field(parameter_table, "pixelsSha1")) {
        if (!input_boolean(sha_value, operation.project_pixels_sha1) ||
            !operation.project_pixels_sha1)
            return Result<std::monostate>::failure(
                invalid("G2D animation pixelsSha1 must be true when present"));
    }
    if (const InputValue* pixels_value = field(parameter_table, "pixels")) {
        if (!input_boolean(pixels_value, operation.pixels) || !operation.pixels)
            return Result<std::monostate>::failure(
                invalid("G2D animation pixels must be true when present"));
    }
    if (const InputValue* policy = field(parameter_table, "emptyCell")) {
        if (!policy->is_string())
            return Result<std::monostate>::failure(
                invalid("G2D animation empty policy is invalid"));
        if (policy->as_string() == "error")
            operation.empty_cell = G2dEmptyCellPolicy::error;
        else if (policy->as_string() == "transparent_pixel")
            operation.empty_cell = G2dEmptyCellPolicy::transparent_pixel;
        else if (policy->as_string() == "blank")
            operation.empty_cell = G2dEmptyCellPolicy::blank;
        else
            return Result<std::monostate>::failure(
                invalid("G2D animation empty policy is invalid"));
    }
    if (operation.empty_cell == G2dEmptyCellPolicy::blank &&
        (operation.all_sequences || operation.atlas_output.has_value() ||
         operation.mask_atlas_output.has_value() || operation.source_index.has_value() ||
         operation.pixels_frames_output.has_value() || operation.frames_stem ||
         operation.project_pixels_sha1))
        return Result<std::monostate>::failure(invalid("G2D animation blank inputs are invalid"));
    if (const InputValue* union_value = field(parameter_table, "unionCanvas")) {
        if (!input_boolean(union_value, operation.union_canvas) ||
            (operation.union_canvas &&
             (operation.all_sequences || operation.atlas_output || operation.mask_atlas_output ||
              has_mask_frames || operation.source_index || operation.sha1_frames_output ||
              operation.pixels_frames_output || operation.frames_stem ||
              operation.empty_cell != G2dEmptyCellPolicy::error)))
            return Result<std::monostate>::failure(
                invalid("G2D animation union canvas inputs are invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_g2d_animation_atlas(const InputValue& outputs,
                                                         const InputValue::Table& parameter_table,
                                                         const InputValue* frames_binding,
                                                         G2dAnimationOperation& operation) {
    const auto decode_atlas_binding = [&outputs](const char* role,
                                                 std::optional<FileOutput>& target) {
        const InputValue* binding = field(outputs.as_table(), role);
        if (binding == nullptr)
            return true;
        if (!exact_fields(*binding, {"kind", "path"}))
            return false;
        const auto& binding_table = binding->as_table();
        const InputValue* kind = field(binding_table, "kind");
        std::string path;
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "file" ||
            !input_string(field(binding_table, "path"), path) || !valid_generated_file_path(path))
            return false;
        target = FileOutput{path};
        return true;
    };
    if (!decode_atlas_binding("atlas", operation.atlas_output) ||
        !decode_atlas_binding("maskAtlas", operation.mask_atlas_output))
        return Result<std::monostate>::failure(invalid("G2D animation atlas binding is invalid"));
    if (const InputValue* entry = field(parameter_table, "maskEntry")) {
        std::uint32_t parsed = 0;
        if (!input_u32(entry, parsed) || parsed > 65535U)
            return Result<std::monostate>::failure(invalid("G2D animation mask entry is invalid"));
        operation.mask_entry = parsed;
    }
    if (const InputValue* window = field(parameter_table, "maskSlotWindow")) {
        std::uint32_t offset = 0;
        std::uint32_t count = 0;
        if (!exact_fields(*window, {"offset", "count"}) ||
            !input_u32(field(window->as_table(), "offset"), offset) ||
            !input_u32(field(window->as_table(), "count"), count) || count == 0U ||
            offset > 0xffffU || count > 0x10000U - offset)
            return Result<std::monostate>::failure(
                invalid("G2D animation mask slot window is invalid"));
        operation.mask_slot_offset = offset;
        operation.mask_slot_count = count;
    }
    if ((operation.atlas_output.has_value() && frames_binding != nullptr) ||
        (!operation.atlas_output.has_value() && frames_binding == nullptr) ||
        (operation.mask_atlas_output.has_value() != operation.mask_entry.has_value()))
        return Result<std::monostate>::failure(invalid("G2D animation atlas inputs are invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_animation_source_index(const InputValue& outputs,
                                  const InputValue::Table& parameter_table,
                                  G2dAnimationOperation& operation) {
    const InputValue* indices_binding = field(outputs.as_table(), "sourceIndices");
    G2dAnimationSourceIndex source_index;
    bool indices_declared = false;
    if (indices_binding != nullptr) {
        std::string indices_kind;
        if (!exact_fields(*indices_binding, {"kind", "directory", "suffix"}) ||
            !input_string(field(indices_binding->as_table(), "kind"), indices_kind) ||
            indices_kind != "id" ||
            !input_string(field(indices_binding->as_table(), "directory"),
                          source_index.directory) ||
            !input_string(field(indices_binding->as_table(), "suffix"), source_index.suffix) ||
            !valid_generated_file_path(source_index.directory + "0-frame-0-slot-0" +
                                       source_index.suffix))
            return Result<std::monostate>::failure(
                invalid("G2D animation source-index binding is invalid"));
        indices_declared = true;
    }
    if (const InputValue* index_value = field(parameter_table, "sourceIndex")) {
        if (!indices_declared || field(parameter_table, "paletteDim") != nullptr ||
            !exact_fields(*index_value, {"paletteBase", "firstSlots"}) ||
            !input_u32(field(index_value->as_table(), "paletteBase"), source_index.palette_base) ||
            source_index.palette_base > 223U ||
            !input_u32_array(field(index_value->as_table(), "firstSlots"),
                             source_index.first_slots) ||
            source_index.first_slots.empty() || source_index.first_slots.size() > 16U ||
            std::any_of(source_index.first_slots.begin(), source_index.first_slots.end(),
                        [](std::uint32_t slot) { return slot > 223U; })) {
            return Result<std::monostate>::failure(
                invalid("G2D animation source-index inputs are invalid"));
        }
        std::vector<std::uint32_t> sorted_slots = source_index.first_slots;
        std::sort(sorted_slots.begin(), sorted_slots.end());
        if (std::adjacent_find(sorted_slots.begin(), sorted_slots.end()) != sorted_slots.end())
            return Result<std::monostate>::failure(
                invalid("G2D animation source-index inputs are invalid"));
        operation.source_index = std::move(source_index);
    } else if (indices_declared) {
        return Result<std::monostate>::failure(
            invalid("G2D animation source-index inputs are invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_g2d_animation_bank_inputs(const InputValue::Table& parameter_table,
                                 G2dAnimationOperation& operation, const std::string& file,
                                 bool frames_stem, bool has_mask_frames,
                                 const IdOutput& mask_frames_output) {
    if (const InputValue* all_value = field(parameter_table, "allSequences")) {
        if (!input_boolean(all_value, operation.all_sequences) || !operation.all_sequences ||
            field(parameter_table, "sequenceId") != nullptr ||
            field(parameter_table, "paletteOverride") != nullptr ||
            field(parameter_table, "frameIds") != nullptr || !file.empty() ||
            (operation.frames_stem ? !operation.frames_sequence_separator.empty()
                                   : operation.frames_sequence_separator.empty()))
            return Result<std::monostate>::failure(
                invalid("G2D animation bank inputs are invalid"));
    } else if (!input_u32(field(parameter_table, "sequenceId"), operation.sequence_id)) {
        return Result<std::monostate>::failure(invalid("G2D animation sequence id is invalid"));
    }
    if (!operation.all_sequences &&
        (!operation.frames_sequence_separator.empty() || operation.frames_stem))
        return Result<std::monostate>::failure(invalid("G2D animation bank inputs are invalid"));
    if (operation.all_sequences && (operation.atlas_output || operation.mask_atlas_output))
        return Result<std::monostate>::failure(invalid("G2D animation atlas inputs are invalid"));
    if (has_mask_frames && (operation.all_sequences || operation.atlas_output ||
                            operation.mask_atlas_output || operation.sha1_frames_output ||
                            operation.pixels_frames_output || frames_stem || !file.empty()))
        return Result<std::monostate>::failure(
            invalid("G2D animation mask frames inputs are invalid"));
    if (has_mask_frames != (operation.mask_slot_count != 0U))
        return Result<std::monostate>::failure(
            invalid("G2D animation mask slot window is required"));
    if (has_mask_frames)
        operation.mask_frames_output = mask_frames_output;
    return Result<std::monostate>::success();
}

Result<Operation> decode_g2d_animation(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!optional_fields(outputs, {"frames", "frameMasks", "sourceIndices", "atlas", "maskAtlas"},
                         {}) ||
        !exact_fields(sources, {"character", "palette", "cells", "animation"}) ||
        !optional_fields(parameters,
                         {"sequenceId", "frameIds", "paletteOverride", "mapping", "emptyCell",
                          "paletteDim", "allSequences", "defaultPaletteOverride",
                          "sequencePalettes", "sourceIndex", "pixelsSha1", "maskEntry",
                          "maskSlotWindow", "unionCanvas", "pixels"},
                         {}))
        return Result<Operation>::failure(
            invalid("G2D animation inputs or parameters are invalid"));
    const InputValue* frames_binding = field(outputs.as_table(), "frames");
    std::string directory;
    std::string suffix;
    std::string file;
    std::string sequence_separator;
    std::uint32_t sequence_id_base = 0;
    std::uint32_t sequence_min_digits = 0;
    std::uint32_t min_digits = 0;
    std::uint32_t id_base = 0;
    bool frames_stem = false;
    std::optional<Sha1FileOutput> sha1_frames_output;
    std::optional<PixelsFileOutput> pixels_frames_output;
    auto decode_g2d_animation_frames_binding_result = decode_g2d_animation_frames_binding(
        frames_binding, directory, suffix, file, sequence_separator, sequence_id_base,
        sequence_min_digits, min_digits, id_base, frames_stem, sha1_frames_output,
        pixels_frames_output);
    if (!decode_g2d_animation_frames_binding_result)
        return Result<Operation>::failure(decode_g2d_animation_frames_binding_result.error());
    IdOutput mask_frames_output{};
    bool has_mask_frames = false;
    auto decode_g2d_animation_mask_frames_result =
        decode_g2d_animation_mask_frames(outputs, mask_frames_output, has_mask_frames);
    if (!decode_g2d_animation_mask_frames_result)
        return Result<Operation>::failure(decode_g2d_animation_mask_frames_result.error());
    const auto& source_table = sources.as_table();
    const auto& parameter_table = parameters.as_table();
    G2dAnimationOperation operation;
    operation.sha1_frames_output = std::move(sha1_frames_output);
    operation.pixels_frames_output = std::move(pixels_frames_output);
    operation.frames_stem = frames_stem;
    operation.frames_output =
        IdOutput{directory, suffix, static_cast<std::uint8_t>(min_digits), id_base, file};
    operation.frames_sequence_separator = sequence_separator;
    operation.frames_sequence_id_base = sequence_id_base;
    operation.frames_sequence_min_digits = static_cast<std::uint8_t>(sequence_min_digits);
    auto decode_g2d_animation_atlas_result =
        decode_g2d_animation_atlas(outputs, parameter_table, frames_binding, operation);
    if (!decode_g2d_animation_atlas_result)
        return Result<Operation>::failure(decode_g2d_animation_atlas_result.error());
    auto decode_g2d_animation_bank_inputs_result = decode_g2d_animation_bank_inputs(
        parameter_table, operation, file, frames_stem, has_mask_frames, mask_frames_output);
    if (!decode_g2d_animation_bank_inputs_result)
        return Result<Operation>::failure(decode_g2d_animation_bank_inputs_result.error());
    auto decode_g2d_animation_source_index_result =
        decode_g2d_animation_source_index(outputs, parameter_table, operation);
    if (!decode_g2d_animation_source_index_result)
        return Result<Operation>::failure(decode_g2d_animation_source_index_result.error());
    if (operation.source_index && operation.atlas_output)
        return Result<Operation>::failure(invalid("G2D animation atlas inputs are invalid"));
    if (operation.sha1_frames_output &&
        (operation.all_sequences || operation.atlas_output || operation.mask_atlas_output ||
         operation.source_index || !operation.frames_output.file.empty() ||
         !operation.frames_output.directory.empty()))
        return Result<Operation>::failure(
            invalid("G2D animation content-keyed frames inputs are invalid"));
    if (operation.pixels_frames_output &&
        (operation.all_sequences || operation.atlas_output || operation.mask_atlas_output ||
         operation.source_index || !operation.frames_output.file.empty() ||
         !operation.frames_output.directory.empty()))
        return Result<Operation>::failure(
            invalid("G2D animation content-keyed frames inputs are invalid"));
    if (const InputValue* default_value = field(parameter_table, "defaultPaletteOverride")) {
        std::uint32_t parsed = 0;
        if (!operation.all_sequences || !input_u32(default_value, parsed) || parsed > 15U)
            return Result<Operation>::failure(invalid("G2D animation bank inputs are invalid"));
        operation.default_sequence_palette_override = static_cast<std::uint8_t>(parsed);
    }
    auto decode_g2d_animation_sequence_palettes_result =
        decode_g2d_animation_sequence_palettes(parameter_table, operation);
    if (!decode_g2d_animation_sequence_palettes_result)
        return Result<Operation>::failure(decode_g2d_animation_sequence_palettes_result.error());
    if (const InputValue* dim_value = field(parameter_table, "paletteDim")) {
        PaletteDim parsed;
        if (!decode_palette_dim(*dim_value, parsed))
            return Result<Operation>::failure(invalid("G2D animation palette dim is invalid"));
        operation.palette_dim = std::move(parsed);
    }
    auto decode_g2d_animation_selection_parameters_result =
        decode_g2d_animation_selection_parameters(parameter_table, operation, has_mask_frames);
    if (!decode_g2d_animation_selection_parameters_result)
        return Result<Operation>::failure(decode_g2d_animation_selection_parameters_result.error());
    auto character = decode_raster_source(*field(source_table, "character"));
    auto palette = decode_raster_source(*field(source_table, "palette"));
    auto cells = decode_raster_source(*field(source_table, "cells"));
    auto animation_source = decode_raster_source(*field(source_table, "animation"));
    if (!character || !palette || !cells || !animation_source)
        return Result<Operation>::failure(!character ? character.error()
                                          : !palette ? palette.error()
                                          : !cells   ? cells.error()
                                                     : animation_source.error());
    operation.character = std::move(character).value();
    operation.palette = std::move(palette).value();
    operation.cells = std::move(cells).value();
    operation.animation = std::move(animation_source).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_g2d_palette(const InputValue& sources, const InputValue& parameters,
                                     const InputValue& outputs) {
    if (!exact_fields(sources, {"palette"}) || !empty_record(outputs) ||
        !optional_fields(parameters, {"banks", "entries", "allEntries"}, {"banks"}))
        return Result<Operation>::failure(invalid("G2D palette inputs or parameters are invalid"));
    const auto& parameter_table = parameters.as_table();
    G2dPaletteOperation operation;
    if (!input_u32_array(field(parameter_table, "banks"), operation.banks) ||
        operation.banks.empty() || operation.banks.size() > 64U ||
        std::any_of(operation.banks.begin(), operation.banks.end(),
                    [](std::uint32_t bank) { return bank > 255U; }))
        return Result<Operation>::failure(invalid("G2D palette banks are invalid"));
    if (const InputValue* all_entries = field(parameter_table, "allEntries")) {
        if (!input_boolean(all_entries, operation.all_entries) || !operation.all_entries ||
            field(parameter_table, "entries") != nullptr ||
            operation.banks != std::vector<std::uint32_t>{0U})
            return Result<Operation>::failure(
                invalid("G2D palette inputs or parameters are invalid"));
    }
    if (const InputValue* entries = field(parameter_table, "entries")) {
        std::vector<std::uint32_t> parsed;
        if (!input_u32_array(entries, parsed) || parsed.empty() || parsed.size() > 1024U ||
            std::any_of(parsed.begin(), parsed.end(),
                        [](std::uint32_t entry) { return entry > 255U; }))
            return Result<Operation>::failure(invalid("G2D palette entries are invalid"));
        operation.entries = std::move(parsed);
    }
    auto palette = decode_raster_source(*field(sources.as_table(), "palette"));
    if (!palette)
        return Result<Operation>::failure(palette.error());
    operation.palette = std::move(palette).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_g2d_picture_tracks(const InputValue& sources, const InputValue& parameters,
                                            const InputValue& outputs) {
    if (!exact_fields(sources, {"metadata", "motion"}) || !empty_record(outputs) ||
        !optional_fields(parameters, {"selections", "projectScript", "projectHeaders"},
                         {"selections"}))
        return Result<Operation>::failure(
            invalid("picture tracks inputs or parameters are invalid"));
    PictureTracksOperation operation;
    if (const InputValue* script_value = field(parameters.as_table(), "projectScript")) {
        if (!input_boolean(script_value, operation.project_script) || !operation.project_script)
            return Result<Operation>::failure(
                invalid("picture tracks script projection is invalid"));
    }
    if (const InputValue* headers_value = field(parameters.as_table(), "projectHeaders")) {
        if (!input_boolean(headers_value, operation.project_headers) || !operation.project_headers)
            return Result<Operation>::failure(
                invalid("picture tracks header projection is invalid"));
    }
    if (!input_source_path(field(sources.as_table(), "metadata"), operation.metadata_path) ||
        !input_source_path(field(sources.as_table(), "motion"), operation.motion_path) ||
        operation.metadata_path.empty() || operation.motion_path.empty())
        return Result<Operation>::failure(invalid("picture tracks inputs are invalid"));
    std::vector<const InputValue*> selection_values;
    if (!input_array(field(parameters.as_table(), "selections"), selection_values) ||
        selection_values.empty() || selection_values.size() > 1024U)
        return Result<Operation>::failure(invalid("picture tracks selections are invalid"));
    std::set<std::string> seen_keys;
    for (const InputValue* selection_value : selection_values) {
        if (selection_value == nullptr || !selection_value->is_table() ||
            !exact_fields(*selection_value, {"key", "species"}))
            return Result<Operation>::failure(invalid("picture tracks selections are invalid"));
        PictureTrackSelection selection;
        if (!input_string(field(selection_value->as_table(), "key"), selection.key) ||
            selection.key.empty() || !seen_keys.insert(selection.key).second ||
            !input_u32(field(selection_value->as_table(), "species"), selection.species) ||
            selection.species >= 494U)
            return Result<Operation>::failure(invalid("picture tracks selections are invalid"));
        operation.selections.push_back(std::move(selection));
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_g2d_resdat_validate(const InputValue& sources,
                                             const InputValue& parameters,
                                             const InputValue& outputs) {
    if (!exact_fields(sources, {"lists", "header"}) || !empty_record(outputs) ||
        !exact_fields(parameters,
                      {"listWords", "headerWords", "sentinelU32", "supportedTransferModes"}))
        return Result<Operation>::failure(
            invalid("resdat validate inputs or parameters are invalid"));
    ResdatValidateOperation operation;
    const auto& parameter_table = parameters.as_table();
    if (!input_u32(field(parameter_table, "listWords"), operation.list_words) ||
        operation.list_words == 0U || operation.list_words > 64U ||
        !input_u32(field(parameter_table, "headerWords"), operation.header_words) ||
        operation.header_words == 0U || operation.header_words > 64U ||
        !input_u32(field(parameter_table, "sentinelU32"), operation.sentinel_u32) ||
        !input_u32_array(field(parameter_table, "supportedTransferModes"),
                         operation.supported_transfer_modes) ||
        operation.supported_transfer_modes.empty() ||
        operation.supported_transfer_modes.size() > 64U)
        return Result<Operation>::failure(
            invalid("resdat validate inputs or parameters are invalid"));
    std::vector<const InputValue*> list_values;
    if (!input_array(field(sources.as_table(), "lists"), list_values) || list_values.empty() ||
        list_values.size() > 64U)
        return Result<Operation>::failure(
            invalid("resdat validate inputs or parameters are invalid"));
    for (const InputValue* list_value : list_values) {
        auto list = decode_raster_source(*list_value);
        if (!list)
            return Result<Operation>::failure(list.error());
        operation.lists.push_back(std::move(list).value());
    }
    auto header = decode_raster_source(*field(sources.as_table(), "header"));
    if (!header)
        return Result<Operation>::failure(header.error());
    operation.header = std::move(header).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_g2d_animation_metadata(const InputValue& sources,
                                                const InputValue& parameters,
                                                const InputValue& outputs) {
    if (!optional_fields(sources, {"animation", "cells"}, {"animation"}) ||
        !empty_record(outputs) || !optional_fields(parameters, {"sequenceIds"}, {}))
        return Result<Operation>::failure(
            invalid("G2D animation metadata inputs or parameters are invalid"));
    G2dAnimationMetadataOperation operation;
    if (const InputValue* sequences = field(parameters.as_table(), "sequenceIds")) {
        if (!input_u32_array(sequences, operation.sequence_ids) ||
            operation.sequence_ids.size() > 4096U)
            return Result<Operation>::failure(
                invalid("G2D animation metadata sequence ids are invalid"));
        std::vector<std::uint32_t> sorted = operation.sequence_ids;
        std::sort(sorted.begin(), sorted.end());
        if (std::adjacent_find(sorted.begin(), sorted.end()) != sorted.end())
            return Result<Operation>::failure(
                invalid("G2D animation metadata sequence ids must be unique"));
    }
    auto animation_source = decode_raster_source(*field(sources.as_table(), "animation"));
    if (!animation_source)
        return Result<Operation>::failure(animation_source.error());
    operation.animation = std::move(animation_source).value();
    if (const InputValue* cells_source = field(sources.as_table(), "cells")) {
        auto cells = decode_raster_source(*cells_source);
        if (!cells)
            return Result<Operation>::failure(cells.error());
        operation.cells = std::move(cells).value();
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}

static Result<std::monostate> decode_resdat_frames_binding(const InputValue& outputs,
                                                           G2dResdatFramesOperation& operation) {
    const InputValue* frames_binding = field(outputs.as_table(), "frames");
    if (frames_binding != nullptr &&
        !optional_fields(*frames_binding,
                         {"kind", "directory", "separator", "suffix", "minDigits", "idBase"},
                         {"kind", "directory", "separator", "suffix", "minDigits"}))
        return Result<std::monostate>::failure(invalid("resdat frames binding is invalid"));
    const auto& binding_table = frames_binding->as_table();
    const InputValue* kind = field(binding_table, "kind");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "id" ||
        !input_string(field(binding_table, "directory"), operation.frames_output.directory) ||
        !input_string(field(binding_table, "separator"), operation.frames_output.separator) ||
        !input_string(field(binding_table, "suffix"), operation.frames_output.suffix))
        return Result<std::monostate>::failure(invalid("resdat frames binding is invalid"));
    std::uint32_t min_digits = 0;
    if (const InputValue* base_value = field(binding_table, "idBase")) {
        if (!input_u32(base_value, operation.frames_output.id_base) ||
            operation.frames_output.id_base > 4096U)
            return Result<std::monostate>::failure(invalid("resdat frames binding is invalid"));
    }
    if (!input_u32(field(binding_table, "minDigits"), min_digits) || min_digits > 10U ||
        !valid_generated_file_path(operation.frames_output.directory + "0" +
                                   operation.frames_output.separator + "0" +
                                   operation.frames_output.suffix))
        return Result<std::monostate>::failure(invalid("resdat frames binding is invalid"));
    operation.frames_output.min_digits = static_cast<std::uint8_t>(min_digits);
    if (const InputValue* first_frame = field(outputs.as_table(), "firstFrame")) {
        if (!exact_fields(*first_frame, {"kind", "path"}))
            return Result<std::monostate>::failure(
                invalid("resdat first frame binding is invalid"));
        const InputValue* first_kind = field(first_frame->as_table(), "kind");
        if (first_kind == nullptr || !first_kind->is_string() ||
            first_kind->as_string() != "file" ||
            !input_string(field(first_frame->as_table(), "path"), operation.first_frame_path) ||
            !valid_generated_file_path(operation.first_frame_path))
            return Result<std::monostate>::failure(
                invalid("resdat first frame binding is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_resdat_frames_parameters(const InputValue& parameters,
                                                              G2dResdatFramesOperation& operation) {
    const auto& parameter_table = parameters.as_table();
    if (!input_u32(field(parameter_table, "setIndex"), operation.set_index) ||
        operation.set_index > 65536U ||
        !input_u32(field(parameter_table, "expectedNarcId"), operation.expected_narc_id))
        return Result<std::monostate>::failure(invalid("resdat frames selection is invalid"));
    if (const InputValue* narc_b = field(parameter_table, "expectedNarcIdB")) {
        std::uint32_t parsed = 0;
        if (!input_u32(narc_b, parsed))
            return Result<std::monostate>::failure(invalid("resdat frames selection is invalid"));
        operation.expected_narc_id_b = parsed;
    }
    if (const InputValue* records_value = field(parameter_table, "projectRecords")) {
        if (!input_boolean(records_value, operation.project_records))
            return Result<std::monostate>::failure(invalid("resdat frames selection is invalid"));
    }
    if (const InputValue* union_value = field(parameter_table, "unionCanvas")) {
        if (!input_boolean(union_value, operation.union_canvas))
            return Result<std::monostate>::failure(invalid("resdat frames selection is invalid"));
    }
    if (const InputValue* absolute_value = field(parameter_table, "absolutePalette")) {
        if (!exact_fields(*absolute_value, {"engine", "paletteNumber"}))
            return Result<std::monostate>::failure(invalid("resdat absolute palette is invalid"));
        const InputValue* engine = field(absolute_value->as_table(), "engine");
        ResdatAbsolutePaletteSelection selection;
        if (engine == nullptr || !engine->is_string() ||
            (engine->as_string() != "main" && engine->as_string() != "sub") ||
            !input_u32(field(absolute_value->as_table(), "paletteNumber"),
                       selection.palette_number) ||
            selection.palette_number > 4096U)
            return Result<std::monostate>::failure(invalid("resdat absolute palette is invalid"));
        selection.main_engine = engine->as_string() == "main";
        operation.absolute_palette = selection;
    }
    if (const InputValue* policy = field(parameter_table, "emptyCell")) {
        if (!policy->is_string())
            return Result<std::monostate>::failure(
                invalid("resdat frames empty policy is invalid"));
        if (policy->as_string() == "error")
            operation.empty_cell = G2dEmptyCellPolicy::error;
        else if (policy->as_string() == "transparent_pixel")
            operation.empty_cell = G2dEmptyCellPolicy::transparent_pixel;
        else
            return Result<std::monostate>::failure(
                invalid("resdat frames empty policy is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_resdat_frames_sequences(const InputValue& parameters,
                                                             G2dResdatFramesOperation& operation) {
    const auto& parameter_table = parameters.as_table();
    std::vector<const InputValue*> sequence_values;
    if (!input_array(field(parameter_table, "sequences"), sequence_values) ||
        sequence_values.empty() || sequence_values.size() > 64U)
        return Result<std::monostate>::failure(invalid("resdat frames sequences are invalid"));
    std::set<std::uint32_t> seen_sequences;
    std::set<std::string> seen_names;
    for (const InputValue* sequence_value : sequence_values) {
        if (!optional_fields(*sequence_value, {"sequenceId", "paletteOverride", "name"},
                             {"sequenceId"}))
            return Result<std::monostate>::failure(invalid("resdat frames sequence is invalid"));
        ResdatSequenceSelection selection;
        if (!input_u32(field(sequence_value->as_table(), "sequenceId"), selection.sequence_id) ||
            !seen_sequences.insert(selection.sequence_id).second)
            return Result<std::monostate>::failure(invalid("resdat frames sequence is invalid"));
        if (const InputValue* name_value = field(sequence_value->as_table(), "name")) {
            if (!input_string(name_value, selection.name) || selection.name.empty() ||
                selection.name.size() > 64U || selection.name.front() == '-' ||
                selection.name.back() == '-' || selection.name.find("--") != std::string::npos ||
                !std::all_of(selection.name.begin(), selection.name.end(),
                             [](unsigned char ch) {
                                 return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
                                        (ch >= '0' && ch <= '9') || ch == '-' || ch == '_';
                             }) ||
                !seen_names.insert(selection.name).second ||
                !valid_generated_file_path(operation.frames_output.directory + selection.name +
                                           operation.frames_output.separator + "0" +
                                           operation.frames_output.suffix))
                return Result<std::monostate>::failure(
                    invalid("resdat frames sequence name is invalid"));
        }
        if (const InputValue* override_value =
                field(sequence_value->as_table(), "paletteOverride")) {
            std::uint32_t parsed = 0;
            if (!input_u32(override_value, parsed) || parsed > 15U)
                return Result<std::monostate>::failure(
                    invalid("resdat frames palette override is invalid"));
            selection.palette_override = static_cast<std::uint8_t>(parsed);
        }
        operation.sequences.push_back(selection);
    }
    if (operation.absolute_palette &&
        std::any_of(operation.sequences.begin(), operation.sequences.end(),
                    [](const ResdatSequenceSelection& selection) {
                        return selection.palette_override.has_value();
                    }))
        return Result<std::monostate>::failure(
            invalid("resdat absolute palette inputs are invalid"));
    if (operation.union_canvas && operation.empty_cell != G2dEmptyCellPolicy::error)
        return Result<std::monostate>::failure(invalid("resdat union canvas inputs are invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_resdat_frames_sources(const InputValue& sources,
                                                           G2dResdatFramesOperation& operation) {
    const auto& source_table = sources.as_table();
    const auto decode_source = [&source_table](const char* role) {
        return decode_raster_source(*field(source_table, role));
    };
    auto character_list = decode_source("characterList");
    auto palette_list = decode_source("paletteList");
    auto cell_list = decode_source("cellList");
    auto animation_list = decode_source("animationList");
    auto header = decode_source("header");
    auto archive = decode_source("archive");
    if (!character_list || !palette_list || !cell_list || !animation_list || !header || !archive)
        return Result<std::monostate>::failure(!character_list   ? character_list.error()
                                               : !palette_list   ? palette_list.error()
                                               : !cell_list      ? cell_list.error()
                                               : !animation_list ? animation_list.error()
                                               : !header         ? header.error()
                                                                 : archive.error());
    operation.character_list = std::move(character_list).value();
    operation.palette_list = std::move(palette_list).value();
    operation.cell_list = std::move(cell_list).value();
    operation.animation_list = std::move(animation_list).value();
    operation.header = std::move(header).value();
    operation.archive = std::move(archive).value();
    const bool has_archive_b = field(source_table, "archiveB") != nullptr;
    if (has_archive_b != operation.expected_narc_id_b.has_value())
        return Result<std::monostate>::failure(
            invalid("resdat frames inputs or parameters are invalid"));
    if (has_archive_b) {
        auto archive_b = decode_source("archiveB");
        if (!archive_b)
            return Result<std::monostate>::failure(archive_b.error());
        operation.archive_b = std::move(archive_b).value();
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_g2d_resdat_frames(const InputValue& sources, const InputValue& parameters,
                                           const InputValue& outputs) {
    if (!optional_fields(
            sources,
            {"characterList", "paletteList", "cellList", "animationList", "header", "archive",
             "archiveB"},
            {"characterList", "paletteList", "cellList", "animationList", "header", "archive"}) ||
        !optional_fields(outputs, {"frames", "firstFrame"}, {"frames"}) ||
        !optional_fields(parameters,
                         {"setIndex", "expectedNarcId", "sequences", "emptyCell", "expectedNarcIdB",
                          "projectRecords", "unionCanvas", "absolutePalette"},
                         {"setIndex", "expectedNarcId", "sequences"}))
        return Result<Operation>::failure(
            invalid("resdat frames inputs or parameters are invalid"));
    G2dResdatFramesOperation operation;
    auto decode_resdat_frames_binding_result = decode_resdat_frames_binding(outputs, operation);
    if (!decode_resdat_frames_binding_result)
        return Result<Operation>::failure(decode_resdat_frames_binding_result.error());
    auto decode_resdat_frames_parameters_result =
        decode_resdat_frames_parameters(parameters, operation);
    if (!decode_resdat_frames_parameters_result)
        return Result<Operation>::failure(decode_resdat_frames_parameters_result.error());
    auto decode_resdat_frames_sequences_result =
        decode_resdat_frames_sequences(parameters, operation);
    if (!decode_resdat_frames_sequences_result)
        return Result<Operation>::failure(decode_resdat_frames_sequences_result.error());
    auto decode_resdat_frames_sources_result = decode_resdat_frames_sources(sources, operation);
    if (!decode_resdat_frames_sources_result)
        return Result<Operation>::failure(decode_resdat_frames_sources_result.error());
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate> validate_g2d_screen_result(const G2dScreen& screen_operation,
                                                  const OperationResult& result) {
    const auto* screen_result = std::get_if<G2dScreenResult>(&result);
    const auto sha1_valid = [](std::string_view value) {
        return value.size() == 40U &&
               std::all_of(value.begin(), value.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    const bool sha1_form = screen_operation.sha1_output.has_value();
    const bool pixels_form = screen_operation.pixels_output.has_value();
    if (!screen_operation.renders.empty()) {
        const auto* multi = std::get_if<G2dScreenRendersResult>(&result);
        bool valid = multi != nullptr && screen_result == nullptr &&
                     multi->renders.size() == screen_operation.renders.size() &&
                     screen_operation.renders_output.has_value();
        std::set<std::string> published;
        for (std::size_t index = 0; valid && index < multi->renders.size(); ++index) {
            const auto& entry = multi->renders[index];
            const auto& render = screen_operation.renders[index];
            const std::string own_path = screen_operation.renders_output->directory + render.key +
                                         screen_operation.renders_output->suffix;
            const bool shared = screen_operation.dedupe_renders && published.contains(entry.path);
            valid = entry.key == render.key && sha1_valid(entry.pixels_sha1) &&
                    (entry.path == own_path || shared) && entry.width > 0U &&
                    entry.width <= 4096U && entry.height > 0U && entry.height <= 4096U &&
                    valid_generated_file_path(entry.path);
            published.insert(entry.path);
            if (valid && render.source_index_palette_base) {
                valid = screen_operation.source_indices_output.has_value() &&
                        entry.source_index_path ==
                            screen_operation.source_indices_output->directory + render.key +
                                screen_operation.source_indices_output->suffix;
            } else if (valid) {
                valid = entry.source_index_path.empty();
            }
        }
        if (!valid)
            return Result<std::monostate>::failure(invalid("G2D screen result is invalid"));
        return Result<std::monostate>::success();
    }
    if (screen_operation.frames_output) {
        bool valid = screen_result != nullptr && !screen_result->path.empty() &&
                     screen_result->frames.size() == screen_operation.frame_characters.size() &&
                     !screen_result->frames.empty() && screen_result->indices_path.empty() &&
                     screen_result->pixels_sha1.empty() &&
                     screen_result->source_index_path.empty() && screen_result->mask_path.empty();
        std::set<std::string> seen_paths;
        for (std::size_t index = 0; valid && index < screen_result->frames.size(); ++index) {
            const G2dScreenFrameResult& frame = screen_result->frames[index];
            const std::string expected_path =
                screen_operation.frames_output->directory +
                zero_padded(static_cast<std::uint32_t>(index) +
                                screen_operation.frames_output->id_base,
                            screen_operation.frames_output->min_digits) +
                screen_operation.frames_output->suffix;
            valid =
                frame.path == expected_path && seen_paths.insert(frame.path).second &&
                frame.width > 0U && frame.width <= 4096U && frame.height > 0U &&
                frame.height <= 4096U &&
                frame.source_width == screen_result->frames.front().source_width &&
                frame.source_height == screen_result->frames.front().source_height &&
                frame.origin_x >= 0 && frame.origin_y >= 0 &&
                static_cast<std::uint32_t>(frame.origin_x) + frame.width <= frame.source_width &&
                static_cast<std::uint32_t>(frame.origin_y) + frame.height <= frame.source_height &&
                (!screen_operation.alpha_crop_union ||
                 (frame.origin_x == screen_result->frames.front().origin_x &&
                  frame.origin_y == screen_result->frames.front().origin_y));
        }
        if (valid)
            valid = screen_result->width == screen_result->frames.front().width &&
                    screen_result->height == screen_result->frames.front().height &&
                    screen_result->path == screen_result->frames.front().path;
        if (!valid)
            return Result<std::monostate>::failure(invalid("G2D screen result is invalid"));
        return Result<std::monostate>::success();
    }
    if (screen_result == nullptr || !screen_result->frames.empty() ||
        (screen_operation.gradient_reduce && screen_result->width != 1U) ||
        (sha1_form ? (!screen_operation.output.path.empty() ||
                      !valid_sha1_file_path(screen_result->path, *screen_operation.sha1_output))
         : pixels_form
             ? (!screen_operation.output.path.empty() ||
                !valid_pixels_file_path(screen_result->path, *screen_operation.pixels_output))
             : screen_result->path != screen_operation.output.path) ||
        screen_result->width == 0U || screen_result->width > 4096U || screen_result->height == 0U ||
        screen_result->height > 4096U ||
        (screen_operation.indices_output.has_value()
             ? screen_result->indices_path != screen_operation.indices_output->path
             : !screen_result->indices_path.empty()) ||
        (screen_operation.project_pixels_sha1 ? !sha1_valid(screen_result->pixels_sha1)
                                              : !screen_result->pixels_sha1.empty()) ||
        (screen_operation.source_index_output
             ? screen_result->source_index_path != screen_operation.source_index_output->path
             : !screen_result->source_index_path.empty()) ||
        (screen_operation.mask_output
             ? screen_result->mask_path != screen_operation.mask_output->path
             : !screen_result->mask_path.empty()))
        return Result<std::monostate>::failure(invalid("G2D screen result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_g2d_cell_result(const G2dCellOperation& cell_operation,
                                                const OperationResult& result) {
    const auto* cell_result = std::get_if<G2dCellResult>(&result);
    if (cell_result == nullptr ||
        (cell_operation.sha1_output
             ? (!cell_operation.output.path.empty() ||
                !valid_sha1_file_path(cell_result->path, *cell_operation.sha1_output))
             : cell_result->path != cell_operation.output.path) ||
        cell_result->width == 0U || cell_result->width > 4096U || cell_result->height == 0U ||
        cell_result->height > 4096U)
        return Result<std::monostate>::failure(invalid("G2D cell result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g2d_archive_scan_result(const G2dArchiveScanOperation& scan_operation,
                                 const OperationResult& result) {
    const auto* scan_result = std::get_if<G2dArchiveScanResult>(&result);
    bool valid =
        scan_result != nullptr && scan_result->members.size() == scan_operation.member_count;
    if (valid) {
        std::uint32_t characters = 0, palettes = 0, cells = 0, animations = 0, screens = 0;
        std::uint32_t compressed = 0;
        for (std::size_t index = 0; index < scan_result->members.size(); ++index) {
            const G2dArchiveScanMemberResult& member = scan_result->members[index];
            if (member.id != index)
                valid = false;
            if (member.kind == "character")
                ++characters;
            else if (member.kind == "palette")
                ++palettes;
            else if (member.kind == "cell")
                ++cells;
            else if (member.kind == "animation")
                ++animations;
            else if (member.kind == "screen")
                ++screens;
            else
                valid = false;
            if (member.compressed)
                ++compressed;
        }
        // Screens may exceed the referenced inventory (unreferenced
        // screens ship in the archive); every referenced kind with an
        // exact expectation must match its count.
        valid =
            valid && characters == scan_operation.expected_characters &&
            (!scan_operation.expected_palettes || palettes == *scan_operation.expected_palettes) &&
            cells == scan_operation.expected_cells &&
            animations == scan_operation.expected_animations &&
            screens >= scan_operation.expected_screens &&
            (!scan_operation.expected_compressed ||
             compressed == *scan_operation.expected_compressed) &&
            (!scan_operation.expected_raw ||
             scan_operation.member_count - compressed == *scan_operation.expected_raw);
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("G2D archive scan result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_g2d_cell_bank_result(const G2dCellBankOperation& bank_operation,
                                                     const OperationResult& result) {
    const auto* bank_result = std::get_if<G2dCellBankResult>(&result);
    bool valid =
        bank_result != nullptr && !bank_result->cells.empty() && bank_result->cells.size() <= 4096U;
    if (valid) {
        for (std::size_t index = 0; index < bank_result->cells.size(); ++index) {
            const G2dCellBankCellResult& cell = bank_result->cells[index];
            const std::string expected = bank_operation.cells_output.directory +
                                         std::to_string(bank_operation.cells_output.id_base +
                                                        static_cast<std::uint32_t>(index)) +
                                         bank_operation.cells_output.suffix;
            if (cell.path != expected || cell.width == 0U || cell.width > 4096U ||
                cell.height == 0U || cell.height > 4096U)
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("G2D cell bank result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g2d_column_frames_result(const G2dColumnFramesOperation& column_operation,
                                  const OperationResult& result) {
    const auto* animation_result = std::get_if<G2dAnimationResult>(&result);
    const auto sha1_valid = [](std::string_view value) {
        return value.size() == 40U &&
               std::all_of(value.begin(), value.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    if (animation_result == nullptr || animation_result->frames.empty() ||
        animation_result->frames.size() > 4096U)
        return Result<std::monostate>::failure(invalid("G2D column frames result is invalid"));
    for (std::size_t index = 0; index < animation_result->frames.size(); ++index) {
        const G2dAnimationFrameResult& frame = animation_result->frames[index];
        const std::string expected_path =
            column_operation.frames_output.directory +
            zero_padded(static_cast<std::uint32_t>(index) + column_operation.frames_output.id_base,
                        column_operation.frames_output.min_digits) +
            column_operation.frames_output.suffix;
        if (frame.frame_id != index || frame.path != expected_path ||
            frame.width != column_operation.width || frame.height != column_operation.height ||
            frame.origin_x != 0 || frame.origin_y != 0 || frame.empty_cell ||
            !sha1_valid(frame.pixels_sha1))
            return Result<std::monostate>::failure(invalid("G2D column frames result is invalid"));
    }
    return Result<std::monostate>::success();
}

static bool valid_sha1_digest(std::string_view value) {
    return value.size() == 40U &&
           std::all_of(value.begin(), value.end(), [](unsigned char character) {
               return (character >= '0' && character <= '9') ||
                      (character >= 'a' && character <= 'f');
           });
}

static bool valid_g2d_animation_bank_sequences(const G2dAnimationBankResult* bank_result) {
    if (bank_result == nullptr || bank_result->sequences.empty() ||
        bank_result->sequences.size() > 4096U)
        return false;
    for (const auto& sequence : bank_result->sequences) {
        if (sequence.frames.empty() ||
            (sequence.play_mode != "forward" && sequence.play_mode != "forward_loop" &&
             sequence.play_mode != "reverse" && sequence.play_mode != "reverse_loop") ||
            sequence.loop_start_frame_idx >= sequence.frames.size())
            return false;
        for (const auto& frame : sequence.frames) {
            if (frame.width == 0U || frame.width > 4096U || frame.height == 0U ||
                frame.height > 4096U || frame.duration > 65535U)
                return false;
        }
    }
    return true;
}

static bool valid_g2d_animation_frame_indices(const G2dAnimationOperation& animation_operation,
                                              const G2dAnimationFrameResult& frame,
                                              bool blank_frame,
                                              std::set<std::string>& seen_index_paths) {
    bool indices_valid = true;
    if (blank_frame) {
        indices_valid = frame.path.empty() && frame.width == 0U && frame.height == 0U &&
                        frame.pixels_sha1.empty() && frame.source_indices.empty();
    } else if (animation_operation.source_index) {
        indices_valid =
            valid_sha1_digest(frame.pixels_sha1) &&
            frame.source_indices.size() == animation_operation.source_index->first_slots.size();
        for (std::size_t slot_index = 0; indices_valid && slot_index < frame.source_indices.size();
             ++slot_index) {
            const G2dAnimationSourceIndexResult& variant = frame.source_indices[slot_index];
            const std::string expected_index_path = animation_operation.source_index->directory +
                                                    std::to_string(frame.frame_id) + "-slot-" +
                                                    std::to_string(variant.first_slot) +
                                                    animation_operation.source_index->suffix;
            indices_valid =
                variant.first_slot == animation_operation.source_index->first_slots[slot_index] &&
                variant.path == expected_index_path && seen_index_paths.insert(variant.path).second;
        }
    } else if (animation_operation.project_pixels_sha1) {
        indices_valid = valid_sha1_digest(frame.pixels_sha1) && frame.source_indices.empty();
    } else {
        indices_valid = frame.pixels_sha1.empty() && frame.source_indices.empty();
    }
    return indices_valid;
}

static std::string
g2d_animation_frame_expected_path(const G2dAnimationOperation& animation_operation,
                                  const G2dAnimationFrameResult& frame) {
    return animation_operation.sha1_frames_output || animation_operation.pixels_frames_output
               ? frame.path
           : animation_operation.atlas_output ? animation_operation.atlas_output->path
           : !animation_operation.frames_output.file.empty()
               ? animation_operation.frames_output.file
               : animation_operation.frames_output.directory +
                     zero_padded(frame.frame_id + animation_operation.frames_output.id_base,
                                 animation_operation.frames_output.min_digits) +
                     animation_operation.frames_output.suffix;
}

static bool valid_g2d_animation_frame(const G2dAnimationOperation& animation_operation,
                                      const G2dAnimationFrameResult& frame,
                                      std::set<std::uint32_t>& seen_ids,
                                      std::set<std::string>& seen_paths,
                                      std::set<std::string>& seen_index_paths) {
    const std::string expected_path = g2d_animation_frame_expected_path(animation_operation, frame);
    const bool blank_frame =
        animation_operation.empty_cell == G2dEmptyCellPolicy::blank && frame.empty_cell;
    const bool indices_valid = valid_g2d_animation_frame_indices(animation_operation, frame,
                                                                 blank_frame, seen_index_paths);
    return !(!indices_valid ||
             (!blank_frame &&
              (frame.path != expected_path || frame.width == 0U || frame.width > 4096U ||
               frame.height == 0U || frame.height > 4096U ||
               (animation_operation.sha1_frames_output &&
                !valid_sha1_file_path(frame.path, *animation_operation.sha1_frames_output)) ||
               (animation_operation.pixels_frames_output &&
                !valid_pixels_file_path(frame.path, *animation_operation.pixels_frames_output)) ||
               (animation_operation.atlas_output || animation_operation.sha1_frames_output ||
                        animation_operation.pixels_frames_output
                    ? false
                    : !seen_paths.insert(frame.path).second))) ||
             frame.origin_x < -8192 || frame.origin_x > 8192 || frame.origin_y < -8192 ||
             frame.origin_y > 8192 || frame.duration > 65535U ||
             !seen_ids.insert(frame.frame_id).second);
}

static bool valid_g2d_animation_union_frames(const G2dAnimationOperation& animation_operation,
                                             const G2dAnimationResult* animation_result,
                                             bool frames_valid) {
    if (frames_valid && animation_operation.union_canvas) {
        for (const G2dAnimationFrameResult& frame : animation_result->frames)
            frames_valid = frames_valid && frame.width == animation_result->frames.front().width &&
                           frame.height == animation_result->frames.front().height &&
                           frame.origin_x == animation_result->frames.front().origin_x &&
                           frame.origin_y == animation_result->frames.front().origin_y &&
                           !frame.empty_cell;
    }
    return frames_valid;
}

static bool valid_g2d_animation_frames(const G2dAnimationOperation& animation_operation,
                                       const G2dAnimationResult* animation_result) {
    std::set<std::uint32_t> seen_ids;
    std::set<std::string> seen_paths;
    std::set<std::string> seen_index_paths;
    bool frames_valid =
        animation_result != nullptr && !animation_result->frames.empty() &&
        animation_result->frames.size() <= 4096U &&
        (animation_operation.frames_output.file.empty() || animation_result->frames.size() == 1U);
    if (frames_valid) {
        for (const G2dAnimationFrameResult& frame : animation_result->frames) {
            if (!valid_g2d_animation_frame(animation_operation, frame, seen_ids, seen_paths,
                                           seen_index_paths)) {
                frames_valid = false;
                break;
            }
        }
    }
    return valid_g2d_animation_union_frames(animation_operation, animation_result, frames_valid);
}

Result<std::monostate> validate_g2d_tiles_result(const G2dTilesOperation& tiles_operation,
                                                 const OperationResult& result) {
    const auto* tiles_result = std::get_if<G2dTilesResult>(&result);
    const auto sha1_valid = [](std::string_view value) {
        return value.size() == 40U &&
               std::all_of(value.begin(), value.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    if (tiles_result == nullptr || tiles_result->path != tiles_operation.output.path ||
        tiles_result->width == 0U || tiles_result->width > 4096U || tiles_result->height == 0U ||
        tiles_result->height > 4096U ||
        (!tiles_operation.all_tiles && !tiles_operation.shadow_unscan &&
         (tiles_result->width != tiles_operation.width_tiles * 8U ||
          tiles_result->height != tiles_operation.height_tiles * 8U)) ||
        (tiles_operation.source_index_output
             ? tiles_result->source_index_path != tiles_operation.source_index_output->path
             : !tiles_result->source_index_path.empty()) ||
        (tiles_operation.project_pixels_sha1 ? !sha1_valid(tiles_result->pixels_sha1)
                                             : !tiles_result->pixels_sha1.empty()))
        return Result<std::monostate>::failure(invalid("G2D tiles result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g2d_animation_result(const G2dAnimationOperation& animation_operation,
                              const OperationResult& result) {
    if (animation_operation.all_sequences) {
        const auto* bank_result = std::get_if<G2dAnimationBankResult>(&result);
        if (!valid_g2d_animation_bank_sequences(bank_result))
            return Result<std::monostate>::failure(invalid("G2D animation bank result is invalid"));
        return Result<std::monostate>::success();
    }
    const auto* animation_result = std::get_if<G2dAnimationResult>(&result);
    const bool mode_valid =
        animation_result != nullptr &&
        (animation_result->play_mode == "forward" ||
         animation_result->play_mode == "forward_loop" ||
         animation_result->play_mode == "reverse" || animation_result->play_mode == "reverse_loop");
    const bool frames_valid = valid_g2d_animation_frames(animation_operation, animation_result);
    if (!mode_valid || !frames_valid)
        return Result<std::monostate>::failure(invalid("G2D animation result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate> validate_g2d_animation_bank_result(const OperationResult& result) {
    const auto* bank_result = std::get_if<G2dAnimationBankResult>(&result);
    bool valid = bank_result != nullptr && !bank_result->sequences.empty() &&
                 bank_result->sequences.size() <= 4096U;
    if (valid) {
        for (const auto& sequence : bank_result->sequences) {
            if (sequence.frames.empty() ||
                (sequence.play_mode != "forward" && sequence.play_mode != "forward_loop" &&
                 sequence.play_mode != "reverse" && sequence.play_mode != "reverse_loop") ||
                sequence.loop_start_frame_idx >= sequence.frames.size())
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("G2D animation bank result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_g2d_palette_result(const G2dPaletteOperation& palette_operation,
                                                   const OperationResult& result) {
    const auto* palette_result = std::get_if<G2dPaletteResult>(&result);
    bool valid = palette_result != nullptr && !palette_result->entries.empty();
    if (valid && palette_operation.entries) {
        const std::size_t per_bank = 16U;
        valid = palette_result->entries.size() ==
                palette_operation.banks.size() * palette_operation.entries->size();
        if (valid) {
            std::size_t at = 0;
            for (std::uint32_t bank : palette_operation.banks) {
                for (std::size_t slot = 0; slot < palette_operation.entries->size(); ++slot) {
                    const auto& entry = palette_result->entries[at++];
                    if (entry.bank != bank ||
                        entry.index != bank * per_bank + (*palette_operation.entries)[slot])
                        valid = false;
                }
            }
        }
    }
    if (valid && !palette_operation.all_entries && !palette_operation.entries) {
        valid = palette_result->entries.size() % palette_operation.banks.size() == 0U &&
                std::all_of(palette_result->entries.begin(), palette_result->entries.end(),
                            [&](const G2dPaletteEntryResult& entry) {
                                return std::find(palette_operation.banks.begin(),
                                                 palette_operation.banks.end(),
                                                 entry.bank) != palette_operation.banks.end();
                            });
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("G2D palette result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_g2d_animation_metadata_result(const OperationResult& result) {
    const auto* metadata_result = std::get_if<G2dAnimationMetadataResult>(&result);
    bool valid = metadata_result != nullptr && !metadata_result->sequences.empty();
    if (valid) {
        for (const auto& sequence : metadata_result->sequences) {
            if (sequence.frames.empty() ||
                (sequence.play_mode != "forward" && sequence.play_mode != "forward_loop" &&
                 sequence.play_mode != "reverse" && sequence.play_mode != "reverse_loop") ||
                sequence.loop_start_frame_idx >= sequence.frames.size())
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("G2D animation metadata result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g2d_resdat_validate_result(const ResdatValidateOperation& resdat_operation,
                                    const OperationResult& result) {
    const auto* resdat_result = std::get_if<ResdatValidateResult>(&result);
    const bool valid = resdat_result != nullptr &&
                       resdat_result->list_record_counts.size() == resdat_operation.lists.size();
    if (!valid)
        return Result<std::monostate>::failure(invalid("resdat validate result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_g2d_picture_tracks_result(const Operation& operation,
                                                          const OperationResult& result) {
    const auto* tracks_result = std::get_if<PictureTracksResult>(&result);
    const auto* tracks_operation = std::get_if<PictureTracksOperation>(&operation);
    bool valid = tracks_result != nullptr && tracks_operation != nullptr &&
                 tracks_result->tracks.size() == tracks_operation->selections.size();
    if (valid) {
        for (std::size_t index = 0; index < tracks_result->tracks.size() && valid; ++index) {
            const PictureTrackResultEntry& track = tracks_result->tracks[index];
            valid =
                track.has_script == tracks_operation->project_script &&
                track.has_headers == tracks_operation->project_headers &&
                (!track.has_script || (track.front_script.steps.size() == 10U &&
                                       track.back_script.steps.size() == 10U)) &&
                track.key == tracks_operation->selections[index].key && !track.samples.empty() &&
                std::find(tracks_result->programs_used.begin(), tracks_result->programs_used.end(),
                          track.program_id) != tracks_result->programs_used.end() &&
                (track.terminal ? track.loop_from == 0 : track.loop_from >= 1);
            for (const PictureTrackSampleResult& sample : track.samples) {
                if (sample.duration_ticks < 1)
                    valid = false;
            }
        }
        for (std::size_t index = 0; index < tracks_result->programs_used.size() && valid; ++index) {
            valid = index == 0 ||
                    tracks_result->programs_used[index] > tracks_result->programs_used[index - 1];
        }
        if (valid && tracks_operation->project_headers) {
            valid = tracks_result->header_programs.size() == tracks_result->programs_used.size();
            for (std::size_t index = 0; index < tracks_result->header_programs.size() && valid;
                 ++index) {
                const auto& program = tracks_result->header_programs[index];
                valid = program.program_id == tracks_result->programs_used[index] &&
                        !program.samples.empty();
                for (const auto& sample : program.samples)
                    valid = valid && sample.duration_ticks >= 1;
            }
        }
        if (valid && !tracks_operation->project_headers)
            valid = tracks_result->header_programs.empty();
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("picture tracks result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g2d_resdat_frames_result(const G2dResdatFramesOperation& resdat_operation,
                                  const OperationResult& result) {
    const auto* frames_result = std::get_if<ResdatFramesResult>(&result);
    const auto sha1_valid = [](std::string_view value) {
        return value.size() == 40U &&
               std::all_of(value.begin(), value.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    bool valid = frames_result != nullptr && !frames_result->sequences.empty();
    if (valid && resdat_operation.project_records)
        valid = frames_result->lists.size() == 4U && !frames_result->header_sets.empty();
    if (valid && !resdat_operation.project_records)
        valid = frames_result->lists.empty() && frames_result->header_sets.empty();
    if (valid)
        valid = frames_result->absolute_palette.has_value() ==
                resdat_operation.absolute_palette.has_value();
    if (valid) {
        const ResdatResourceRecordResult* records[4] = {
            &frames_result->character, &frames_result->palette, &frames_result->cell,
            &frames_result->animation};
        for (const ResdatResourceRecordResult* record : records)
            valid = valid && (record->decoded_sha1.empty() || sha1_valid(record->decoded_sha1));
        if (frames_result->absolute_palette)
            valid = valid && sha1_valid(frames_result->absolute_palette->decoded_sha1);
    }
    if (valid && resdat_operation.union_canvas) {
        for (const auto& sequence : frames_result->sequences) {
            for (const auto& frame : sequence.frames)
                valid = valid && frame.width == sequence.frames.front().width &&
                        frame.height == sequence.frames.front().height &&
                        frame.origin_x == sequence.frames.front().origin_x &&
                        frame.origin_y == sequence.frames.front().origin_y;
        }
    }
    if (valid) {
        for (const auto& sequence : frames_result->sequences) {
            if (sequence.frames.empty())
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("resdat frames result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g2d_archive_scan_result_paths(const OperationResult&,
                                       const std::vector<std::string>& output_paths) {
    return output_paths.empty()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("G2D archive scan publishes no files"));
}

Result<std::monostate>
validate_g2d_cell_bank_result_paths(const OperationResult& result,
                                    const std::vector<std::string>& output_paths) {
    const auto* bank_result = std::get_if<G2dCellBankResult>(&result);
    std::set<std::string> expected;
    for (const G2dCellBankCellResult& cell : bank_result->cells)
        expected.insert(cell.path);
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == expected.size() && actual == expected &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("G2D cell bank output paths are invalid"));
}

Result<std::monostate>
validate_g2d_cell_result_paths(const OperationResult& result,
                               const std::vector<std::string>& output_paths) {
    const auto* cell_result = std::get_if<G2dCellResult>(&result);
    return output_paths.size() == 1U && output_paths.front() == cell_result->path &&
                   valid_generated_file_path(output_paths.front())
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("G2D cell output path is invalid"));
}

Result<std::monostate>
validate_g2d_tiles_result_paths(const OperationResult& result,
                                const std::vector<std::string>& output_paths) {
    const auto* tiles_result = std::get_if<G2dTilesResult>(&result);
    std::set<std::string> expected{tiles_result->path};
    if (!tiles_result->source_index_path.empty())
        expected.insert(tiles_result->source_index_path);
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return actual == expected && output_paths.size() == expected.size() &&
                   std::all_of(
                       output_paths.begin(), output_paths.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("G2D tiles output path is invalid"));
}

Result<std::monostate>
validate_g2d_animation_result_paths(const OperationResult& result,
                                    const std::vector<std::string>& output_paths) {
    const auto* animation_result = std::get_if<G2dAnimationResult>(&result);
    if (animation_result->frames.empty() || animation_result->frames.size() > 4096U)
        return Result<std::monostate>::failure(invalid("G2D animation output paths are invalid"));
    std::set<std::string> required;
    std::set<std::string> frame_paths;
    bool any_mask_path = false;
    for (const G2dAnimationFrameResult& frame : animation_result->frames) {
        // Atlas form: every frame names the one atlas output, so
        // frame paths dedupe here; the operation-level validation
        // enforces uniqueness for non-atlas results and the single
        // shared path for atlas results. The mask atlas is the one
        // additional permitted output.
        if (frame.path.empty()) {
            if (!frame.empty_cell)
                return Result<std::monostate>::failure(
                    invalid("G2D animation output paths are invalid"));
            continue;
        }
        if (!valid_generated_file_path(frame.path))
            return Result<std::monostate>::failure(
                invalid("G2D animation output paths are invalid"));
        required.insert(frame.path);
        frame_paths.insert(frame.path);
        if (!frame.mask_path.empty()) {
            any_mask_path = true;
            if (!valid_generated_file_path(frame.mask_path) ||
                !required.insert(frame.mask_path).second)
                return Result<std::monostate>::failure(
                    invalid("G2D animation output paths are invalid"));
        }
        for (const G2dAnimationSourceIndexResult& variant : frame.source_indices) {
            if (!valid_generated_file_path(variant.path) || !required.insert(variant.path).second)
                return Result<std::monostate>::failure(
                    invalid("G2D animation output paths are invalid"));
        }
    }
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    // Atlas form (one shared frame path, with the mask atlas as the one
    // additional permitted output) applies at any frame count. Named
    // mask paths are part of the required set, so the unnamed-extra
    // allowance never applies to masked results.
    const bool atlas_form = frame_paths.size() == 1U && !any_mask_path;
    if (atlas_form
            ? !((actual.size() == required.size() && actual == required) ||
                (actual.size() == required.size() + 1U &&
                 std::includes(actual.begin(), actual.end(), required.begin(), required.end())))
            : !(output_paths.size() == required.size() && actual == required))
        return Result<std::monostate>::failure(invalid("G2D animation output paths are invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g2d_palette_result_paths(const OperationResult&,
                                  const std::vector<std::string>& output_paths) {
    return output_paths.empty()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("G2D palette publishes no files"));
}

Result<std::monostate>
validate_g2d_animation_metadata_result_paths(const OperationResult&,
                                             const std::vector<std::string>& output_paths) {
    return output_paths.empty() ? Result<std::monostate>::success()
                                : Result<std::monostate>::failure(
                                      invalid("G2D animation metadata publishes no files"));
}

Result<std::monostate>
validate_g2d_resdat_frames_result_paths(const OperationResult& result,
                                        const std::vector<std::string>& output_paths) {
    const auto* resdat_result = std::get_if<ResdatFramesResult>(&result);
    std::set<std::string> expected;
    for (const ResdatSequenceResult& sequence : resdat_result->sequences)
        for (const ResdatFrameResult& frame : sequence.frames)
            expected.insert(frame.path);
    if (!resdat_result->first_frame_path.empty())
        expected.insert(resdat_result->first_frame_path);
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == expected.size() && actual == expected &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("resdat frames output paths are invalid"));
}

Result<std::monostate>
validate_g2d_animation_bank_result_paths(const OperationResult& result,
                                         const std::vector<std::string>& output_paths) {
    const auto* bank_result = std::get_if<G2dAnimationBankResult>(&result);
    std::set<std::string> required;
    for (const G2dAnimationBankSequenceResult& sequence : bank_result->sequences) {
        for (const G2dAnimationFrameResult& frame : sequence.frames) {
            if (!valid_generated_file_path(frame.path))
                return Result<std::monostate>::failure(
                    invalid("G2D animation bank output paths are invalid"));
            required.insert(frame.path);
            for (const G2dAnimationSourceIndexResult& variant : frame.source_indices) {
                if (!valid_generated_file_path(variant.path) ||
                    !required.insert(variant.path).second)
                    return Result<std::monostate>::failure(
                        invalid("G2D animation bank output paths are invalid"));
            }
        }
    }
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return actual == required && output_paths.size() == required.size()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid("G2D animation bank output paths are invalid"));
}

Result<std::monostate>
validate_g2d_resdat_validate_result_paths(const OperationResult&,
                                          const std::vector<std::string>& output_paths) {
    return output_paths.empty()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("resdat validate publishes no files"));
}

Result<std::monostate>
validate_g2d_screen_result_paths(const OperationResult& result,
                                 const std::vector<std::string>& output_paths) {
    if (const auto* multi = std::get_if<G2dScreenRendersResult>(&result)) {
        std::set<std::string> expected;
        for (const G2dScreenRenderResultEntry& entry : multi->renders) {
            expected.insert(entry.path);
            if (!entry.source_index_path.empty())
                expected.insert(entry.source_index_path);
        }
        const std::set<std::string> actual(output_paths.begin(), output_paths.end());
        return actual == expected && output_paths.size() == expected.size()
                   ? Result<std::monostate>::success()
                   : Result<std::monostate>::failure(
                         invalid("G2D screen output paths are invalid"));
    }
    const auto* screen_result = std::get_if<G2dScreenResult>(&result);
    std::set<std::string> expected;
    for (const G2dScreenFrameResult& frame : screen_result->frames)
        expected.insert(frame.path);
    if (screen_result->frames.empty())
        expected.insert(screen_result->path);
    if (!screen_result->indices_path.empty())
        expected.insert(screen_result->indices_path);
    if (!screen_result->source_index_path.empty())
        expected.insert(screen_result->source_index_path);
    if (!screen_result->mask_path.empty())
        expected.insert(screen_result->mask_path);
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return actual == expected && output_paths.size() == expected.size()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("G2D screen output paths are invalid"));
}

namespace {

struct ResdatRecord final {
    std::uint32_t narc_id = 0;
    std::uint32_t file_id = 0;
    bool compressed = false;
    std::uint32_t vram = 0;
    std::uint32_t bank_count = 0;
};

struct ParsedResdatList final {
    std::map<std::uint32_t, ResdatRecord> by_object;
    std::vector<std::pair<std::uint32_t, ResdatRecord>> ordered;
};

Result<ParsedResdatList> parse_resdat_list(std::span<const std::byte> bytes) {
    ParsedResdatList resources;
    std::size_t offset = 4;
    while (true) {
        if (offset + 24U > bytes.size())
            return Result<ParsedResdatList>::failure(invalid("resdat resource list is truncated"));
        const std::uint32_t narc_id = u32(bytes, offset);
        if (narc_id == 0xFFFFFFFEU)
            break;
        const std::uint32_t file_id = u32(bytes, offset + 4U);
        const std::uint32_t compressed = u32(bytes, offset + 8U);
        const std::uint32_t object_id = u32(bytes, offset + 12U);
        if (resources.by_object.contains(object_id))
            return Result<ParsedResdatList>::failure(
                invalid("resdat resource list repeats an object id"));
        if (compressed != 0U && compressed != 1U)
            return Result<ParsedResdatList>::failure(
                invalid("resdat resource list has an invalid compressed flag"));
        const ResdatRecord record{narc_id, file_id, compressed == 1U, u32(bytes, offset + 16U),
                                  u32(bytes, offset + 20U)};
        resources.by_object.emplace(object_id, record);
        resources.ordered.emplace_back(object_id, record);
        offset += 24U;
    }
    return Result<ParsedResdatList>::success(std::move(resources));
}

Result<std::vector<std::vector<std::byte>>>
parse_resdat_archive_members(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto magic = reader.ascii(0, 4);
    if (!magic || magic.value() != "NARC")
        return Result<std::vector<std::vector<std::byte>>>::failure(
            invalid("resdat archive is not a NARC"));
    const auto block_count = reader.u16le(14);
    if (!block_count)
        return Result<std::vector<std::vector<std::byte>>>::failure(
            invalid("resdat archive header is invalid"));
    std::size_t btaf_offset = 0;
    std::size_t gmif_offset = 0;
    std::size_t cursor = 16;
    for (std::uint32_t block = 0; block < block_count.value(); ++block) {
        if (cursor + 8U > bytes.size())
            return Result<std::vector<std::vector<std::byte>>>::failure(
                invalid("resdat archive blocks are missing"));
        const auto block_magic = reader.ascii(cursor, 4);
        const auto block_size = reader.u32le(cursor + 4U);
        if (!block_magic || !block_size || block_size.value() < 8U ||
            block_size.value() > bytes.size() - cursor)
            return Result<std::vector<std::vector<std::byte>>>::failure(
                invalid("resdat archive blocks are truncated"));
        if (block_magic.value() == "BTAF")
            btaf_offset = cursor;
        else if (block_magic.value() == "GMIF")
            gmif_offset = cursor;
        cursor += block_size.value();
    }
    if (btaf_offset == 0U || gmif_offset == 0U)
        return Result<std::vector<std::vector<std::byte>>>::failure(
            invalid("resdat archive blocks are invalid"));
    const auto member_count = reader.u16le(btaf_offset + 8U);
    if (!member_count)
        return Result<std::vector<std::vector<std::byte>>>::failure(
            invalid("resdat archive header is invalid"));
    const std::size_t payload = gmif_offset + 8U;
    std::vector<std::vector<std::byte>> members;
    members.reserve(member_count.value());
    for (std::uint32_t index = 0; index < member_count.value(); ++index) {
        const auto start = reader.u32le(btaf_offset + 12U + static_cast<std::size_t>(index) * 8U);
        const auto finish = reader.u32le(btaf_offset + 16U + static_cast<std::size_t>(index) * 8U);
        if (!start || !finish || finish.value() < start.value() || payload > bytes.size() ||
            finish.value() > bytes.size() - payload)
            return Result<std::vector<std::vector<std::byte>>>::failure(
                invalid("resdat archive member is out of range"));
        const std::span<const std::byte> raw =
            bytes.subspan(payload + start.value(), finish.value() - start.value());
        members.emplace_back(raw.begin(), raw.end());
    }
    return Result<std::vector<std::vector<std::byte>>>::success(std::move(members));
}

// Resolves a palette band recolor against its source palette: the band
// entry band_base + logical_id, wrapping within the band past its end,
// or clamped to the last decoded color when clamp is set.
Result<g2d::PaletteEntryOverride>
resolve_palette_recolor(const PaletteBandRecolor& recolor, const rom::SourceOwner& source_owner,
                        const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto palette = resolve_raster_source(recolor.palette, source_owner, accounting);
    if (!palette)
        return Result<g2d::PaletteEntryOverride>::failure(palette.error());
    auto decoded = g2d::decode_palette_colors(palette.value()->bytes());
    if (!decoded)
        return Result<g2d::PaletteEntryOverride>::failure(decoded.error());
    const std::uint64_t count = decoded.value().colors.size();
    std::uint64_t entry = 0;
    if (recolor.clamp) {
        entry = std::min<std::uint64_t>(
            static_cast<std::uint64_t>(recolor.band_base) + recolor.logical_id, count - 1U);
    } else {
        if (recolor.band_base >= count)
            return Result<g2d::PaletteEntryOverride>::failure(
                invalid("palette recolor band is out of range"));
        entry = static_cast<std::uint64_t>(recolor.band_base) + recolor.logical_id;
        if (entry >= count)
            entry = recolor.band_base + recolor.logical_id % (count - recolor.band_base);
    }
    return Result<g2d::PaletteEntryOverride>::success(g2d::PaletteEntryOverride{
        recolor.index, decoded.value().colors[static_cast<std::size_t>(entry)]});
}

Result<storage::ImmutableBuffer>
publish_image_buffer(const raster::Image& image,
                     const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto encoded = raster::encode_g4im(image);
    if (!encoded)
        return Result<storage::ImmutableBuffer>::failure(encoded.error());
    return make_buffer(encoded.value(), accounting);
}

Result<storage::ImmutableBuffer>
transparent_pixel(const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto encoded = raster::encode_g4im(raster::Image{1, 1, {0, 0, 0, 0}});
    if (!encoded)
        return Result<storage::ImmutableBuffer>::failure(encoded.error());
    return make_buffer(encoded.value(), accounting);
}

} // namespace

Result<PreparedArtifact> execute_g2d_cell(const G2dCellOperation& cell_operation,
                                          OperationExecutionContext context) {
    auto character =
        resolve_raster_source(cell_operation.character, context.source_owner, context.accounting);
    auto palette =
        resolve_raster_source(cell_operation.palette, context.source_owner, context.accounting);
    auto cells =
        resolve_raster_source(cell_operation.cells, context.source_owner, context.accounting);
    if (!character || !palette || !cells)
        return Result<PreparedArtifact>::failure(!character ? character.error()
                                                 : !palette ? palette.error()
                                                            : cells.error());
    auto bank = g2d::decode_cell_bank(cells.value()->bytes());
    if (!bank)
        return Result<PreparedArtifact>::failure(bank.error());
    if (cell_operation.cell_id >= bank.value().cells.size())
        return Result<PreparedArtifact>::failure(invalid("G2D cell id is out of range"));
    const g2d::Cell& cell = bank.value().cells[cell_operation.cell_id];
    storage::ImmutableBuffer logical;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    std::uint32_t image_width = 1;
    std::uint32_t image_height = 1;
    if (cell.objects.empty()) {
        if (cell_operation.empty_cell != G2dEmptyCellPolicy::transparent_pixel)
            return Result<PreparedArtifact>::failure(invalid("G2D cell is empty"));
        auto transparent = transparent_pixel(context.accounting);
        if (!transparent)
            return Result<PreparedArtifact>::failure(transparent.error());
        logical = std::move(transparent).value();
    } else {
        std::optional<g2d::PaletteEntryOverride> recolor_override;
        if (cell_operation.palette_recolor) {
            auto resolved_recolor = resolve_palette_recolor(
                *cell_operation.palette_recolor, context.source_owner, context.accounting);
            if (!resolved_recolor)
                return Result<PreparedArtifact>::failure(resolved_recolor.error());
            recolor_override = std::move(resolved_recolor).value();
        }
        auto sprite = g2d::render_cell_image(
            character.value()->bytes(), palette.value()->bytes(), cell,
            cell_operation.mapping.value_or(bank.value().mapping), cell_operation.palette_override,
            recolor_override
                ? std::optional<g2d::PaletteRemap>{g2d::PaletteRemap{
                      {}, {}, std::vector<g2d::PaletteEntryOverride>{*recolor_override}}}
                : std::nullopt);
        if (!sprite)
            return Result<PreparedArtifact>::failure(sprite.error());
        origin_x = sprite.value().offset_x;
        origin_y = sprite.value().offset_y;
        image_width = sprite.value().image.width;
        image_height = sprite.value().image.height;
        auto published = publish_image_buffer(sprite.value().image, context.accounting);
        if (!published)
            return Result<PreparedArtifact>::failure(published.error());
        logical = std::move(published).value();
    }
    std::string cell_path = cell_operation.output.path;
    if (cell_operation.sha1_output) {
        cell_path = cell_operation.sha1_output->directory + codec::sha1_hex(logical->bytes()) +
                    cell_operation.sha1_output->suffix;
        if (!valid_generated_file_path(cell_path) ||
            !valid_sha1_file_output(*cell_operation.sha1_output))
            return Result<PreparedArtifact>::failure(
                invalid("G2D cell content-keyed path is invalid"));
    }
    auto blob = storage::StoredBlob::pack(logical, context.accounting);
    if (!blob)
        return Result<PreparedArtifact>::failure(blob.error());
    G2dCellResult cell_value{cell_path, image_width, image_height, origin_x, origin_y};
    OperationResult cell_result{cell_value};
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job,
                         std::move(context.depends),
                         {PreparedOutput{cell_path, std::move(blob).value()}},
                         std::move(cell_result)});
}

Result<PreparedArtifact> execute_g2d_cell_bank(const G2dCellBankOperation& bank_operation,
                                               OperationExecutionContext context) {
    auto character =
        resolve_raster_source(bank_operation.character, context.source_owner, context.accounting);
    auto palette =
        resolve_raster_source(bank_operation.palette, context.source_owner, context.accounting);
    auto cells =
        resolve_raster_source(bank_operation.cells, context.source_owner, context.accounting);
    if (!character || !palette || !cells)
        return Result<PreparedArtifact>::failure(!character ? character.error()
                                                 : !palette ? palette.error()
                                                            : cells.error());
    auto bank = g2d::decode_cell_bank(cells.value()->bytes());
    if (!bank)
        return Result<PreparedArtifact>::failure(bank.error());
    if (bank.value().cells.empty() || bank.value().cells.size() > 4096U)
        return Result<PreparedArtifact>::failure(invalid("G2D cell bank is out of range"));
    G2dCellBankResult bank_result;
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    for (std::size_t index = 0; index < bank.value().cells.size(); ++index) {
        const g2d::Cell& cell = bank.value().cells[index];
        if (cell.objects.empty())
            return Result<PreparedArtifact>::failure(invalid("G2D cell is empty"));
        auto sprite =
            g2d::render_cell_image(character.value()->bytes(), palette.value()->bytes(), cell,
                                   bank_operation.mapping.value_or(bank.value().mapping),
                                   bank_operation.palette_override, std::nullopt);
        if (!sprite)
            return Result<PreparedArtifact>::failure(sprite.error());
        auto published = publish_image_buffer(sprite.value().image, context.accounting);
        if (!published)
            return Result<PreparedArtifact>::failure(published.error());
        const std::string path = bank_operation.cells_output.directory +
                                 std::to_string(bank_operation.cells_output.id_base +
                                                static_cast<std::uint32_t>(index)) +
                                 bank_operation.cells_output.suffix;
        auto blob = storage::StoredBlob::pack(published.value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        bank_result.cells.push_back(
            G2dCellBankCellResult{path, sprite.value().image.width, sprite.value().image.height,
                                  sprite.value().offset_x, sprite.value().offset_y});
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    OperationResult result{std::move(bank_result)};
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<PreparedArtifact> execute_g2d_archive_scan(const G2dArchiveScanOperation& scan_operation,
                                                  OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("G2D archive scan requires a verified ROM"));
    auto directory = rom::inspect_narc(context.source_owner, scan_operation.archive_path);
    if (!directory)
        return Result<PreparedArtifact>::failure(directory.error());
    if (directory.value()->members.size() != scan_operation.member_count)
        return Result<PreparedArtifact>::failure(invalid("G2D archive scan member count mismatch"));
    G2dArchiveScanResult scan_result;
    for (std::size_t index = 0; index < scan_operation.member_count; ++index) {
        auto stored_view = narc_member_view(context.source_owner, scan_operation.archive_path,
                                            static_cast<std::uint32_t>(index));
        if (!stored_view)
            return Result<PreparedArtifact>::failure(stored_view.error());
        const std::span<const std::byte> stored = stored_view.value();
        const bool compressed = !stored.empty() && stored.front() == std::byte{0x10};
        std::vector<std::byte> plain;
        std::span<const std::byte> effective = stored;
        if (compressed) {
            auto decoded = codec::decode_lz10(stored);
            if (!decoded)
                return Result<PreparedArtifact>::failure(decoded.error());
            plain = std::move(decoded).value();
            effective = plain;
        }
        const std::string magic =
            effective.size() >= 4U
                ? std::string(static_cast<const char*>(static_cast<const void*>(effective.data())),
                              4U)
                : std::string{};
        std::string kind;
        if (magic == "RGCN")
            kind = "character";
        else if (magic == "RLCN")
            kind = "palette";
        else if (magic == "RECN")
            kind = "cell";
        else if (magic == "RNAN")
            kind = "animation";
        else if (magic == "RCSN")
            kind = "screen";
        else
            return Result<PreparedArtifact>::failure(
                invalid("G2D archive scan member has unknown container"));
        scan_result.members.push_back(G2dArchiveScanMemberResult{static_cast<std::uint32_t>(index),
                                                                 std::move(kind), compressed});
    }
    OperationResult result{std::move(scan_result)};
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}

static Result<PreparedArtifact> execute_g2d_tiles_shadow_unscan(
    const G2dTilesOperation& tiles_operation, OperationExecutionContext context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const G2dTilesShadowUnscan& shadow) {
    auto decoded_character = nitro::g2d::decode_ncgr(character.value()->bytes());
    if (!decoded_character)
        return Result<PreparedArtifact>::failure(decoded_character.error());
    auto decoded_palette = nitro::g2d::decode_nclr(palette.value()->bytes());
    if (!decoded_palette)
        return Result<PreparedArtifact>::failure(decoded_palette.error());
    const std::size_t source_bytes =
        static_cast<std::size_t>(shadow.source_row_bytes) * shadow.source_rows;
    if (decoded_character.value().depth != 3U ||
        decoded_character.value().tiles.size() != source_bytes ||
        decoded_palette.value().colors.size() != 16U)
        return Result<PreparedArtifact>::failure(
            invalid("G2D tiles shadow unscan source shapes are invalid"));
    const auto& source_tiles = decoded_character.value().tiles;
    const auto byte_at = [&source_tiles](std::size_t index) {
        return std::to_integer<std::uint32_t>(source_tiles[index]);
    };
    std::vector<std::uint8_t> unscanned(source_bytes, 0U);
    std::uint32_t seed = byte_at(0U) | (byte_at(1U) << 8U);
    for (std::size_t index = 0; index + 1U < source_bytes; index += 2U) {
        const std::uint32_t word = byte_at(index) | (byte_at(index + 1U) << 8U);
        const std::uint32_t plain = word ^ seed;
        unscanned[index] = static_cast<std::uint8_t>(plain & 0xffU);
        unscanned[index + 1U] = static_cast<std::uint8_t>(plain >> 8U);
        seed = seed * 1103515245U + 24691U;
    }
    std::vector<std::uint8_t> texture(static_cast<std::size_t>(shadow.texture_row_bytes) *
                                          shadow.texture_height,
                                      unscanned.front());
    for (std::uint32_t row = 0; row < shadow.source_rows; ++row) {
        const std::size_t source_offset = static_cast<std::size_t>(row) * shadow.source_row_bytes;
        const std::size_t texture_offset = shadow.texture_origin_byte_offset +
                                           static_cast<std::size_t>(row) * shadow.texture_row_bytes;
        for (std::uint32_t byte_x = 0; byte_x < shadow.copied_row_bytes; ++byte_x)
            texture[texture_offset + byte_x] = unscanned[source_offset + byte_x];
    }
    std::uint32_t canvas_height = 0;
    for (const G2dTilesRegion& region : shadow.regions)
        canvas_height += region.height;
    raster::Image image{
        shadow.regions.front().width, canvas_height,
        std::vector<std::uint8_t>(static_cast<std::size_t>(shadow.regions.front().width) *
                                      static_cast<std::size_t>(canvas_height) * 4U,
                                  0U)};
    std::uint32_t out_y = 0;
    for (const G2dTilesRegion& region : shadow.regions) {
        for (std::uint32_t y = 0; y < region.height; ++y) {
            for (std::uint32_t x = 0; x < region.width; ++x) {
                const std::uint32_t pixel_x = region.x + x;
                const std::uint32_t pixel_y = region.y + y;
                const std::uint8_t packed =
                    texture[static_cast<std::size_t>(pixel_y) * shadow.texture_row_bytes +
                            pixel_x / 2U];
                const std::uint32_t color_index =
                    pixel_x % 2U == 0U ? packed & 0x0fU : packed >> 4U;
                const auto& color = decoded_palette.value().colors[color_index];
                const std::size_t offset =
                    (static_cast<std::size_t>(out_y + y) * image.width + x) * 4U;
                image.pixels[offset] = static_cast<std::uint8_t>(color.r);
                image.pixels[offset + 1U] = static_cast<std::uint8_t>(color.g);
                image.pixels[offset + 2U] = static_cast<std::uint8_t>(color.b);
                image.pixels[offset + 3U] = color_index == 0U ? 0U : 255U;
            }
        }
        out_y += region.height;
    }
    auto encoded = raster::encode_g4im(image);
    if (!encoded)
        return Result<PreparedArtifact>::failure(encoded.error());
    auto buffer = make_buffer(encoded.value(), context.accounting);
    if (!buffer)
        return Result<PreparedArtifact>::failure(buffer.error());
    auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
    if (!blob)
        return Result<PreparedArtifact>::failure(blob.error());
    G2dTilesResult shadow_result{tiles_operation.output.path, image.width, image.height};
    if (tiles_operation.project_pixels_sha1)
        shadow_result.pixels_sha1 =
            codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(image.pixels)));
    OperationResult tiles_result{std::move(shadow_result)};
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job,
                         std::move(context.depends),
                         {PreparedOutput{tiles_operation.output.path, std::move(blob).value()}},
                         std::move(tiles_result)});
}

static Result<std::monostate> append_g2d_tiles_run(std::span<const std::byte> run,
                                                   const G2dTilesAppend* append,
                                                   std::size_t tile_bytes,
                                                   std::uint32_t extended_depth,
                                                   std::vector<std::byte>& extended_tiles) {
    std::size_t count = run.size();
    if (append != nullptr && append->byte_limit) {
        if (*append->byte_limit > count || *append->byte_limit % tile_bytes != 0U)
            return Result<std::monostate>::failure(
                invalid("G2D tiles append byte limit is out of range"));
        count = *append->byte_limit;
    }
    if (count % tile_bytes != 0U)
        return Result<std::monostate>::failure(invalid("G2D tiles append is not tile-aligned"));
    if (append != nullptr && !append->nibble_map.empty()) {
        if (extended_depth != 3U)
            return Result<std::monostate>::failure(
                invalid("G2D tiles append nibble map needs a 4bpp tile set"));
        for (std::size_t index = 0; index < count; ++index) {
            const auto byte = std::to_integer<unsigned>(run[index]);
            const auto mapped =
                append->nibble_map[(byte >> 4U) & 15U] * 16U + append->nibble_map[byte & 15U];
            extended_tiles.push_back(static_cast<std::byte>(mapped));
        }
    } else {
        extended_tiles.insert(extended_tiles.end(), run.begin(),
                              run.begin() + static_cast<std::ptrdiff_t>(count));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> build_g2d_tiles_extended_tiles(
    const G2dTilesOperation& tiles_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character, bool has_appends,
    std::vector<std::byte>& extended_tiles, std::uint32_t& extended_depth) {
    if (has_appends) {
        auto decoded_main = nitro::g2d::decode_ncgr(character.value()->bytes());
        if (!decoded_main)
            return Result<std::monostate>::failure(decoded_main.error());
        extended_depth = decoded_main.value().depth;
        const std::size_t tile_bytes = extended_depth == 3U ? 32U : 64U;
        extended_tiles.assign(decoded_main.value().tiles.begin(), decoded_main.value().tiles.end());
        for (const G2dTilesAppend& append : tiles_operation.appends) {
            auto resolved =
                resolve_raster_source(append.source, context.source_owner, context.accounting);
            if (!resolved)
                return Result<std::monostate>::failure(resolved.error());
            if (append.character_form) {
                auto decoded_append = nitro::g2d::decode_ncgr(resolved.value()->bytes());
                if (!decoded_append)
                    return Result<std::monostate>::failure(decoded_append.error());
                if (decoded_append.value().depth != extended_depth)
                    return Result<std::monostate>::failure(
                        invalid("G2D tiles append character depth does not match"));
                auto appended = append_g2d_tiles_run(decoded_append.value().tiles, &append,
                                                     tile_bytes, extended_depth, extended_tiles);
                if (!appended)
                    return Result<std::monostate>::failure(appended.error());
            } else {
                auto appended = append_g2d_tiles_run(resolved.value()->bytes(), &append, tile_bytes,
                                                     extended_depth, extended_tiles);
                if (!appended)
                    return Result<std::monostate>::failure(appended.error());
            }
            if (extended_tiles.size() > 1048576U)
                return Result<std::monostate>::failure(
                    invalid("G2D tiles appends exceed the tile budget"));
        }
        if (tiles_operation.append_fill) {
            const G2dTilesFill& fill = *tiles_operation.append_fill;
            if (fill.bytes % tile_bytes != 0U)
                return Result<std::monostate>::failure(
                    invalid("G2D tiles fill is not tile-aligned"));
            extended_tiles.insert(extended_tiles.end(), fill.bytes,
                                  static_cast<std::byte>(fill.byte));
            if (extended_tiles.size() > 1048576U)
                return Result<std::monostate>::failure(
                    invalid("G2D tiles appends exceed the tile budget"));
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> apply_g2d_tiles_all_tiles(
    const G2dTilesOperation& tiles_operation, const Result<storage::ImmutableBuffer>& character,
    bool has_appends, const std::vector<std::byte>& extended_tiles, std::uint32_t extended_depth,
    std::uint32_t& tiles_width, std::uint32_t& tiles_height,
    std::vector<g2d::TilePlacement>& placements) {
    if (tiles_operation.all_tiles) {
        std::size_t tile_count = 0;
        if (!has_appends) {
            auto decoded_character = nitro::g2d::decode_ncgr(character.value()->bytes());
            if (!decoded_character)
                return Result<std::monostate>::failure(decoded_character.error());
            const std::size_t tile_bytes = decoded_character.value().depth == 3U ? 32U : 64U;
            tile_count = decoded_character.value().tiles.size() / tile_bytes;
        } else {
            const std::size_t tile_bytes = extended_depth == 3U ? 32U : 64U;
            tile_count = extended_tiles.size() / tile_bytes;
        }
        if (tile_count == 0U || tile_count > 512U)
            return Result<std::monostate>::failure(
                invalid("G2D all-tiles character set is out of range"));
        tiles_width = static_cast<std::uint32_t>(tile_count);
        tiles_height = 1U;
        placements.reserve(tile_count);
        for (std::size_t index = 0; index < tile_count; ++index)
            placements.push_back(g2d::TilePlacement{static_cast<std::uint32_t>(index),
                                                    static_cast<std::uint32_t>(index),
                                                    0U,
                                                    tiles_operation.palette_bank,
                                                    false,
                                                    false,
                                                    {}});
    }
    return Result<std::monostate>::success();
}

// The OBJ palette bank each tile renders under: the bank of the cell
// objects that reference it. A tile shared by objects of different banks
// has no single source-index bank and fails.
static Result<std::vector<std::uint8_t>>
g2d_tiles_object_banks(const G2dTilesOperation& tiles_operation,
                       const OperationExecutionContext& context, std::size_t total_tiles) {
    std::vector<std::uint8_t> banks(total_tiles, 0U);
    if (!tiles_operation.bank_cells)
        return Result<std::vector<std::uint8_t>>::success(std::move(banks));
    auto cell_bytes = resolve_raster_source(*tiles_operation.bank_cells, context.source_owner,
                                            context.accounting);
    if (!cell_bytes)
        return Result<std::vector<std::uint8_t>>::failure(cell_bytes.error());
    auto bank = g2d::decode_cell_bank(cell_bytes.value()->bytes());
    if (!bank)
        return Result<std::vector<std::uint8_t>>::failure(bank.error());
    std::vector<bool> assigned(total_tiles, false);
    for (const g2d::Cell& cell : bank.value().cells) {
        for (const g2d::CellObject& object : cell.objects) {
            if (object.disabled)
                continue;
            if (object.width % 8U != 0U || object.height % 8U != 0U)
                return Result<std::vector<std::uint8_t>>::failure(
                    invalid("G2D tiles cell object does not use complete tiles"));
            const std::size_t first = object.tile;
            const std::size_t count = static_cast<std::size_t>(object.width / 8U) *
                                      static_cast<std::size_t>(object.height / 8U);
            for (std::size_t tile = first; tile < first + count && tile < total_tiles; ++tile) {
                if (assigned[tile] && banks[tile] != object.palette)
                    return Result<std::vector<std::uint8_t>>::failure(
                        invalid("G2D tiles cell objects reuse a tile across palette banks"));
                assigned[tile] = true;
                banks[tile] = object.palette;
            }
        }
    }
    return Result<std::vector<std::uint8_t>>::success(std::move(banks));
}

static Result<std::monostate> build_g2d_tiles_per_tile_sidecar(
    const G2dTilesOperation& tiles_operation, const OperationExecutionContext& context,
    const Result<nitro::g2d::NcgrCharacter>& decoded_character,
    const Result<raster::Image>& color_image, bool has_appends,
    const std::vector<std::byte>& extended_tiles, std::uint32_t extended_depth,
    const std::vector<g2d::PaletteColor>& identity_colors, std::uint32_t tiles_width,
    std::uint32_t tiles_height, std::string& raw) {
    const std::size_t total_tiles = static_cast<std::size_t>(tiles_width) * tiles_height;
    auto tile_banks = g2d_tiles_object_banks(tiles_operation, context, total_tiles);
    if (!tile_banks)
        return Result<std::monostate>::failure(tile_banks.error());
    raw.reserve(total_tiles * 256U);
    const std::span<const std::byte> source_tiles =
        has_appends ? std::span<const std::byte>(extended_tiles) : decoded_character.value().tiles;
    const std::uint32_t source_depth =
        has_appends ? extended_depth : decoded_character.value().depth;
    for (std::size_t tile = 0; tile < total_tiles; ++tile) {
        const std::vector<g2d::TilePlacement> single = {g2d::TilePlacement{
            static_cast<std::uint32_t>(tile), 0U, 0U, tile_banks.value()[tile], false, false, {}}};
        auto identity_image = g2d::render_tile_arrangement_image(source_tiles, source_depth,
                                                                 identity_colors, 1U, 1U, single);
        if (!identity_image)
            return Result<std::monostate>::failure(identity_image.error());
        const raster::Image& tile_pixels = identity_image.value();
        if (tile_pixels.width != 8U || tile_pixels.height != 8U)
            return Result<std::monostate>::failure(
                invalid("G2D tiles source-index raster does not match its color raster"));
        const std::size_t origin_x = (tile % tiles_width) * 8U;
        const std::size_t origin_y = (tile / tiles_width) * 8U;
        for (std::size_t py = 0; py < 8U; ++py) {
            for (std::size_t px = 0; px < 8U; ++px) {
                const std::size_t at = (py * 8U + px) * 4U;
                const auto red = tile_pixels.pixels[at];
                const auto green = tile_pixels.pixels[at + 1U];
                const auto blue = tile_pixels.pixels[at + 2U];
                const auto alpha = tile_pixels.pixels[at + 3U];
                const std::size_t color_at =
                    ((origin_y + py) * color_image.value().width + origin_x + px) * 4U;
                if (green != 0U || blue != 0U || alpha != color_image.value().pixels[color_at + 3U])
                    return Result<std::monostate>::failure(
                        invalid("G2D tiles source-index map does not preserve "
                                "pixel coverage"));
                raw.push_back(static_cast<char>(alpha == 0U ? 0U : red));
                raw.push_back('\0');
                raw.push_back('\0');
                raw.push_back(static_cast<char>(alpha));
            }
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> build_g2d_tiles_source_index_sidecar(
    const G2dTilesOperation& tiles_operation, const OperationExecutionContext& context,
    const Result<nitro::g2d::NcgrCharacter>& decoded_character,
    const Result<g2d::DecodedPalette>& decoded_palette, const Result<raster::Image>& color_image,
    bool has_appends, const std::vector<std::byte>& extended_tiles, std::uint32_t extended_depth,
    std::uint32_t tiles_width, std::uint32_t tiles_height,
    const std::vector<g2d::TilePlacement>& placements, G2dTilesResult& shaped,
    std::vector<PreparedOutput>& shaped_outputs) {
    if (tiles_operation.source_index_output) {
        const auto palette_base = tiles_operation.source_index_palette_base;
        if (!palette_base)
            return Result<std::monostate>::failure(
                invalid("G2D tiles source-index palette base is missing"));
        const std::size_t color_count = decoded_palette.value().colors.size();
        if (*palette_base + color_count > 256U)
            return Result<std::monostate>::failure(
                invalid("G2D tiles source-index palette exceeds the identity plane"));
        std::vector<g2d::PaletteColor> identity_colors;
        identity_colors.reserve(color_count);
        for (std::size_t index = 0; index < color_count; ++index)
            identity_colors.push_back(
                g2d::PaletteColor{static_cast<std::uint8_t>(*palette_base + index), 0, 0, 255});
        std::string raw;
        if (tiles_operation.source_index_per_tile) {
            auto per_tile_result = build_g2d_tiles_per_tile_sidecar(
                tiles_operation, context, decoded_character, color_image, has_appends,
                extended_tiles, extended_depth, identity_colors, tiles_width, tiles_height, raw);
            if (!per_tile_result)
                return Result<std::monostate>::failure(per_tile_result.error());
        } else {
            auto identity_image =
                has_appends ? g2d::render_tile_arrangement_image(extended_tiles, extended_depth,
                                                                 identity_colors, tiles_width,
                                                                 tiles_height, placements)
                            : g2d::render_tile_arrangement_image(
                                  decoded_character.value().tiles, decoded_character.value().depth,
                                  identity_colors, tiles_width, tiles_height, placements);
            if (!identity_image)
                return Result<std::monostate>::failure(identity_image.error());
            const raster::Image& identity_pixels = identity_image.value();
            if (color_image.value().pixels.size() != identity_pixels.pixels.size() ||
                color_image.value().width != identity_pixels.width ||
                color_image.value().height != identity_pixels.height)
                return Result<std::monostate>::failure(
                    invalid("G2D tiles source-index raster does not match its color raster"));
            raw.assign(identity_pixels.pixels.size(), '\0');
            for (std::size_t offset = 0; offset < raw.size(); offset += 4U) {
                const auto red = identity_pixels.pixels[offset];
                const auto green = identity_pixels.pixels[offset + 1U];
                const auto blue = identity_pixels.pixels[offset + 2U];
                const auto alpha = identity_pixels.pixels[offset + 3U];
                if (green != 0U || blue != 0U || alpha != color_image.value().pixels[offset + 3U])
                    return Result<std::monostate>::failure(
                        invalid("G2D tiles source-index map does not preserve pixel coverage"));
                raw[offset] = static_cast<char>(alpha == 0U ? 0U : red);
                raw[offset + 3U] = static_cast<char>(alpha);
            }
        }
        auto sidecar_buffer = make_buffer(raw, context.accounting);
        if (!sidecar_buffer)
            return Result<std::monostate>::failure(sidecar_buffer.error());
        auto sidecar_blob =
            storage::StoredBlob::pack(std::move(sidecar_buffer).value(), context.accounting);
        if (!sidecar_blob)
            return Result<std::monostate>::failure(sidecar_blob.error());
        shaped.source_index_path = tiles_operation.source_index_output->path;
        shaped_outputs.push_back(PreparedOutput{tiles_operation.source_index_output->path,
                                                std::move(sidecar_blob).value()});
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> render_g2d_tiles_arrangement(
    const G2dTilesOperation& tiles_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, bool has_appends,
    const std::vector<std::byte>& extended_tiles, std::uint32_t extended_depth,
    std::uint32_t tiles_width, std::uint32_t tiles_height,
    const std::vector<g2d::TilePlacement>& placements, bool arrangement_form,
    storage::ImmutableBuffer& rendered_buffer, std::optional<G2dTilesResult>& shaped_result,
    std::vector<PreparedOutput>& shaped_outputs) {
    if (!arrangement_form) {
        auto rendered = g2d::render_tiles(character.value()->bytes(), palette.value()->bytes(),
                                          tiles_width, tiles_height, placements, context.accounting,
                                          tiles_operation.backdrop);
        if (!rendered)
            return Result<std::monostate>::failure(rendered.error());
        rendered_buffer = std::move(rendered).value();
    } else {
        auto decoded_character = nitro::g2d::decode_ncgr(character.value()->bytes());
        if (!decoded_character)
            return Result<std::monostate>::failure(decoded_character.error());
        auto decoded_palette = g2d::decode_palette_colors(palette.value()->bytes());
        if (!decoded_palette)
            return Result<std::monostate>::failure(decoded_palette.error());
        auto rendered = has_appends
                            ? g2d::render_tile_arrangement_image(
                                  extended_tiles, extended_depth, decoded_palette.value().colors,
                                  tiles_width, tiles_height, placements, tiles_operation.backdrop)
                            : g2d::render_tile_arrangement_image(
                                  decoded_character.value().tiles, decoded_character.value().depth,
                                  decoded_palette.value().colors, tiles_width, tiles_height,
                                  placements, tiles_operation.backdrop);
        if (!rendered)
            return Result<std::monostate>::failure(rendered.error());
        auto color_image = rendered;
        auto published = publish_image_buffer(color_image.value(), context.accounting);
        if (!published)
            return Result<std::monostate>::failure(published.error());
        rendered_buffer = std::move(published).value();
        G2dTilesResult shaped{tiles_operation.output.path, tiles_width * 8U, tiles_height * 8U};
        if (!color_image)
            return Result<std::monostate>::failure(color_image.error());
        if (tiles_operation.project_pixels_sha1)
            shaped.pixels_sha1 = codec::sha1_hex(
                std::as_bytes(std::span<const std::uint8_t>(color_image.value().pixels)));
        auto build_g2d_tiles_source_index_sidecar_result = build_g2d_tiles_source_index_sidecar(
            tiles_operation, context, decoded_character, decoded_palette, color_image, has_appends,
            extended_tiles, extended_depth, tiles_width, tiles_height, placements, shaped,
            shaped_outputs);
        if (!build_g2d_tiles_source_index_sidecar_result)
            return Result<std::monostate>::failure(
                build_g2d_tiles_source_index_sidecar_result.error());
        shaped_result = std::move(shaped);
    }
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_g2d_tiles(const G2dTilesOperation& tiles_operation,
                                           OperationExecutionContext context) {
    auto character =
        resolve_raster_source(tiles_operation.character, context.source_owner, context.accounting);
    auto palette =
        resolve_raster_source(tiles_operation.palette, context.source_owner, context.accounting);
    if (!character || !palette)
        return Result<PreparedArtifact>::failure(!character ? character.error() : palette.error());
    if (tiles_operation.shadow_unscan)
        return execute_g2d_tiles_shadow_unscan(tiles_operation, std::move(context), character,
                                               palette, *tiles_operation.shadow_unscan);
    std::uint32_t tiles_width = tiles_operation.width_tiles;
    std::uint32_t tiles_height = tiles_operation.height_tiles;
    std::vector<g2d::TilePlacement> placements;
    placements.reserve(tiles_operation.entries.size());
    std::vector<std::vector<g2d::TileValueRemap>> remap_storage;
    remap_storage.reserve(tiles_operation.entries.size());
    for (const G2dTileEntry& entry : tiles_operation.entries) {
        std::vector<g2d::TileValueRemap> remap;
        remap.reserve(entry.remap.size());
        for (const G2dTileRemap& mapping : entry.remap)
            remap.push_back(g2d::TileValueRemap{mapping.value, mapping.mapped});
        remap_storage.push_back(std::move(remap));
    }
    const bool has_appends =
        !tiles_operation.appends.empty() || tiles_operation.append_fill.has_value();
    std::vector<std::byte> extended_tiles;
    std::uint32_t extended_depth = 0;
    auto build_g2d_tiles_extended_tiles_result = build_g2d_tiles_extended_tiles(
        tiles_operation, context, character, has_appends, extended_tiles, extended_depth);
    if (!build_g2d_tiles_extended_tiles_result)
        return Result<PreparedArtifact>::failure(build_g2d_tiles_extended_tiles_result.error());
    auto apply_g2d_tiles_all_tiles_result =
        apply_g2d_tiles_all_tiles(tiles_operation, character, has_appends, extended_tiles,
                                  extended_depth, tiles_width, tiles_height, placements);
    if (!apply_g2d_tiles_all_tiles_result)
        return Result<PreparedArtifact>::failure(apply_g2d_tiles_all_tiles_result.error());
    for (std::size_t index = 0; index < tiles_operation.entries.size(); ++index) {
        const G2dTileEntry& entry = tiles_operation.entries[index];
        placements.push_back(g2d::TilePlacement{entry.source_index, entry.dest_x, entry.dest_y,
                                                entry.bank, entry.flip_h, entry.flip_v,
                                                remap_storage[index]});
    }
    const bool arrangement_form = tiles_operation.source_index_output.has_value() ||
                                  tiles_operation.project_pixels_sha1 || has_appends;
    storage::ImmutableBuffer rendered_buffer;
    std::optional<G2dTilesResult> shaped_result;
    std::vector<PreparedOutput> shaped_outputs;
    auto render_g2d_tiles_arrangement_result = render_g2d_tiles_arrangement(
        tiles_operation, context, character, palette, has_appends, extended_tiles, extended_depth,
        tiles_width, tiles_height, placements, arrangement_form, rendered_buffer, shaped_result,
        shaped_outputs);
    if (!render_g2d_tiles_arrangement_result)
        return Result<PreparedArtifact>::failure(render_g2d_tiles_arrangement_result.error());
    auto blob = storage::StoredBlob::pack(rendered_buffer, context.accounting);
    if (!blob)
        return Result<PreparedArtifact>::failure(blob.error());
    OperationResult tiles_result{
        shaped_result
            ? std::move(*shaped_result)
            : G2dTilesResult{tiles_operation.output.path, tiles_width * 8U, tiles_height * 8U}};
    std::vector<std::string> result_paths{tiles_operation.output.path};
    if (const auto* shaped = std::get_if<G2dTilesResult>(&tiles_result);
        shaped != nullptr && !shaped->source_index_path.empty())
        result_paths.push_back(shaped->source_index_path);
    std::vector<PreparedOutput> outputs;
    outputs.push_back(PreparedOutput{tiles_operation.output.path, std::move(blob).value()});
    for (PreparedOutput& output : shaped_outputs)
        outputs.push_back(std::move(output));
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(tiles_result)});
}

static Result<std::monostate>
source_index_identity_plane(const raster::Image& identity_image, std::uint32_t palette_base,
                            std::vector<std::uint8_t>& identity_plane) {
    identity_plane.clear();
    identity_plane.reserve(identity_image.pixels.size());
    for (std::size_t pixel = 0; pixel < identity_image.pixels.size(); pixel += 4U) {
        const std::uint8_t red = identity_image.pixels[pixel];
        const std::uint8_t green = identity_image.pixels[pixel + 1U];
        const std::uint8_t blue = identity_image.pixels[pixel + 2U];
        const std::uint8_t alpha = identity_image.pixels[pixel + 3U];
        if (alpha == 0U) {
            identity_plane.insert(identity_plane.end(), {0U, 0U, 0U, 0U});
        } else if (alpha != 255U || green != 0U || blue != 0U || red < palette_base) {
            return Result<std::monostate>::failure(
                invalid("G2D animation source-index slot is unmapped"));
        } else {
            identity_plane.insert(identity_plane.end(), {red, 0U, 0U, 255U});
        }
    }
    return Result<std::monostate>::success();
}

Result<std::vector<std::uint8_t>> static source_index_variant(
    const std::vector<std::uint8_t>& identity_plane, std::uint32_t palette_base,
    std::uint32_t first_slot) {
    std::vector<std::uint8_t> variant;
    variant.reserve(identity_plane.size());
    for (std::size_t pixel = 0; pixel < identity_plane.size(); pixel += 4U) {
        if (identity_plane[pixel + 3U] == 255U) {
            const std::uint32_t slot =
                static_cast<std::uint32_t>(identity_plane[pixel]) - palette_base;
            const std::uint64_t mapped = static_cast<std::uint64_t>(slot) + first_slot;
            if (mapped > 223U)
                return Result<std::vector<std::uint8_t>>::failure(
                    invalid("G2D animation source-index slot exceeds the upload"));
            variant.insert(variant.end(), {static_cast<std::uint8_t>(mapped), 0U, 0U, 255U});
        } else {
            variant.insert(variant.end(), {identity_plane[pixel], identity_plane[pixel + 1U],
                                           identity_plane[pixel + 2U], 0U});
        }
    }
    return Result<std::vector<std::uint8_t>>::success(std::move(variant));
}

static Result<std::monostate>
build_g2d_animation_identity_remap(const G2dAnimationOperation& animation_operation,
                                   const Result<storage::ImmutableBuffer>& palette,
                                   std::vector<g2d::PaletteEntryOverride>& identity_entries,
                                   std::optional<g2d::PaletteRemap>& identity_remap) {
    if (animation_operation.source_index) {
        auto decoded_palette = g2d::decode_palette_colors(palette.value()->bytes());
        if (!decoded_palette)
            return Result<std::monostate>::failure(decoded_palette.error());
        if (animation_operation.source_index->palette_base + decoded_palette.value().colors.size() >
            256U)
            return Result<std::monostate>::failure(
                invalid("G2D animation source-index palette exceeds the identity plane"));
        identity_entries.reserve(decoded_palette.value().colors.size());
        for (std::size_t entry = 0; entry < decoded_palette.value().colors.size(); ++entry) {
            identity_entries.push_back(g2d::PaletteEntryOverride{
                static_cast<std::uint32_t>(entry),
                g2d::PaletteColor{static_cast<std::uint8_t>(
                                      animation_operation.source_index->palette_base + entry),
                                  0U, 0U, 255U}});
        }
        g2d::PaletteRemap remap{};
        remap.entries = identity_entries;
        identity_remap = remap;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> append_g2d_animation_sequence_source_indices(
    const G2dAnimationOperation& animation_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, std::size_t frame_id, std::size_t sequence_index,
    const std::optional<std::uint8_t>& override_bank,
    const std::optional<g2d::PaletteRemap>& identity_remap, const raster::Image& dimensions,
    bool empty_cell, G2dAnimationFrameResult& frame_result, std::vector<PreparedOutput>& outputs) {
    if (animation_operation.source_index) {
        const auto& source_index = *animation_operation.source_index;
        frame_result.pixels_sha1 =
            codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(dimensions.pixels)));
        std::vector<std::uint8_t> identity_plane{0U, 0U, 0U, 0U};
        if (!empty_cell) {
            auto rendered_identity = g2d::render_animation_frame_image(
                character.value()->bytes(), palette.value()->bytes(), bank.value(), sequence,
                frame_id, override_bank, animation_operation.mapping, identity_remap);
            if (!rendered_identity)
                return Result<std::monostate>::failure(rendered_identity.error());
            const raster::Image& identity_image = rendered_identity.value().sprite.image;
            if (identity_image.width != dimensions.width ||
                identity_image.height != dimensions.height)
                return Result<std::monostate>::failure(
                    invalid("G2D animation source-index raster disagrees"));
            if (auto plane = source_index_identity_plane(identity_image, source_index.palette_base,
                                                         identity_plane);
                !plane)
                return Result<std::monostate>::failure(plane.error());
        }
        for (const std::uint32_t first_slot : source_index.first_slots) {
            auto variant_result =
                source_index_variant(identity_plane, source_index.palette_base, first_slot);
            if (!variant_result)
                return Result<std::monostate>::failure(variant_result.error());
            std::vector<std::uint8_t>& variant = variant_result.value();
            const std::string variant_path = source_index.directory +
                                             std::to_string(sequence_index) + "-frame-" +
                                             std::to_string(frame_id) + "-slot-" +
                                             std::to_string(first_slot) + source_index.suffix;
            if (!valid_generated_file_path(variant_path))
                return Result<std::monostate>::failure(
                    invalid("G2D animation source-index path is invalid"));
            const std::string variant_bytes(
                static_cast<const char*>(static_cast<const void*>(variant.data())), variant.size());
            auto variant_buffer = make_buffer(variant_bytes, context.accounting);
            if (!variant_buffer)
                return Result<std::monostate>::failure(variant_buffer.error());
            auto variant_blob =
                storage::StoredBlob::pack(std::move(variant_buffer).value(), context.accounting);
            if (!variant_blob)
                return Result<std::monostate>::failure(variant_blob.error());
            outputs.push_back(PreparedOutput{variant_path, std::move(variant_blob).value()});
            frame_result.source_indices.push_back(
                G2dAnimationSourceIndexResult{first_slot, variant_path});
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> render_g2d_animation_sequence_frame(
    const G2dAnimationOperation& animation_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, const g2d::AnimationFrame& frame, std::size_t frame_id,
    const std::optional<std::uint8_t>& override_bank,
    const std::optional<g2d::PaletteRemap>& dim_remap, storage::ImmutableBuffer& logical,
    raster::Image& dimensions, std::int32_t& origin_x, std::int32_t& origin_y, bool& empty_cell) {
    if (frame.cell >= bank.value().cells.size())
        return Result<std::monostate>::failure(invalid("G2D animation references an absent cell"));
    if (bank.value().cells[frame.cell].objects.empty()) {
        empty_cell = true;
        if (animation_operation.empty_cell != G2dEmptyCellPolicy::transparent_pixel)
            return Result<std::monostate>::failure(invalid("G2D cell is empty"));
        auto transparent = transparent_pixel(context.accounting);
        if (!transparent)
            return Result<std::monostate>::failure(transparent.error());
        logical = std::move(transparent).value();
        origin_x = frame.translate_x;
        origin_y = frame.translate_y;
    } else {
        auto rendered = g2d::render_animation_frame_image(
            character.value()->bytes(), palette.value()->bytes(), bank.value(), sequence, frame_id,
            override_bank, animation_operation.mapping, dim_remap);
        if (!rendered)
            return Result<std::monostate>::failure(rendered.error());
        origin_x = rendered.value().sprite.offset_x;
        origin_y = rendered.value().sprite.offset_y;
        dimensions = std::move(rendered).value().sprite.image;
        auto published = publish_image_buffer(dimensions, context.accounting);
        if (!published)
            return Result<std::monostate>::failure(published.error());
        logical = std::move(published).value();
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> execute_g2d_animation_one_sequence(
    const G2dAnimationOperation& animation_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, std::size_t sequence_index,
    const std::optional<g2d::PaletteRemap>& identity_remap,
    const std::optional<g2d::PaletteRemap>& dim_remap, std::vector<PreparedOutput>& outputs,
    std::map<std::string, std::string>& staged_by_content,
    G2dAnimationBankSequenceResult& sequence_result) {
    std::optional<std::uint8_t> override_bank =
        animation_operation.default_sequence_palette_override;
    for (const G2dAnimationSequencePalette& selection : animation_operation.sequence_palettes) {
        if (selection.sequence_id == sequence_index)
            override_bank = selection.palette_override;
    }
    sequence_result.sequence_id = static_cast<std::uint32_t>(sequence_index);
    sequence_result.play_mode = sequence.play_mode;
    sequence_result.loop_start_frame_idx = sequence.loop_start_frame_idx;
    for (std::size_t frame_id = 0; frame_id < sequence.frames.size(); ++frame_id) {
        const g2d::AnimationFrame& frame = sequence.frames[frame_id];
        storage::ImmutableBuffer logical;
        raster::Image dimensions{1U, 1U, {0U, 0U, 0U, 0U}};
        std::int32_t origin_x = 0;
        std::int32_t origin_y = 0;
        bool empty_cell = false;
        auto render_g2d_animation_sequence_frame_result = render_g2d_animation_sequence_frame(
            animation_operation, context, character, palette, bank, sequence, frame, frame_id,
            override_bank, dim_remap, logical, dimensions, origin_x, origin_y, empty_cell);
        if (!render_g2d_animation_sequence_frame_result)
            return Result<std::monostate>::failure(
                render_g2d_animation_sequence_frame_result.error());
        std::string path;
        if (animation_operation.frames_stem) {
            path = animation_operation.frames_output.directory;
            if (sequence_index == 0 && frame_id != 0)
                path += "-frame-" + std::to_string(frame_id);
            else if (sequence_index != 0)
                path += "-sequence-" + std::to_string(sequence_index) + "-frame-" +
                        std::to_string(frame_id);
            path += animation_operation.frames_output.suffix;
        } else {
            path = animation_operation.frames_output.directory +
                   zero_padded(static_cast<std::uint32_t>(sequence_index) +
                                   animation_operation.frames_sequence_id_base,
                               animation_operation.frames_sequence_min_digits) +
                   animation_operation.frames_sequence_separator +
                   zero_padded(static_cast<std::uint32_t>(frame_id) +
                                   animation_operation.frames_output.id_base,
                               animation_operation.frames_output.min_digits) +
                   animation_operation.frames_output.suffix;
        }
        if (!valid_generated_file_path(path))
            return Result<std::monostate>::failure(invalid("G2D animation frame path is invalid"));
        G2dAnimationFrameResult frame_result{path,
                                             static_cast<std::uint32_t>(frame_id),
                                             dimensions.width,
                                             dimensions.height,
                                             origin_x,
                                             origin_y,
                                             frame.duration,
                                             empty_cell};
        frame_result.user_attr = frame.user_attr;
        bool publish_frame = true;
        if (animation_operation.frames_stem) {
            const std::string content_key =
                std::to_string(dimensions.width) + "x" + std::to_string(dimensions.height) + ":" +
                std::string(
                    static_cast<const char*>(static_cast<const void*>(logical->bytes().data())),
                    logical->bytes().size());
            const auto staged = staged_by_content.find(content_key);
            if (staged != staged_by_content.end()) {
                frame_result.path = staged->second;
                publish_frame = false;
            } else {
                staged_by_content.emplace(content_key, path);
            }
        }
        if (publish_frame) {
            auto blob = storage::StoredBlob::pack(logical, context.accounting);
            if (!blob)
                return Result<std::monostate>::failure(blob.error());
            outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        }
        if (animation_operation.project_pixels_sha1 && !animation_operation.source_index) {
            frame_result.pixels_sha1 =
                codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(dimensions.pixels)));
        }
        {
            auto append_g2d_animation_sequence_source_indices_result =
                append_g2d_animation_sequence_source_indices(
                    animation_operation, context, character, palette, bank, sequence, frame_id,
                    sequence_index, override_bank, identity_remap, dimensions, empty_cell,
                    frame_result, outputs);
            if (!append_g2d_animation_sequence_source_indices_result)
                return Result<std::monostate>::failure(
                    append_g2d_animation_sequence_source_indices_result.error());
        }
        sequence_result.frames.push_back(std::move(frame_result));
    }
    return Result<std::monostate>::success();
}

static Result<PreparedArtifact> execute_g2d_animation_all_sequences(
    const G2dAnimationOperation& animation_operation, OperationExecutionContext context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const Result<std::vector<g2d::AnimationSequence>>& sequences,
    const std::optional<g2d::PaletteRemap>& dim_remap) {
    std::vector<PreparedOutput> outputs;
    G2dAnimationBankResult bank_result;
    std::vector<g2d::PaletteEntryOverride> identity_entries;
    std::optional<g2d::PaletteRemap> identity_remap;
    auto build_g2d_animation_identity_remap_result = build_g2d_animation_identity_remap(
        animation_operation, palette, identity_entries, identity_remap);
    if (!build_g2d_animation_identity_remap_result)
        return Result<PreparedArtifact>::failure(build_g2d_animation_identity_remap_result.error());
    std::map<std::string, std::string> staged_by_content;
    for (std::size_t sequence_index = 0; sequence_index < sequences.value().size();
         ++sequence_index) {
        const g2d::AnimationSequence& sequence = sequences.value()[sequence_index];
        G2dAnimationBankSequenceResult sequence_result;
        auto execute_g2d_animation_one_sequence_result = execute_g2d_animation_one_sequence(
            animation_operation, context, character, palette, bank, sequence, sequence_index,
            identity_remap, dim_remap, outputs, staged_by_content, sequence_result);
        if (!execute_g2d_animation_one_sequence_result)
            return Result<PreparedArtifact>::failure(
                execute_g2d_animation_one_sequence_result.error());
        bank_result.sequences.push_back(std::move(sequence_result));
    }
    OperationResult result{std::move(bank_result)};
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

static Result<PreparedArtifact> execute_g2d_animation_union(
    const G2dAnimationOperation& animation_operation, OperationExecutionContext context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, const std::vector<std::uint32_t>& selected,
    const std::optional<g2d::PaletteRemap>& dim_remap) {
    std::vector<std::size_t> union_frame_ids;
    union_frame_ids.reserve(selected.size());
    for (const std::uint32_t frame_id : selected)
        union_frame_ids.push_back(frame_id);
    auto union_rendered = g2d::render_animation_sequence_union_image(
        character.value()->bytes(), palette.value()->bytes(), bank.value(), sequence,
        union_frame_ids, animation_operation.palette_override, animation_operation.mapping,
        dim_remap);
    if (!union_rendered)
        return Result<PreparedArtifact>::failure(union_rendered.error());
    std::vector<PreparedOutput> outputs;
    G2dAnimationResult animation_result;
    animation_result.play_mode = sequence.play_mode;
    animation_result.loop_start_frame_idx = sequence.loop_start_frame_idx;
    for (std::size_t index = 0; index < selected.size(); ++index) {
        const std::uint32_t frame_id = selected[index];
        const g2d::AnimationFrame& frame = sequence.frames[frame_id];
        const g2d::UnionRenderedFrameImage& rendered_frame = union_rendered.value()[index];
        const raster::Image& dimensions = rendered_frame.image;
        const std::string path =
            !animation_operation.frames_output.file.empty()
                ? animation_operation.frames_output.file
                : animation_operation.frames_output.directory +
                      zero_padded(frame_id + animation_operation.frames_output.id_base,
                                  animation_operation.frames_output.min_digits) +
                      animation_operation.frames_output.suffix;
        if (!valid_generated_file_path(path))
            return Result<PreparedArtifact>::failure(
                invalid("G2D animation frame path is invalid"));
        auto published_frame = publish_image_buffer(rendered_frame.image, context.accounting);
        if (!published_frame)
            return Result<PreparedArtifact>::failure(published_frame.error());
        auto blob = storage::StoredBlob::pack(published_frame.value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        G2dAnimationFrameResult frame_result{path,
                                             frame_id,
                                             dimensions.width,
                                             dimensions.height,
                                             rendered_frame.origin_x,
                                             rendered_frame.origin_y,
                                             frame.duration,
                                             false};
        frame_result.user_attr = frame.user_attr;
        if (animation_operation.project_pixels_sha1)
            frame_result.pixels_sha1 =
                codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(dimensions.pixels)));
        animation_result.frames.push_back(std::move(frame_result));
    }
    OperationResult result{std::move(animation_result)};
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

static Result<std::monostate>
build_g2d_animation_mask_window_remap(const G2dAnimationOperation& animation_operation,
                                      const Result<storage::ImmutableBuffer>& palette,
                                      std::optional<g2d::PaletteRemap>& mask_window_remap) {
    std::vector<g2d::PaletteEntryOverride> mask_window_entries;
    if (animation_operation.mask_slot_count != 0U) {
        auto decoded_palette = g2d::decode_palette_colors(palette.value()->bytes());
        if (!decoded_palette)
            return Result<std::monostate>::failure(decoded_palette.error());
        auto& entries = mask_window_entries;
        entries.reserve(decoded_palette.value().colors.size());
        for (std::size_t entry = 0; entry < decoded_palette.value().colors.size(); ++entry) {
            const bool inside =
                entry >= animation_operation.mask_slot_offset &&
                entry - animation_operation.mask_slot_offset < animation_operation.mask_slot_count;
            entries.push_back(
                g2d::PaletteEntryOverride{static_cast<std::uint32_t>(entry),
                                          inside ? g2d::PaletteColor{255U, 255U, 255U, 255U}
                                                 : g2d::PaletteColor{0U, 0U, 0U, 0U}});
        }
        g2d::PaletteRemap remap{};
        remap.entries = mask_window_entries;
        mask_window_remap = remap;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
build_g2d_animation_marker_entries(const G2dAnimationOperation& animation_operation,
                                   const Result<storage::ImmutableBuffer>& palette,
                                   std::vector<g2d::PaletteEntryOverride>& marker_entries) {
    if (animation_operation.mask_entry) {
        auto decoded_palette = g2d::decode_palette_colors(palette.value()->bytes());
        if (!decoded_palette)
            return Result<std::monostate>::failure(decoded_palette.error());
        if (*animation_operation.mask_entry >= decoded_palette.value().colors.size())
            return Result<std::monostate>::failure(
                invalid("G2D animation mask entry leaves its palette"));
        for (std::size_t entry = 0; entry < decoded_palette.value().colors.size(); ++entry) {
            const bool marked = entry == *animation_operation.mask_entry;
            marker_entries.push_back(
                g2d::PaletteEntryOverride{static_cast<std::uint32_t>(entry),
                                          marked ? g2d::PaletteColor{255U, 255U, 255U, 255U}
                                                 : g2d::PaletteColor{0U, 0U, 0U, 255U}});
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> append_g2d_animation_frame_source_indices(
    const G2dAnimationOperation& animation_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, std::uint32_t frame_id,
    const std::optional<g2d::PaletteRemap>& identity_remap, const raster::Image& dimensions,
    bool empty_cell, G2dAnimationFrameResult& frame_result, std::vector<PreparedOutput>& outputs) {
    if (animation_operation.source_index) {
        const auto& source_index = *animation_operation.source_index;
        frame_result.pixels_sha1 =
            codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(dimensions.pixels)));
        std::vector<std::uint8_t> identity_plane{0U, 0U, 0U, 0U};
        if (!empty_cell) {
            auto rendered_identity = g2d::render_animation_frame_image(
                character.value()->bytes(), palette.value()->bytes(), bank.value(), sequence,
                frame_id, animation_operation.palette_override, animation_operation.mapping,
                identity_remap);
            if (!rendered_identity)
                return Result<std::monostate>::failure(rendered_identity.error());
            const raster::Image& identity_image = rendered_identity.value().sprite.image;
            if (identity_image.width != dimensions.width ||
                identity_image.height != dimensions.height)
                return Result<std::monostate>::failure(
                    invalid("G2D animation source-index raster disagrees"));
            if (auto plane = source_index_identity_plane(identity_image, source_index.palette_base,
                                                         identity_plane);
                !plane)
                return Result<std::monostate>::failure(plane.error());
        }
        for (const std::uint32_t first_slot : source_index.first_slots) {
            auto variant_result =
                source_index_variant(identity_plane, source_index.palette_base, first_slot);
            if (!variant_result)
                return Result<std::monostate>::failure(variant_result.error());
            std::vector<std::uint8_t>& variant = variant_result.value();
            const std::string variant_path = source_index.directory + std::to_string(frame_id) +
                                             "-slot-" + std::to_string(first_slot) +
                                             source_index.suffix;
            if (!valid_generated_file_path(variant_path))
                return Result<std::monostate>::failure(
                    invalid("G2D animation source-index path is invalid"));
            const std::string variant_bytes(
                static_cast<const char*>(static_cast<const void*>(variant.data())), variant.size());
            auto variant_buffer = make_buffer(variant_bytes, context.accounting);
            if (!variant_buffer)
                return Result<std::monostate>::failure(variant_buffer.error());
            auto variant_blob =
                storage::StoredBlob::pack(std::move(variant_buffer).value(), context.accounting);
            if (!variant_blob)
                return Result<std::monostate>::failure(variant_blob.error());
            outputs.push_back(PreparedOutput{variant_path, std::move(variant_blob).value()});
            frame_result.source_indices.push_back(
                G2dAnimationSourceIndexResult{first_slot, variant_path});
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> append_g2d_animation_mask_frame(
    const G2dAnimationOperation& animation_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, std::uint32_t frame_id,
    const std::optional<g2d::PaletteRemap>& mask_window_remap, const raster::Image& dimensions,
    bool empty_cell, G2dAnimationFrameResult& frame_result, std::vector<PreparedOutput>& outputs) {
    if (animation_operation.mask_frames_output) {
        const auto& mask_binding = *animation_operation.mask_frames_output;
        const std::string mask_path =
            mask_binding.directory +
            zero_padded(frame_id + mask_binding.id_base, mask_binding.min_digits) +
            mask_binding.suffix;
        if (!valid_generated_file_path(mask_path))
            return Result<std::monostate>::failure(invalid("G2D animation mask path is invalid"));
        raster::Image mask_image{dimensions.width, dimensions.height, {}};
        if (empty_cell) {
            mask_image.pixels.assign(static_cast<std::size_t>(mask_image.width) *
                                         static_cast<std::size_t>(mask_image.height) * 4U,
                                     0U);
        } else {
            if (!mask_window_remap)
                return Result<std::monostate>::failure(
                    invalid("G2D animation mask window is missing"));
            auto mask_rendered = g2d::render_animation_frame_image(
                character.value()->bytes(), palette.value()->bytes(), bank.value(), sequence,
                frame_id, animation_operation.palette_override, animation_operation.mapping,
                *mask_window_remap);
            if (!mask_rendered)
                return Result<std::monostate>::failure(mask_rendered.error());
            const raster::Image& mask_decoded = mask_rendered.value().sprite.image;
            if (mask_decoded.width != mask_image.width || mask_decoded.height != mask_image.height)
                return Result<std::monostate>::failure(
                    invalid("G2D animation mask raster disagrees"));
            mask_image.pixels.reserve(mask_decoded.pixels.size());
            for (std::size_t pixel = 0; pixel + 3U < mask_decoded.pixels.size(); pixel += 4U) {
                if (mask_decoded.pixels[pixel + 3U] != 0U)
                    mask_image.pixels.insert(mask_image.pixels.end(), {255U, 255U, 255U, 255U});
                else
                    mask_image.pixels.insert(mask_image.pixels.end(), {0U, 0U, 0U, 0U});
            }
        }
        auto mask_encoded = raster::encode_g4im(mask_image);
        if (!mask_encoded)
            return Result<std::monostate>::failure(mask_encoded.error());
        auto mask_buffer = make_buffer(mask_encoded.value(), context.accounting);
        if (!mask_buffer)
            return Result<std::monostate>::failure(mask_buffer.error());
        auto mask_blob = storage::StoredBlob::pack(mask_buffer.value(), context.accounting);
        if (!mask_blob)
            return Result<std::monostate>::failure(mask_blob.error());
        outputs.push_back(PreparedOutput{mask_path, std::move(mask_blob).value()});
        frame_result.mask_path = mask_path;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> publish_g2d_animation_frame(
    const G2dAnimationOperation& animation_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, std::uint32_t frame_id,
    const storage::ImmutableBuffer& logical, const raster::Image& dimensions, bool empty_cell,
    const std::vector<g2d::PaletteEntryOverride>& marker_entries, const std::string& path,
    std::string& frame_path, std::vector<raster::Image>& atlas_images,
    std::vector<raster::Image>& mask_images, std::vector<PreparedOutput>& outputs,
    std::map<std::string, storage::ImmutableBuffer>& sha1_published) {
    frame_path = path;
    if (animation_operation.atlas_output) {
        frame_path = animation_operation.atlas_output->path;
        atlas_images.push_back(dimensions);
        if (animation_operation.mask_atlas_output) {
            if (empty_cell) {
                mask_images.push_back(raster::Image{1U, 1U, {0U, 0U, 0U, 0U}});
            } else {
                g2d::PaletteRemap marker_remap{};
                marker_remap.entries = marker_entries;
                auto masked = g2d::render_animation_frame_image(
                    character.value()->bytes(), palette.value()->bytes(), bank.value(), sequence,
                    frame_id, animation_operation.palette_override, animation_operation.mapping,
                    marker_remap);
                if (!masked)
                    return Result<std::monostate>::failure(masked.error());
                if (masked.value().sprite.image.width != dimensions.width ||
                    masked.value().sprite.image.height != dimensions.height)
                    return Result<std::monostate>::failure(
                        invalid("G2D animation mask raster disagrees"));
                raster::Image mask_image = std::move(masked).value().sprite.image;
                for (std::size_t at = 0; at + 3U < mask_image.pixels.size(); at += 4U) {
                    const bool white =
                        mask_image.pixels[at] == 255U && mask_image.pixels[at + 1U] == 255U &&
                        mask_image.pixels[at + 2U] == 255U && mask_image.pixels[at + 3U] == 255U;
                    if (!white) {
                        mask_image.pixels[at] = 0U;
                        mask_image.pixels[at + 1U] = 0U;
                        mask_image.pixels[at + 2U] = 0U;
                        mask_image.pixels[at + 3U] = 0U;
                    }
                }
                mask_images.push_back(std::move(mask_image));
            }
        }
    } else if (animation_operation.sha1_frames_output || animation_operation.pixels_frames_output) {
        const auto published = sha1_published.find(path);
        if (published != sha1_published.end()) {
            if (published->second->bytes().size() != logical->bytes().size() ||
                !std::equal(published->second->bytes().begin(), published->second->bytes().end(),
                            logical->bytes().begin()))
                return Result<std::monostate>::failure(
                    invalid("G2D animation content-keyed path collision"));
        } else {
            auto blob = storage::StoredBlob::pack(logical, context.accounting);
            if (!blob)
                return Result<std::monostate>::failure(blob.error());
            sha1_published.emplace(path, logical);
            outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        }
    } else {
        auto blob = storage::StoredBlob::pack(logical, context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
g2d_animation_frame_path(const G2dAnimationOperation& animation_operation,
                         const storage::ImmutableBuffer& logical, const raster::Image& dimensions,
                         std::uint32_t frame_id, std::string& path) {
    if (animation_operation.sha1_frames_output) {
        path = animation_operation.sha1_frames_output->directory +
               codec::sha1_hex(logical->bytes()) + animation_operation.sha1_frames_output->suffix;
    } else if (animation_operation.pixels_frames_output) {
        path =
            pixels_file_path(*animation_operation.pixels_frames_output, dimensions.width,
                             dimensions.height, std::span<const std::uint8_t>(dimensions.pixels));
        if (!valid_pixels_file_path(path, *animation_operation.pixels_frames_output))
            return Result<std::monostate>::failure(invalid("G2D animation frame path is invalid"));
    } else if (animation_operation.atlas_output) {
        path = animation_operation.atlas_output->path;
    } else if (!animation_operation.frames_output.file.empty()) {
        path = animation_operation.frames_output.file;
    } else {
        path = animation_operation.frames_output.directory +
               zero_padded(frame_id + animation_operation.frames_output.id_base,
                           animation_operation.frames_output.min_digits) +
               animation_operation.frames_output.suffix;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> publish_g2d_animation_atlas(const OperationExecutionContext& context,
                                                          std::vector<PreparedOutput>& outputs,
                                                          const std::vector<raster::Image>& images,
                                                          const FileOutput& output) {
    auto packed = raster::pack(0U, images);
    if (!packed)
        return Result<std::monostate>::failure(packed.error());
    auto encoded = raster::encode_g4im(packed.value().image);
    if (!encoded)
        return Result<std::monostate>::failure(encoded.error());
    auto logical = make_buffer(encoded.value(), context.accounting);
    if (!logical)
        return Result<std::monostate>::failure(logical.error());
    auto blob = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!blob)
        return Result<std::monostate>::failure(blob.error());
    outputs.push_back(PreparedOutput{output.path, std::move(blob).value()});
    return Result<std::monostate>::success();
}

static Result<std::monostate> execute_g2d_animation_one_frame(
    const G2dAnimationOperation& animation_operation, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, std::uint32_t frame_id,
    const std::optional<g2d::PaletteRemap>& identity_remap,
    const std::optional<g2d::PaletteRemap>& mask_window_remap,
    const std::optional<g2d::PaletteRemap>& dim_remap,
    const std::vector<g2d::PaletteEntryOverride>& marker_entries,
    std::vector<raster::Image>& atlas_images, std::vector<raster::Image>& mask_images,
    std::vector<PreparedOutput>& outputs,
    std::map<std::string, storage::ImmutableBuffer>& sha1_published,
    G2dAnimationResult& animation_result) {
    if (frame_id >= sequence.frames.size())
        return Result<std::monostate>::failure(invalid("G2D animation frame id is out of range"));
    const g2d::AnimationFrame& frame = sequence.frames[frame_id];
    if (frame.cell >= bank.value().cells.size())
        return Result<std::monostate>::failure(invalid("G2D animation references an absent cell"));
    storage::ImmutableBuffer logical;
    raster::Image dimensions{1U, 1U, {0U, 0U, 0U, 0U}};
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    bool empty_cell = false;
    if (bank.value().cells[frame.cell].objects.empty()) {
        empty_cell = true;
        if (animation_operation.empty_cell == G2dEmptyCellPolicy::blank) {
            // Blank policy: the frame publishes nothing and the result
            // carries only its mark and duration (the chart contract).
            auto blank_frame =
                G2dAnimationFrameResult{"", frame_id, 0U, 0U, 0, 0, frame.duration, true};
            blank_frame.user_attr = frame.user_attr;
            animation_result.frames.push_back(std::move(blank_frame));
            return Result<std::monostate>::success();
        }
        if (animation_operation.empty_cell != G2dEmptyCellPolicy::transparent_pixel)
            return Result<std::monostate>::failure(invalid("G2D cell is empty"));
        auto transparent = transparent_pixel(context.accounting);
        if (!transparent)
            return Result<std::monostate>::failure(transparent.error());
        logical = std::move(transparent).value();
        origin_x = frame.translate_x;
        origin_y = frame.translate_y;
    } else {
        auto rendered = g2d::render_animation_frame_image(
            character.value()->bytes(), palette.value()->bytes(), bank.value(), sequence, frame_id,
            animation_operation.palette_override, animation_operation.mapping, dim_remap);
        if (!rendered)
            return Result<std::monostate>::failure(rendered.error());
        origin_x = rendered.value().sprite.offset_x;
        origin_y = rendered.value().sprite.offset_y;
        dimensions = std::move(rendered).value().sprite.image;
        auto published = publish_image_buffer(dimensions, context.accounting);
        if (!published)
            return Result<std::monostate>::failure(published.error());
        logical = std::move(published).value();
    }
    std::string path;
    auto g2d_animation_frame_path_result =
        g2d_animation_frame_path(animation_operation, logical, dimensions, frame_id, path);
    if (!g2d_animation_frame_path_result)
        return Result<std::monostate>::failure(g2d_animation_frame_path_result.error());
    if (!valid_generated_file_path(path))
        return Result<std::monostate>::failure(invalid("G2D animation frame path is invalid"));
    std::string frame_path;
    auto publish_g2d_animation_frame_result = publish_g2d_animation_frame(
        animation_operation, context, character, palette, bank, sequence, frame_id, logical,
        dimensions, empty_cell, marker_entries, path, frame_path, atlas_images, mask_images,
        outputs, sha1_published);
    if (!publish_g2d_animation_frame_result)
        return Result<std::monostate>::failure(publish_g2d_animation_frame_result.error());
    G2dAnimationFrameResult frame_result{frame_path, frame_id, dimensions.width, dimensions.height,
                                         origin_x,   origin_y, frame.duration,   empty_cell};
    frame_result.user_attr = frame.user_attr;
    auto append_g2d_animation_mask_frame_result = append_g2d_animation_mask_frame(
        animation_operation, context, character, palette, bank, sequence, frame_id,
        mask_window_remap, dimensions, empty_cell, frame_result, outputs);
    if (!append_g2d_animation_mask_frame_result)
        return Result<std::monostate>::failure(append_g2d_animation_mask_frame_result.error());
    if (animation_operation.project_pixels_sha1 && !animation_operation.source_index) {
        frame_result.pixels_sha1 =
            codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(dimensions.pixels)));
    }
    auto append_g2d_animation_frame_source_indices_result =
        append_g2d_animation_frame_source_indices(animation_operation, context, character, palette,
                                                  bank, sequence, frame_id, identity_remap,
                                                  dimensions, empty_cell, frame_result, outputs);
    if (!append_g2d_animation_frame_source_indices_result)
        return Result<std::monostate>::failure(
            append_g2d_animation_frame_source_indices_result.error());
    animation_result.frames.push_back(std::move(frame_result));
    return Result<std::monostate>::success();
}

static Result<PreparedArtifact> execute_g2d_animation_single(
    const G2dAnimationOperation& animation_operation, OperationExecutionContext context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<g2d::CellBank>& bank,
    const g2d::AnimationSequence& sequence, const std::vector<std::uint32_t>& selected,
    const std::optional<g2d::PaletteRemap>& dim_remap) {
    std::vector<g2d::PaletteEntryOverride> identity_entries;
    std::optional<g2d::PaletteRemap> identity_remap;
    auto build_g2d_animation_identity_remap_result = build_g2d_animation_identity_remap(
        animation_operation, palette, identity_entries, identity_remap);
    if (!build_g2d_animation_identity_remap_result)
        return Result<PreparedArtifact>::failure(build_g2d_animation_identity_remap_result.error());
    // Slot-window mask remap: palette slots inside the declared
    // window render opaque white, every other slot fully transparent,
    // so the mask render's alpha channel is exactly the window test on
    // the absolute palette slot (duplicate colors in other slots
    // never leak through).
    std::optional<g2d::PaletteRemap> mask_window_remap;
    auto build_g2d_animation_mask_window_remap_result =
        build_g2d_animation_mask_window_remap(animation_operation, palette, mask_window_remap);
    if (!build_g2d_animation_mask_window_remap_result)
        return Result<PreparedArtifact>::failure(
            build_g2d_animation_mask_window_remap_result.error());
    std::vector<g2d::PaletteEntryOverride> marker_entries;
    auto build_g2d_animation_marker_entries_result =
        build_g2d_animation_marker_entries(animation_operation, palette, marker_entries);
    if (!build_g2d_animation_marker_entries_result)
        return Result<PreparedArtifact>::failure(build_g2d_animation_marker_entries_result.error());
    std::vector<raster::Image> atlas_images;
    std::vector<raster::Image> mask_images;
    std::vector<PreparedOutput> outputs;
    std::map<std::string, storage::ImmutableBuffer> sha1_published;
    G2dAnimationResult animation_result;
    animation_result.play_mode = sequence.play_mode;
    animation_result.loop_start_frame_idx = sequence.loop_start_frame_idx;
    for (const std::uint32_t frame_id : selected) {
        auto execute_g2d_animation_one_frame_result = execute_g2d_animation_one_frame(
            animation_operation, context, character, palette, bank, sequence, frame_id,
            identity_remap, mask_window_remap, dim_remap, marker_entries, atlas_images, mask_images,
            outputs, sha1_published, animation_result);
        if (!execute_g2d_animation_one_frame_result)
            return Result<PreparedArtifact>::failure(
                execute_g2d_animation_one_frame_result.error());
    }
    if (animation_operation.atlas_output) {
        auto published = publish_g2d_animation_atlas(context, outputs, atlas_images,
                                                     *animation_operation.atlas_output);
        if (!published)
            return Result<PreparedArtifact>::failure(published.error());
    }
    if (animation_operation.mask_atlas_output) {
        auto published = publish_g2d_animation_atlas(context, outputs, mask_images,
                                                     *animation_operation.mask_atlas_output);
        if (!published)
            return Result<PreparedArtifact>::failure(published.error());
    }
    OperationResult result{std::move(animation_result)};
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    // Atlas form: every frame names the one atlas output (plus the
    // optional mask atlas), so the generic distinct-paths check does
    // not apply; validate the exact output set here instead.
    const auto& result_frames = std::get<G2dAnimationResult>(result).frames;
    const bool atlas_paths_valid =
        !animation_operation.atlas_output ||
        (!result_frames.empty() &&
         std::all_of(result_frames.begin(), result_frames.end(),
                     [&](const G2dAnimationFrameResult& frame) {
                         return frame.path == animation_operation.atlas_output->path;
                     }) &&
         paths.size() == (animation_operation.mask_atlas_output ? 2U : 1U) &&
         std::find(paths.begin(), paths.end(), animation_operation.atlas_output->path) !=
             paths.end() &&
         (!animation_operation.mask_atlas_output ||
          std::find(paths.begin(), paths.end(), animation_operation.mask_atlas_output->path) !=
              paths.end()));
    if (!atlas_paths_valid)
        return Result<PreparedArtifact>::failure(invalid("G2D animation output paths are invalid"));
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<Operation> decode_g2d_column_frames(const InputValue& sources, const InputValue& parameters,
                                           const InputValue& outputs) {
    if (!exact_fields(sources, {"character"}) ||
        !optional_fields(parameters, {"width", "height", "frameBytes", "frameCount", "shades"},
                         {"width", "height", "shades"}) ||
        !exact_fields(outputs, {"frames"}))
        return Result<Operation>::failure(invalid("G2D column frames inputs are invalid"));
    const InputValue& character_value = *field(sources.as_table(), "character");
    G2dColumnFramesOperation operation;
    const InputValue* kind_value = field(character_value.as_table(), "kind");
    const bool overlay_span = kind_value != nullptr && kind_value->is_string() &&
                              kind_value->as_string() == "overlay_span";
    if (overlay_span) {
        if (!optional_fields(character_value,
                             {"kind", "cpu", "overlayId", "address", "length",
                              "pointerTableAddress", "pointerIndex"},
                             {"kind", "cpu", "overlayId", "length"}))
            return Result<Operation>::failure(invalid("G2D column frames overlay span is invalid"));
        OverlaySpanSource span;
        const bool has_address = field(character_value.as_table(), "address") != nullptr;
        const bool has_pointer =
            field(character_value.as_table(), "pointerTableAddress") != nullptr;
        if (has_pointer == has_address)
            return Result<Operation>::failure(invalid("G2D column frames overlay span is invalid"));
        if (!input_string(field(character_value.as_table(), "cpu"), span.cpu) ||
            (span.cpu != "arm9" && span.cpu != "arm7") ||
            !input_u32(field(character_value.as_table(), "overlayId"), span.overlay_id) ||
            (has_address &&
             !input_u32(field(character_value.as_table(), "address"), span.address)) ||
            !input_u32(field(character_value.as_table(), "length"), span.length) ||
            span.length == 0U)
            return Result<Operation>::failure(invalid("G2D column frames overlay span is invalid"));
        if (const InputValue* table_value =
                field(character_value.as_table(), "pointerTableAddress")) {
            if (!input_u32(table_value, span.pointer_table_address.emplace()) ||
                field(character_value.as_table(), "pointerIndex") == nullptr ||
                !input_u32(field(character_value.as_table(), "pointerIndex"),
                           span.pointer_index.emplace()))
                return Result<Operation>::failure(
                    invalid("G2D column frames overlay span is invalid"));
            span.address = 0U;
        } else if (field(character_value.as_table(), "pointerIndex") != nullptr) {
            return Result<Operation>::failure(invalid("G2D column frames overlay span is invalid"));
        }
        operation.overlay_span = std::move(span);
    } else {
        auto character = decode_raster_source(character_value);
        if (!character)
            return Result<Operation>::failure(character.error());
        operation.character = std::move(character).value();
    }
    if (!input_u32(field(parameters.as_table(), "width"), operation.width) ||
        operation.width == 0U || operation.width > 4096U ||
        !input_u32(field(parameters.as_table(), "height"), operation.height) ||
        operation.height == 0U || operation.height % 8U != 0U || operation.height > 4096U)
        return Result<Operation>::failure(invalid("G2D column frames dimensions are invalid"));
    const std::uint32_t derived_frame_bytes = (operation.height / 8U) * operation.width * 2U;
    operation.frame_bytes = derived_frame_bytes;
    if (const InputValue* bytes_value = field(parameters.as_table(), "frameBytes")) {
        if (!input_u32(bytes_value, operation.frame_bytes) ||
            operation.frame_bytes != derived_frame_bytes)
            return Result<Operation>::failure(invalid("G2D column frames frame bytes are invalid"));
    }
    if (const InputValue* count_value = field(parameters.as_table(), "frameCount")) {
        if (!input_u32(count_value, operation.frame_count) || operation.frame_count == 0U ||
            operation.frame_count > 4096U)
            return Result<Operation>::failure(invalid("G2D column frames count is invalid"));
    }
    std::vector<const InputValue*> shade_values;
    if (!input_array(field(parameters.as_table(), "shades"), shade_values) ||
        shade_values.size() != 4U)
        return Result<Operation>::failure(invalid("G2D column frames shades are invalid"));
    for (std::size_t index = 0; index < shade_values.size(); ++index) {
        std::uint32_t shade = 0;
        if (!input_u32(shade_values[index], shade) || shade > 255U)
            return Result<Operation>::failure(invalid("G2D column frames shades are invalid"));
        operation.shades[index] = static_cast<std::uint8_t>(shade);
    }
    const InputValue& frames_binding = *field(outputs.as_table(), "frames");
    if (!optional_fields(frames_binding, {"kind", "directory", "suffix", "minDigits", "idBase"},
                         {"kind", "directory", "suffix", "minDigits"}))
        return Result<Operation>::failure(invalid("G2D column frames binding is invalid"));
    const InputValue* binding_kind = field(frames_binding.as_table(), "kind");
    std::uint32_t min_digits = 0;
    if (binding_kind == nullptr || !binding_kind->is_string() ||
        binding_kind->as_string() != "id" ||
        !input_string(field(frames_binding.as_table(), "directory"),
                      operation.frames_output.directory) ||
        !input_string(field(frames_binding.as_table(), "suffix"), operation.frames_output.suffix) ||
        !input_u32(field(frames_binding.as_table(), "minDigits"), min_digits) || min_digits > 10U ||
        !valid_generated_file_path(operation.frames_output.directory + "0" +
                                   operation.frames_output.suffix))
        return Result<Operation>::failure(invalid("G2D column frames binding is invalid"));
    operation.frames_output.min_digits = static_cast<std::uint8_t>(min_digits);
    if (const InputValue* base_value = field(frames_binding.as_table(), "idBase")) {
        if (!input_u32(base_value, operation.frames_output.id_base) ||
            operation.frames_output.id_base > 4096U)
            return Result<Operation>::failure(invalid("G2D column frames binding is invalid"));
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<PreparedArtifact> execute_g2d_animation(const G2dAnimationOperation& animation_operation,
                                               OperationExecutionContext context) {
    auto character = resolve_raster_source(animation_operation.character, context.source_owner,
                                           context.accounting);
    auto palette = resolve_raster_source(animation_operation.palette, context.source_owner,
                                         context.accounting);
    auto cells =
        resolve_raster_source(animation_operation.cells, context.source_owner, context.accounting);
    auto animation = resolve_raster_source(animation_operation.animation, context.source_owner,
                                           context.accounting);
    if (!character || !palette || !cells || !animation)
        return Result<PreparedArtifact>::failure(!character ? character.error()
                                                 : !palette ? palette.error()
                                                 : !cells   ? cells.error()
                                                            : animation.error());
    auto bank = g2d::decode_cell_bank(cells.value()->bytes());
    if (!bank)
        return Result<PreparedArtifact>::failure(bank.error());
    auto sequences = g2d::decode_animation_bank(animation.value()->bytes());
    if (!sequences)
        return Result<PreparedArtifact>::failure(sequences.error());
    std::optional<g2d::PaletteRemap> dim_remap;
    if (animation_operation.palette_dim) {
        dim_remap = g2d::PaletteRemap{{},
                                      {},
                                      {},
                                      animation_operation.palette_dim->banks,
                                      animation_operation.palette_dim->numerator,
                                      animation_operation.palette_dim->divisor};
    }
    if (animation_operation.all_sequences)
        return execute_g2d_animation_all_sequences(animation_operation, std::move(context),
                                                   character, palette, bank, sequences, dim_remap);
    if (animation_operation.sequence_id >= sequences.value().size())
        return Result<PreparedArtifact>::failure(
            invalid("G2D animation sequence id is out of range"));
    const g2d::AnimationSequence& sequence = sequences.value()[animation_operation.sequence_id];
    std::vector<std::uint32_t> selected = animation_operation.frame_ids;
    if (selected.empty())
        for (std::size_t index = 0; index < sequence.frames.size(); ++index)
            selected.push_back(static_cast<std::uint32_t>(index));
    if (!animation_operation.frames_output.file.empty() && selected.size() != 1U)
        return Result<PreparedArtifact>::failure(
            invalid("G2D animation file binding needs exactly one frame"));
    if (animation_operation.union_canvas)
        return execute_g2d_animation_union(animation_operation, std::move(context), character,
                                           palette, bank, sequence, selected, dim_remap);
    return execute_g2d_animation_single(animation_operation, std::move(context), character, palette,
                                        bank, sequence, selected, dim_remap);
}

static Result<std::monostate>
resolve_g2d_column_frames_payload(const G2dColumnFramesOperation& column_operation,
                                  const OperationExecutionContext& context,
                                  storage::ImmutableBuffer& payload) {
    if (column_operation.overlay_span) {
        const OverlaySpanSource& span = *column_operation.overlay_span;
        auto info = rom::overlay_info(context.source_owner, span.cpu, span.overlay_id);
        if (!info)
            return Result<std::monostate>::failure(info.error());
        auto bytes =
            rom::read_overlay(context.source_owner, span.cpu, span.overlay_id, context.accounting);
        if (!bytes)
            return Result<std::monostate>::failure(bytes.error());
        const auto& image = bytes.value()->bytes();
        const std::uint32_t ram_address = info.value().record.ram_address;
        std::uint64_t address = span.address;
        if (span.pointer_table_address) {
            if (!span.pointer_index)
                return Result<std::monostate>::failure(
                    invalid("G2D column frames pointer table lies outside its overlay"));
            if (*span.pointer_table_address < ram_address)
                return Result<std::monostate>::failure(
                    invalid("G2D column frames pointer table lies outside its overlay"));
            const std::uint64_t table_offset =
                static_cast<std::uint64_t>(*span.pointer_table_address) - ram_address +
                static_cast<std::uint64_t>(*span.pointer_index) * 4U;
            if (table_offset + 4U > image.size())
                return Result<std::monostate>::failure(
                    invalid("G2D column frames pointer table lies outside its overlay"));
            const std::size_t table = static_cast<std::size_t>(table_offset);
            address =
                static_cast<std::uint32_t>(std::to_integer<unsigned>(image[table]) |
                                           (std::to_integer<unsigned>(image[table + 1U]) << 8U) |
                                           (std::to_integer<unsigned>(image[table + 2U]) << 16U) |
                                           (std::to_integer<unsigned>(image[table + 3U]) << 24U));
        }
        if (address < ram_address)
            return Result<std::monostate>::failure(
                invalid("G2D column frames span lies outside its overlay"));
        const std::uint64_t offset = static_cast<std::uint64_t>(address) - ram_address;
        if (offset > image.size() || span.length > image.size() - offset)
            return Result<std::monostate>::failure(
                invalid("G2D column frames span lies outside its overlay"));
        auto sliced =
            make_buffer(std::string_view(static_cast<const char*>(
                                             static_cast<const void*>(image.data() + offset)),
                                         span.length),
                        context.accounting);
        if (!sliced)
            return Result<std::monostate>::failure(sliced.error());
        payload = std::move(sliced).value();
    } else {
        auto resolved = resolve_raster_source(column_operation.character, context.source_owner,
                                              context.accounting);
        if (!resolved)
            return Result<std::monostate>::failure(resolved.error());
        payload = std::move(resolved).value();
    }
    return Result<std::monostate>::success();
}

static Result<std::uint32_t>
g2d_column_frame_count(const G2dColumnFramesOperation& column_operation,
                       const storage::ImmutableBuffer& payload) {
    const std::uint32_t frame_bytes = column_operation.frame_bytes;
    const std::size_t total = payload->bytes().size();
    std::uint32_t frame_count = column_operation.frame_count;
    if (frame_count == 0U) {
        if (frame_bytes == 0U || total % frame_bytes != 0U)
            return Result<std::uint32_t>::failure(
                invalid("G2D column frames payload does not tessellate into frames"));
        frame_count = static_cast<std::uint32_t>(total / frame_bytes);
    }
    if (frame_count == 0U || static_cast<std::uint64_t>(frame_count) * frame_bytes != total)
        return Result<std::uint32_t>::failure(
            invalid("G2D column frames payload size does not match its frames"));
    return Result<std::uint32_t>::success(frame_count);
}

static Result<PreparedArtifact> execute_g2d_column_frames_renders(
    const G2dColumnFramesOperation& column_operation, OperationExecutionContext context,
    const storage::ImmutableBuffer& payload, std::uint32_t frame_count) {
    const std::uint32_t frame_bytes = column_operation.frame_bytes;
    const auto& source = payload->bytes();
    const auto byte_at = [&source](std::size_t index) {
        return std::to_integer<std::uint8_t>(source[index]);
    };
    G2dAnimationResult result;
    result.play_mode = "forward";
    result.loop_start_frame_idx = 0;
    std::vector<PreparedOutput> outputs;
    for (std::uint32_t frame_id = 0; frame_id < frame_count; ++frame_id) {
        const std::size_t base_offset = static_cast<std::size_t>(frame_id) * frame_bytes;
        raster::Image image{column_operation.width, column_operation.height, {}};
        image.pixels.resize(static_cast<std::size_t>(column_operation.width) *
                            static_cast<std::size_t>(column_operation.height) * 4U);
        for (std::uint32_t y = 0; y < column_operation.height; ++y) {
            const std::size_t band = static_cast<std::size_t>(y / 8U) * column_operation.width * 2U;
            const unsigned bit = 1U << (y % 8U);
            for (std::uint32_t x = 0; x < column_operation.width; ++x) {
                const std::size_t at = base_offset + band + static_cast<std::size_t>(x) * 2U;
                const unsigned color = ((byte_at(at) & bit) != 0U ? 2U : 0U) +
                                       ((byte_at(at + 1U) & bit) != 0U ? 1U : 0U);
                const std::uint8_t shade = column_operation.shades[color];
                const std::size_t pixel =
                    (static_cast<std::size_t>(y) * column_operation.width + x) * 4U;
                image.pixels[pixel] = shade;
                image.pixels[pixel + 1U] = shade;
                image.pixels[pixel + 2U] = shade;
                image.pixels[pixel + 3U] =
                    static_cast<std::uint8_t>(color == 0U && shade == 0U ? 0U : 255U);
            }
        }
        auto encoded = raster::encode_g4im(image);
        if (!encoded)
            return Result<PreparedArtifact>::failure(encoded.error());
        auto buffer = make_buffer(encoded.value(), context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        const std::string path = column_operation.frames_output.directory +
                                 zero_padded(frame_id + column_operation.frames_output.id_base,
                                             column_operation.frames_output.min_digits) +
                                 column_operation.frames_output.suffix;
        if (!valid_generated_file_path(path))
            return Result<PreparedArtifact>::failure(invalid("G2D column frames path is invalid"));
        G2dAnimationFrameResult frame;
        frame.path = path;
        frame.frame_id = frame_id;
        frame.width = column_operation.width;
        frame.height = column_operation.height;
        frame.origin_x = 0;
        frame.origin_y = 0;
        frame.duration = 1;
        frame.empty_cell = false;
        frame.pixels_sha1 =
            codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(image.pixels)));
        result.frames.push_back(std::move(frame));
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    OperationResult operation_result{result};
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

Result<PreparedArtifact> execute_g2d_column_frames(const G2dColumnFramesOperation& column_operation,
                                                   OperationExecutionContext context) {
    storage::ImmutableBuffer payload;
    auto resolve_g2d_column_frames_payload_result =
        resolve_g2d_column_frames_payload(column_operation, context, payload);
    if (!resolve_g2d_column_frames_payload_result)
        return Result<PreparedArtifact>::failure(resolve_g2d_column_frames_payload_result.error());
    auto frame_count_result = g2d_column_frame_count(column_operation, payload);
    if (!frame_count_result)
        return Result<PreparedArtifact>::failure(frame_count_result.error());
    const std::uint32_t frame_count = frame_count_result.value();
    return execute_g2d_column_frames_renders(column_operation, std::move(context), payload,
                                             frame_count);
}

Result<PreparedArtifact>
execute_g2d_animation_metadata(const G2dAnimationMetadataOperation& metadata_operation,
                               OperationExecutionContext context) {
    auto animation = resolve_raster_source(metadata_operation.animation, context.source_owner,
                                           context.accounting);
    if (!animation)
        return Result<PreparedArtifact>::failure(animation.error());
    auto sequences = g2d::decode_animation_bank(animation.value()->bytes());
    if (!sequences)
        return Result<PreparedArtifact>::failure(sequences.error());
    std::optional<g2d::CellBank> cell_bank;
    if (metadata_operation.cells) {
        auto cells = resolve_raster_source(*metadata_operation.cells, context.source_owner,
                                           context.accounting);
        if (!cells)
            return Result<PreparedArtifact>::failure(cells.error());
        auto decoded_cells = g2d::decode_cell_bank(cells.value()->bytes());
        if (!decoded_cells)
            return Result<PreparedArtifact>::failure(decoded_cells.error());
        cell_bank = std::move(decoded_cells).value();
    }
    std::vector<std::uint32_t> selected = metadata_operation.sequence_ids;
    if (selected.empty())
        for (std::size_t index = 0; index < sequences.value().size(); ++index)
            selected.push_back(static_cast<std::uint32_t>(index));
    G2dAnimationMetadataResult metadata_result;
    for (const std::uint32_t sequence_id : selected) {
        if (sequence_id >= sequences.value().size())
            return Result<PreparedArtifact>::failure(
                invalid("G2D animation metadata sequence id is out of range"));
        const g2d::AnimationSequence& sequence = sequences.value()[sequence_id];
        G2dAnimationMetadataSequenceResult sequence_result;
        sequence_result.sequence_id = sequence_id;
        sequence_result.play_mode = sequence.play_mode;
        sequence_result.loop_start_frame_idx = sequence.loop_start_frame_idx;
        for (std::size_t frame_id = 0; frame_id < sequence.frames.size(); ++frame_id) {
            const g2d::AnimationFrame& frame = sequence.frames[frame_id];
            G2dAnimationMetadataFrameResult frame_result{static_cast<std::uint32_t>(frame_id),
                                                         frame.cell,
                                                         frame.translate_x,
                                                         frame.translate_y,
                                                         frame.duration,
                                                         frame.element,
                                                         frame.scale_x,
                                                         frame.scale_y,
                                                         frame.rotation,
                                                         {}};
            if (cell_bank) {
                if (frame.cell >= cell_bank->cells.size())
                    return Result<PreparedArtifact>::failure(
                        invalid("G2D animation metadata cell is out of range"));
                for (const g2d::CellObject& object : cell_bank->cells[frame.cell].objects) {
                    frame_result.objects.push_back(G2dAnimationMetadataObjectResult{
                        object.x, object.y, object.tile, object.palette, object.width,
                        object.height, object.flip_h, object.flip_v, object.affine, object.disabled,
                        object.mode, object.mosaic, object.color_256, object.priority});
                }
            }
            sequence_result.frames.push_back(std::move(frame_result));
        }
        metadata_result.sequences.push_back(std::move(sequence_result));
    }
    OperationResult result{std::move(metadata_result)};
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}

static Result<std::monostate> render_resdat_frame_logical(
    const G2dResdatFramesOperation& resdat_operation, const OperationExecutionContext& context,
    std::span<const std::byte> character_bytes, std::span<const std::byte> render_palette_bytes,
    const Result<g2d::CellBank>& cells, const g2d::AnimationSequence& sequence,
    const g2d::AnimationFrame& frame, std::size_t frame_id,
    const std::optional<std::uint8_t>& frame_override,
    const std::optional<std::vector<g2d::UnionRenderedFrameImage>>& union_frames,
    storage::ImmutableBuffer& logical, std::uint32_t& image_width, std::uint32_t& image_height,
    std::int32_t& origin_x, std::int32_t& origin_y) {
    if (frame.cell >= cells.value().cells.size())
        return Result<std::monostate>::failure(
            invalid("resdat animation references an absent cell"));
    if (cells.value().cells[frame.cell].objects.empty()) {
        if (resdat_operation.empty_cell != G2dEmptyCellPolicy::transparent_pixel)
            return Result<std::monostate>::failure(invalid("resdat cell is empty"));
        auto transparent = transparent_pixel(context.accounting);
        if (!transparent)
            return Result<std::monostate>::failure(transparent.error());
        logical = std::move(transparent).value();
        origin_x = frame.translate_x;
        origin_y = frame.translate_y;
    } else if (union_frames) {
        image_width = (*union_frames)[frame_id].image.width;
        image_height = (*union_frames)[frame_id].image.height;
        auto published = publish_image_buffer((*union_frames)[frame_id].image, context.accounting);
        if (!published)
            return Result<std::monostate>::failure(published.error());
        logical = std::move(published).value();
        origin_x = (*union_frames)[frame_id].origin_x;
        origin_y = (*union_frames)[frame_id].origin_y;
    } else {
        auto rendered =
            g2d::render_animation_frame_image(character_bytes, render_palette_bytes, cells.value(),
                                              sequence, frame_id, frame_override, std::nullopt);
        if (!rendered)
            return Result<std::monostate>::failure(rendered.error());
        origin_x = rendered.value().sprite.offset_x;
        origin_y = rendered.value().sprite.offset_y;
        image_width = rendered.value().sprite.image.width;
        image_height = rendered.value().sprite.image.height;
        auto published = publish_image_buffer(rendered.value().sprite.image, context.accounting);
        if (!published)
            return Result<std::monostate>::failure(published.error());
        logical = std::move(published).value();
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> execute_resdat_one_sequence(
    const G2dResdatFramesOperation& resdat_operation, const OperationExecutionContext& context,
    const std::vector<std::byte> resolved[4], std::span<const std::byte> render_palette_bytes,
    const Result<g2d::CellBank>& cells,
    const Result<std::vector<g2d::AnimationSequence>>& sequences,
    const ResdatSequenceSelection& selection,
    const std::optional<std::uint8_t>& absolute_local_bank, std::vector<PreparedOutput>& outputs,
    ResdatFramesResult& resdat_result) {
    ResdatSequenceResult sequence_result;
    if (selection.sequence_id >= sequences.value().size())
        return Result<std::monostate>::failure(
            invalid("resdat animation sequence id is out of range"));
    const g2d::AnimationSequence& sequence = sequences.value()[selection.sequence_id];
    if (sequence.frames.empty())
        return Result<std::monostate>::failure(
            invalid("resdat animation sequence is missing frames"));
    sequence_result.sequence_id = selection.sequence_id;
    sequence_result.play_mode = sequence.play_mode;
    sequence_result.loop_start_frame_idx = sequence.loop_start_frame_idx;
    const std::optional<std::uint8_t> frame_override =
        resdat_operation.absolute_palette ? absolute_local_bank : selection.palette_override;
    std::optional<std::vector<g2d::UnionRenderedFrameImage>> union_frames;
    if (resdat_operation.union_canvas) {
        std::vector<std::size_t> all_frame_ids;
        all_frame_ids.reserve(sequence.frames.size());
        for (std::size_t index = 0; index < sequence.frames.size(); ++index)
            all_frame_ids.push_back(index);
        auto union_rendered = g2d::render_animation_sequence_union_image(
            resolved[0], render_palette_bytes, cells.value(), sequence, all_frame_ids,
            frame_override, std::nullopt);
        if (!union_rendered)
            return Result<std::monostate>::failure(union_rendered.error());
        union_frames = std::move(union_rendered).value();
    }
    for (std::size_t frame_id = 0; frame_id < sequence.frames.size(); ++frame_id) {
        const g2d::AnimationFrame& frame = sequence.frames[frame_id];
        storage::ImmutableBuffer logical;
        std::uint32_t image_width = 1;
        std::uint32_t image_height = 1;
        std::int32_t origin_x = 0;
        std::int32_t origin_y = 0;
        auto render_resdat_frame_logical_result = render_resdat_frame_logical(
            resdat_operation, context, resolved[0], render_palette_bytes, cells, sequence, frame,
            frame_id, frame_override, union_frames, logical, image_width, image_height, origin_x,
            origin_y);
        if (!render_resdat_frame_logical_result)
            return Result<std::monostate>::failure(render_resdat_frame_logical_result.error());
        const std::string path =
            resdat_operation.frames_output.directory +
            (selection.name.empty() ? std::to_string(selection.sequence_id) : selection.name) +
            resdat_operation.frames_output.separator +
            zero_padded(static_cast<std::uint32_t>(frame_id) +
                            resdat_operation.frames_output.id_base,
                        resdat_operation.frames_output.min_digits) +
            resdat_operation.frames_output.suffix;
        if (!valid_generated_file_path(path))
            return Result<std::monostate>::failure(invalid("resdat frame path is invalid"));
        auto blob = storage::StoredBlob::pack(logical, context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        sequence_result.frames.push_back(ResdatFrameResult{
            path, selection.sequence_id, static_cast<std::uint32_t>(frame_id), frame.cell,
            frame.duration, frame.element, frame.scale_x, frame.scale_y, frame.rotation,
            frame.translate_x, frame.translate_y, image_width, image_height, origin_x, origin_y});
    }
    resdat_result.sequences.push_back(std::move(sequence_result));
    return Result<std::monostate>::success();
}

static Result<std::monostate> build_resdat_projections(
    const G2dResdatFramesOperation& resdat_operation, std::span<const std::byte> header_bytes,
    std::span<const ParsedResdatList* const> lists, ResdatFramesResult& resdat_result) {
    if (resdat_operation.project_records) {
        for (std::size_t kind = 0; kind < 4U; ++kind) {
            std::vector<ResdatRecordProjection> projection;
            projection.reserve(lists[kind]->ordered.size());
            for (const auto& [object_id, record] : lists[kind]->ordered)
                projection.push_back(ResdatRecordProjection{object_id, record.narc_id,
                                                            record.file_id, record.compressed,
                                                            record.vram, record.bank_count});
            resdat_result.lists.push_back(std::move(projection));
        }
        const std::size_t header_rows = header_bytes.size() / 32U;
        for (std::size_t row = 0; row < header_rows; ++row)
            resdat_result.header_sets.push_back(ResdatHeaderSetProjection{
                u32(header_bytes, row * 32U), u32(header_bytes, row * 32U + 4U),
                u32(header_bytes, row * 32U + 8U), u32(header_bytes, row * 32U + 12U)});
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
resolve_resdat_records(const G2dResdatFramesOperation& resdat_operation,
                       std::span<const std::byte> header_bytes, std::size_t header_offset,
                       std::span<const ParsedResdatList* const> lists,
                       const Result<std::vector<std::vector<std::byte>>>& members,
                       const std::optional<Result<std::vector<std::vector<std::byte>>>>& members_b,
                       ResdatFramesResult& resdat_result, std::vector<std::byte> resolved[4]) {
    ResdatResourceRecordResult* records[4] = {&resdat_result.character, &resdat_result.palette,
                                              &resdat_result.cell, &resdat_result.animation};
    for (std::size_t kind = 0; kind < 4U; ++kind) {
        const std::uint32_t object_id = u32(header_bytes, header_offset + kind * 4U);
        const auto found = lists[kind]->by_object.find(object_id);
        if (found == lists[kind]->by_object.end())
            return Result<std::monostate>::failure(
                invalid("resdat selection is missing its table entry"));
        const ResdatRecord& record = found->second;
        const std::vector<std::vector<std::byte>>* chosen_members = nullptr;
        if (record.narc_id == resdat_operation.expected_narc_id) {
            chosen_members = &members.value();
        } else if (members_b && resdat_operation.expected_narc_id_b &&
                   record.narc_id == *resdat_operation.expected_narc_id_b) {
            chosen_members = &members_b->value();
        }
        if (chosen_members == nullptr)
            return Result<std::monostate>::failure(
                invalid("resdat selection lives outside the expected archive"));
        if (record.file_id >= chosen_members->size())
            return Result<std::monostate>::failure(
                invalid("resdat selection member is out of range"));
        const std::vector<std::byte>& raw = (*chosen_members)[record.file_id];
        *records[kind] = ResdatResourceRecordResult{
            record.narc_id, record.file_id, record.compressed, codec::sha1_hex(raw), 0U, 0U, 0U,
            std::string{}};
        if (record.compressed) {
            auto decoded = codec::decode_lz10(raw);
            if (!decoded)
                return Result<std::monostate>::failure(decoded.error());
            resolved[kind] = std::move(decoded).value();
        } else {
            resolved[kind] = raw;
        }
        records[kind]->object_id = object_id;
        records[kind]->vram = record.vram;
        records[kind]->bank_count = record.bank_count;
        records[kind]->decoded_sha1 = codec::sha1_hex(resolved[kind]);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> resolve_resdat_absolute_palette(
    const G2dResdatFramesOperation& resdat_operation, const Result<ParsedResdatList>& pal_list,
    const Result<std::vector<std::vector<std::byte>>>& members,
    const std::optional<Result<std::vector<std::vector<std::byte>>>>& members_b,
    ResdatFramesResult& resdat_result, std::vector<std::byte>& absolute_palette_bytes,
    std::optional<std::uint8_t>& absolute_local_bank) {
    if (resdat_operation.absolute_palette) {
        const auto& selection = *resdat_operation.absolute_palette;
        for (const auto& [object_id, record] : pal_list.value().ordered) {
            (void)object_id;
            if (record.vram < 1U || record.vram > 3U || record.bank_count == 0U)
                return Result<std::monostate>::failure(
                    invalid("resdat palette layout record is invalid"));
        }
        std::uint64_t cursor_main = 0;
        std::uint64_t cursor_sub = 0;
        std::optional<std::pair<std::uint32_t, ResdatRecord>> owner;
        std::uint32_t local_bank = 0;
        for (const auto& [object_id, record] : pal_list.value().ordered) {
            const bool on_main = record.vram == 1U || record.vram == 3U;
            const bool on_sub = record.vram == 2U || record.vram == 3U;
            if (selection.main_engine && on_main) {
                if (!owner && selection.palette_number >= cursor_main &&
                    selection.palette_number < cursor_main + record.bank_count) {
                    owner = {object_id, record};
                    local_bank = selection.palette_number - static_cast<std::uint32_t>(cursor_main);
                }
                cursor_main += record.bank_count;
            }
            if (!selection.main_engine && on_sub) {
                if (!owner && selection.palette_number >= cursor_sub &&
                    selection.palette_number < cursor_sub + record.bank_count) {
                    owner = {object_id, record};
                    local_bank = selection.palette_number - static_cast<std::uint32_t>(cursor_sub);
                }
                cursor_sub += record.bank_count;
            }
        }
        if (!owner || local_bank > 255U)
            return Result<std::monostate>::failure(
                invalid("resdat absolute palette slot has no owner"));
        const ResdatRecord& owner_record = owner->second;
        const std::vector<std::vector<std::byte>>* owner_members = nullptr;
        if (owner_record.narc_id == resdat_operation.expected_narc_id) {
            owner_members = &members.value();
        } else if (members_b && resdat_operation.expected_narc_id_b &&
                   owner_record.narc_id == *resdat_operation.expected_narc_id_b) {
            owner_members = &members_b->value();
        }
        if (owner_members == nullptr || owner_record.file_id >= owner_members->size())
            return Result<std::monostate>::failure(
                invalid("resdat absolute palette owner is invalid"));
        const std::vector<std::byte>& owner_raw = (*owner_members)[owner_record.file_id];
        if (owner_record.compressed) {
            auto decoded = codec::decode_lz10(owner_raw);
            if (!decoded)
                return Result<std::monostate>::failure(decoded.error());
            absolute_palette_bytes = std::move(decoded).value();
        } else {
            absolute_palette_bytes = owner_raw;
        }
        auto owner_palette = g2d::decode_palette_colors(absolute_palette_bytes);
        if (!owner_palette || owner_palette.value().depth != 3U ||
            owner_palette.value().colors.size() < (static_cast<std::size_t>(local_bank) + 1U) * 16U)
            return Result<std::monostate>::failure(
                invalid("resdat absolute palette slice is invalid"));
        absolute_local_bank = static_cast<std::uint8_t>(local_bank);
        resdat_result.absolute_palette =
            ResdatAbsolutePaletteResult{owner->first, owner_record.narc_id, owner_record.file_id,
                                        local_bank, codec::sha1_hex(absolute_palette_bytes)};
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> resolve_resdat_frame_sources(
    const G2dResdatFramesOperation& resdat_operation, const OperationExecutionContext& context,
    Result<storage::ImmutableBuffer>& character_list,
    Result<storage::ImmutableBuffer>& palette_list, Result<storage::ImmutableBuffer>& cell_list,
    Result<storage::ImmutableBuffer>& animation_list, Result<storage::ImmutableBuffer>& header,
    Result<storage::ImmutableBuffer>& archive,
    std::optional<Result<storage::ImmutableBuffer>>& archive_b_result) {
    character_list = resolve_raster_source(resdat_operation.character_list, context.source_owner,
                                           context.accounting);
    palette_list = resolve_raster_source(resdat_operation.palette_list, context.source_owner,
                                         context.accounting);
    cell_list =
        resolve_raster_source(resdat_operation.cell_list, context.source_owner, context.accounting);
    animation_list = resolve_raster_source(resdat_operation.animation_list, context.source_owner,
                                           context.accounting);
    header =
        resolve_raster_source(resdat_operation.header, context.source_owner, context.accounting);
    archive =
        resolve_raster_source(resdat_operation.archive, context.source_owner, context.accounting);
    if (resdat_operation.archive_b)
        archive_b_result = resolve_raster_source(*resdat_operation.archive_b, context.source_owner,
                                                 context.accounting);
    if (!character_list || !palette_list || !cell_list || !animation_list || !header || !archive ||
        (archive_b_result && !*archive_b_result)) {
        if (!character_list)
            return Result<std::monostate>::failure(character_list.error());
        if (!palette_list)
            return Result<std::monostate>::failure(palette_list.error());
        if (!cell_list)
            return Result<std::monostate>::failure(cell_list.error());
        if (!animation_list)
            return Result<std::monostate>::failure(animation_list.error());
        if (!header)
            return Result<std::monostate>::failure(header.error());
        if (!archive)
            return Result<std::monostate>::failure(archive.error());
        if (archive_b_result)
            return Result<std::monostate>::failure(archive_b_result->error());
        return Result<std::monostate>::failure(archive.error());
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
parse_resdat_frame_sources(const Result<storage::ImmutableBuffer>& archive,
                           const std::optional<Result<storage::ImmutableBuffer>>& archive_b_result,
                           const Result<storage::ImmutableBuffer>& character_list,
                           const Result<storage::ImmutableBuffer>& palette_list,
                           const Result<storage::ImmutableBuffer>& cell_list,
                           const Result<storage::ImmutableBuffer>& animation_list,
                           Result<std::vector<std::vector<std::byte>>>& members,
                           std::optional<Result<std::vector<std::vector<std::byte>>>>& members_b,
                           Result<ParsedResdatList>& char_list, Result<ParsedResdatList>& pal_list,
                           Result<ParsedResdatList>& cel_list,
                           Result<ParsedResdatList>& anim_list) {
    members = parse_resdat_archive_members(archive.value()->bytes());
    if (!members)
        return Result<std::monostate>::failure(members.error());
    if (archive_b_result) {
        members_b = parse_resdat_archive_members(archive_b_result->value()->bytes());
        if (!*members_b)
            return Result<std::monostate>::failure(members_b->error());
    }
    char_list = parse_resdat_list(character_list.value()->bytes());
    pal_list = parse_resdat_list(palette_list.value()->bytes());
    cel_list = parse_resdat_list(cell_list.value()->bytes());
    anim_list = parse_resdat_list(animation_list.value()->bytes());
    if (!char_list || !pal_list || !cel_list || !anim_list)
        return Result<std::monostate>::failure(!char_list  ? char_list.error()
                                               : !pal_list ? pal_list.error()
                                               : !cel_list ? cel_list.error()
                                                           : anim_list.error());
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_g2d_resdat_frames(const G2dResdatFramesOperation& resdat_operation,
                                                   OperationExecutionContext context) {
    Result<storage::ImmutableBuffer> character_list{
        Result<storage::ImmutableBuffer>::failure(invalid("resdat frame source is unresolved"))};
    Result<storage::ImmutableBuffer> palette_list{
        Result<storage::ImmutableBuffer>::failure(invalid("resdat frame source is unresolved"))};
    Result<storage::ImmutableBuffer> cell_list{
        Result<storage::ImmutableBuffer>::failure(invalid("resdat frame source is unresolved"))};
    Result<storage::ImmutableBuffer> animation_list{
        Result<storage::ImmutableBuffer>::failure(invalid("resdat frame source is unresolved"))};
    Result<storage::ImmutableBuffer> header{
        Result<storage::ImmutableBuffer>::failure(invalid("resdat frame source is unresolved"))};
    Result<storage::ImmutableBuffer> archive{
        Result<storage::ImmutableBuffer>::failure(invalid("resdat frame source is unresolved"))};
    std::optional<Result<storage::ImmutableBuffer>> archive_b_result;
    auto resolve_resdat_frame_sources_result =
        resolve_resdat_frame_sources(resdat_operation, context, character_list, palette_list,
                                     cell_list, animation_list, header, archive, archive_b_result);
    if (!resolve_resdat_frame_sources_result)
        return Result<PreparedArtifact>::failure(resolve_resdat_frame_sources_result.error());
    Result<std::vector<std::vector<std::byte>>> members{
        Result<std::vector<std::vector<std::byte>>>::failure(
            invalid("resdat archive is unresolved"))};
    std::optional<Result<std::vector<std::vector<std::byte>>>> members_b;
    Result<ParsedResdatList> char_list{
        Result<ParsedResdatList>::failure(invalid("resdat list is unresolved"))};
    Result<ParsedResdatList> pal_list{
        Result<ParsedResdatList>::failure(invalid("resdat list is unresolved"))};
    Result<ParsedResdatList> cel_list{
        Result<ParsedResdatList>::failure(invalid("resdat list is unresolved"))};
    Result<ParsedResdatList> anim_list{
        Result<ParsedResdatList>::failure(invalid("resdat list is unresolved"))};
    auto parse_resdat_frame_sources_result = parse_resdat_frame_sources(
        archive, archive_b_result, character_list, palette_list, cell_list, animation_list, members,
        members_b, char_list, pal_list, cel_list, anim_list);
    if (!parse_resdat_frame_sources_result)
        return Result<PreparedArtifact>::failure(parse_resdat_frame_sources_result.error());
    const ParsedResdatList* lists[4] = {&char_list.value(), &pal_list.value(), &cel_list.value(),
                                        &anim_list.value()};
    const std::span<const std::byte> header_bytes = header.value()->bytes();
    const std::size_t header_offset = static_cast<std::size_t>(resdat_operation.set_index) * 32U;
    if (header_offset + 16U > header_bytes.size())
        return Result<PreparedArtifact>::failure(invalid("resdat header is truncated"));
    ResdatFramesResult resdat_result;
    auto build_resdat_projections_result =
        build_resdat_projections(resdat_operation, header_bytes, lists, resdat_result);
    if (!build_resdat_projections_result)
        return Result<PreparedArtifact>::failure(build_resdat_projections_result.error());
    std::vector<std::byte> resolved[4];
    auto resolve_resdat_records_result =
        resolve_resdat_records(resdat_operation, header_bytes, header_offset, lists, members,
                               members_b, resdat_result, resolved);
    if (!resolve_resdat_records_result)
        return Result<PreparedArtifact>::failure(resolve_resdat_records_result.error());
    std::vector<std::byte> absolute_palette_bytes;
    std::optional<std::uint8_t> absolute_local_bank;
    auto resolve_resdat_absolute_palette_result =
        resolve_resdat_absolute_palette(resdat_operation, pal_list, members, members_b,
                                        resdat_result, absolute_palette_bytes, absolute_local_bank);
    if (!resolve_resdat_absolute_palette_result)
        return Result<PreparedArtifact>::failure(resolve_resdat_absolute_palette_result.error());
    const std::span<const std::byte> render_palette_bytes =
        resdat_operation.absolute_palette ? std::span<const std::byte>(absolute_palette_bytes)
                                          : std::span<const std::byte>(resolved[1]);
    auto cells = g2d::decode_cell_bank(resolved[2]);
    if (!cells)
        return Result<PreparedArtifact>::failure(cells.error());
    auto sequences = g2d::decode_animation_bank(resolved[3]);
    if (!sequences)
        return Result<PreparedArtifact>::failure(sequences.error());
    std::vector<PreparedOutput> outputs;
    for (const ResdatSequenceSelection& selection : resdat_operation.sequences) {
        auto execute_resdat_one_sequence_result = execute_resdat_one_sequence(
            resdat_operation, context, resolved, render_palette_bytes, cells, sequences, selection,
            absolute_local_bank, outputs, resdat_result);
        if (!execute_resdat_one_sequence_result)
            return Result<PreparedArtifact>::failure(execute_resdat_one_sequence_result.error());
    }
    if (!resdat_operation.first_frame_path.empty()) {
        if (outputs.empty() || outputs.front().path == resdat_operation.first_frame_path)
            return Result<PreparedArtifact>::failure(invalid("resdat first frame copy is invalid"));
        auto body = outputs.front().blob.materialize();
        if (!body)
            return Result<PreparedArtifact>::failure(body.error());
        auto blob = storage::StoredBlob::pack(body.value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        outputs.push_back(
            PreparedOutput{resdat_operation.first_frame_path, std::move(blob).value()});
        resdat_result.first_frame_path = resdat_operation.first_frame_path;
    }
    OperationResult result{std::move(resdat_result)};
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<PreparedArtifact> execute_g2d_palette(const G2dPaletteOperation& palette_operation,
                                             OperationExecutionContext context) {
    auto palette =
        resolve_raster_source(palette_operation.palette, context.source_owner, context.accounting);
    if (!palette)
        return Result<PreparedArtifact>::failure(palette.error());
    auto decoded = g2d::decode_palette_colors(palette.value()->bytes());
    if (!decoded)
        return Result<PreparedArtifact>::failure(decoded.error());
    const std::uint32_t per_bank = decoded.value().depth == 3U ? 16U : 256U;
    G2dPaletteResult palette_result;
    if (palette_operation.all_entries) {
        palette_result.entries.reserve(decoded.value().colors.size());
        for (std::size_t index = 0; index < decoded.value().colors.size(); ++index) {
            const g2d::PaletteColor& color = decoded.value().colors[index];
            palette_result.entries.push_back(G2dPaletteEntryResult{
                static_cast<std::uint32_t>(index / per_bank), static_cast<std::uint32_t>(index),
                color.r, color.g, color.b, color.a});
        }
    }
    for (const std::uint32_t bank :
         palette_operation.all_entries ? std::vector<std::uint32_t>{} : palette_operation.banks) {
        const std::uint32_t count =
            palette_operation.entries
                ? static_cast<std::uint32_t>(palette_operation.entries->size())
                : per_bank;
        for (std::uint32_t slot = 0; slot < count; ++slot) {
            const std::uint32_t within =
                palette_operation.entries ? (*palette_operation.entries)[slot] : slot;
            const std::uint64_t absolute = static_cast<std::uint64_t>(bank) * per_bank + within;
            if (absolute >= decoded.value().colors.size())
                return Result<PreparedArtifact>::failure(
                    invalid("G2D palette selection is out of range"));
            const g2d::PaletteColor& color =
                decoded.value().colors[static_cast<std::size_t>(absolute)];
            palette_result.entries.push_back(G2dPaletteEntryResult{
                bank, static_cast<std::uint32_t>(absolute), color.r, color.g, color.b, color.a});
        }
    }
    OperationResult result{std::move(palette_result)};
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}

Result<PreparedArtifact> execute_g2d_picture_tracks(const PictureTracksOperation& picture_operation,
                                                    OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("picture tracks requires a verified ROM"));
    auto metadata_archive =
        rom::inspect_narc(context.source_owner, picture_operation.metadata_path);
    if (!metadata_archive || metadata_archive.value()->members.empty())
        return Result<PreparedArtifact>::failure(
            invalid("picture tracks metadata archive is unavailable"));
    auto metadata_member = rom::read_narc_member(
        context.source_owner, picture_operation.metadata_path, 0U, context.accounting);
    if (!metadata_member)
        return Result<PreparedArtifact>::failure(metadata_member.error());
    auto motion_archive = rom::inspect_narc(context.source_owner, picture_operation.motion_path);
    if (!motion_archive)
        return Result<PreparedArtifact>::failure(motion_archive.error());
    const std::uint32_t motion_count =
        static_cast<std::uint32_t>(motion_archive.value()->members.size());
    std::vector<picture_tracks::Selection> selections;
    selections.reserve(picture_operation.selections.size());
    for (const PictureTrackSelection& selection : picture_operation.selections)
        selections.push_back(picture_tracks::Selection{selection.key, selection.species});
    auto compiled = picture_tracks::compile(
        metadata_member.value()->bytes(), motion_count,
        [&context, &picture_operation](std::uint32_t program_id) -> Result<std::vector<std::byte>> {
            auto member = rom::read_narc_member(context.source_owner, picture_operation.motion_path,
                                                program_id, context.accounting);
            if (!member)
                return Result<std::vector<std::byte>>::failure(member.error());
            const auto bytes = member.value()->bytes();
            return Result<std::vector<std::byte>>::success(
                std::vector<std::byte>(bytes.begin(), bytes.end()));
        },
        selections, picture_operation.project_headers);
    if (!compiled)
        return Result<PreparedArtifact>::failure(compiled.error());
    PictureTracksResult result;
    result.programs_used = compiled.value().programs_used;
    for (picture_tracks::Track& track : compiled.value().tracks) {
        PictureTrackResultEntry entry;
        entry.key = track.key;
        entry.cry_delay_ticks = track.cry_delay_ticks;
        entry.placement_x = track.placement_x;
        entry.placement_y = track.placement_y;
        entry.program_id = track.program_id;
        if (picture_operation.project_script && track.front_script && track.back_script) {
            const auto to_script = [](const picture_tracks::ScriptRecord& script) {
                PictureScriptResult projected;
                projected.cry_delay = script.cry_delay;
                for (const picture_tracks::ScriptStep& step : script.steps)
                    projected.steps.push_back(PictureScriptStepResult{
                        step.next, step.duration, step.x_offset, step.auxiliary});
                return projected;
            };
            entry.has_script = true;
            entry.front_script = to_script(track.front_script.value());
            entry.back_script = to_script(track.back_script.value());
        }
        entry.terminal = track.terminal;
        entry.loop_from = track.loop_from;
        entry.shadow_size = track.shadow_size;
        if (picture_operation.project_headers && track.front_header && track.back_header) {
            const auto to_header = [](const picture_tracks::Header& header) {
                return PictureHeaderResult{header.program_id, header.delay, header.cry_delay,
                                           header.total_ticks};
            };
            entry.has_headers = true;
            entry.front_header = to_header(track.front_header.value());
            entry.back_header = to_header(track.back_header.value());
        }
        for (const picture_tracks::Sample& sample : track.samples) {
            PictureTrackSampleResult sample_result;
            sample_result.duration_ticks = sample.duration_ticks;
            sample_result.frame_index = sample.frame_index;
            sample_result.offset_x = sample.offset_x;
            sample_result.offset_y = sample.offset_y;
            sample_result.scale_x = sample.scale_x;
            sample_result.scale_y = sample.scale_y;
            sample_result.rotation_turns = sample.rotation_turns;
            sample_result.visible = sample.visible;
            sample_result.has_blend = sample.has_blend;
            sample_result.blend = PictureTrackBlendResult{sample.blend.r, sample.blend.g,
                                                          sample.blend.b, sample.blend.coefficient};
            entry.samples.push_back(sample_result);
        }
        result.tracks.push_back(std::move(entry));
    }
    for (const picture_tracks::ProgramSamples& program : compiled.value().header_programs) {
        PictureProgramSamplesResult projected;
        projected.program_id = program.program_id;
        for (const picture_tracks::Sample& sample : program.samples) {
            PictureTrackSampleResult sample_result;
            sample_result.duration_ticks = sample.duration_ticks;
            sample_result.frame_index = sample.frame_index;
            sample_result.offset_x = sample.offset_x;
            sample_result.offset_y = sample.offset_y;
            sample_result.scale_x = sample.scale_x;
            sample_result.scale_y = sample.scale_y;
            sample_result.rotation_turns = sample.rotation_turns;
            sample_result.visible = sample.visible;
            sample_result.has_blend = sample.has_blend;
            sample_result.blend = PictureTrackBlendResult{sample.blend.r, sample.blend.g,
                                                          sample.blend.b, sample.blend.coefficient};
            projected.samples.push_back(sample_result);
        }
        result.header_programs.push_back(std::move(projected));
    }
    OperationResult operation_result{std::move(result)};
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(operation_result)});
}

Result<PreparedArtifact>
execute_g2d_resdat_validate(const ResdatValidateOperation& resdat_operation,
                            OperationExecutionContext context) {
    ResdatValidateResult resdat_result;
    const std::size_t list_stride = static_cast<std::size_t>(resdat_operation.list_words) * 4U;
    for (const RasterSourceInput& list_source : resdat_operation.lists) {
        auto bytes = resolve_raster_source(list_source, context.source_owner, context.accounting);
        if (!bytes)
            return Result<PreparedArtifact>::failure(bytes.error());
        const auto payload = bytes.value()->bytes();
        if (payload.size() % 4U != 0U || payload.size() < 4U + list_stride ||
            (payload.size() - 4U) % list_stride != 0U)
            return Result<PreparedArtifact>::failure(invalid("resdat resource list is malformed"));
        const codec::Reader reader(payload);
        const std::size_t sentinel_base = payload.size() - list_stride;
        for (std::uint32_t word = 0; word < resdat_operation.list_words; ++word) {
            const auto value = reader.u32le(sentinel_base + static_cast<std::size_t>(word) * 4U);
            if (!value || value.value() != resdat_operation.sentinel_u32)
                return Result<PreparedArtifact>::failure(
                    invalid("resdat resource list misses its sentinel"));
        }
        resdat_result.list_record_counts.push_back(
            static_cast<std::uint32_t>((payload.size() - 4U) / list_stride - 1U));
    }
    auto header_bytes =
        resolve_raster_source(resdat_operation.header, context.source_owner, context.accounting);
    if (!header_bytes)
        return Result<PreparedArtifact>::failure(header_bytes.error());
    const auto header_payload = header_bytes.value()->bytes();
    const std::size_t header_stride = static_cast<std::size_t>(resdat_operation.header_words) * 4U;
    if (header_payload.size() % 4U != 0U ||
        header_payload.size() < static_cast<std::size_t>(resdat_operation.header_words) * 8U ||
        header_payload.size() % header_stride != 0U)
        return Result<PreparedArtifact>::failure(invalid("resdat headers are malformed"));
    const codec::Reader header_reader(header_payload);
    const std::size_t row_count = header_payload.size() / header_stride;
    const std::set<std::uint32_t> supported(resdat_operation.supported_transfer_modes.begin(),
                                            resdat_operation.supported_transfer_modes.end());
    for (std::size_t row = 1; row < row_count; ++row) {
        const auto transfer = header_reader.u32le((row - 1U) * header_stride + 24U);
        if (!transfer || !supported.contains(transfer.value()))
            return Result<PreparedArtifact>::failure(
                invalid("resdat header transfer mode is unsupported"));
    }
    const std::size_t sentinel_base = header_payload.size() - header_stride;
    for (std::uint32_t word = 0; word < resdat_operation.header_words; ++word) {
        const auto value = header_reader.u32le(sentinel_base + static_cast<std::size_t>(word) * 4U);
        if (!value || value.value() != resdat_operation.sentinel_u32)
            return Result<PreparedArtifact>::failure(invalid("resdat headers miss their sentinel"));
    }
    resdat_result.header_record_count = static_cast<std::uint32_t>(row_count - 1U);
    OperationResult result{std::move(resdat_result)};
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}

namespace {

Result<std::monostate>
resolve_g2d_screen_reference(const OperationExecutionContext& context,
                             const std::optional<G2dSourceReference>& source_reference,
                             storage::ImmutableBuffer& bytes) {
    if (!source_reference)
        return Result<std::monostate>::success();
    auto read =
        source_reference->member_id
            ? rom::read_narc_member(context.source_owner, source_reference->path,
                                    *source_reference->member_id, context.accounting)
            : rom::read_file(context.source_owner, source_reference->path, context.accounting);
    if (!read)
        return Result<std::monostate>::failure(read.error());
    auto decoded = decompress_g2d_source(std::move(read).value(), source_reference->lz10_mode,
                                         context.accounting);
    if (!decoded)
        return Result<std::monostate>::failure(decoded.error());
    bytes = std::move(decoded).value();
    return Result<std::monostate>::success();
}

Result<std::monostate>
resolve_g2d_screen_frame_characters(const G2dScreen& resolved,
                                    const OperationExecutionContext& context,
                                    std::vector<storage::ImmutableBuffer>& characters) {
    for (const RasterSourceInput& character_source : resolved.frame_characters) {
        auto character =
            resolve_raster_source(character_source, context.source_owner, context.accounting);
        if (!character)
            return Result<std::monostate>::failure(character.error());
        characters.push_back(std::move(character).value());
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> build_g2d_screen_remap(const G2dScreen& resolved,
                                              std::optional<g2d::PaletteRemap>& remap) {
    std::vector<g2d::PaletteBankCopy> copy_storage;
    copy_storage.reserve(resolved.palette_copies.size());
    for (const PaletteBankCopy& copy : resolved.palette_copies)
        copy_storage.push_back(
            g2d::PaletteBankCopy{copy.dest_bank, copy.source_bank, copy.from_alternate});
    std::vector<g2d::PaletteLoad> load_storage;
    load_storage.reserve(resolved.palette_loads.size());
    for (const G2dPaletteLoad& load : resolved.palette_loads)
        load_storage.push_back(g2d::PaletteLoad{load.source_color, load.color_count,
                                                load.dest_color, load.from_alternate});
    if (!copy_storage.empty() || !load_storage.empty() || resolved.palette_dim) {
        remap = g2d::PaletteRemap{copy_storage,
                                  {},
                                  {},
                                  resolved.palette_dim ? resolved.palette_dim->banks
                                                       : std::vector<std::uint32_t>{},
                                  resolved.palette_dim ? resolved.palette_dim->numerator : 0U,
                                  resolved.palette_dim ? resolved.palette_dim->divisor : 0U,
                                  load_storage};
        if (resolved.palette_overlay) {
            const auto overlay_bytes = resolved.palette_overlay->bytes();
            remap->alternate.assign(overlay_bytes.begin(), overlay_bytes.end());
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
render_g2d_screen_frames(const G2dScreen& resolved, const OperationExecutionContext& context,
                         const std::vector<storage::ImmutableBuffer>& characters,
                         const std::optional<g2d::PaletteRemap>& remap,
                         std::vector<storage::ImmutableBuffer>& logicals,
                         std::vector<raster::Image>& images) {
    for (const storage::ImmutableBuffer& character : characters) {
        auto generated = g2d::render_screen_image(
            character->bytes(), resolved.palette->bytes(), resolved.screen->bytes(),
            resolved.layout, resolved.transparent_zero, resolved.backdrop, context.accounting,
            resolved.force_palette_zero, resolved.palette_bank, remap, resolved.entry_bytes);
        if (!generated)
            return Result<std::monostate>::failure(generated.error());
        auto published = publish_image_buffer(generated.value(), context.accounting);
        if (!published)
            return Result<std::monostate>::failure(published.error());
        images.push_back(std::move(generated).value());
        logicals.push_back(std::move(published).value());
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> build_g2d_screen_frame_outputs(
    const G2dScreen& resolved, const OperationExecutionContext& context,
    const std::vector<raster::Image>& images, const std::vector<storage::ImmutableBuffer>& logicals,
    const std::optional<raster::Rect>& crop_rect, std::vector<PreparedOutput>& outputs,
    G2dScreenResult& screen_result) {
    if (!resolved.frames_output)
        return Result<std::monostate>::failure(invalid("G2D screen frames operation is invalid"));
    for (std::size_t index = 0; index < images.size(); ++index) {
        const std::string path =
            resolved.frames_output->directory +
            zero_padded(static_cast<std::uint32_t>(index) + resolved.frames_output->id_base,
                        resolved.frames_output->min_digits) +
            resolved.frames_output->suffix;
        if (!valid_generated_file_path(path))
            return Result<std::monostate>::failure(invalid("G2D screen frame path is invalid"));
        storage::ImmutableBuffer logical;
        if (crop_rect) {
            auto cropped = raster::crop(images[index], *crop_rect);
            if (!cropped)
                return Result<std::monostate>::failure(cropped.error());
            auto encoded = raster::encode_g4im(cropped.value());
            if (!encoded)
                return Result<std::monostate>::failure(encoded.error());
            auto buffer = make_buffer(encoded.value(), context.accounting);
            if (!buffer)
                return Result<std::monostate>::failure(buffer.error());
            logical = std::move(buffer).value();
        } else {
            logical = logicals[index];
        }
        auto packed = storage::StoredBlob::pack(logical, context.accounting);
        if (!packed)
            return Result<std::monostate>::failure(packed.error());
        G2dScreenFrameResult frame_result;
        frame_result.path = path;
        frame_result.width = crop_rect ? crop_rect->width : images[index].width;
        frame_result.height = crop_rect ? crop_rect->height : images[index].height;
        frame_result.origin_x = crop_rect ? static_cast<std::int32_t>(crop_rect->x) : 0;
        frame_result.origin_y = crop_rect ? static_cast<std::int32_t>(crop_rect->y) : 0;
        frame_result.source_width = images[index].width;
        frame_result.source_height = images[index].height;
        if (index == 0) {
            screen_result.path = path;
            screen_result.width = frame_result.width;
            screen_result.height = frame_result.height;
        }
        screen_result.frames.push_back(std::move(frame_result));
        outputs.push_back(PreparedOutput{path, std::move(packed).value()});
    }
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_g2d_screen_frames(OperationExecutionContext context) {
    const auto* screen_operation = std::get_if<G2dScreen>(&context.operation);
    if (screen_operation == nullptr || !screen_operation->frames_output)
        return Result<PreparedArtifact>::failure(invalid("G2D screen frames operation is invalid"));
    G2dScreen resolved = *screen_operation;
    auto palette_resolved =
        resolve_g2d_screen_reference(context, resolved.palette_path, resolved.palette);
    auto screen_resolved =
        resolve_g2d_screen_reference(context, resolved.screen_path, resolved.screen);
    auto overlay_resolved = resolve_g2d_screen_reference(context, resolved.palette_overlay_path,
                                                         resolved.palette_overlay);
    if (!palette_resolved || !screen_resolved || !overlay_resolved)
        return Result<PreparedArtifact>::failure(!palette_resolved  ? palette_resolved.error()
                                                 : !screen_resolved ? screen_resolved.error()
                                                                    : overlay_resolved.error());
    if (!resolved.palette || !resolved.screen)
        return Result<PreparedArtifact>::failure(invalid("G2D source owner is unavailable"));
    std::vector<storage::ImmutableBuffer> characters;
    auto resolve_g2d_screen_frame_characters_result =
        resolve_g2d_screen_frame_characters(resolved, context, characters);
    if (!resolve_g2d_screen_frame_characters_result)
        return Result<PreparedArtifact>::failure(
            resolve_g2d_screen_frame_characters_result.error());
    std::optional<g2d::PaletteRemap> remap;
    auto build_g2d_screen_remap_result = build_g2d_screen_remap(resolved, remap);
    if (!build_g2d_screen_remap_result)
        return Result<PreparedArtifact>::failure(build_g2d_screen_remap_result.error());
    std::vector<storage::ImmutableBuffer> logicals;
    std::vector<raster::Image> images;
    auto render_g2d_screen_frames_result =
        render_g2d_screen_frames(resolved, context, characters, remap, logicals, images);
    if (!render_g2d_screen_frames_result)
        return Result<PreparedArtifact>::failure(render_g2d_screen_frames_result.error());
    std::optional<raster::Rect> crop_rect;
    if (resolved.alpha_crop_union) {
        auto bounds = raster::union_opaque_bounds(images);
        if (!bounds)
            return Result<PreparedArtifact>::failure(bounds.error());
        crop_rect = bounds.value();
    }
    std::vector<PreparedOutput> outputs;
    G2dScreenResult screen_result;
    auto build_g2d_screen_frame_outputs_result = build_g2d_screen_frame_outputs(
        resolved, context, images, logicals, crop_rect, outputs, screen_result);
    if (!build_g2d_screen_frame_outputs_result)
        return Result<PreparedArtifact>::failure(build_g2d_screen_frame_outputs_result.error());
    OperationResult result{std::move(screen_result)};
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<std::monostate> apply_g2d_screen_gradient_reduce(const G2dScreen& resolved,
                                                        const OperationExecutionContext& context,
                                                        raster::Image& current_image,
                                                        storage::ImmutableBuffer& logical) {
    if (resolved.gradient_reduce) {
        const raster::Image& source_image = current_image;
        raster::Image reduced{1U, source_image.height, {}};
        std::set<std::uint32_t> distinct;
        for (std::uint32_t y = 0; y < source_image.height; ++y) {
            std::map<std::uint32_t, std::uint32_t> counts;
            for (std::uint32_t x = 0; x < source_image.width; ++x) {
                const std::size_t at = (static_cast<std::size_t>(y) * source_image.width + x) * 4U;
                const std::uint32_t packed =
                    (static_cast<std::uint32_t>(source_image.pixels[at]) << 24U) |
                    (static_cast<std::uint32_t>(source_image.pixels[at + 1U]) << 16U) |
                    (static_cast<std::uint32_t>(source_image.pixels[at + 2U]) << 8U) |
                    static_cast<std::uint32_t>(source_image.pixels[at + 3U]);
                if (source_image.pixels[at + 3U] != 0U)
                    counts[packed]++;
            }
            if (counts.empty())
                return Result<std::monostate>::failure(invalid("G2D screen gradient row has no "
                                                               "opaque pixels"));
            std::uint32_t best_packed = 0;
            std::uint32_t best_count = 0;
            for (const auto& [packed, count] : counts) {
                if (count > best_count) {
                    best_packed = packed;
                    best_count = count;
                }
            }
            distinct.insert(best_packed);
            reduced.pixels.insert(reduced.pixels.end(),
                                  {static_cast<std::uint8_t>(best_packed >> 24U),
                                   static_cast<std::uint8_t>(best_packed >> 16U),
                                   static_cast<std::uint8_t>(best_packed >> 8U),
                                   static_cast<std::uint8_t>(best_packed)});
        }
        if (distinct.size() <= 1U)
            return Result<std::monostate>::failure(invalid("G2D screen gradient is flat"));
        auto encoded = raster::encode_g4im(reduced);
        if (!encoded)
            return Result<std::monostate>::failure(encoded.error());
        auto reduced_buffer = make_buffer(encoded.value(), context.accounting);
        if (!reduced_buffer)
            return Result<std::monostate>::failure(reduced_buffer.error());
        logical = std::move(reduced_buffer).value();
        current_image = reduced;
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> build_g2d_screen_branch_result(const G2dScreen& resolved,
                                                      const storage::ImmutableBuffer& logical,
                                                      const raster::Image& current_image,
                                                      std::string& path,
                                                      OperationResult& branch_result) {
    if (resolved.sha1_output) {
        path = resolved.sha1_output->directory + codec::sha1_hex(logical->bytes()) +
               resolved.sha1_output->suffix;
        if (!valid_generated_file_path(path) || !valid_sha1_file_output(*resolved.sha1_output))
            return Result<std::monostate>::failure(
                invalid("G2D screen content-keyed path is invalid"));
    } else if (resolved.pixels_output) {
        path = pixels_file_path(*resolved.pixels_output, current_image.width, current_image.height,
                                std::span<const std::uint8_t>(current_image.pixels));
        if (!valid_pixels_file_path(path, *resolved.pixels_output))
            return Result<std::monostate>::failure(
                invalid("G2D screen content-keyed path is invalid"));
    } else {
        path = resolved.output.path;
    }
    {
        branch_result = G2dScreenResult{path, current_image.width, current_image.height,
                                        resolved.indices_output ? resolved.indices_output->path
                                                                : std::string{}};
        if (resolved.project_pixels_sha1) {
            std::get<G2dScreenResult>(branch_result).pixels_sha1 =
                codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(current_image.pixels)));
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> build_g2d_screen_mask_sidecar(const G2dScreen& resolved,
                                                     const OperationExecutionContext& context,
                                                     const Result<raster::Image>& sidecar_image,
                                                     storage::ImmutableBuffer& extra_logical,
                                                     std::string& extra_path,
                                                     OperationResult& branch_result) {
    raster::Image mask_image{sidecar_image.value().width, sidecar_image.value().height, {}};
    mask_image.pixels.reserve(sidecar_image.value().pixels.size());
    for (std::size_t offset = 0; offset < sidecar_image.value().pixels.size(); offset += 4U) {
        const bool white = sidecar_image.value().pixels[offset] == 255U &&
                           sidecar_image.value().pixels[offset + 1U] == 255U &&
                           sidecar_image.value().pixels[offset + 2U] == 255U &&
                           sidecar_image.value().pixels[offset + 3U] == 255U;
        const std::uint8_t value = white ? 255U : 0U;
        mask_image.pixels.insert(mask_image.pixels.end(), {value, value, value, value});
    }
    auto encoded = raster::encode_g4im(mask_image);
    if (!encoded)
        return Result<std::monostate>::failure(encoded.error());
    auto buffer = make_buffer(encoded.value(), context.accounting);
    if (!buffer)
        return Result<std::monostate>::failure(buffer.error());
    extra_logical = std::move(buffer).value();
    if (!resolved.mask_output)
        return Result<std::monostate>::failure(invalid("G2D screen mask output is missing"));
    extra_path = resolved.mask_output->path;
    std::get<G2dScreenResult>(branch_result).mask_path = extra_path;
    return Result<std::monostate>::success();
}

Result<std::monostate>

append_g2d_screen_sidecar(const G2dScreen& resolved, const OperationExecutionContext& context,
                          const storage::ImmutableBuffer& screen_bytes,
                          const raster::Image& current_image, g2d::ScreenLayout screen_layout,
                          storage::ImmutableBuffer& extra_logical, std::string& extra_path,
                          OperationResult& branch_result) {
    if (resolved.source_index_output || resolved.mask_output) {
        const bool source_index_form = resolved.source_index_output.has_value();
        auto decoded_palette = g2d::decode_palette_colors(resolved.palette->bytes());
        if (!decoded_palette)
            return Result<std::monostate>::failure(decoded_palette.error());
        const std::size_t color_count = decoded_palette.value().colors.size();
        const auto sidecar_palette_base = resolved.source_index_palette_base;
        const auto sidecar_mask_entry = resolved.mask_entry;
        if (source_index_form && sidecar_palette_base && *sidecar_palette_base + color_count > 256U)
            return Result<std::monostate>::failure(
                invalid("G2D screen source-index palette exceeds "
                        "the identity plane"));
        if (!source_index_form && sidecar_mask_entry && *sidecar_mask_entry >= color_count)
            return Result<std::monostate>::failure(
                invalid("G2D screen mask entry exceeds its palette"));
        std::vector<g2d::PaletteEntryOverride> entries;
        entries.reserve(color_count);
        for (std::size_t index = 0; index < color_count; ++index) {
            g2d::PaletteColor color{0, 0, 0, 255};
            if (source_index_form)
                color = g2d::PaletteColor{
                    static_cast<std::uint8_t>(sidecar_palette_base.value_or(0U) + index), 0, 0,
                    255};
            else if (sidecar_mask_entry && index == *sidecar_mask_entry)
                color = g2d::PaletteColor{255, 255, 255, 255};
            entries.push_back(g2d::PaletteEntryOverride{static_cast<std::uint32_t>(index), color});
        }
        g2d::PaletteRemap sidecar_remap{};
        sidecar_remap.entries = entries;
        auto sidecar_image = g2d::render_screen_image(
            resolved.character->bytes(), resolved.palette->bytes(), screen_bytes->bytes(),
            screen_layout, resolved.transparent_zero, resolved.backdrop, context.accounting,
            resolved.force_palette_zero, resolved.palette_bank, sidecar_remap,
            resolved.entry_bytes);
        if (!sidecar_image)
            return Result<std::monostate>::failure(sidecar_image.error());
        if (source_index_form) {
            const raster::Image& color_pixels = current_image;
            const raster::Image& identity_pixels = sidecar_image.value();
            if (color_pixels.width != identity_pixels.width ||
                color_pixels.height != identity_pixels.height ||
                color_pixels.pixels.size() != identity_pixels.pixels.size())
                return Result<std::monostate>::failure(
                    invalid("G2D screen source-index raster does "
                            "not match its color raster"));
            std::string raw(identity_pixels.pixels.size(), '\0');
            for (std::size_t offset = 0; offset < raw.size(); offset += 4U) {
                const auto red = identity_pixels.pixels[offset];
                const auto green = identity_pixels.pixels[offset + 1U];
                const auto blue = identity_pixels.pixels[offset + 2U];
                const auto alpha = identity_pixels.pixels[offset + 3U];
                if (green != 0U || blue != 0U || alpha != color_pixels.pixels[offset + 3U])
                    return Result<std::monostate>::failure(
                        invalid("G2D screen source-index map does "
                                "not preserve pixel coverage"));
                raw[offset] = static_cast<char>(alpha == 0U ? 0U : red);
                raw[offset + 3U] = static_cast<char>(alpha);
            }
            auto buffer = make_buffer(raw, context.accounting);
            if (!buffer)
                return Result<std::monostate>::failure(buffer.error());
            extra_logical = std::move(buffer).value();
            extra_path = resolved.source_index_output->path;
            auto& screen_result = std::get<G2dScreenResult>(branch_result);
            screen_result.source_index_path = extra_path;
        } else {
            auto mask_sidecar_result = build_g2d_screen_mask_sidecar(
                resolved, context, sidecar_image, extra_logical, extra_path, branch_result);
            if (!mask_sidecar_result)
                return Result<std::monostate>::failure(mask_sidecar_result.error());
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
render_g2d_screen_logical(const G2dScreen& resolved, const OperationExecutionContext& context,
                          storage::ImmutableBuffer& screen_bytes, g2d::ScreenLayout& screen_layout,
                          raster::Image& current_image, storage::ImmutableBuffer& logical) {
    if (resolved.compose) {
        std::vector<g2d::ScreenBlit> blits;
        blits.reserve(resolved.compose->overlays.size());
        for (const G2dScreenOverlay& entry : resolved.compose->overlays)
            blits.push_back(g2d::ScreenBlit{entry.screen->bytes(), entry.x, entry.y});
        std::optional<std::span<const std::byte>> base_bytes;
        if (!resolved.compose->blank)
            base_bytes = resolved.screen->bytes();
        auto composed = g2d::compose_screen_plane(base_bytes, blits, resolved.compose->width_tiles,
                                                  resolved.compose->height_tiles, resolved.layout,
                                                  context.accounting);
        if (!composed)
            return Result<std::monostate>::failure(composed.error());
        screen_bytes = std::move(composed).value();
        screen_layout = g2d::ScreenLayout::linear;
    }
    if (!resolved.edits.empty() || resolved.region) {
        std::vector<g2d::ScreenEdit> edits;
        edits.reserve(resolved.edits.size());
        for (const G2dScreenEdit& edit : resolved.edits)
            edits.push_back(g2d::ScreenEdit{edit.index, edit.tile, edit.palette, edit.flip_h,
                                            edit.flip_v, edit.source_index, edit.add_offset});
        std::optional<g2d::ScreenRegion> region;
        if (resolved.region)
            region = g2d::ScreenRegion{resolved.region->x, resolved.region->y,
                                       resolved.region->width_tiles, resolved.region->height_tiles};
        auto applied = g2d::apply_screen_edits(screen_bytes->bytes(), edits, region, screen_layout,
                                               context.accounting);
        if (!applied)
            return Result<std::monostate>::failure(applied.error());
        screen_bytes = std::move(applied).value();
        screen_layout = g2d::ScreenLayout::linear;
    }
    std::vector<g2d::PaletteBankCopy> copy_storage;
    copy_storage.reserve(resolved.palette_copies.size());
    for (const PaletteBankCopy& copy : resolved.palette_copies)
        copy_storage.push_back(
            g2d::PaletteBankCopy{copy.dest_bank, copy.source_bank, copy.from_alternate});
    std::vector<g2d::PaletteLoad> load_storage;
    load_storage.reserve(resolved.palette_loads.size());
    for (const G2dPaletteLoad& load : resolved.palette_loads)
        load_storage.push_back(g2d::PaletteLoad{load.source_color, load.color_count,
                                                load.dest_color, load.from_alternate});
    std::optional<g2d::PaletteRemap> remap;
    if (!copy_storage.empty() || !load_storage.empty() || resolved.palette_dim) {
        remap = g2d::PaletteRemap{copy_storage,
                                  {},
                                  {},
                                  resolved.palette_dim ? resolved.palette_dim->banks
                                                       : std::vector<std::uint32_t>{},
                                  resolved.palette_dim ? resolved.palette_dim->numerator : 0U,
                                  resolved.palette_dim ? resolved.palette_dim->divisor : 0U,
                                  load_storage};
        if (resolved.palette_overlay) {
            const auto overlay_bytes = resolved.palette_overlay->bytes();
            remap->alternate.assign(overlay_bytes.begin(), overlay_bytes.end());
        }
    }
    auto generated = g2d::render_screen_image(
        resolved.character->bytes(), resolved.palette->bytes(), screen_bytes->bytes(),
        screen_layout, resolved.transparent_zero, resolved.backdrop, context.accounting,
        resolved.force_palette_zero, resolved.palette_bank, remap, resolved.entry_bytes);
    if (!generated)
        return Result<std::monostate>::failure(generated.error());
    current_image = generated.value();
    auto published = publish_image_buffer(current_image, context.accounting);
    if (!published)
        return Result<std::monostate>::failure(published.error());
    logical = std::move(published).value();
    return Result<std::monostate>::success();
}

Result<std::monostate> execute_g2d_tile_grid_branch(const OperationExecutionContext& context,
                                                    G2dTileGrid resolved,
                                                    storage::ImmutableBuffer& logical,
                                                    std::string& path) {
    auto character =
        resolve_g2d_screen_reference(context, resolved.character_path, resolved.character);
    auto palette = resolve_g2d_screen_reference(context, resolved.palette_path, resolved.palette);
    if (!character || !palette)
        return Result<std::monostate>::failure(!character ? character.error() : palette.error());
    if (!resolved.character || !resolved.palette)
        return Result<std::monostate>::failure(
            invalid("G2D tile-grid source owner is unavailable"));
    if (resolved.first_tile_byte_offset) {
        auto decoded_character = nitro::g2d::decode_ncgr(resolved.character->bytes());
        if (!decoded_character)
            return Result<std::monostate>::failure(decoded_character.error());
        const std::uint32_t tile_bytes = decoded_character.value().depth == 3U ? 32U : 64U;
        if (*resolved.first_tile_byte_offset % tile_bytes != 0U)
            return Result<std::monostate>::failure(
                invalid("G2D tile grid byte offset is not tile-aligned"));
        resolved.first_tile = *resolved.first_tile_byte_offset / tile_bytes;
    }
    std::optional<g2d::PaletteEntryOverride> recolor_override;
    if (resolved.palette_recolor) {
        auto resolved_recolor = resolve_palette_recolor(*resolved.palette_recolor,
                                                        context.source_owner, context.accounting);
        if (!resolved_recolor)
            return Result<std::monostate>::failure(resolved_recolor.error());
        recolor_override = std::move(resolved_recolor).value();
    }
    auto generated = g2d::render_tile_grid(
        resolved.character->bytes(), resolved.palette->bytes(), resolved.first_tile,
        resolved.columns, resolved.rows, resolved.palette_bank, context.accounting,
        recolor_override ? std::optional<g2d::PaletteRemap>{g2d::PaletteRemap{
                               {}, {}, std::vector<g2d::PaletteEntryOverride>{*recolor_override}}}
                         : std::nullopt);
    if (!generated)
        return Result<std::monostate>::failure(generated.error());
    logical = std::move(generated).value();
    path = resolved.output.path;
    return Result<std::monostate>::success();
}

Result<std::monostate>
execute_g2d_tile_grid_screen_branch(const OperationExecutionContext& context, G2dScreen resolved,
                                    storage::ImmutableBuffer& logical, std::string& path,
                                    storage::ImmutableBuffer& extra_logical,
                                    std::string& extra_path, OperationResult& branch_result) {
    auto character =
        resolve_g2d_screen_reference(context, resolved.character_path, resolved.character);
    auto palette = resolve_g2d_screen_reference(context, resolved.palette_path, resolved.palette);
    auto screen = resolve_g2d_screen_reference(context, resolved.screen_path, resolved.screen);
    auto overlay = resolve_g2d_screen_reference(context, resolved.palette_overlay_path,
                                                resolved.palette_overlay);
    std::optional<Result<std::monostate>> overlays_resolved;
    if (resolved.compose) {
        for (G2dScreenOverlay& entry : resolved.compose->overlays) {
            auto entry_result =
                resolve_g2d_screen_reference(context, entry.screen_path, entry.screen);
            if (!entry_result) {
                overlays_resolved = std::move(entry_result);
                break;
            }
        }
    }
    if (overlays_resolved && !*overlays_resolved)
        return Result<std::monostate>::failure(overlays_resolved->error());
    if (!character || !palette || !screen || !overlay)
        return Result<std::monostate>::failure(!character ? character.error()
                                               : !palette ? palette.error()
                                               : !screen  ? screen.error()
                                                          : overlay.error());
    if (!resolved.character || !resolved.palette ||
        (!resolved.screen && !(resolved.compose && resolved.compose->blank)))
        return Result<std::monostate>::failure(invalid("G2D source owner is unavailable"));
    storage::ImmutableBuffer screen_bytes = resolved.screen;
    g2d::ScreenLayout screen_layout = resolved.layout;
    raster::Image current_image{1U, 1U, {}};
    auto render_g2d_screen_logical_result = render_g2d_screen_logical(
        resolved, context, screen_bytes, screen_layout, current_image, logical);
    if (!render_g2d_screen_logical_result)
        return Result<std::monostate>::failure(render_g2d_screen_logical_result.error());
    auto apply_g2d_screen_gradient_reduce_result =
        apply_g2d_screen_gradient_reduce(resolved, context, current_image, logical);
    if (!apply_g2d_screen_gradient_reduce_result)
        return Result<std::monostate>::failure(apply_g2d_screen_gradient_reduce_result.error());
    auto build_g2d_screen_branch_result_result =
        build_g2d_screen_branch_result(resolved, logical, current_image, path, branch_result);
    if (!build_g2d_screen_branch_result_result)
        return Result<std::monostate>::failure(build_g2d_screen_branch_result_result.error());
    if (resolved.indices_output) {
        auto indices =
            g2d::render_screen_indices(resolved.character->bytes(), screen_bytes->bytes(),
                                       screen_layout, resolved.entry_bytes, context.accounting);
        if (!indices)
            return Result<std::monostate>::failure(indices.error());
        extra_logical = std::move(indices).value();
        extra_path = resolved.indices_output->path;
    }
    auto append_g2d_screen_sidecar_result =
        append_g2d_screen_sidecar(resolved, context, screen_bytes, current_image, screen_layout,
                                  extra_logical, extra_path, branch_result);
    if (!append_g2d_screen_sidecar_result)
        return Result<std::monostate>::failure(append_g2d_screen_sidecar_result.error());
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_g2d_tile_grid_screen(OperationExecutionContext context) {
    storage::ImmutableBuffer logical;
    std::string path;
    storage::ImmutableBuffer extra_logical;
    std::string extra_path;
    OperationResult branch_result{std::monostate{}};
    if (const auto* tile_grid = std::get_if<G2dTileGrid>(&context.operation)) {
        auto tile_grid_branch_result =
            execute_g2d_tile_grid_branch(context, *tile_grid, logical, path);
        if (!tile_grid_branch_result)
            return Result<PreparedArtifact>::failure(tile_grid_branch_result.error());
    } else {
        auto screen_branch_result = execute_g2d_tile_grid_screen_branch(
            context, std::get<G2dScreen>(context.operation), logical, path, extra_logical,
            extra_path, branch_result);
        if (!screen_branch_result)
            return Result<PreparedArtifact>::failure(screen_branch_result.error());
    }
    auto packed = storage::StoredBlob::pack(std::move(logical), context.accounting);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back(PreparedOutput{std::move(path), std::move(packed).value()});
    if (extra_logical) {
        auto extra_packed = storage::StoredBlob::pack(std::move(extra_logical), context.accounting);
        if (!extra_packed)
            return Result<PreparedArtifact>::failure(extra_packed.error());
        outputs.push_back(PreparedOutput{std::move(extra_path), std::move(extra_packed).value()});
    }
    if (std::holds_alternative<G2dScreenResult>(branch_result)) {
        std::vector<std::string> output_paths;
        output_paths.reserve(outputs.size());
        for (const PreparedOutput& output : outputs)
            output_paths.push_back(output.path);
    }
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(branch_result)});
}

} // namespace

Result<PreparedArtifact> execute_g2d_tile_grid(const G2dTileGrid&,
                                               OperationExecutionContext context) {
    return execute_g2d_tile_grid_screen(std::move(context));
}

static Result<storage::ImmutableBuffer>
resolve_g2d_screen_render_source(const OperationExecutionContext& context,
                                 const std::optional<G2dSourceReference>& source_reference,
                                 const storage::ImmutableBuffer& bytes) {
    if (!source_reference)
        return Result<storage::ImmutableBuffer>::success(bytes);
    auto read =
        source_reference->member_id
            ? rom::read_narc_member(context.source_owner, source_reference->path,
                                    *source_reference->member_id, context.accounting)
            : rom::read_file(context.source_owner, source_reference->path, context.accounting);
    if (!read)
        return Result<storage::ImmutableBuffer>::failure(read.error());
    return decompress_g2d_source(std::move(read).value(), source_reference->lz10_mode,
                                 context.accounting);
}

static Result<std::monostate>
scan_g2d_screen_overlay_palettes(const G2dScreen& resolved,
                                 const OperationExecutionContext& context,
                                 std::vector<std::vector<std::uint16_t>>& scanned_palettes) {
    if (resolved.overlay_palette_scan) {
        const auto& scan = *resolved.overlay_palette_scan;
        auto info = rom::overlay_info(context.source_owner, scan.cpu, scan.overlay_id);
        if (!info)
            return Result<std::monostate>::failure(
                invalid("G2D screen overlay scan is unavailable"));
        auto overlay_bytes =
            rom::read_overlay(context.source_owner, scan.cpu, scan.overlay_id, context.accounting);
        if (!overlay_bytes)
            return Result<std::monostate>::failure(overlay_bytes.error());
        const auto& bytes = overlay_bytes.value()->bytes();
        const std::uint32_t base = info.value().record.ram_address;
        const auto word_at = [&bytes](std::size_t offset) {
            return static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset])) |
                   (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset + 1U]))
                    << 8U) |
                   (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset + 2U]))
                    << 16U) |
                   (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset + 3U]))
                    << 24U);
        };
        std::optional<std::size_t> table_offset;
        if (bytes.size() >= static_cast<std::size_t>(scan.count) * 4U) {
            for (std::size_t offset = 0;
                 offset + static_cast<std::size_t>(scan.count) * 4U <= bytes.size(); offset += 4U) {
                bool inside = true;
                for (std::uint32_t index = 0; index < scan.count; ++index) {
                    const std::uint32_t pointer =
                        word_at(offset + static_cast<std::size_t>(index) * 4U);
                    if (pointer < base || bytes.size() < 32U ||
                        pointer - base > bytes.size() - 32U) {
                        inside = false;
                        break;
                    }
                }
                if (inside) {
                    if (table_offset)
                        return Result<std::monostate>::failure(
                            invalid("G2D screen overlay palette scan is ambiguous"));
                    table_offset = offset;
                }
            }
        }
        if (!table_offset)
            return Result<std::monostate>::failure(
                invalid("G2D screen overlay palette table is absent"));
        scanned_palettes.resize(scan.count);
        for (std::uint32_t type_index = 0; type_index < scan.count; ++type_index) {
            const std::size_t start =
                word_at(*table_offset + static_cast<std::size_t>(type_index) * 4U) - base;
            for (std::uint32_t color = 0; color < 16U; ++color) {
                const std::size_t at = start + static_cast<std::size_t>(color) * 2U;
                scanned_palettes[type_index].push_back(
                    static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[at]) |
                                               (std::to_integer<unsigned>(bytes[at + 1U]) << 8U)));
            }
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> apply_g2d_render_edits(const G2dScreenRender& render,
                                                     const OperationExecutionContext& context,
                                                     g2d::ScreenLayout layout,
                                                     storage::ImmutableBuffer& screen_bytes,
                                                     g2d::ScreenLayout& render_screen_layout) {
    if (!render.edits.empty() || render.region) {
        std::vector<g2d::ScreenEdit> edits;
        edits.reserve(render.edits.size());
        for (const G2dScreenEdit& edit : render.edits)
            edits.push_back(g2d::ScreenEdit{edit.index, edit.tile, edit.palette, edit.flip_h,
                                            edit.flip_v, edit.source_index, edit.add_offset});
        std::optional<g2d::ScreenRegion> region;
        if (render.region)
            region = g2d::ScreenRegion{render.region->x, render.region->y,
                                       render.region->width_tiles, render.region->height_tiles};
        auto applied = g2d::apply_screen_edits(screen_bytes->bytes(), edits, region, layout,
                                               context.accounting);
        if (!applied)
            return Result<std::monostate>::failure(applied.error());
        screen_bytes = std::move(applied).value();
        render_screen_layout = g2d::ScreenLayout::linear;
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> build_g2d_render_remap(
    const G2dScreenRender& render, const std::vector<std::vector<std::uint16_t>>& scanned_palettes,
    const storage::ImmutableBuffer& render_overlay, std::optional<g2d::PaletteRemap>& remap) {
    std::vector<g2d::PaletteBankCopy> copy_storage;
    copy_storage.reserve(render.palette_copies.size());
    for (const PaletteBankCopy& copy : render.palette_copies)
        copy_storage.push_back(
            g2d::PaletteBankCopy{copy.dest_bank, copy.source_bank, copy.from_alternate});
    std::vector<g2d::PaletteLoad> load_storage;
    load_storage.reserve(render.palette_loads.size());
    for (const G2dPaletteLoad& load : render.palette_loads)
        load_storage.push_back(g2d::PaletteLoad{load.source_color, load.color_count,
                                                load.dest_color, load.from_alternate});
    std::vector<g2d::PaletteEntryOverride> entry_storage;
    if (render.bank_palette) {
        const auto& words = scanned_palettes[render.bank_palette->type_index];
        for (std::uint32_t color = 0; color < 16U; ++color) {
            const std::uint16_t word = words[color];
            const auto expand = [](std::uint16_t channel) {
                return static_cast<std::uint8_t>((channel * 255U + 15U) / 31U);
            };
            entry_storage.push_back(g2d::PaletteEntryOverride{
                render.bank_palette->bank * 16U + color,
                g2d::PaletteColor{expand(word & 31U), expand((word >> 5U) & 31U),
                                  expand((word >> 10U) & 31U), 255}});
        }
    }
    if (!copy_storage.empty() || !load_storage.empty() || !entry_storage.empty()) {
        remap = g2d::PaletteRemap{copy_storage, {}, entry_storage, {}, 0U, 0U, load_storage};
        if (render_overlay) {
            const auto overlay_bytes = render_overlay->bytes();
            remap->alternate.assign(overlay_bytes.begin(), overlay_bytes.end());
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> append_g2d_render_source_index(
    const G2dScreen& resolved, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const G2dScreenRender& render,
    const storage::ImmutableBuffer& screen_bytes, const raster::Image& decoded_image,
    g2d::ScreenLayout render_screen_layout, const std::optional<std::size_t>& palette_color_count,
    G2dScreenRenderResultEntry& entry, std::vector<PreparedOutput>& outputs) {
    if (render.source_index_palette_base) {
        if (!palette_color_count || *render.source_index_palette_base + *palette_color_count > 256U)
            return Result<std::monostate>::failure(
                invalid("G2D screen source-index palette exceeds the identity plane"));
        std::vector<g2d::PaletteEntryOverride> entries;
        entries.reserve(*palette_color_count);
        for (std::size_t index = 0; index < *palette_color_count; ++index)
            entries.push_back(g2d::PaletteEntryOverride{
                static_cast<std::uint32_t>(index),
                g2d::PaletteColor{
                    static_cast<std::uint8_t>(*render.source_index_palette_base + index), 0, 0,
                    255}});
        g2d::PaletteRemap sidecar_remap{};
        sidecar_remap.entries = entries;
        auto sidecar_image = g2d::render_screen_image(
            character.value()->bytes(), palette.value()->bytes(), screen_bytes->bytes(),
            render_screen_layout, resolved.transparent_zero, resolved.backdrop, context.accounting,
            false, std::nullopt, sidecar_remap, 2U);
        if (!sidecar_image)
            return Result<std::monostate>::failure(sidecar_image.error());
        const raster::Image& color_pixels = decoded_image;
        const raster::Image& identity_pixels = sidecar_image.value();
        if (color_pixels.width != identity_pixels.width ||
            color_pixels.height != identity_pixels.height ||
            color_pixels.pixels.size() != identity_pixels.pixels.size())
            return Result<std::monostate>::failure(
                invalid("G2D screen source-index raster does not match its color raster"));
        std::string raw(identity_pixels.pixels.size(), '\0');
        for (std::size_t offset = 0; offset < raw.size(); offset += 4U) {
            const auto red = identity_pixels.pixels[offset];
            const auto green = identity_pixels.pixels[offset + 1U];
            const auto blue = identity_pixels.pixels[offset + 2U];
            const auto alpha = identity_pixels.pixels[offset + 3U];
            if (green != 0U || blue != 0U || alpha != color_pixels.pixels[offset + 3U])
                return Result<std::monostate>::failure(
                    invalid("G2D screen source-index map does not preserve pixel coverage"));
            raw[offset] = static_cast<char>(alpha == 0U ? 0U : red);
            raw[offset + 3U] = static_cast<char>(alpha);
        }
        auto buffer = make_buffer(raw, context.accounting);
        if (!buffer)
            return Result<std::monostate>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        if (!resolved.source_indices_output)
            return Result<std::monostate>::failure(
                invalid("G2D screen source-index path is invalid"));
        entry.source_index_path = resolved.source_indices_output->directory + render.key +
                                  resolved.source_indices_output->suffix;
        outputs.push_back(PreparedOutput{entry.source_index_path, std::move(blob).value()});
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> execute_g2d_screen_one_render(
    const G2dScreen& resolved, const OperationExecutionContext& context,
    const Result<storage::ImmutableBuffer>& character,
    const Result<storage::ImmutableBuffer>& palette, const Result<storage::ImmutableBuffer>& screen,
    const Result<storage::ImmutableBuffer>& overlay,
    const std::vector<std::vector<std::uint16_t>>& scanned_palettes,
    const std::optional<std::size_t>& palette_color_count, const G2dScreenRender& render,
    std::vector<PreparedOutput>& outputs, std::map<std::string, std::string>& dedupe_paths,
    G2dScreenRendersResult& result) {
    if (!resolved.renders_output)
        return Result<std::monostate>::failure(invalid("G2D screen renders inputs are invalid"));
    auto screen_bytes = screen.value();
    if (render.screen) {
        auto overridden =
            resolve_raster_source(*render.screen, context.source_owner, context.accounting);
        if (!overridden)
            return Result<std::monostate>::failure(overridden.error());
        screen_bytes = std::move(overridden).value();
    }
    auto render_overlay = overlay.value();
    if (render.palette_overlay) {
        auto overridden = resolve_raster_source(*render.palette_overlay, context.source_owner,
                                                context.accounting);
        if (!overridden)
            return Result<std::monostate>::failure(overridden.error());
        render_overlay = std::move(overridden).value();
    }
    g2d::ScreenLayout render_screen_layout = resolved.layout;
    auto apply_g2d_render_edits_result = apply_g2d_render_edits(render, context, resolved.layout,
                                                                screen_bytes, render_screen_layout);
    if (!apply_g2d_render_edits_result)
        return Result<std::monostate>::failure(apply_g2d_render_edits_result.error());
    std::optional<g2d::PaletteRemap> remap;
    auto build_g2d_render_remap_result =
        build_g2d_render_remap(render, scanned_palettes, render_overlay, remap);
    if (!build_g2d_render_remap_result)
        return Result<std::monostate>::failure(build_g2d_render_remap_result.error());
    auto decoded_image = g2d::render_screen_image(
        character.value()->bytes(), palette.value()->bytes(), screen_bytes->bytes(),
        render_screen_layout, resolved.transparent_zero, resolved.backdrop, context.accounting,
        false, std::nullopt, remap, 2U);
    if (!decoded_image)
        return Result<std::monostate>::failure(decoded_image.error());
    const std::string pixels_sha1 =
        codec::sha1_hex(std::as_bytes(std::span<const std::uint8_t>(decoded_image.value().pixels)));
    const std::string own_path =
        resolved.renders_output->directory + render.key + resolved.renders_output->suffix;
    G2dScreenRenderResultEntry entry;
    entry.key = render.key;
    entry.pixels_sha1 = pixels_sha1;
    entry.width = decoded_image.value().width;
    entry.height = decoded_image.value().height;
    const auto seen = dedupe_paths.find(pixels_sha1);
    if (resolved.dedupe_renders && seen != dedupe_paths.end()) {
        entry.path = seen->second;
    } else {
        entry.path = own_path;
        auto published = publish_image_buffer(decoded_image.value(), context.accounting);
        if (!published)
            return Result<std::monostate>::failure(published.error());
        auto blob = storage::StoredBlob::pack(std::move(published).value(), context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        outputs.push_back(PreparedOutput{own_path, std::move(blob).value()});
        dedupe_paths.emplace(pixels_sha1, own_path);
    }
    auto append_g2d_render_source_index_result = append_g2d_render_source_index(
        resolved, context, character, palette, render, screen_bytes, decoded_image.value(),
        render_screen_layout, palette_color_count, entry, outputs);
    if (!append_g2d_render_source_index_result)
        return Result<std::monostate>::failure(append_g2d_render_source_index_result.error());
    result.renders.push_back(std::move(entry));
    return Result<std::monostate>::success();
}

static Result<PreparedArtifact> execute_g2d_screen_renders(OperationExecutionContext context) {
    const G2dScreen& resolved = std::get<G2dScreen>(context.operation);
    auto character =
        resolve_g2d_screen_render_source(context, resolved.character_path, resolved.character);
    auto palette =
        resolve_g2d_screen_render_source(context, resolved.palette_path, resolved.palette);
    auto screen = resolve_g2d_screen_render_source(context, resolved.screen_path, resolved.screen);
    auto overlay = resolve_g2d_screen_render_source(context, resolved.palette_overlay_path,
                                                    resolved.palette_overlay);
    if (!character || !palette || !screen || !overlay)
        return Result<PreparedArtifact>::failure(!character ? character.error()
                                                 : !palette ? palette.error()
                                                 : !screen  ? screen.error()
                                                            : overlay.error());
    if (!character.value() || !palette.value() || !screen.value())
        return Result<PreparedArtifact>::failure(invalid("G2D source owner is unavailable"));
    // Overlay palette scan: locate the unique run of `count` word
    // pointers into the overlay image naming sixteen-color palettes.
    std::vector<std::vector<std::uint16_t>> scanned_palettes;
    auto scan_g2d_screen_overlay_palettes_result =
        scan_g2d_screen_overlay_palettes(resolved, context, scanned_palettes);
    if (!scan_g2d_screen_overlay_palettes_result)
        return Result<PreparedArtifact>::failure(scan_g2d_screen_overlay_palettes_result.error());
    std::optional<std::size_t> palette_color_count;
    if (std::any_of(resolved.renders.begin(), resolved.renders.end(),
                    [](const G2dScreenRender& render) {
                        return render.source_index_palette_base.has_value();
                    })) {
        auto decoded_palette = g2d::decode_palette_colors(palette.value()->bytes());
        if (!decoded_palette)
            return Result<PreparedArtifact>::failure(decoded_palette.error());
        palette_color_count = decoded_palette.value().colors.size();
    }
    G2dScreenRendersResult result;
    std::vector<PreparedOutput> outputs;
    std::map<std::string, std::string> dedupe_paths;
    for (const G2dScreenRender& render : resolved.renders) {
        auto execute_g2d_screen_one_render_result = execute_g2d_screen_one_render(
            resolved, context, character, palette, screen, overlay, scanned_palettes,
            palette_color_count, render, outputs, dedupe_paths, result);
        if (!execute_g2d_screen_one_render_result)
            return Result<PreparedArtifact>::failure(execute_g2d_screen_one_render_result.error());
    }
    OperationResult operation_result{std::move(result)};
    std::vector<std::string> output_paths;
    output_paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        output_paths.push_back(output.path);
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

Result<PreparedArtifact> execute_g2d_screen(const G2dScreen& screen_operation,
                                            OperationExecutionContext context) {
    if (!screen_operation.renders.empty())
        return execute_g2d_screen_renders(std::move(context));
    if (screen_operation.frames_output)
        return execute_g2d_screen_frames(std::move(context));
    return execute_g2d_tile_grid_screen(std::move(context));
}

} // namespace portemon::runtime::producer::operation_detail
