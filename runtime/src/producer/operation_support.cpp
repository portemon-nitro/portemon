// Shared operation decode helpers used across producer operation arms.
#include "runtime/src/producer/operation_support.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/rom/source.hpp"

#include <algorithm>
#include <bit>
#include <cmath>
#include <limits>
#include <set>
#include <utility>

namespace portemon::runtime::producer::operation_detail {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

std::uint16_t u16(std::span<const std::byte> bytes, std::size_t offset) {
    return static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset])) |
           static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset + 1]) << 8U);
}

std::uint32_t u32(std::span<const std::byte> bytes, std::size_t offset) {
    return static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset])) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 1])) << 8U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 2])) << 16U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 3])) << 24U);
}

bool valid_relative_path(std::string_view path) noexcept {
    if (path.empty() || path.front() == '/' || path.back() == '/' ||
        path.find('\\') != std::string_view::npos)
        return false;
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view component =
            path.substr(start, (end == std::string_view::npos ? path.size() : end) - start);
        if (component.empty() || component == "." || component == "..")
            return false;
        if (end == std::string_view::npos)
            break;
        start = end + 1;
    }
    return true;
}

bool valid_rom_file_path(std::string_view path) noexcept { return valid_relative_path(path); }

const InputValue* field(const InputValue::Table& table, std::string_view name) {
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::string>(&table.keys[index]);
        if (key != nullptr && *key == name)
            return &table.values[index];
    }
    return nullptr;
}

bool exact_fields(const InputValue& value, std::initializer_list<std::string_view> names) {
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    if (table.keys.size() != names.size())
        return false;
    std::set<std::string_view> seen;
    for (const auto& key_value : table.keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || !seen.insert(*key).second ||
            std::find(names.begin(), names.end(), *key) == names.end()) {
            return false;
        }
    }
    return true;
}

bool empty_record(const InputValue& value) {
    return value.is_table() && value.as_table().keys.empty();
}

bool optional_fields(const InputValue& value, std::initializer_list<std::string_view> allowed,
                     std::initializer_list<std::string_view> required) {
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    std::set<std::string_view> seen;
    for (const auto& key_value : table.keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || !seen.insert(*key).second ||
            std::find(allowed.begin(), allowed.end(), *key) == allowed.end()) {
            return false;
        }
    }
    for (const std::string_view name : required) {
        if (seen.find(name) == seen.end())
            return false;
    }
    return true;
}

Result<FileOutput> decode_output(const InputValue& outputs, std::string_view role) {
    if (!exact_fields(outputs, {role})) {
        return Result<FileOutput>::failure(invalid("output must define exactly one named role"));
    }
    const InputValue* file_value = field(outputs.as_table(), role);
    if (file_value == nullptr || !exact_fields(*file_value, {"kind", "path"})) {
        return Result<FileOutput>::failure(invalid("file output must have kind and path"));
    }
    const auto& file_table = file_value->as_table();
    const InputValue* kind = field(file_table, "kind");
    const InputValue* path = field(file_table, "path");
    if (kind == nullptr || path == nullptr || !kind->is_string() || !path->is_string() ||
        kind->as_string() != "file") {
        return Result<FileOutput>::failure(invalid("file output binding is invalid"));
    }
    const std::string& logical_path = path->as_string();
    const bool root = logical_path.starts_with("data/generated/") ||
                      logical_path.starts_with("assets/generated/");
    if (!root || logical_path.back() == '/' || logical_path.find('\\') != std::string::npos) {
        return Result<FileOutput>::failure(invalid("file output path is not confined"));
    }
    std::size_t start = 0;
    while (start < logical_path.size()) {
        const std::size_t end = logical_path.find('/', start);
        const std::string_view part(logical_path.data() + start,
                                    (end == std::string::npos ? logical_path.size() : end) - start);
        if (part.empty() || part == "." || part == "..") {
            return Result<FileOutput>::failure(invalid("file output path is not confined"));
        }
        if (end == std::string::npos)
            break;
        start = end + 1;
    }
    return Result<FileOutput>::success(FileOutput{logical_path});
}

Result<FileOutput> decode_named_file_output(const InputValue& outputs, std::string_view role) {
    const InputValue* file_value = field(outputs.as_table(), role);
    if (file_value == nullptr || !exact_fields(*file_value, {"kind", "path"})) {
        return Result<FileOutput>::failure(invalid("file output must have kind and path"));
    }
    const auto& file_table = file_value->as_table();
    const InputValue* kind = field(file_table, "kind");
    const InputValue* path = field(file_table, "path");
    if (kind == nullptr || path == nullptr || !kind->is_string() || !path->is_string() ||
        kind->as_string() != "file") {
        return Result<FileOutput>::failure(invalid("file output binding is invalid"));
    }
    const std::string& logical_path = path->as_string();
    const bool root = logical_path.starts_with("data/generated/") ||
                      logical_path.starts_with("assets/generated/");
    if (!root || logical_path.back() == '/' || logical_path.find('\\') != std::string::npos) {
        return Result<FileOutput>::failure(invalid("file output path is not confined"));
    }
    std::size_t start = 0;
    while (start < logical_path.size()) {
        const std::size_t end = logical_path.find('/', start);
        const std::string_view part(logical_path.data() + start,
                                    (end == std::string::npos ? logical_path.size() : end) - start);
        if (part.empty() || part == "." || part == "..") {
            return Result<FileOutput>::failure(invalid("file output path is not confined"));
        }
        if (end == std::string::npos)
            break;
        start = end + 1;
    }
    return Result<FileOutput>::success(FileOutput{logical_path});
}

Result<storage::ImmutableBuffer> byte_source(const InputValue& value) {
    if (!exact_fields(value, {"kind", "data"}))
        return Result<storage::ImmutableBuffer>::failure(invalid("byte source is malformed"));
    const auto& table = value.as_table();
    const InputValue* kind = field(table, "kind");
    const InputValue* data = field(table, "data");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "bytes" || data == nullptr)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D source must be literal bytes"));
    if (data->is_bytes())
        return Result<storage::ImmutableBuffer>::success(data->as_bytes());
    if (!data->is_string())
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D source bytes are invalid"));
    const std::string& text = data->as_string();
    auto builder = storage::BufferBuilder::create(text.size());
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(std::as_bytes(std::span(text)));
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
}

Result<DecodedG2dSource> decode_g2d_source(const InputValue& value) {
    const auto lz10_flag = [&value]() -> Result<Lz10Mode> {
        const InputValue* flag = field(value.as_table(), "lz10");
        if (flag == nullptr)
            return Result<Lz10Mode>::success(Lz10Mode::none);
        if (flag->is_boolean())
            return Result<Lz10Mode>::success(flag->as_boolean() ? Lz10Mode::strict
                                                                : Lz10Mode::none);
        if (flag->is_string() && flag->as_string() == "auto")
            return Result<Lz10Mode>::success(Lz10Mode::auto_detect);
        return Result<Lz10Mode>::failure(invalid("G2D source lz10 flag is invalid"));
    };
    if (value.is_table() && optional_fields(value, {"kind", "path", "lz10"}, {"kind", "path"})) {
        const auto& table = value.as_table();
        const InputValue* kind = field(table, "kind");
        const InputValue* path = field(table, "path");
        auto lz10 = lz10_flag();
        if (!lz10)
            return Result<DecodedG2dSource>::failure(lz10.error());
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "rom_file" ||
            path == nullptr || !path->is_string() || !valid_rom_file_path(path->as_string()))
            return Result<DecodedG2dSource>::failure(invalid("G2D ROM file reference is invalid"));
        return Result<DecodedG2dSource>::success(
            {{}, G2dSourceReference{path->as_string(), std::nullopt, lz10.value()}});
    }
    if (value.is_table() && optional_fields(value, {"kind", "path", "memberId", "lz10"},
                                            {"kind", "path", "memberId"})) {
        const auto& table = value.as_table();
        const InputValue* kind = field(table, "kind");
        const InputValue* path = field(table, "path");
        std::uint32_t member_id = 0;
        auto lz10 = lz10_flag();
        if (!lz10)
            return Result<DecodedG2dSource>::failure(lz10.error());
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "narc_member" ||
            path == nullptr || !path->is_string() || !valid_rom_file_path(path->as_string()) ||
            !input_u32(field(table, "memberId"), member_id))
            return Result<DecodedG2dSource>::failure(
                invalid("G2D NARC member reference is invalid"));
        return Result<DecodedG2dSource>::success(
            {{}, G2dSourceReference{path->as_string(), member_id, lz10.value()}});
    }
    auto bytes = byte_source(value);
    if (!bytes)
        return Result<DecodedG2dSource>::failure(bytes.error());
    return Result<DecodedG2dSource>::success({std::move(bytes).value(), std::nullopt});
}

Result<RasterSourceInput> decode_raster_source(const InputValue& value) {
    auto decoded = decode_g2d_source(value);
    if (!decoded)
        return Result<RasterSourceInput>::failure(decoded.error());
    return Result<RasterSourceInput>::success(
        {std::move(decoded.value().bytes), std::move(decoded.value().rom_source)});
}

Result<RasterCrop> decode_raster_crop(const InputValue& value) {
    TableReader reader(value, "raster crop");
    RasterCrop crop;
    const bool shape_ok = reader.shape({"x", "y", "width", "height"});
    const bool fields_ok = shape_ok && reader.u32("x", crop.x) && reader.u32("y", crop.y) &&
                           reader.u32("width", crop.width) && reader.u32("height", crop.height);
    if (fields_ok && crop.width == 0U)
        reader.mark_invalid_field("width");
    if (fields_ok && crop.width != 0U && crop.height == 0U)
        reader.mark_invalid_field("height");
    if (!fields_ok || crop.width == 0U || crop.height == 0U)
        return Result<RasterCrop>::failure(reader.result().error());
    return Result<RasterCrop>::success(crop);
}

bool decode_screen_edits(const InputValue& value, std::vector<G2dScreenEdit>& edits) {
    std::vector<const InputValue*> edit_values;
    if (!input_array(&value, edit_values) || edit_values.size() > 4096U)
        return false;
    for (const InputValue* edit_value : edit_values) {
        TableReader reader(*edit_value, "screen edit");
        if (!reader.optional_shape(
                {"index", "tile", "palette", "flipH", "flipV", "sourceIndex", "addOffset"},
                {"index"}))
            return false;
        G2dScreenEdit edit;
        const auto optional_u32 = [&reader](std::string_view name, std::uint32_t maximum,
                                            std::optional<std::uint32_t>& output) {
            if (reader.field(name) == nullptr)
                return true;
            std::uint32_t parsed = 0;
            if (!reader.u32(name, parsed) || parsed > maximum) {
                reader.mark_invalid_field(name);
                return false;
            }
            output = parsed;
            return true;
        };
        const auto optional_bool = [&reader](std::string_view name, std::optional<bool>& output) {
            if (reader.field(name) == nullptr)
                return true;
            bool parsed = false;
            if (!reader.boolean(name, parsed))
                return false;
            output = parsed;
            return true;
        };
        if (!optional_u32("tile", 1023U, edit.tile) ||
            !optional_u32("palette", 15U, edit.palette) || !optional_bool("flipH", edit.flip_h) ||
            !optional_bool("flipV", edit.flip_v) ||
            !optional_u32("sourceIndex", std::numeric_limits<std::uint32_t>::max(),
                          edit.source_index) ||
            !optional_u32("addOffset", 65535U, edit.add_offset) ||
            !reader.u32("index", edit.index) ||
            (!edit.tile && !edit.palette && !edit.flip_h && !edit.flip_v && !edit.source_index &&
             !edit.add_offset) ||
            (edit.source_index &&
             (edit.tile || edit.palette || edit.flip_h || edit.flip_v || edit.add_offset)))
            return false;
        edits.push_back(edit);
    }
    return true;
}

bool decode_palette_copies(const InputValue& value, std::vector<PaletteBankCopy>& copies) {
    std::vector<const InputValue*> rows;
    if (!input_array(&value, rows) || rows.empty() || rows.size() > 256U)
        return false;
    for (const InputValue* row : rows) {
        TableReader reader(*row, "palette copy");
        if (!reader.optional_shape({"destBank", "sourceBank", "fromState"},
                                   {"destBank", "sourceBank"}))
            return false;
        PaletteBankCopy copy;
        if (!reader.u32("destBank", copy.dest_bank) || copy.dest_bank > 255U ||
            !reader.u32("sourceBank", copy.source_bank) || copy.source_bank > 255U)
            return false;
        if (reader.field("fromState") != nullptr &&
            !reader.boolean("fromState", copy.from_alternate))
            return false;
        copies.push_back(copy);
    }
    return true;
}

bool decode_palette_dim(const InputValue& value, PaletteDim& dim) {
    TableReader reader(value, "palette dim");
    std::vector<const InputValue*> bank_values;
    if (!reader.shape({"banks", "numerator", "divisor"}) || !reader.array("banks", bank_values) ||
        !reader.u32("numerator", dim.numerator) || !reader.u32("divisor", dim.divisor))
        return false;
    dim.banks.clear();
    for (const InputValue* bank_value : bank_values) {
        std::uint32_t bank = 0;
        if (!input_u32(bank_value, bank) || bank > 255U) {
            reader.mark_invalid_field("banks");
            return false;
        }
        dim.banks.push_back(bank);
    }
    if (dim.banks.empty() || dim.banks.size() > 64U || dim.divisor == 0U ||
        dim.numerator > dim.divisor) {
        reader.mark_invalid_field(dim.banks.empty() || dim.banks.size() > 64U ? "banks"
                                                                              : "divisor");
        return false;
    }
    std::vector<std::uint32_t> sorted = dim.banks;
    std::sort(sorted.begin(), sorted.end());
    return std::adjacent_find(sorted.begin(), sorted.end()) == sorted.end();
}

bool decode_palette_recolor(const InputValue& value, PaletteBandRecolor& recolor) {
    TableReader reader(value, "palette recolor");
    if (!reader.optional_shape({"index", "palette", "bandBase", "logicalId", "clamp"},
                               {"index", "palette", "bandBase", "logicalId"}))
        return false;
    auto palette = decode_raster_source(*reader.field("palette"));
    if (!palette || !reader.u32("index", recolor.index) || recolor.index > 65535U ||
        !reader.u32("bandBase", recolor.band_base) || recolor.band_base > 65535U ||
        !reader.u32("logicalId", recolor.logical_id) || recolor.logical_id > 65535U)
        return false;
    if (reader.field("clamp") != nullptr && !reader.boolean("clamp", recolor.clamp))
        return false;
    recolor.palette = std::move(palette).value();
    return true;
}

bool decode_raster_rgb(const InputValue& value, raster::Color& color) {
    TableReader reader(value, "raster color");
    std::uint32_t r = 0;
    std::uint32_t g = 0;
    std::uint32_t b = 0;
    if (!reader.shape({"r", "g", "b"}) || !reader.u32("r", r) || !reader.u32("g", g) ||
        !reader.u32("b", b))
        return false;
    if (r > 255U || g > 255U || b > 255U) {
        reader.mark_invalid_field(r > 255U ? "r" : g > 255U ? "g" : "b");
        return false;
    }
    color = raster::Color{static_cast<std::uint8_t>(r), static_cast<std::uint8_t>(g),
                          static_cast<std::uint8_t>(b)};
    return true;
}

bool decode_ink_rows(const InputValue& value, std::vector<std::string>& rows) {
    std::vector<const InputValue*> entries;
    if (!input_array(&value, entries) || entries.empty() || entries.size() > 4096U)
        return false;
    rows.clear();
    for (const InputValue* entry : entries) {
        if (!entry->is_string())
            return false;
        rows.push_back(entry->as_string());
    }
    if (rows.front().empty() || rows.front().size() > 4096U)
        return false;
    for (const std::string& row : rows) {
        if (row.size() != rows.front().size())
            return false;
        for (const char ch : row) {
            if (ch != '#' && ch != '.')
                return false;
        }
    }
    return true;
}

bool decode_raster_key_color(const InputValue& value, RasterKeyColor& out) {
    TableReader reader(value, "raster key color");
    if (!reader.shape({"palette", "bank", "index"}))
        return false;
    auto palette = decode_raster_source(*reader.field("palette"));
    if (!palette || !reader.u32("bank", out.bank) || out.bank > 255U ||
        !reader.u32("index", out.index) || out.index > 255U)
        return false;
    out.palette = std::move(palette).value();
    return true;
}

bool decode_raster_key(const InputValue& value, RasterKey& out) {
    if (!value.is_table())
        return false;
    TableReader reader(value, "raster key");
    if (reader.field("palette") != nullptr || reader.field("bank") != nullptr ||
        reader.field("index") != nullptr) {
        if (reader.field("sample") != nullptr)
            return false;
        return decode_raster_key_color(value, out.palette_color.emplace());
    }
    const InputValue* sample = reader.field("sample");
    if (sample == nullptr || !reader.shape({"sample"}) || !sample->is_table())
        return false;
    TableReader sample_reader(*sample, "raster key sample");
    if (!sample_reader.shape({"x", "y"}) || !sample_reader.i32("x", out.sample_x) ||
        !sample_reader.i32("y", out.sample_y))
        return false;
    out.from_sample = true;
    return true;
}

bool decode_raster_stamp(const InputValue& value, RasterStamp& out) {
    TableReader reader(value, "raster stamp");
    if (!reader.shape({"rows", "interior", "fill", "bevels"}))
        return false;
    if (!decode_ink_rows(*reader.field("rows"), out.rows)) {
        reader.mark_invalid_field("rows");
        return false;
    }
    auto interior = decode_raster_crop(*reader.field("interior"));
    if (!interior || interior.value().width == 0U || interior.value().height == 0U ||
        !decode_raster_key_color(*reader.field("fill"), out.fill)) {
        reader.mark_invalid_field("interior");
        return false;
    }
    out.interior = std::move(interior).value();
    std::vector<const InputValue*> bevels;
    if (!reader.array("bevels", bevels) || bevels.size() != 3U)
        return false;
    for (std::size_t index = 0; index < bevels.size(); ++index) {
        if (!decode_raster_key_color(*bevels[index], out.bevels[index]))
            return false;
    }
    return true;
}

bool decode_raster_flatten(const InputValue& value, RasterFlatten& out) {
    TableReader reader(value, "raster flatten");
    if (!reader.shape(
            {"insetLeft", "insetTop", "insetRight", "insetBottom", "sampleX", "sampleY"}) ||
        !reader.u32("insetLeft", out.inset_left) || !reader.u32("insetTop", out.inset_top) ||
        !reader.u32("insetRight", out.inset_right) ||
        !reader.u32("insetBottom", out.inset_bottom) || !reader.u32("sampleX", out.sample_x) ||
        !reader.i32("sampleY", out.sample_y))
        return false;
    const bool insets_ok = out.inset_left <= 4096U && out.inset_top <= 4096U &&
                           out.inset_right <= 4096U && out.inset_bottom <= 4096U &&
                           out.sample_x < 4096U;
    if (!insets_ok)
        reader.mark_invalid_field(out.inset_left > 4096U     ? "insetLeft"
                                  : out.inset_top > 4096U    ? "insetTop"
                                  : out.inset_right > 4096U  ? "insetRight"
                                  : out.inset_bottom > 4096U ? "insetBottom"
                                                             : "sampleX");
    return insets_ok;
}

namespace {

bool raster_palette_bank(TableReader& reader, std::optional<std::uint8_t>& output) {
    if (reader.field("paletteBank") == nullptr)
        return true;
    std::uint32_t parsed = 0;
    if (!reader.u32("paletteBank", parsed) || parsed > 15U) {
        reader.mark_invalid_field("paletteBank");
        return false;
    }
    output = static_cast<std::uint8_t>(parsed);
    return true;
}

bool decode_raster_placement(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!placement_allowed)
        return true;
    const InputValue* composition = reader.field("composition");
    if (composition == nullptr || !composition->is_string()) {
        reader.mark_invalid_field("composition");
        return false;
    }
    if (composition->as_string() == "replace")
        layer.composition = raster::Composition::replace;
    else if (composition->as_string() == "alpha-over")
        layer.composition = raster::Composition::alpha_over;
    else if (composition->as_string() == "blend")
        layer.composition = raster::Composition::weighted;
    else {
        reader.mark_invalid_field("composition");
        return false;
    }
    const InputValue* blend = reader.field("blend");
    if (layer.composition == raster::Composition::weighted) {
        if (blend == nullptr) {
            reader.mark_invalid_field("blend");
            return false;
        }
        TableReader blend_reader(*blend, "raster layer blend");
        if (!blend_reader.shape({"evA", "evB", "divisor"}) ||
            !blend_reader.u32("evA", layer.blend_a) || layer.blend_a > 255U ||
            !blend_reader.u32("evB", layer.blend_b) || layer.blend_b > 255U ||
            !blend_reader.u32("divisor", layer.blend_divisor) || layer.blend_divisor == 0U ||
            layer.blend_divisor > 255U) {
            reader.mark_invalid_field("blend");
            return false;
        }
    } else if (blend != nullptr) {
        reader.mark_invalid_field("blend");
        return false;
    }
    if (reader.field("withOrigin") != nullptr && !reader.boolean("withOrigin", layer.with_origin))
        return false;
    if (const InputValue* offset = reader.field("offset")) {
        TableReader offset_reader(*offset, "raster layer offset");
        RasterOffset parsed;
        if (!offset_reader.shape({"x", "y"}) || !offset_reader.i32("x", parsed.x) ||
            !offset_reader.i32("y", parsed.y)) {
            reader.mark_invalid_field("offset");
            return false;
        }
        layer.offset = parsed;
    }
    return true;
}

bool decode_raster_layer_tail(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!decode_raster_placement(reader, layer, placement_allowed))
        return false;
    if (const InputValue* crop = reader.field("crop")) {
        auto decoded = decode_raster_crop(*crop);
        if (!decoded) {
            reader.mark_invalid_field("crop");
            return false;
        }
        layer.crop = std::move(decoded).value();
    }
    if (const InputValue* crop_to = reader.field("cropTo")) {
        if (layer.crop) {
            reader.mark_invalid_field("cropTo");
            return false;
        }
        TableReader crop_reader(*crop_to, "raster layer cropTo");
        if (!crop_reader.shape({"asset", "frameId", "x", "y"})) {
            reader.mark_invalid_field("cropTo");
            return false;
        }
        auto ref = decode_asset_ref(*crop_reader.field("asset"));
        RasterCropToFrame parsed;
        if (!ref || !crop_reader.u32("frameId", parsed.frame_id) ||
            !crop_reader.u32("x", parsed.x) || !crop_reader.u32("y", parsed.y)) {
            reader.mark_invalid_field("cropTo");
            return false;
        }
        parsed.asset =
            RasterAssetRef{ref.value().job.family, ref.value().job.selector, ref.value().path};
        layer.crop_to = std::move(parsed);
    }
    if (const InputValue* key = reader.field("key")) {
        RasterKey parsed;
        if (!decode_raster_key(*key, parsed)) {
            reader.mark_invalid_field("key");
            return false;
        }
        layer.key = std::move(parsed);
    }
    if (const InputValue* stamp = reader.field("stamp")) {
        RasterStamp parsed;
        if (!decode_raster_stamp(*stamp, parsed)) {
            reader.mark_invalid_field("stamp");
            return false;
        }
        layer.stamp = std::move(parsed);
    }
    if (const InputValue* flatten = reader.field("flatten")) {
        RasterFlatten parsed;
        if (!decode_raster_flatten(*flatten, parsed)) {
            reader.mark_invalid_field("flatten");
            return false;
        }
        layer.flatten = parsed;
    }
    return true;
}

bool decode_raster_asset_layer(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!reader.optional_shape(
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "asset", "composition", "blend",
                                                          "offset", "withOrigin", "crop", "key",
                                                          "stamp", "flatten", "cropTo"}
                : std::initializer_list<std::string_view>{"kind", "asset", "crop", "key", "stamp",
                                                          "flatten", "cropTo"},
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "asset", "composition"}
                : std::initializer_list<std::string_view>{"kind", "asset"}))
        return false;
    auto ref = decode_asset_ref(*reader.field("asset"));
    if (!ref)
        return false;
    layer.asset_ref =
        RasterAssetRef{ref.value().job.family, ref.value().job.selector, ref.value().path};
    return true;
}

bool decode_raster_screen_layer(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!reader.optional_shape(
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "character", "palette", "screen",
                                                          "transparentZero", "backdrop",
                                                          "paletteBank", "edits", "paletteCopies",
                                                          "composition", "blend", "offset",
                                                          "withOrigin", "crop", "key", "stamp",
                                                          "flatten", "cropTo"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette", "screen",
                                                          "transparentZero", "backdrop",
                                                          "paletteBank", "edits", "paletteCopies",
                                                          "crop", "key", "stamp", "flatten",
                                                          "cropTo"},
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "character", "palette", "screen",
                                                          "transparentZero", "backdrop",
                                                          "composition"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette", "screen",
                                                          "transparentZero", "backdrop"}))
        return false;
    RasterScreenLayer screen;
    auto character = decode_raster_source(*reader.field("character"));
    auto palette = decode_raster_source(*reader.field("palette"));
    auto screen_source = decode_raster_source(*reader.field("screen"));
    if (!character || !palette || !screen_source ||
        !reader.boolean("transparentZero", screen.transparent_zero) ||
        !reader.boolean("backdrop", screen.backdrop) ||
        !raster_palette_bank(reader, screen.palette_bank))
        return false;
    screen.character = std::move(character).value();
    screen.palette = std::move(palette).value();
    screen.screen = std::move(screen_source).value();
    if (const InputValue* edits = reader.field("edits")) {
        if (!decode_screen_edits(*edits, screen.edits)) {
            reader.mark_invalid_field("edits");
            return false;
        }
    }
    if (const InputValue* copies = reader.field("paletteCopies")) {
        if (!decode_palette_copies(*copies, screen.palette_copies) ||
            std::any_of(screen.palette_copies.begin(), screen.palette_copies.end(),
                        [](const PaletteBankCopy& copy) { return copy.from_alternate; })) {
            reader.mark_invalid_field("paletteCopies");
            return false;
        }
    }
    layer.screen = std::move(screen);
    return true;
}

bool decode_raster_cell_layer(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!reader.optional_shape(
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "character", "palette", "cell",
                                                          "cellId", "paletteBank", "composition",
                                                          "blend", "offset", "withOrigin", "crop",
                                                          "key", "stamp", "flatten", "cropTo"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette", "cell",
                                                          "cellId", "paletteBank", "crop", "key",
                                                          "stamp", "flatten", "cropTo"},
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "character", "palette", "cell",
                                                          "cellId", "composition"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette", "cell",
                                                          "cellId"}))
        return false;
    RasterCellLayer cell;
    auto character = decode_raster_source(*reader.field("character"));
    auto palette = decode_raster_source(*reader.field("palette"));
    auto cell_source = decode_raster_source(*reader.field("cell"));
    if (!character || !palette || !cell_source || !reader.u32("cellId", cell.cell_id) ||
        !raster_palette_bank(reader, cell.palette_bank))
        return false;
    cell.character = std::move(character).value();
    cell.palette = std::move(palette).value();
    cell.cell = std::move(cell_source).value();
    layer.cell = std::move(cell);
    return true;
}

bool decode_raster_animation_layer(TableReader& reader, RasterLayer& layer,
                                   bool placement_allowed) {
    if (!reader.optional_shape(
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind",          "character",
                                                          "palette",       "cell",
                                                          "animation",     "sequenceId",
                                                          "frameId",       "paletteOverride",
                                                          "mapping",       "statePalette",
                                                          "paletteCopies", "composition",
                                                          "blend",         "offset",
                                                          "withOrigin",    "crop",
                                                          "key",           "stamp",
                                                          "flatten",       "cropTo"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette", "cell",
                                                          "animation", "sequenceId", "frameId",
                                                          "paletteOverride", "mapping",
                                                          "statePalette", "paletteCopies", "crop",
                                                          "key", "stamp", "flatten", "cropTo"},
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "character", "palette", "cell",
                                                          "animation", "sequenceId", "composition"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette", "cell",
                                                          "animation", "sequenceId"}))
        return false;
    RasterAnimationLayer animation;
    auto character = decode_raster_source(*reader.field("character"));
    auto palette = decode_raster_source(*reader.field("palette"));
    auto cell_source = decode_raster_source(*reader.field("cell"));
    auto animation_source = decode_raster_source(*reader.field("animation"));
    if (!character || !palette || !cell_source || !animation_source ||
        !reader.u32("sequenceId", animation.sequence_id))
        return false;
    if (reader.field("frameId") != nullptr && !reader.u32("frameId", animation.frame_id))
        return false;
    if (reader.field("paletteOverride") != nullptr) {
        std::uint32_t parsed = 0;
        if (!reader.u32("paletteOverride", parsed) || parsed > 15U) {
            reader.mark_invalid_field("paletteOverride");
            return false;
        }
        animation.palette_override = static_cast<std::uint8_t>(parsed);
    }
    if (reader.field("mapping") != nullptr) {
        std::uint32_t parsed = 0;
        if (!reader.u32("mapping", parsed) || parsed > 3U) {
            reader.mark_invalid_field("mapping");
            return false;
        }
        animation.mapping = parsed;
    }
    if (const InputValue* state_palette = reader.field("statePalette")) {
        auto decoded = decode_raster_source(*state_palette);
        if (!decoded)
            return false;
        animation.state_palette = std::move(decoded).value();
    }
    if (const InputValue* copies = reader.field("paletteCopies")) {
        if (!decode_palette_copies(*copies, animation.palette_copies)) {
            reader.mark_invalid_field("paletteCopies");
            return false;
        }
        // fromState copies read the state palette, so they are
        // meaningless without one.
        const bool uses_state =
            std::any_of(animation.palette_copies.begin(), animation.palette_copies.end(),
                        [](const PaletteBankCopy& copy) { return copy.from_alternate; });
        if (uses_state && !valid_raster_source(animation.state_palette)) {
            reader.mark_invalid_field("paletteCopies");
            return false;
        }
    }
    animation.character = std::move(character).value();
    animation.palette = std::move(palette).value();
    animation.cell = std::move(cell_source).value();
    animation.animation = std::move(animation_source).value();
    layer.animation = std::move(animation);
    return true;
}

bool decode_raster_tiles_layer(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!reader.optional_shape(
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "character", "palette",
                                                          "firstTile", "columns", "rows",
                                                          "paletteBank", "composition", "blend",
                                                          "offset", "withOrigin", "crop", "key",
                                                          "stamp", "flatten", "cropTo"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette",
                                                          "firstTile", "columns", "rows",
                                                          "paletteBank", "crop", "key", "stamp",
                                                          "flatten", "cropTo"},
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "character", "palette",
                                                          "firstTile", "columns", "rows",
                                                          "paletteBank", "composition"}
                : std::initializer_list<std::string_view>{"kind", "character", "palette",
                                                          "firstTile", "columns", "rows",
                                                          "paletteBank"}))
        return false;
    RasterTilesLayer tiles;
    auto character = decode_raster_source(*reader.field("character"));
    auto palette = decode_raster_source(*reader.field("palette"));
    std::uint32_t palette_bank_value = 0;
    if (!character || !palette || !reader.u32("firstTile", tiles.first_tile) ||
        !reader.u32("columns", tiles.columns) || !reader.u32("rows", tiles.rows) ||
        !reader.u32("paletteBank", palette_bank_value))
        return false;
    if (tiles.columns == 0U || tiles.rows == 0U || palette_bank_value > 15U) {
        reader.mark_invalid_field(tiles.columns == 0U ? "columns"
                                  : tiles.rows == 0U  ? "rows"
                                                      : "paletteBank");
        return false;
    }
    tiles.character = std::move(character).value();
    tiles.palette = std::move(palette).value();
    tiles.palette_bank = palette_bank_value;
    layer.tiles = std::move(tiles);
    return true;
}

bool decode_raster_solid_layer(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!reader.optional_shape(
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "palette", "width", "height",
                                                          "bank", "index", "composition", "blend",
                                                          "offset", "withOrigin", "crop", "key",
                                                          "stamp", "flatten", "cropTo"}
                : std::initializer_list<std::string_view>{"kind", "palette", "width", "height",
                                                          "bank", "index", "crop", "key", "stamp",
                                                          "flatten", "cropTo"},
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "palette", "width", "height",
                                                          "bank", "index", "composition"}
                : std::initializer_list<std::string_view>{"kind", "palette", "width", "height",
                                                          "bank", "index"}))
        return false;
    RasterSolidLayer solid;
    auto palette = decode_raster_source(*reader.field("palette"));
    if (!palette || !reader.u32("width", solid.width) || !reader.u32("height", solid.height) ||
        !reader.u32("bank", solid.bank) || !reader.u32("index", solid.index))
        return false;
    if (solid.width == 0U || solid.width > 4096U || solid.height == 0U || solid.height > 4096U ||
        solid.bank > 255U || solid.index > 255U) {
        reader.mark_invalid_field(solid.width == 0U || solid.width > 4096U     ? "width"
                                  : solid.height == 0U || solid.height > 4096U ? "height"
                                  : solid.bank > 255U                          ? "bank"
                                                                               : "index");
        return false;
    }
    solid.palette = std::move(palette).value();
    layer.solid = std::move(solid);
    return true;
}

bool decode_raster_ink_layer(TableReader& reader, RasterLayer& layer, bool placement_allowed) {
    if (!reader.optional_shape(
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "rows", "ink", "shadow", "trim",
                                                          "composition", "blend", "offset",
                                                          "withOrigin", "crop", "key", "stamp",
                                                          "flatten", "cropTo"}
                : std::initializer_list<std::string_view>{"kind", "rows", "ink", "shadow", "trim",
                                                          "crop", "key", "stamp", "flatten",
                                                          "cropTo"},
            placement_allowed
                ? std::initializer_list<std::string_view>{"kind", "rows", "ink", "shadow", "trim",
                                                          "composition"}
                : std::initializer_list<std::string_view>{"kind", "rows", "ink", "shadow", "trim"}))
        return false;
    RasterInkLayer ink;
    if (!decode_ink_rows(*reader.field("rows"), ink.rows) ||
        !decode_raster_rgb(*reader.field("ink"), ink.ink) ||
        !decode_raster_rgb(*reader.field("shadow"), ink.shadow) ||
        !reader.boolean("trim", ink.trim))
        return false;
    layer.ink = std::move(ink);
    return true;
}

} // namespace

Result<RasterLayer> decode_raster_layer(const InputValue& value, bool placement_allowed) {
    if (!value.is_table())
        return Result<RasterLayer>::failure(invalid("raster layer is invalid"));
    TableReader reader(value, "raster layer");
    const InputValue* kind_value = reader.field("kind");
    if (kind_value == nullptr || !kind_value->is_string()) {
        reader.mark_invalid_field("kind");
        return Result<RasterLayer>::failure(reader.result().error());
    }
    const std::string& kind = kind_value->as_string();
    RasterLayer layer;
    bool decoded = false;
    if (kind == "asset")
        decoded = decode_raster_asset_layer(reader, layer, placement_allowed);
    else if (kind == "screen")
        decoded = decode_raster_screen_layer(reader, layer, placement_allowed);
    else if (kind == "cell")
        decoded = decode_raster_cell_layer(reader, layer, placement_allowed);
    else if (kind == "animation")
        decoded = decode_raster_animation_layer(reader, layer, placement_allowed);
    else if (kind == "tiles")
        decoded = decode_raster_tiles_layer(reader, layer, placement_allowed);
    else if (kind == "solid")
        decoded = decode_raster_solid_layer(reader, layer, placement_allowed);
    else if (kind == "ink")
        decoded = decode_raster_ink_layer(reader, layer, placement_allowed);
    else
        return Result<RasterLayer>::failure(invalid("raster layer kind is invalid"));
    if (!decoded || !decode_raster_layer_tail(reader, layer, placement_allowed))
        return Result<RasterLayer>::failure(reader.result().error());
    return Result<RasterLayer>::success(std::move(layer));
}

bool input_u32(const InputValue* value, std::uint32_t& output) {
    if (value == nullptr || !value->is_number())
        return false;
    const double number = value->as_number();
    if (number < 0 || number > std::numeric_limits<std::uint32_t>::max() ||
        std::trunc(number) != number)
        return false;
    output = static_cast<std::uint32_t>(number);
    return true;
}

bool input_boolean(const InputValue* value, bool& output) {
    if (value == nullptr || !value->is_boolean())
        return false;
    output = value->as_boolean();
    return true;
}

bool input_string(const InputValue* value, std::string& output) {
    if (value == nullptr || !value->is_string() || value->as_string().empty())
        return false;
    output = value->as_string();
    return true;
}

bool input_array(const InputValue* value, std::vector<const InputValue*>& output) {
    if (value == nullptr || !value->is_table())
        return false;
    const auto& table = value->as_table();
    std::vector<std::pair<std::int64_t, const InputValue*>> ordered;
    ordered.reserve(table.keys.size());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
        if (position == nullptr || *position <= 0)
            return false;
        ordered.emplace_back(*position, &table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    output.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1))
            return false;
        output.push_back(ordered[index].second);
    }
    return true;
}

bool input_i32(const InputValue* value, std::int32_t& output) {
    if (value == nullptr || !value->is_number())
        return false;
    const double number = value->as_number();
    if (number < std::numeric_limits<std::int32_t>::min() ||
        number > std::numeric_limits<std::int32_t>::max() || std::trunc(number) != number)
        return false;
    output = static_cast<std::int32_t>(number);
    return true;
}

bool input_u32_array(const InputValue* value, std::vector<std::uint32_t>& output) {
    std::vector<const InputValue*> values;
    if (!input_array(value, values))
        return false;
    output.reserve(values.size());
    for (const InputValue* item : values) {
        std::uint32_t parsed = 0;
        if (!input_u32(item, parsed))
            return false;
        output.push_back(parsed);
    }
    return true;
}

bool input_string_array(const InputValue* value, std::vector<std::string>& output) {
    std::vector<const InputValue*> values;
    if (!input_array(value, values))
        return false;
    output.reserve(values.size());
    for (const InputValue* item : values) {
        std::string parsed;
        if (!input_string(item, parsed))
            return false;
        output.push_back(std::move(parsed));
    }
    return true;
}

TableReader::TableReader(const InputValue& value, std::string_view context)
    : value_(value), context_(context) {}

void TableReader::fail_field(std::string_view name) noexcept {
    if (!has_failed_field_) {
        failed_field_ = name;
        has_failed_field_ = true;
    }
}

bool TableReader::shape(std::initializer_list<std::string_view> names) {
    shape_ok_ = exact_fields(value_, names);
    return shape_ok_;
}

bool TableReader::optional_shape(std::initializer_list<std::string_view> allowed,
                                 std::initializer_list<std::string_view> required) {
    shape_ok_ = optional_fields(value_, allowed, required);
    return shape_ok_;
}

const InputValue* TableReader::field(std::string_view name) const {
    return value_.is_table() ? operation_detail::field(value_.as_table(), name) : nullptr;
}

bool TableReader::u32(std::string_view name, std::uint32_t& output) {
    const bool ok = input_u32(field(name), output);
    if (!ok)
        fail_field(name);
    return ok;
}

bool TableReader::i32(std::string_view name, std::int32_t& output) {
    const bool ok = input_i32(field(name), output);
    if (!ok)
        fail_field(name);
    return ok;
}

bool TableReader::boolean(std::string_view name, bool& output) {
    const bool ok = input_boolean(field(name), output);
    if (!ok)
        fail_field(name);
    return ok;
}

bool TableReader::string(std::string_view name, std::string& output) {
    const bool ok = input_string(field(name), output);
    if (!ok)
        fail_field(name);
    return ok;
}

bool TableReader::array(std::string_view name, std::vector<const InputValue*>& output) {
    const bool ok = input_array(field(name), output);
    if (!ok)
        fail_field(name);
    return ok;
}

void TableReader::mark_invalid_field(std::string_view name) { fail_field(name); }

Result<std::monostate> TableReader::result() const {
    if (has_failed_field_)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, std::string(context_) + " field '" +
                                                std::string(failed_field_) + "' is invalid"});
    if (!shape_ok_)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, std::string(context_) + " fields are invalid"});
    return Result<std::monostate>::success();
}

Result<const SourceInventory*> require_source_inventory(const OperationExecutionContext& context) {
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (dependency.result == nullptr)
            continue;
        const auto* candidate = std::get_if<SourceInventory>(dependency.result.get());
        if (candidate == nullptr)
            continue;
        if (inventory != nullptr)
            return Result<const SourceInventory*>::failure(
                invalid("ambiguous source-plan dependencies"));
        inventory = candidate;
    }
    if (inventory == nullptr)
        return Result<const SourceInventory*>::failure(
            invalid("requires a source-plan dependency result"));
    return Result<const SourceInventory*>::success(inventory);
}

bool input_source_path(const InputValue* value, std::string& output) {
    if (value == nullptr || !value->is_table() || !exact_fields(*value, {"kind", "path"}))
        return false;
    const auto& table = value->as_table();
    const InputValue* kind = field(table, "kind");
    const InputValue* path = field(table, "path");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "rom_file" ||
        !input_string(path, output) || !valid_rom_file_path(output))
        return false;
    return true;
}

bool valid_generated_file_path(std::string_view path) noexcept {
    return (path.starts_with("data/generated/") || path.starts_with("assets/generated/")) &&
           valid_relative_path(path);
}

Result<storage::ImmutableBuffer> make_buffer(std::string_view text,
                                             std::shared_ptr<storage::ByteAccounting> accounting) {
    auto created = storage::BufferBuilder::create(text.size(), std::move(accounting),
                                                  storage::ByteCategory::active_logical);
    if (!created)
        return Result<storage::ImmutableBuffer>::failure(created.error());
    auto builder = std::move(created).value();
    auto appended = builder.append(std::as_bytes(std::span(text)));
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).seal();
}

std::string zero_padded(std::uint32_t value, std::size_t width) {
    std::string digits = std::to_string(value);
    if (digits.size() < width)
        digits.insert(0, width - digits.size(), '0');
    return digits;
}

Result<storage::ImmutableBuffer>
resolve_raster_source(const RasterSourceInput& input, const rom::SourceOwner& source_owner,
                      const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (input.rom_source) {
        auto read = input.rom_source->member_id
                        ? rom::read_narc_member(source_owner, input.rom_source->path,
                                                *input.rom_source->member_id, accounting)
                        : rom::read_file(source_owner, input.rom_source->path, accounting);
        if (!read)
            return Result<storage::ImmutableBuffer>::failure(read.error());
        return decompress_g2d_source(std::move(read).value(), input.rom_source->lz10_mode,
                                     accounting);
    }
    if (!input.bytes)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("raster source owner is unavailable"));
    return Result<storage::ImmutableBuffer>::success(input.bytes);
}

bool valid_output_path(std::string_view path) noexcept { return valid_generated_file_path(path); }

bool valid_raster_source(const RasterSourceInput& input) noexcept {
    return input.bytes ? !input.rom_source.has_value()
                       : input.rom_source && valid_rom_file_path(input.rom_source->path);
}

bool valid_palette_copies(const std::vector<PaletteBankCopy>& copies, bool alternate) noexcept {
    if (copies.size() > 256U ||
        std::any_of(copies.begin(), copies.end(), [](const PaletteBankCopy& copy) {
            return copy.dest_bank > 255U || copy.source_bank > 255U;
        }))
        return false;
    return alternate || std::none_of(copies.begin(), copies.end(), [](const PaletteBankCopy& copy) {
               return copy.from_alternate;
           });
}

bool valid_palette_dim(const std::optional<PaletteDim>& dim) noexcept {
    if (!dim)
        return true;
    return !dim->banks.empty() && dim->banks.size() <= 64U &&
           std::all_of(dim->banks.begin(), dim->banks.end(),
                       [](std::uint32_t bank) { return bank <= 255U; }) &&
           dim->divisor > 0U && dim->numerator <= dim->divisor;
}

bool valid_screen_edits(const std::vector<G2dScreenEdit>& edits) noexcept {
    return edits.size() <= 4096U &&
           std::all_of(edits.begin(), edits.end(), [](const G2dScreenEdit& edit) {
               return (!edit.tile || *edit.tile <= 1023U) &&
                      (!edit.palette || *edit.palette <= 15U) &&
                      (!edit.add_offset || *edit.add_offset <= 65535U) &&
                      (!edit.source_index || (!edit.tile && !edit.palette && !edit.flip_h &&
                                              !edit.flip_v && !edit.add_offset));
           });
}

static bool valid_key_color(const RasterKeyColor& color) noexcept {
    return valid_raster_source(color.palette) && color.bank <= 255U && color.index <= 255U;
}

static bool valid_ink_rows(const std::vector<std::string>& rows) noexcept {
    if (rows.empty() || rows.size() > 4096U || rows.front().empty() || rows.front().size() > 4096U)
        return false;
    for (const std::string& row : rows) {
        if (row.size() != rows.front().size())
            return false;
        for (const char ch : row) {
            if (ch != '#' && ch != '.')
                return false;
        }
    }
    return true;
}

bool valid_raster_layer(const RasterLayer& layer) noexcept {
    const int inputs = (layer.asset_ref ? 1 : 0) + (layer.screen ? 1 : 0) + (layer.cell ? 1 : 0) +
                       (layer.tiles ? 1 : 0) + (layer.solid ? 1 : 0) + (layer.animation ? 1 : 0) +
                       (layer.ink ? 1 : 0);
    if (inputs != 1)
        return false;
    if (layer.crop && (layer.crop->width == 0U || layer.crop->height == 0U))
        return false;
    if (layer.crop && layer.crop_to)
        return false;
    if (layer.key && ((layer.key->from_sample && layer.key->palette_color) ||
                      (!layer.key->from_sample && !layer.key->palette_color) ||
                      (layer.key->palette_color && !valid_key_color(*layer.key->palette_color))))
        return false;
    if (layer.stamp &&
        (!valid_ink_rows(layer.stamp->rows) || layer.stamp->interior.width == 0U ||
         layer.stamp->interior.height == 0U || !valid_key_color(layer.stamp->fill) ||
         !valid_key_color(layer.stamp->bevels[0]) || !valid_key_color(layer.stamp->bevels[1]) ||
         !valid_key_color(layer.stamp->bevels[2])))
        return false;
    if (layer.flatten && (layer.flatten->inset_left > 4096U || layer.flatten->inset_top > 4096U ||
                          layer.flatten->inset_right > 4096U ||
                          layer.flatten->inset_bottom > 4096U || layer.flatten->sample_x >= 4096U))
        return false;
    if (layer.crop_to &&
        (layer.crop_to->asset.family.empty() || !valid_output_path(layer.crop_to->asset.path)))
        return false;
    const bool blend_valid =
        layer.composition == raster::Composition::weighted
            ? layer.blend_divisor > 0U && layer.blend_divisor <= 255U && layer.blend_a <= 255U &&
                  layer.blend_b <= 255U
            : layer.blend_a == 0U && layer.blend_b == 0U && layer.blend_divisor == 0U;
    if (!blend_valid)
        return false;
    if (layer.asset_ref)
        return !layer.asset_ref->family.empty() && valid_output_path(layer.asset_ref->path);
    if (layer.screen)
        return valid_raster_source(layer.screen->character) &&
               valid_raster_source(layer.screen->palette) &&
               valid_raster_source(layer.screen->screen) &&
               (!layer.screen->palette_bank || *layer.screen->palette_bank <= 15U) &&
               valid_screen_edits(layer.screen->edits) &&
               valid_palette_copies(layer.screen->palette_copies, false);
    if (layer.animation)
        return valid_raster_source(layer.animation->character) &&
               valid_raster_source(layer.animation->palette) &&
               valid_raster_source(layer.animation->cell) &&
               valid_raster_source(layer.animation->animation) &&
               (!layer.animation->palette_override || *layer.animation->palette_override <= 15U) &&
               (!layer.animation->mapping || *layer.animation->mapping <= 3U) &&
               valid_palette_copies(layer.animation->palette_copies,
                                    valid_raster_source(layer.animation->state_palette));
    if (layer.cell)
        return valid_raster_source(layer.cell->character) &&
               valid_raster_source(layer.cell->palette) && valid_raster_source(layer.cell->cell) &&
               (!layer.cell->palette_bank || *layer.cell->palette_bank <= 15U);
    if (layer.solid)
        return valid_raster_source(layer.solid->palette) && layer.solid->width > 0U &&
               layer.solid->width <= 4096U && layer.solid->height > 0U &&
               layer.solid->height <= 4096U && layer.solid->bank <= 255U &&
               layer.solid->index <= 255U;
    if (layer.ink)
        return valid_ink_rows(layer.ink->rows);
    if (!layer.tiles)
        return false;
    return valid_raster_source(layer.tiles->character) &&
           valid_raster_source(layer.tiles->palette) && layer.tiles->columns > 0U &&
           layer.tiles->rows > 0U && layer.tiles->palette_bank <= 15U;
}

bool valid_raster_layers(const std::vector<RasterLayer>& layers) noexcept {
    if (layers.empty() || layers.size() > 512U)
        return false;
    for (const RasterLayer& layer : layers) {
        if (!valid_raster_layer(layer))
            return false;
    }
    return true;
}

namespace {

// Canonical tree encoding fed to the digest: one tag byte per value, varint
// lengths, little-endian numbers, table entries in canonical key order
// (integer keys ascending, then string keys lexicographically). Scalars are
// staged in a local buffer so the digest sees few large updates.
class InputDigestWriter final {
  public:
    explicit InputDigestWriter(codec::Sha256& context) : context_(context) {}
    ~InputDigestWriter() { flush(); }
    InputDigestWriter(const InputDigestWriter&) = delete;
    InputDigestWriter& operator=(const InputDigestWriter&) = delete;
    InputDigestWriter(InputDigestWriter&&) = delete;
    InputDigestWriter& operator=(InputDigestWriter&&) = delete;

    void value(const InputValue& value, std::uint32_t depth) {
        if (depth > 64U) {
            tag(0x1FU);
            return;
        }
        if (value.is_boolean()) {
            tag(value.as_boolean() ? 1U : 0U);
        } else if (value.is_number()) {
            tag(2U);
            const double number = value.as_number() == 0.0 ? 0.0 : value.as_number();
            fixed64(std::bit_cast<std::uint64_t>(number));
        } else if (value.is_string()) {
            tag(3U);
            text(value.as_string());
        } else if (value.is_bytes()) {
            tag(4U);
            const auto bytes = value.as_bytes()->bytes();
            varint(bytes.size());
            flush();
            context_.update_bytes(bytes);
        } else {
            table(value.as_table(), depth);
        }
    }

  private:
    static constexpr std::size_t flush_threshold = 1U << 16U;

    void tag(std::uint8_t byte) { buffer_.push_back(static_cast<char>(byte)); }

    void varint(std::uint64_t number) {
        while (number >= 0x80U) {
            buffer_.push_back(static_cast<char>((number & 0x7FU) | 0x80U));
            number >>= 7U;
        }
        buffer_.push_back(static_cast<char>(number));
    }

    void fixed64(std::uint64_t number) {
        for (unsigned int shift = 0; shift < 64U; shift += 8U)
            buffer_.push_back(static_cast<char>((number >> shift) & 0xFFU));
    }

    void text(std::string_view value) {
        varint(value.size());
        buffer_.append(value);
        if (buffer_.size() >= flush_threshold)
            flush();
    }

    void flush() {
        if (buffer_.empty())
            return;
        context_.update_bytes(std::as_bytes(std::span(buffer_)));
        buffer_.clear();
    }

    static bool key_less(const InputKey& left, const InputKey& right) {
        const auto* left_string = std::get_if<std::string>(&left);
        const auto* right_string = std::get_if<std::string>(&right);
        if (left_string != nullptr && right_string != nullptr)
            return *left_string < *right_string;
        if (left_string == nullptr && right_string == nullptr)
            return std::get<std::int64_t>(left) < std::get<std::int64_t>(right);
        return left_string == nullptr;
    }

    void entry(const InputKey& key, const InputValue& value, std::uint32_t depth) {
        if (const auto* name = std::get_if<std::string>(&key)) {
            tag(6U);
            text(*name);
        } else {
            tag(5U);
            fixed64(static_cast<std::uint64_t>(std::get<std::int64_t>(key)));
        }
        this->value(value, depth + 1U);
    }

    void table(const InputValue::Table& table, std::uint32_t depth) {
        tag(7U);
        varint(table.keys.size());
        const bool ordered = std::is_sorted(table.keys.begin(), table.keys.end(), key_less);
        if (ordered) {
            for (std::size_t index = 0; index < table.keys.size(); ++index)
                entry(table.keys[index], table.values[index], depth);
            return;
        }
        std::vector<std::size_t> order(table.keys.size());
        for (std::size_t index = 0; index < order.size(); ++index)
            order[index] = index;
        std::sort(order.begin(), order.end(), [&table](std::size_t left, std::size_t right) {
            return key_less(table.keys[left], table.keys[right]);
        });
        for (const std::size_t index : order)
            entry(table.keys[index], table.values[index], depth);
    }

    codec::Sha256& context_;
    std::string buffer_;
};

} // namespace

void hash_input_value(codec::Sha256& context, const InputValue& value) {
    InputDigestWriter writer(context);
    writer.value(value, 0U);
}

std::string operation_input_digest(std::string_view name, const InputValue& sources,
                                   const InputValue& parameters, const InputValue& outputs) {
    codec::Sha256 context("portemon-operation-input-v2");
    context.update_string(name);
    hash_input_value(context, sources);
    hash_input_value(context, parameters);
    hash_input_value(context, outputs);
    return context.finish_hex();
}

Result<std::span<const std::byte>>
narc_member_view(const rom::SourceOwner& source, const std::string& path, std::uint32_t member_id) {
    auto directory = rom::inspect_narc(source, path);
    if (!directory)
        return Result<std::span<const std::byte>>::failure(directory.error());
    const auto& members = directory.value()->members;
    if (member_id >= members.size())
        return Result<std::span<const std::byte>>::failure(
            Error{ErrorCode::out_of_range, "NARC member id is outside its directory"});
    const rom::NarcMember& member = members[member_id];
    const std::span<const std::byte> source_bytes = source->bytes()->bytes();
    const std::size_t offset =
        static_cast<std::size_t>(directory.value()->data_offset) + member.offset;
    if (offset > source_bytes.size() || member.size > source_bytes.size() - offset)
        return Result<std::span<const std::byte>>::failure(
            Error{ErrorCode::codec, "NARC member exceeds the verified source"});
    return Result<std::span<const std::byte>>::success(source_bytes.subspan(offset, member.size));
}

namespace {

bool narc_has_magic(std::span<const std::byte> bytes, std::size_t offset, std::string_view magic) {
    return offset <= bytes.size() && magic.size() <= bytes.size() - offset &&
           std::equal(magic.begin(), magic.end(),
                      static_cast<const char*>(static_cast<const void*>(bytes.data() + offset)));
}

bool narc_read16(std::span<const std::byte> bytes, std::size_t offset, std::uint16_t& output) {
    if (offset + 2U > bytes.size())
        return false;
    output = static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(bytes[offset])) |
             static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(bytes[offset + 1]) << 8U);
    return true;
}

bool narc_read32(std::span<const std::byte> bytes, std::size_t offset, std::uint32_t& output) {
    if (offset + 4U > bytes.size())
        return false;
    output = 0;
    for (std::size_t index = 0; index < 4U; ++index)
        output |= static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset + index]))
                  << (index * 8U);
    return true;
}

Result<std::monostate>
parse_btaf_ranges(std::span<const std::byte> bytes, std::size_t offset, std::uint32_t block_size,
                  std::vector<std::pair<std::uint32_t, std::uint32_t>>& ranges) {
    const auto fail = [](const char* message) {
        return Result<std::monostate>::failure(invalid(message));
    };
    if (block_size < 12U)
        return fail("NARC file allocation table is duplicated or truncated");
    std::uint16_t count = 0;
    if (!narc_read16(bytes, offset + 8U, count))
        return fail("NARC file allocation table is truncated");
    if (static_cast<std::uint32_t>(count) > (block_size - 12U) / 8U)
        return fail("NARC file allocation records exceed their block");
    for (std::uint16_t member = 0; member < count; ++member) {
        std::uint32_t start = 0;
        std::uint32_t end = 0;
        if (!narc_read32(bytes, offset + 12U + static_cast<std::size_t>(member) * 8U, start) ||
            !narc_read32(bytes, offset + 16U + static_cast<std::size_t>(member) * 8U, end))
            return fail("NARC file allocation record is truncated");
        if (start > end)
            return fail("NARC member range is reversed");
        ranges.emplace_back(start, end - start);
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<std::vector<std::span<const std::byte>>>
parse_narc_member_spans(std::span<const std::byte> bytes) {
    const auto fail = [](const char* message) {
        return Result<std::vector<std::span<const std::byte>>>::failure(invalid(message));
    };
    std::uint16_t byte_order = 0;
    std::uint32_t declared_size = 0;
    std::uint16_t header_size = 0;
    std::uint16_t block_count = 0;
    if (bytes.size() < 16U || !narc_has_magic(bytes, 0U, "NARC") ||
        !narc_read16(bytes, 4U, byte_order) || byte_order != 0xfffeU ||
        !narc_read32(bytes, 8U, declared_size) || !narc_read16(bytes, 12U, header_size) ||
        !narc_read16(bytes, 14U, block_count))
        return fail("NARC header is malformed");
    if (declared_size < 16U || declared_size > bytes.size() || header_size < 16U ||
        header_size > declared_size)
        return fail("NARC length or header size is invalid");
    std::size_t offset = header_size;
    bool have_btaf = false;
    bool have_gmif = false;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> ranges;
    std::size_t gmif_data = 0;
    std::size_t gmif_size = 0;
    for (std::uint16_t block = 0; block < block_count; ++block) {
        if (offset > declared_size || declared_size - offset < 8U)
            return fail("NARC block header is truncated");
        std::uint32_t block_size = 0;
        if (!narc_read32(bytes, offset + 4U, block_size))
            return fail("NARC block header is truncated");
        if (block_size < 8U || block_size > declared_size - offset)
            return fail("NARC block exceeds its archive");
        if (narc_has_magic(bytes, offset, "BTAF")) {
            if (have_btaf)
                return fail("NARC file allocation table is duplicated or truncated");
            if (auto parsed = parse_btaf_ranges(bytes, offset, block_size, ranges); !parsed)
                return Result<std::vector<std::span<const std::byte>>>::failure(parsed.error());
            have_btaf = true;
        } else if (narc_has_magic(bytes, offset, "GMIF")) {
            if (have_gmif)
                return fail("NARC image data block is duplicated");
            gmif_data = offset + 8U;
            gmif_size = block_size - 8U;
            have_gmif = true;
        }
        offset += block_size;
    }
    if (!have_btaf || !have_gmif)
        return fail("NARC required block is missing");
    std::vector<std::span<const std::byte>> members;
    members.reserve(ranges.size());
    for (const auto& [start, size] : ranges) {
        if (start > gmif_size || size > gmif_size - start)
            return fail("NARC member exceeds its image data block");
        members.push_back(bytes.subspan(gmif_data + start, size));
    }
    return Result<std::vector<std::span<const std::byte>>>::success(std::move(members));
}

Result<std::vector<std::vector<std::byte>>> parse_narc_members(std::span<const std::byte> bytes) {
    auto spans = parse_narc_member_spans(bytes);
    if (!spans)
        return Result<std::vector<std::vector<std::byte>>>::failure(spans.error());
    std::vector<std::vector<std::byte>> members;
    members.reserve(spans.value().size());
    for (const std::span<const std::byte> member : spans.value())
        members.emplace_back(member.begin(), member.end());
    return Result<std::vector<std::vector<std::byte>>>::success(std::move(members));
}

namespace {

struct SdatBlock final {
    std::size_t offset;
    std::size_t size;
};

struct SdatFileRange final {
    std::size_t offset;
    std::size_t size;
};

bool sdat_magic_is(std::span<const std::byte> bytes, std::size_t declared_size, std::size_t offset,
                   std::string_view magic) {
    return offset <= declared_size && magic.size() <= declared_size - offset &&
           std::equal(magic.begin(), magic.end(),
                      static_cast<const char*>(static_cast<const void*>(bytes.data() + offset)));
}

Result<std::monostate> collect_sdat_files(std::span<const std::byte> bytes, const SdatBlock& fat,
                                          const SdatBlock& file, std::size_t file_count,
                                          std::vector<SdatFileRange>& files) {
    const auto fail = [](const char* message) {
        return Result<std::monostate>::failure(invalid(message));
    };
    const std::size_t file_image_start = file.offset + 0x18;
    const std::size_t file_image_end = file.offset + file.size;
    files.reserve(file_count);
    for (std::size_t file_id = 0; file_id < file_count; ++file_id) {
        const std::size_t record = fat.offset + 12 + file_id * 16;
        const std::size_t offset = u32(bytes, record);
        const std::size_t size = u32(bytes, record + 4);
        if (offset < file_image_start || offset > file_image_end || size > file_image_end - offset)
            return fail("source-plan SDAT FAT range is outside the FILE image");
        files.push_back({offset, size});
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_sdat_info_records(std::span<const std::byte> bytes,
                                                  std::size_t declared_size, const SdatBlock& info,
                                                  const std::vector<SdatFileRange>& files) {
    const auto fail = [](const char* message) {
        return Result<std::monostate>::failure(invalid(message));
    };
    constexpr std::array<std::size_t, 8> record_sizes{12, 4, 12, 4, 8, 0, 8, 8};
    constexpr std::array<std::string_view, 8> resource_magics{"SSEQ", "SSAR", "SBNK", "SWAR",
                                                              "",     "",     "",     "STRM"};
    for (std::size_t section = 0; section < record_sizes.size(); ++section) {
        const std::size_t list_offset = u32(bytes, info.offset + 8 + section * 4);
        if (list_offset > info.size || info.size - list_offset < 4)
            return fail("source-plan SDAT INFO list pointer is out of bounds");
        const std::size_t count = u32(bytes, info.offset + list_offset);
        if (count > (info.size - list_offset - 4) / 4)
            return fail("source-plan SDAT INFO list exceeds its block");
        for (std::size_t item = 0; item < count; ++item) {
            const std::size_t slot = u32(bytes, info.offset + list_offset + 4 + item * 4);
            if (slot == 0)
                continue;
            if (slot > info.size || 4 > info.size - slot)
                return fail("source-plan SDAT INFO record header exceeds its block");
            if (slot > info.size || record_sizes[section] > info.size - slot)
                return fail("source-plan SDAT INFO record exceeds its block");
            if (section == 5) {
                const std::size_t entries = u32(bytes, info.offset + slot);
                if (entries > (info.size - slot - 4) / 8)
                    return fail("source-plan SDAT group entries exceed their block");
                continue;
            }
            if (resource_magics[section].empty())
                continue;
            const std::size_t file_id = u16(bytes, info.offset + slot);
            if (file_id >= files.size())
                return fail("source-plan SDAT INFO record references a missing FAT entry");
            const SdatFileRange resource = files[file_id];
            if (resource.size < 0x10 ||
                !sdat_magic_is(bytes, declared_size, resource.offset, resource_magics[section]) ||
                u32(bytes, resource.offset + 8) != resource.size)
                return fail("source-plan SDAT resource type or size is invalid");
        }
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<std::monostate> validate_sdat_file_closure(std::span<const std::byte> bytes) {
    const auto fail = [](const char* message) {
        return Result<std::monostate>::failure(invalid(message));
    };
    if (bytes.size() < 0x30 ||
        !std::equal(std::string_view("SDAT").begin(), std::string_view("SDAT").end(),
                    static_cast<const char*>(static_cast<const void*>(bytes.data()))) ||
        u16(bytes, 4) != 0xfeffU || u16(bytes, 6) != 0x0100U)
        return fail("source-plan SDAT header is malformed");
    const std::size_t declared_size = u32(bytes, 8);
    const std::size_t header_size = u16(bytes, 12);
    const std::size_t block_count = u16(bytes, 14);
    if (declared_size > bytes.size() || declared_size < 0x30 ||
        (block_count != 3 && block_count != 4) || header_size < 0x10 + block_count * 8 ||
        header_size > declared_size)
        return fail("source-plan SDAT bounds are invalid");

    std::array<std::optional<SdatBlock>, 4> blocks;
    for (std::size_t index = 0; index < blocks.size(); ++index) {
        const std::size_t offset = u32(bytes, 0x10 + index * 8);
        const std::size_t size = u32(bytes, 0x14 + index * 8);
        if (offset == 0)
            continue;
        if (offset < header_size || offset > declared_size || size > declared_size - offset)
            return fail("source-plan SDAT block is out of bounds");
        blocks[index] = SdatBlock{offset, size};
    }
    const auto& info_block = blocks[1];
    if (!info_block)
        return fail("source-plan SDAT INFO, FAT, or FILE block is missing");
    const SdatBlock& info = info_block.value();
    const auto& fat_block = blocks[2];
    if (!fat_block)
        return fail("source-plan SDAT INFO, FAT, or FILE block is missing");
    const SdatBlock& fat = fat_block.value();
    const auto& file_block = blocks[3];
    if (!file_block)
        return fail("source-plan SDAT INFO, FAT, or FILE block is missing");
    const SdatBlock& file = file_block.value();
    if (info.size < 0x28 || info.size > declared_size - info.offset ||
        !sdat_magic_is(bytes, declared_size, info.offset, "INFO") ||
        u32(bytes, info.offset + 4) != info.size)
        return fail("source-plan SDAT INFO block is malformed");
    if (fat.size < 12 || !sdat_magic_is(bytes, declared_size, fat.offset, "FAT "))
        return fail("source-plan SDAT FAT block is malformed");
    const std::size_t fat_size = u32(bytes, fat.offset + 4);
    const std::size_t file_count = u32(bytes, fat.offset + 8);
    if (fat_size < 12 || fat_size > fat.size || file_count > (fat_size - 12) / 16 ||
        fat_size != 12 + file_count * 16)
        return fail("source-plan SDAT FAT table is malformed");
    if (file.size < 0x18 || !sdat_magic_is(bytes, declared_size, file.offset, "FILE"))
        return fail("source-plan SDAT FILE block is malformed");
    std::vector<SdatFileRange> files;
    if (auto collected = collect_sdat_files(bytes, fat, file, file_count, files); !collected)
        return collected;
    return validate_sdat_info_records(bytes, declared_size, info, files);
}

LiteralValue literal_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue literal_number(std::uint32_t value) {
    return LiteralValue{static_cast<double>(value)};
}

LiteralValue literal_number(std::int64_t value) { return LiteralValue{static_cast<double>(value)}; }

LiteralValue literal_number(double value) { return LiteralValue{value}; }

LiteralValue literal_boolean(bool value) { return LiteralValue{value}; }

LiteralValue literal_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_numeric_map(std::vector<std::pair<std::uint32_t, LiteralValue>> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (auto& [key, value] : values)
        table->entries.push_back({LiteralKey{static_cast<std::int64_t>(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_numeric_record(std::vector<std::pair<std::int64_t, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{key}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_numeric_record(std::vector<std::pair<std::uint32_t, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{static_cast<std::int64_t>(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

bool input_archive_source(const InputValue* value, ItemsArchiveSource& output) {
    if (value == nullptr)
        return false;
    if (value->is_table() && exact_fields(*value, {"kind", "path"})) {
        const auto& table = value->as_table();
        const InputValue* kind = field(table, "kind");
        const InputValue* path = field(table, "path");
        std::string decoded_path;
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "rom_file" ||
            !input_string(path, decoded_path) || !valid_rom_file_path(decoded_path))
            return false;
        output.bytes = storage::ImmutableBuffer{};
        output.path = std::move(decoded_path);
        output.literal = false;
        return true;
    }
    if (value->is_table() && exact_fields(*value, {"kind", "data"})) {
        const auto& table = value->as_table();
        const InputValue* kind = field(table, "kind");
        const InputValue* data = field(table, "data");
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "bytes" ||
            data == nullptr)
            return false;
        if (data->is_bytes()) {
            output.bytes = data->as_bytes();
            output.path.clear();
            output.literal = true;
            return true;
        }
        if (!data->is_string())
            return false;
        const std::string& text = data->as_string();
        auto builder = storage::BufferBuilder::create(text.size());
        if (!builder)
            return false;
        auto appended = builder.value().append(std::as_bytes(std::span(text)));
        if (!appended)
            return false;
        auto sealed = std::move(builder).value().seal();
        if (!sealed)
            return false;
        output.bytes = std::move(sealed).value();
        output.path.clear();
        output.literal = true;
        return true;
    }
    return false;
}

const MonCatalogKey* mon_key(const std::vector<MonCatalogKey>& keys, std::uint32_t native_id) {
    const auto found = std::lower_bound(
        keys.begin(), keys.end(), native_id,
        [](const MonCatalogKey& item, std::uint32_t id) { return item.native_id < id; });
    return found != keys.end() && found->native_id == native_id ? &*found : nullptr;
}

const LiteralValue* literal_field_value(const LiteralValue& value, std::string_view name) {
    const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || !*table)
        return nullptr;
    for (const LiteralEntry& entry : (*table)->entries) {
        const auto* key = std::get_if<std::string>(&entry.key.value);
        if (key != nullptr && *key == name)
            return &entry.value;
    }
    return nullptr;
}

LiteralValue literal_replace_field(const LiteralValue& value, std::string name,
                                   LiteralValue replacement) {
    const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || !*table)
        return value;
    auto result = std::make_shared<LiteralValue::Table>();
    result->entries.reserve((*table)->entries.size() + 1U);
    bool replaced = false;
    for (const LiteralEntry& entry : (*table)->entries) {
        const auto* key = std::get_if<std::string>(&entry.key.value);
        if (key != nullptr && *key == name) {
            result->entries.push_back({LiteralKey{name}, replacement});
            replaced = true;
        } else {
            result->entries.push_back(entry);
        }
    }
    if (!replaced)
        result->entries.push_back({LiteralKey{std::move(name)}, std::move(replacement)});
    return LiteralValue{LiteralValue::TableOwner(std::move(result))};
}

// Selector-pack variant bindings for pattern clips: referenced
// texture/palette pairs become sorted material variants on the single
// projected material, with their banks merged into the texture banks.
Result<std::monostate> apply_pattern_selector_variants(
    LiteralValue& descriptor, std::map<std::string, std::string>& texture_banks,
    const nitro::g3d::TexturePack& selector_pack, const nitro::g3d::PatternAnimation& animation,
    const std::string& texture_directory, const std::string& texture_suffix) {
    std::vector<std::string> texture_names;
    std::vector<std::string> palette_names;
    texture_names.reserve(selector_pack.textures.size());
    palette_names.reserve(selector_pack.palettes.size());
    for (const nitro::g3d::TextureRecord& texture : selector_pack.textures)
        texture_names.push_back(texture.name);
    for (const nitro::g3d::PaletteRecord& palette : selector_pack.palettes)
        palette_names.push_back(palette.name);
    std::vector<std::pair<std::string, LiteralValue>> variant_values;
    std::map<std::string, std::string> variant_banks;
    std::set<std::string> seen_variants;
    const nitro::g3d::PatternTarget& target = animation.targets.front();
    for (const nitro::g3d::PatternKey& selector : target.keys) {
        const std::string& texture_name = texture_names[selector.texture_index];
        const std::string& palette_name = palette_names[selector.palette_index];
        std::string variant_name = texture_name;
        variant_name += "+";
        variant_name += palette_name;
        if (!seen_variants.insert(variant_name).second)
            continue;
        auto decoded = nitro::g3d::decode_texture(selector_pack, texture_name, palette_name);
        if (!decoded)
            return Result<std::monostate>::failure(decoded.error());
        auto encoded = model::encode_texture_bank(texture_name, palette_name, decoded.value());
        if (!encoded)
            return Result<std::monostate>::failure(encoded.error());
        std::string texture_path = texture_directory;
        texture_path += encoded.value().key;
        texture_path += texture_suffix;
        auto [bank, inserted] = variant_banks.emplace(texture_path, encoded.value().bytes);
        if (!inserted && bank->second != encoded.value().bytes)
            return Result<std::monostate>::failure(
                invalid("follower-reaction texture bank path collision"));
        const auto texture_record = std::find_if(
            selector_pack.textures.begin(), selector_pack.textures.end(),
            [&](const nitro::g3d::TextureRecord& texture) { return texture.name == texture_name; });
        if (texture_record == selector_pack.textures.end())
            return Result<std::monostate>::failure(
                invalid("follower-reaction texture record is absent"));
        variant_values.emplace_back(
            variant_name,
            literal_record(
                {{"name", literal_string(variant_name)},
                 {"texture", literal_record({{"file", literal_string(texture_path)},
                                             {"textureName", literal_string(texture_name)},
                                             {"paletteName", literal_string(palette_name)}})},
                 {"width", literal_number(static_cast<std::uint32_t>(decoded.value().width))},
                 {"height", literal_number(static_cast<std::uint32_t>(decoded.value().height))},
                 {"textureFormat",
                  literal_number(static_cast<std::uint32_t>(texture_record->format))},
                 {"alphaUsage",
                  literal_record(
                      {{"hasZero", literal_boolean(decoded.value().has_zero_alpha)},
                       {"hasPartial", literal_boolean(decoded.value().has_partial_alpha)},
                       {"hasOpaque", literal_boolean(decoded.value().has_opaque_alpha)}})}}));
    }
    std::sort(variant_values.begin(), variant_values.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    std::vector<LiteralValue> variants;
    variants.reserve(variant_values.size());
    for (auto& variant : variant_values)
        variants.push_back(std::move(variant.second));
    const LiteralValue* material_values = literal_field_value(descriptor, "materials");
    const auto* material_array =
        material_values == nullptr ? nullptr
                                   : std::get_if<LiteralValue::TableOwner>(&material_values->value);
    if (material_array == nullptr || !*material_array || (*material_array)->entries.size() != 1U)
        return Result<std::monostate>::failure(
            invalid("follower-reaction projected material is missing"));
    const LiteralValue material = literal_replace_field(
        (*material_array)->entries.front().value, "variants", literal_array(std::move(variants)));
    descriptor = literal_replace_field(descriptor, "materials", literal_array({material}));
    for (auto& [path, bytes] : variant_banks) {
        const auto found = texture_banks.find(path);
        if (found != texture_banks.end() && found->second != bytes)
            return Result<std::monostate>::failure(
                invalid("follower-reaction texture bank path collision"));
        texture_banks.emplace(path, std::move(bytes));
    }
    return Result<std::monostate>::success();
}

} // namespace portemon::runtime::producer::operation_detail
