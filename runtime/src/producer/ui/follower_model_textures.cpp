// Follower-model ending textures (hgss.follower_model_textures):
// decode one NSBTX follower texture per entry -- 4bpp units concatenated
// in texel-offset order, palette bank 0 normally and bank 1 (entry 2, or
// entry 0 + 32 bytes when the model carries one palette) for shiny --
// and render the registration overworld sequences 0-3 plus the showcase
// party-icon sequence 0 over it through the shared G2D animation
// renderer. Krabby/Kingler icons rotate the tile chunks by six frames;
// the large size class is tp_param byte 1 at the species offset member.
#include "runtime/src/producer/ui/follower_model_textures.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/ui/g2d_operation.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/rom/source.hpp"

#include <algorithm>
#include <array>
#include <map>
#include <set>
#include <utility>

namespace portemon::runtime::producer::operation_detail {
namespace {

void append_u16(std::vector<std::byte>& bytes, std::uint16_t value) {
    bytes.push_back(static_cast<std::byte>(value & 255U));
    bytes.push_back(static_cast<std::byte>((value >> 8U) & 255U));
}

void append_u32(std::vector<std::byte>& bytes, std::uint32_t value) {
    for (unsigned shift = 0; shift < 32U; shift += 8U)
        bytes.push_back(static_cast<std::byte>((value >> shift) & 255U));
}

void append_magic(std::vector<std::byte>& bytes, const char* magic) {
    for (std::size_t index = 0; index < 4U; ++index)
        bytes.push_back(static_cast<std::byte>(magic[index]));
}

// Minimal NCGR envelope around raw depth-3 tile bytes, in the exact
// block layout the shared G2D renderers scan (reversed block magic,
// CHAR payload: depth at +4, tile byte count at +16, tile offset +20).
std::vector<std::byte> synthetic_ncgr(std::span<const std::byte> tiles) {
    const std::uint32_t block_size = static_cast<std::uint32_t>(8U + 24U + tiles.size());
    std::vector<std::byte> bytes;
    bytes.reserve(16U + block_size);
    append_magic(bytes, "RGCN");
    append_u16(bytes, 0xfeffU);
    append_u16(bytes, 0x0100U);
    append_u32(bytes, 16U + block_size);
    append_u16(bytes, 16U);
    append_u16(bytes, 1U);
    append_magic(bytes, "RAHC");
    append_u32(bytes, block_size);
    append_u32(bytes, 0U);
    append_u32(bytes, 3U);
    append_u32(bytes, 0U);
    append_u32(bytes, 0U);
    append_u32(bytes, static_cast<std::uint32_t>(tiles.size()));
    append_u32(bytes, 24U);
    bytes.insert(bytes.end(), tiles.begin(), tiles.end());
    return bytes;
}

// Minimal RLCN/TTLP envelope around one 16-color RGB555 bank, in the
// packed-depth form the shared palette decoder reads directly.
std::vector<std::byte> synthetic_nclr(const std::array<std::uint16_t, 16>& colors) {
    std::vector<std::byte> bytes;
    bytes.reserve(72U);
    append_magic(bytes, "RLCN");
    append_u16(bytes, 0xfeffU);
    append_u16(bytes, 0x0100U);
    append_u32(bytes, 72U);
    append_u16(bytes, 16U);
    append_u16(bytes, 1U);
    append_magic(bytes, "TTLP");
    append_u32(bytes, 56U);
    append_u32(bytes, 3U);
    append_u32(bytes, 0U);
    append_u32(bytes, 32U);
    append_u32(bytes, 16U);
    for (const std::uint16_t color : colors)
        append_u16(bytes, color);
    return bytes;
}

struct DecodedFollowerTexture final {
    std::vector<std::byte> tiles;
    std::array<std::array<std::uint16_t, 16>, 2> banks{};
};

Result<DecodedFollowerTexture> decode_follower_texture(std::span<const std::byte> source) {
    auto pack = nitro::g3d::decode_btx0(source);
    if (!pack)
        return Result<DecodedFollowerTexture>::failure(pack.error());
    std::vector<const nitro::g3d::TextureRecord*> units;
    units.reserve(pack.value().textures.size());
    for (const nitro::g3d::TextureRecord& texture : pack.value().textures) {
        if (texture.format != 3U)
            return Result<DecodedFollowerTexture>::failure(
                invalid("follower model texture is not 4bpp palette data"));
        units.push_back(&texture);
    }
    if (units.empty() || pack.value().palettes.empty())
        return Result<DecodedFollowerTexture>::failure(
            invalid("follower model texture carries no frames or palette"));
    std::sort(units.begin(), units.end(),
              [](const nitro::g3d::TextureRecord* left, const nitro::g3d::TextureRecord* right) {
                  return left->texel_offset < right->texel_offset;
              });
    DecodedFollowerTexture decoded;
    for (const nitro::g3d::TextureRecord* unit : units) {
        const auto chunk = pack.value().source.subspan(unit->data_absolute, unit->data_size);
        decoded.tiles.insert(decoded.tiles.end(), chunk.begin(), chunk.end());
    }
    for (std::size_t bank = 0; bank < 2U; ++bank) {
        const nitro::g3d::PaletteRecord& palette = bank < pack.value().palettes.size()
                                                       ? pack.value().palettes[bank]
                                                       : pack.value().palettes.front();
        std::size_t base = palette.data_absolute;
        if (bank == 1U && pack.value().palettes.size() < 2U)
            base += 32U;
        if (base > pack.value().source.size() || pack.value().source.size() - base < 32U)
            return Result<DecodedFollowerTexture>::failure(
                invalid("follower model palette is truncated"));
        for (std::size_t index = 0; index < 16U; ++index) {
            const std::size_t offset = base + index * 2U;
            decoded.banks[bank][index] = static_cast<std::uint16_t>(
                std::to_integer<unsigned>(pack.value().source[offset]) |
                (std::to_integer<unsigned>(pack.value().source[offset + 1U]) << 8U));
        }
    }
    return Result<DecodedFollowerTexture>::success(std::move(decoded));
}

struct SpriteBank final {
    g2d::CellBank cells;
    std::vector<g2d::AnimationSequence> animations;
};

Result<SpriteBank> decode_sprite_bank(const storage::ImmutableBuffer& cells,
                                      const storage::ImmutableBuffer& animation) {
    auto decoded_cells = g2d::decode_cell_bank(cells->bytes());
    if (!decoded_cells)
        return Result<SpriteBank>::failure(decoded_cells.error());
    auto decoded_animations = g2d::decode_animation_bank(animation->bytes());
    if (!decoded_animations)
        return Result<SpriteBank>::failure(decoded_animations.error());
    return Result<SpriteBank>::success(
        SpriteBank{std::move(decoded_cells).value(), std::move(decoded_animations).value()});
}

Result<FollowerModelTextureSequenceResult>
render_sequence(std::span<const std::byte> character, std::span<const std::byte> palette,
                const SpriteBank& bank, std::uint32_t sequence_id,
                const Sha1FileOutput& frames_output,
                std::map<std::string, storage::ImmutableBuffer>& published,
                std::vector<PreparedOutput>& outputs,
                const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (sequence_id >= bank.animations.size())
        return Result<FollowerModelTextureSequenceResult>::failure(
            invalid("follower model animation sequence is missing"));
    const g2d::AnimationSequence& sequence = bank.animations[sequence_id];
    FollowerModelTextureSequenceResult result;
    result.play_mode = sequence.play_mode;
    result.loop_start_frame_idx = sequence.loop_start_frame_idx;
    for (std::size_t frame_id = 0; frame_id < sequence.frames.size(); ++frame_id) {
        const g2d::AnimationFrame& frame = sequence.frames[frame_id];
        if (frame.cell >= bank.cells.cells.size())
            return Result<FollowerModelTextureSequenceResult>::failure(
                invalid("follower model animation references an absent cell"));
        FollowerModelTextureFrameResult frame_result;
        frame_result.duration = frame.duration;
        if (bank.cells.cells[frame.cell].objects.empty()) {
            frame_result.empty_cell = true;
            result.frames.push_back(std::move(frame_result));
            continue;
        }
        auto rendered =
            g2d::render_animation_frame_image(character, palette, bank.cells, sequence, frame_id,
                                              std::nullopt, std::nullopt, std::nullopt);
        if (!rendered)
            return Result<FollowerModelTextureSequenceResult>::failure(rendered.error());
        const raster::Image& dimensions = rendered.value().sprite.image;
        auto encoded = raster::encode_g4im(dimensions);
        if (!encoded)
            return Result<FollowerModelTextureSequenceResult>::failure(encoded.error());
        auto logical_buffer = make_buffer(encoded.value(), accounting);
        if (!logical_buffer)
            return Result<FollowerModelTextureSequenceResult>::failure(logical_buffer.error());
        const auto& logical = logical_buffer.value();
        const std::string sha1 = codec::sha1_hex(logical->bytes());
        std::string path = frames_output.directory + sha1 + frames_output.suffix;
        if (!valid_generated_file_path(path))
            return Result<FollowerModelTextureSequenceResult>::failure(
                invalid("follower model frame path is invalid"));
        const auto existing = published.find(path);
        if (existing != published.end()) {
            if (existing->second->bytes().size() != logical->bytes().size() ||
                !std::equal(existing->second->bytes().begin(), existing->second->bytes().end(),
                            logical->bytes().begin()))
                return Result<FollowerModelTextureSequenceResult>::failure(
                    invalid("follower model frame path collision"));
        } else {
            auto blob = storage::StoredBlob::pack(logical, accounting);
            if (!blob)
                return Result<FollowerModelTextureSequenceResult>::failure(blob.error());
            published.emplace(path, logical);
            outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        }
        frame_result.path = path;
        frame_result.width = dimensions.width;
        frame_result.height = dimensions.height;
        frame_result.origin_x = rendered.value().sprite.offset_x;
        frame_result.origin_y = rendered.value().sprite.offset_y;
        frame_result.bytes_sha1 = sha1;
        result.frames.push_back(std::move(frame_result));
    }
    return Result<FollowerModelTextureSequenceResult>::success(std::move(result));
}

} // namespace

Result<Operation> decode_follower_model_textures(const InputValue& sources,
                                                 const InputValue& parameters,
                                                 const InputValue& outputs) {
    if (!exact_fields(sources, {"models", "params", "owSmallCells", "owSmallAnim", "owLargeCells",
                                "owLargeAnim", "iconSmallCells", "iconSmallAnim", "iconLargeCells",
                                "iconLargeAnim"}) ||
        !exact_fields(parameters, {"entries"}) || !exact_fields(outputs, {"frames"}))
        return Result<Operation>::failure(invalid("follower model textures inputs are invalid"));
    FollowerModelTexturesOperation operation;
    const auto& source_table = sources.as_table();
    if (!input_source_path(field(source_table, "models"), operation.models_path) ||
        !input_source_path(field(source_table, "params"), operation.params_path) ||
        operation.models_path.empty() || operation.params_path.empty())
        return Result<Operation>::failure(invalid("follower model textures inputs are invalid"));
    const auto decode_source = [&source_table](const char* name, RasterSourceInput& output) {
        auto decoded = decode_raster_source(*field(source_table, name));
        if (!decoded)
            return false;
        output = std::move(decoded).value();
        return true;
    };
    if (!decode_source("owSmallCells", operation.ow_small_cells) ||
        !decode_source("owSmallAnim", operation.ow_small_anim) ||
        !decode_source("owLargeCells", operation.ow_large_cells) ||
        !decode_source("owLargeAnim", operation.ow_large_anim) ||
        !decode_source("iconSmallCells", operation.icon_small_cells) ||
        !decode_source("iconSmallAnim", operation.icon_small_anim) ||
        !decode_source("iconLargeCells", operation.icon_large_cells) ||
        !decode_source("iconLargeAnim", operation.icon_large_anim))
        return Result<Operation>::failure(invalid("follower model textures inputs are invalid"));
    std::vector<const InputValue*> entry_values;
    if (!input_array(field(parameters.as_table(), "entries"), entry_values) ||
        entry_values.empty() || entry_values.size() > 1024U)
        return Result<Operation>::failure(invalid("follower model texture entries are invalid"));
    std::set<std::string> seen_entries;
    for (const InputValue* entry_value : entry_values) {
        if (entry_value == nullptr || !entry_value->is_table() ||
            !exact_fields(*entry_value,
                          {"key", "species", "form", "gender", "modelMember", "paramMember"}))
            return Result<Operation>::failure(
                invalid("follower model texture entries are invalid"));
        FollowerModelTextureSelection entry;
        const auto& entry_table = entry_value->as_table();
        if (!input_string(field(entry_table, "key"), entry.key) || entry.key.empty() ||
            !input_u32(field(entry_table, "species"), entry.species) || entry.species == 0U ||
            entry.species > 1024U || !input_u32(field(entry_table, "form"), entry.form) ||
            entry.form > 1024U || !input_string(field(entry_table, "gender"), entry.gender) ||
            (entry.gender != "male" && entry.gender != "female") ||
            !input_u32(field(entry_table, "modelMember"), entry.model_member) ||
            !input_u32(field(entry_table, "paramMember"), entry.param_member) ||
            !seen_entries.insert(entry.key + "/" + std::to_string(entry.form) + "/" + entry.gender)
                 .second)
            return Result<Operation>::failure(
                invalid("follower model texture entries are invalid"));
        operation.entries.push_back(std::move(entry));
    }
    const InputValue* frames_binding = field(outputs.as_table(), "frames");
    if (frames_binding == nullptr || !frames_binding->is_table() ||
        !exact_fields(*frames_binding, {"kind", "directory", "suffix"}))
        return Result<Operation>::failure(
            invalid("follower model textures frames binding is invalid"));
    const InputValue* kind = field(frames_binding->as_table(), "kind");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "sha1_file" ||
        !input_string(field(frames_binding->as_table(), "directory"),
                      operation.frames_output.directory) ||
        !input_string(field(frames_binding->as_table(), "suffix"),
                      operation.frames_output.suffix) ||
        !valid_sha1_file_output(operation.frames_output))
        return Result<Operation>::failure(
            invalid("follower model textures frames binding is invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate>
validate_follower_model_textures_result(const FollowerModelTexturesOperation& operation,
                                        const OperationResult& result) {
    const auto* textures = std::get_if<FollowerModelTexturesResult>(&result);
    if (textures == nullptr || textures->entries.size() != operation.entries.size())
        return Result<std::monostate>::failure(
            invalid("follower model textures result is invalid"));
    const auto valid_sequence = [](const FollowerModelTextureSequenceResult& sequence) {
        if (sequence.frames.empty() || sequence.frames.size() > 4096U)
            return false;
        for (const FollowerModelTextureFrameResult& frame : sequence.frames) {
            if (frame.empty_cell) {
                if (!frame.path.empty())
                    return false;
            } else if (!valid_generated_file_path(frame.path) || frame.width == 0U ||
                       frame.height == 0U || frame.bytes_sha1.size() != 40U) {
                return false;
            }
        }
        return true;
    };
    for (std::size_t index = 0; index < operation.entries.size(); ++index) {
        const FollowerModelTextureSelection& selection = operation.entries[index];
        const FollowerModelTextureEntryResult& entry = textures->entries[index];
        if (entry.key != selection.key || entry.species != selection.species ||
            entry.form != selection.form || entry.gender != selection.gender ||
            entry.ow_normal.size() != 4U || entry.ow_shiny.size() != 4U)
            return Result<std::monostate>::failure(
                invalid("follower model textures result is invalid"));
        for (const FollowerModelTextureSequenceResult& sequence : entry.ow_normal)
            if (!valid_sequence(sequence))
                return Result<std::monostate>::failure(
                    invalid("follower model textures result is invalid"));
        for (const FollowerModelTextureSequenceResult& sequence : entry.ow_shiny)
            if (!valid_sequence(sequence))
                return Result<std::monostate>::failure(
                    invalid("follower model textures result is invalid"));
        if (!valid_sequence(entry.icon_normal) || !valid_sequence(entry.icon_shiny))
            return Result<std::monostate>::failure(
                invalid("follower model textures result is invalid"));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_follower_model_textures_result_paths(const OperationResult& result,
                                              const std::vector<std::string>& output_paths) {
    const auto* textures = std::get_if<FollowerModelTexturesResult>(&result);
    if (textures == nullptr)
        return Result<std::monostate>::failure(
            invalid("follower model textures result is invalid"));
    std::set<std::string> required;
    const auto collect = [&required](const FollowerModelTextureSequenceResult& sequence) {
        for (const FollowerModelTextureFrameResult& frame : sequence.frames)
            if (!frame.path.empty())
                required.insert(frame.path);
    };
    for (const FollowerModelTextureEntryResult& entry : textures->entries) {
        for (const FollowerModelTextureSequenceResult& sequence : entry.ow_normal)
            collect(sequence);
        for (const FollowerModelTextureSequenceResult& sequence : entry.ow_shiny)
            collect(sequence);
        collect(entry.icon_normal);
        collect(entry.icon_shiny);
    }
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    if (actual != required || output_paths.size() != required.size())
        return Result<std::monostate>::failure(
            invalid("follower model textures output paths are invalid"));
    return Result<std::monostate>::success();
}

namespace {

struct FollowerSpriteBanks final {
    SpriteBank ow_small;
    SpriteBank ow_large;
    SpriteBank icon_small;
    SpriteBank icon_large;
};

Result<FollowerSpriteBanks>
decode_follower_sprite_banks(const FollowerModelTexturesOperation& operation,
                             const OperationExecutionContext& context) {
    const auto resolve = [&context](const RasterSourceInput& source) {
        return resolve_raster_source(source, context.source_owner, context.accounting);
    };
    auto ow_small_cells = resolve(operation.ow_small_cells);
    auto ow_small_anim = resolve(operation.ow_small_anim);
    auto ow_large_cells = resolve(operation.ow_large_cells);
    auto ow_large_anim = resolve(operation.ow_large_anim);
    auto icon_small_cells = resolve(operation.icon_small_cells);
    auto icon_small_anim = resolve(operation.icon_small_anim);
    auto icon_large_cells = resolve(operation.icon_large_cells);
    auto icon_large_anim = resolve(operation.icon_large_anim);
    if (!ow_small_cells || !ow_small_anim || !ow_large_cells || !ow_large_anim ||
        !icon_small_cells || !icon_small_anim || !icon_large_cells || !icon_large_anim)
        return Result<FollowerSpriteBanks>::failure(!ow_small_cells     ? ow_small_cells.error()
                                                    : !ow_small_anim    ? ow_small_anim.error()
                                                    : !ow_large_cells   ? ow_large_cells.error()
                                                    : !ow_large_anim    ? ow_large_anim.error()
                                                    : !icon_small_cells ? icon_small_cells.error()
                                                    : !icon_small_anim  ? icon_small_anim.error()
                                                    : !icon_large_cells ? icon_large_cells.error()
                                                                        : icon_large_anim.error());
    auto ow_small = decode_sprite_bank(ow_small_cells.value(), ow_small_anim.value());
    auto ow_large = decode_sprite_bank(ow_large_cells.value(), ow_large_anim.value());
    auto icon_small = decode_sprite_bank(icon_small_cells.value(), icon_small_anim.value());
    auto icon_large = decode_sprite_bank(icon_large_cells.value(), icon_large_anim.value());
    if (!ow_small || !ow_large || !icon_small || !icon_large)
        return Result<FollowerSpriteBanks>::failure(!ow_small     ? ow_small.error()
                                                    : !ow_large   ? ow_large.error()
                                                    : !icon_small ? icon_small.error()
                                                                  : icon_large.error());
    return Result<FollowerSpriteBanks>::success(
        FollowerSpriteBanks{std::move(ow_small).value(), std::move(ow_large).value(),
                            std::move(icon_small).value(), std::move(icon_large).value()});
}

Result<std::monostate> append_follower_entry(
    const FollowerModelTextureSelection& selection, const FollowerModelTexturesOperation& operation,
    const OperationExecutionContext& context, const FollowerSpriteBanks& banks,
    std::map<std::uint32_t, DecodedFollowerTexture>& textures_by_member,
    std::map<std::string, storage::ImmutableBuffer>& published,
    std::vector<PreparedOutput>& outputs, std::vector<FollowerModelTextureEntryResult>& entries) {
    auto params = rom::read_narc_member(context.source_owner, operation.params_path,
                                        selection.param_member, context.accounting);
    if (!params)
        return Result<std::monostate>::failure(params.error());
    const bool large = params.value()->bytes().size() >= 2U &&
                       std::to_integer<unsigned>(params.value()->bytes()[1]) != 0U;
    auto cached = textures_by_member.find(selection.model_member);
    if (cached == textures_by_member.end()) {
        auto model = rom::read_narc_member(context.source_owner, operation.models_path,
                                           selection.model_member, context.accounting);
        if (!model)
            return Result<std::monostate>::failure(model.error());
        auto decoded = decode_follower_texture(model.value()->bytes());
        if (!decoded)
            return Result<std::monostate>::failure(decoded.error());
        cached =
            textures_by_member.emplace(selection.model_member, std::move(decoded).value()).first;
    }
    const DecodedFollowerTexture& texture = cached->second;
    FollowerModelTextureEntryResult entry;
    entry.key = selection.key;
    entry.species = selection.species;
    entry.form = selection.form;
    entry.gender = selection.gender;
    entry.large = large;
    const SpriteBank& ow_bank = large ? banks.ow_large : banks.ow_small;
    const SpriteBank& icon_bank = large ? banks.icon_large : banks.icon_small;
    // Icon textures for Krabby/Kingler rotate six frames sideways;
    // the overworld banks keep the model's own frame order.
    std::vector<std::byte> icon_tiles = texture.tiles;
    if (selection.species == 98U || selection.species == 99U) {
        const std::size_t tile_size = large ? 2048U : 512U;
        if (icon_tiles.size() < 8U * tile_size)
            return Result<std::monostate>::failure(
                invalid("sideways follower texture carries eight frames"));
        std::rotate(icon_tiles.begin(),
                    icon_tiles.begin() + static_cast<std::ptrdiff_t>(6U * tile_size),
                    icon_tiles.end());
    }
    const std::vector<std::byte> ow_character = synthetic_ncgr(texture.tiles);
    const std::vector<std::byte> icon_character = synthetic_ncgr(icon_tiles);
    for (std::size_t bank_index = 0; bank_index < 2U; ++bank_index) {
        const std::vector<std::byte> palette = synthetic_nclr(texture.banks[bank_index]);
        std::vector<FollowerModelTextureSequenceResult> ow_sequences;
        for (std::uint32_t sequence_id = 0; sequence_id < 4U; ++sequence_id) {
            auto sequence =
                render_sequence(ow_character, palette, ow_bank, sequence_id,
                                operation.frames_output, published, outputs, context.accounting);
            if (!sequence)
                return Result<std::monostate>::failure(sequence.error());
            ow_sequences.push_back(std::move(sequence).value());
        }
        auto icon_sequence =
            render_sequence(icon_character, palette, icon_bank, 0U, operation.frames_output,
                            published, outputs, context.accounting);
        if (!icon_sequence)
            return Result<std::monostate>::failure(icon_sequence.error());
        if (bank_index == 0U) {
            entry.ow_normal = std::move(ow_sequences);
            entry.icon_normal = std::move(icon_sequence).value();
        } else {
            entry.ow_shiny = std::move(ow_sequences);
            entry.icon_shiny = std::move(icon_sequence).value();
        }
    }
    entries.push_back(std::move(entry));
    return Result<std::monostate>::success();
}

} // namespace

Result<PreparedArtifact>
execute_follower_model_textures(const FollowerModelTexturesOperation& operation,
                                OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("follower model textures requires a verified ROM"));
    auto banks = decode_follower_sprite_banks(operation, context);
    if (!banks)
        return Result<PreparedArtifact>::failure(banks.error());
    std::vector<PreparedOutput> outputs;
    std::map<std::string, storage::ImmutableBuffer> published;
    std::map<std::uint32_t, DecodedFollowerTexture> textures_by_member;
    FollowerModelTexturesResult result;
    result.entries.reserve(operation.entries.size());
    for (const FollowerModelTextureSelection& selection : operation.entries) {
        if (auto step =
                append_follower_entry(selection, operation, context, banks.value(),
                                      textures_by_member, published, outputs, result.entries);
            !step)
            return Result<PreparedArtifact>::failure(step.error());
    }
    OperationResult operation_result{std::move(result)};
    auto valid_result = validate_follower_model_textures_result(operation, operation_result);
    if (!valid_result)
        return Result<PreparedArtifact>::failure(valid_result.error());
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    auto valid_paths = validate_follower_model_textures_result_paths(operation_result, paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

} // namespace portemon::runtime::producer::operation_detail
