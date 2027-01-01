// Battle-effect operation arms: closed lowering plus source-input
// staging for one effect. Mirrors BattlePresentationCompiler
// compileEffect/stageEffect (minus the record, which the
// selector-scoped emit.bundle root owns).
#include "runtime/src/producer/battle/effect_operation.hpp"

#include "runtime/src/producer/battle/effect_detail.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/particle.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/rom/source.hpp"

#include <algorithm>
#include <array>
#include <map>
#include <optional>
#include <set>
#include <utility>

namespace portemon::runtime::producer::operation_detail {
namespace {

using namespace effect_detail;
using Lit = Literal;
using LitEntry = LiteralEntry;

[[nodiscard]] Lit rec(std::vector<std::pair<std::string, Lit>> fields) {
    return literal_record(std::move(fields));
}
[[nodiscard]] Lit num(std::uint32_t value) { return literal_number(value); }
[[nodiscard]] Lit num_signed(std::int64_t value) { return literal_number(value); }
[[nodiscard]] Lit str(const std::string& value) { return literal_string(value); }
[[nodiscard]] Lit boolean(bool value) { return literal_boolean(value); }

[[nodiscard]] std::vector<std::string> sorted_keys(const Lit& table) {
    std::vector<std::string> keys;
    const auto* owner = std::get_if<Lit::TableOwner>(&table.value);
    if (owner == nullptr || !*owner)
        return keys;
    for (const LitEntry& entry : (*owner)->entries)
        if (const auto* key = std::get_if<std::string>(&entry.key.value))
            keys.push_back(*key);
    std::sort(keys.begin(), keys.end());
    return keys;
}

[[nodiscard]] std::vector<const LitEntry*> sorted_entries(const Lit& table) {
    std::vector<const LitEntry*> entries;
    const auto* owner = std::get_if<Lit::TableOwner>(&table.value);
    if (owner == nullptr || !*owner)
        return entries;
    for (const LitEntry& entry : (*owner)->entries)
        entries.push_back(&entry);
    std::sort(entries.begin(), entries.end(), [](const LitEntry* left, const LitEntry* right) {
        const auto* lk = std::get_if<std::string>(&left->key.value);
        const auto* rk = std::get_if<std::string>(&right->key.value);
        return (lk != nullptr ? *lk : std::string()) < (rk != nullptr ? *rk : std::string());
    });
    return entries;
}

struct ResolvedResource final {
    std::string kind;
    std::string content_identity;
    std::string payload;
};

struct DecodedParticle final {
    std::vector<std::byte> bytes;
    particle::CompiledParticles compiled;
    std::string archive_symbol;
    std::uint32_t member_id = 0;
};

struct PendingCharacter final {
    std::string payload_path;
    Lit chars;
    std::optional<std::string> palette_key;
    std::string role;
};

struct EffectState final {
    const BattleEffectOperation& operation;
    rom::SourceOwner source_owner;
    std::shared_ptr<storage::ByteAccounting> accounting;
    std::string effect_key;
    std::map<std::string, std::string> archive_paths;
    std::map<std::pair<std::string, std::uint32_t>, std::vector<std::byte>> overlays;
    std::map<std::pair<std::string, std::uint32_t>, std::uint32_t> overlay_bases;
    std::map<std::string, ResolvedResource> resolved_resources;
    std::map<std::string, Lit> resource_payloads;
    std::map<std::int64_t, std::map<std::string, std::map<std::int64_t, std::string>>>
        managed_resources;
    std::map<std::int64_t, std::pair<bool, bool>> managed_capacities;
    std::map<std::string, PendingCharacter> pending_characters;
    std::map<std::int64_t, std::string> particle_by_battler;
    std::map<std::string, DecodedParticle> decoded_particles;

    [[nodiscard]] Result<std::span<const std::byte>> member_stored(const std::string& symbol,
                                                                   std::uint32_t member_id) {
        const auto path = archive_paths.find(symbol);
        if (path == archive_paths.end())
            return Result<std::span<const std::byte>>::failure(
                invalid("battle effect archive is not configured"));
        return narc_member_view(source_owner, path->second, member_id);
    }

    // Stored bytes with the oracle LZ10 lead-byte unwrap applied.
    [[nodiscard]] Result<std::vector<std::byte>> member_plain(const std::string& symbol,
                                                              std::uint32_t member_id) {
        auto stored = member_stored(symbol, member_id);
        if (!stored)
            return Result<std::vector<std::byte>>::failure(stored.error());
        const std::string_view text(
            static_cast<const char*>(static_cast<const void*>(stored.value().data())),
            stored.value().size());
        auto buffered = make_buffer(text, accounting);
        if (!buffered)
            return Result<std::vector<std::byte>>::failure(buffered.error());
        auto plain =
            decompress_g2d_source(std::move(buffered).value(), Lz10Mode::auto_detect, accounting);
        if (!plain)
            return Result<std::vector<std::byte>>::failure(plain.error());
        const std::span<const std::byte> bytes = plain.value()->bytes();
        return Result<std::vector<std::byte>>::success(
            std::vector<std::byte>(bytes.begin(), bytes.end()));
    }

    [[nodiscard]] Result<const std::vector<std::byte>*> overlay_image(const std::string& cpu,
                                                                      std::uint32_t overlay_id) {
        const auto key = std::make_pair(cpu, overlay_id);
        const auto cached = overlays.find(key);
        if (cached != overlays.end())
            return Result<const std::vector<std::byte>*>::success(&cached->second);
        auto info = rom::overlay_info(source_owner, cpu, overlay_id);
        if (!info)
            return Result<const std::vector<std::byte>*>::failure(
                invalid("battle effect overlay is unavailable"));
        auto bytes = rom::read_overlay(source_owner, cpu, overlay_id, accounting);
        if (!bytes)
            return Result<const std::vector<std::byte>*>::failure(bytes.error());
        overlay_bases.emplace(key, info.value().record.ram_address);
        auto inserted = overlays.emplace(key, std::vector<std::byte>(bytes.value()->bytes().begin(),
                                                                     bytes.value()->bytes().end()));
        return Result<const std::vector<std::byte>*>::success(&inserted.first->second);
    }

    [[nodiscard]] Result<std::span<const std::byte>> overlay_slice(const Lit& descriptor,
                                                                   std::size_t byte_count) {
        const auto cpu_value = lit_string(lit_get(descriptor, "cpu"));
        const auto overlay_value = lit_int(lit_get(descriptor, "overlayId"));
        const auto address_value = lit_int(lit_get(descriptor, "address"));
        if (!cpu_value || cpu_value->empty() || !overlay_value || *overlay_value < 0 ||
            *overlay_value > 0xffffffffLL || !address_value)
            return Result<std::span<const std::byte>>::failure(
                invalid("battle effect overlay table descriptor is incomplete"));
        const std::string& cpu = *cpu_value;
        const std::uint32_t overlay_id = static_cast<std::uint32_t>(*overlay_value);
        const std::int64_t address = *address_value;
        auto image = overlay_image(cpu, overlay_id);
        if (!image)
            return Result<std::span<const std::byte>>::failure(image.error());
        const std::uint32_t base = overlay_bases[{cpu, overlay_id}];
        if (address < static_cast<std::int64_t>(base))
            return Result<std::span<const std::byte>>::failure(
                invalid("battle effect overlay table is outside its image"));
        const std::size_t offset =
            static_cast<std::size_t>(address - static_cast<std::int64_t>(base));
        if (offset > image.value()->size() || byte_count > image.value()->size() - offset)
            return Result<std::span<const std::byte>>::failure(
                invalid("battle effect overlay table is outside its image"));
        return Result<std::span<const std::byte>>::success(
            std::span<const std::byte>(*image.value()).subspan(offset, byte_count));
    }

    [[nodiscard]] std::string payload_path_for(const std::string& resource_key) const {
        return operation.resources.directory + resource_key + operation.resources.suffix;
    }

    [[nodiscard]] Result<std::monostate> add_resource(const std::string& resource_key,
                                                      const std::string& kind,
                                                      const std::string& content_identity,
                                                      Lit payload,
                                                      const std::string& payload_path) {
        if (resource_key.empty() || content_identity.size() != 40U)
            return Result<std::monostate>::failure(
                invalid("battle effect resource identity is invalid"));
        const auto previous = resolved_resources.find(resource_key);
        if (previous != resolved_resources.end()) {
            if (previous->second.kind != kind ||
                previous->second.content_identity != content_identity ||
                !(resource_payloads[previous->second.payload] == payload))
                return Result<std::monostate>::failure(
                    invalid("battle effect resource identity is ambiguous"));
            return Result<std::monostate>::success();
        }
        const auto colliding = resource_payloads.find(payload_path);
        if (colliding != resource_payloads.end() && !(colliding->second == payload))
            return Result<std::monostate>::failure(
                invalid("battle effect resource payload path is ambiguous"));
        resolved_resources.emplace(resource_key,
                                   ResolvedResource{kind, content_identity, payload_path});
        resource_payloads.emplace(payload_path, std::move(payload));
        return Result<std::monostate>::success();
    }
};

[[nodiscard]] std::string bytes_string(std::span<const std::byte> bytes) {
    return std::string(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                       bytes.size());
}

[[nodiscard]] Result<Lit> decode_char_payload(std::span<const std::byte> bytes) {
    auto decoded = nitro::g2d::decode_ncgr(bytes);
    if (!decoded)
        return Result<Lit>::failure(decoded.error());
    return Result<Lit>::success(
        rec({{"depth", num(decoded.value().depth)},
             {"tiles", literal_string(bytes_string(decoded.value().tiles))}}));
}

[[nodiscard]] Result<Lit> decode_palette_payload(std::span<const std::byte> bytes) {
    auto decoded = nitro::g2d::decode_nclr(bytes);
    if (!decoded)
        return Result<Lit>::failure(decoded.error());
    std::vector<Lit> colors;
    colors.reserve(decoded.value().colors.size());
    for (const nitro::g2d::RgbColor& color : decoded.value().colors)
        colors.push_back(rec({{"r", num(color.r)}, {"g", num(color.g)}, {"b", num(color.b)}}));
    return Result<Lit>::success(rec({{"colors", literal_array(std::move(colors))}}));
}

[[nodiscard]] Result<Lit> decode_screen_payload(std::span<const std::byte> bytes) {
    auto decoded = nitro::g2d::decode_nscr(bytes);
    if (!decoded)
        return Result<Lit>::failure(decoded.error());
    std::vector<Lit> entries;
    entries.reserve(decoded.value().entries.size());
    for (const nitro::g2d::NscrEntry& entry : decoded.value().entries)
        entries.push_back(rec({{"tile", num(entry.tile)},
                               {"flipH", boolean(entry.flip_h)},
                               {"flipV", boolean(entry.flip_v)},
                               {"palette", num(entry.palette)}}));
    return Result<Lit>::success(rec({{"width", num(decoded.value().width)},
                                     {"height", num(decoded.value().height)},
                                     {"entries", literal_array(std::move(entries))},
                                     {"colorMode", num(decoded.value().color_mode)}}));
}

// Battle-animation cells publish character-tile indices: every object of a
// bank shares one character depth, which the bank's mapping units rescale by.
[[nodiscard]] Result<Lit> decode_cell_payload(std::span<const std::byte> bytes) {
    auto bank = g2d::decode_cell_bank(bytes);
    if (!bank)
        return Result<Lit>::failure(bank.error());
    std::optional<std::uint32_t> depth;
    for (const g2d::Cell& cell : bank.value().cells) {
        for (const g2d::CellObject& obj : cell.objects) {
            const std::uint32_t obj_depth = obj.color_256 ? 4U : 3U;
            if (depth && *depth != obj_depth)
                return Result<Lit>::failure(
                    invalid("battle effect cell bank mixes character depths"));
            depth = obj_depth;
        }
    }
    if (auto step = g2d::normalize_cell_tiles(bank.value(), depth.value_or(3U)); !step)
        return Result<Lit>::failure(step.error());
    std::vector<Lit> cells;
    for (const g2d::Cell& cell : bank.value().cells) {
        std::vector<Lit> objs;
        for (const g2d::CellObject& obj : cell.objects) {
            const char* obj_mode = obj.mode == 0U   ? "normal"
                                   : obj.mode == 1U ? "translucent"
                                   : obj.mode == 2U ? "window"
                                                    : "bitmap";
            objs.push_back(rec({{"x", num_signed(obj.x)},
                                {"y", num_signed(obj.y)},
                                {"tile", num(obj.tile)},
                                {"flipH", boolean(obj.flip_h)},
                                {"flipV", boolean(obj.flip_v)},
                                {"palette", num(obj.palette)},
                                {"shape", num(obj.shape)},
                                {"size", num(obj.size)},
                                {"width", num(obj.width)},
                                {"height", num(obj.height)},
                                {"affine", boolean(obj.affine)},
                                {"disabled", boolean(obj.disabled)},
                                {"objMode", str(obj_mode)},
                                {"mosaic", boolean(obj.mosaic)},
                                {"colorMode", str(obj.color_256 ? "256-color" : "16-color")},
                                {"priority", num(obj.priority)}}));
        }
        cells.push_back(rec({{"objs", literal_array(std::move(objs))}}));
    }
    return Result<Lit>::success(rec({{"cells", literal_array(std::move(cells))}}));
}

[[nodiscard]] Result<Lit> decode_animation_payload(std::span<const std::byte> bytes) {
    auto bank = g2d::decode_animation_bank(bytes);
    if (!bank)
        return Result<Lit>::failure(bank.error());
    std::vector<Lit> anims;
    for (const g2d::AnimationSequence& animation : bank.value()) {
        std::vector<Lit> frames;
        frames.reserve(animation.frames.size());
        for (const g2d::AnimationFrame& frame : animation.frames)
            frames.push_back(rec({{"cell", num(frame.cell)},
                                  {"duration", num(frame.duration)},
                                  {"element", str(frame.element)},
                                  {"translateX", num_signed(frame.translate_x)},
                                  {"translateY", num_signed(frame.translate_y)},
                                  {"scaleX", literal_number(frame.scale_x)},
                                  {"scaleY", literal_number(frame.scale_y)},
                                  {"rotation", literal_number(frame.rotation)}}));
        anims.push_back(rec({{"frames", literal_array(std::move(frames))},
                             {"animationType", num(animation.animation_type)},
                             {"cellType", num(animation.cell_type)},
                             {"playMode", str(animation.play_mode)},
                             {"loopStartFrameIdx", num(animation.loop_start_frame_idx)}}));
    }
    return Result<Lit>::success(rec({{"anims", literal_array(std::move(anims))}}));
}

struct G2dBlock final {
    std::size_t offset = 0;
    std::size_t size = 0;
};

[[nodiscard]] Result<std::map<std::string, G2dBlock>>
parse_blocks(std::span<const std::byte> bytes) {
    const auto byte_at = [&bytes](std::size_t index) -> std::uint32_t {
        return static_cast<std::uint32_t>(std::to_integer<unsigned char>(bytes[index]));
    };
    if (bytes.size() < 16U)
        return Result<std::map<std::string, G2dBlock>>::failure(
            invalid("battle effect G2D container is malformed"));
    const auto header_u16 = [&byte_at](std::size_t at) {
        return byte_at(at) | (byte_at(at + 1U) << 8U);
    };
    const auto header_u32 = [&byte_at](std::size_t at) {
        return byte_at(at) | (byte_at(at + 1U) << 8U) | (byte_at(at + 2U) << 16U) |
               (byte_at(at + 3U) << 24U);
    };
    const std::uint32_t file_size = header_u32(8);
    const std::uint32_t header_size = header_u16(12);
    const std::uint32_t block_count = header_u16(14);
    if (file_size != bytes.size() || header_size < 16U || header_size > bytes.size())
        return Result<std::map<std::string, G2dBlock>>::failure(
            invalid("battle effect G2D container is malformed"));
    std::map<std::string, G2dBlock> blocks;
    std::size_t offset = header_size;
    for (std::uint32_t index = 0; index < block_count; ++index) {
        if (offset > bytes.size() || bytes.size() - offset < 8U)
            return Result<std::map<std::string, G2dBlock>>::failure(
                invalid("battle effect G2D block is truncated"));
        std::string magic;
        for (std::size_t at = 0; at < 4U; ++at)
            magic.push_back(static_cast<char>(byte_at(offset + 3U - at)));
        const std::uint32_t size = header_u32(offset + 4U);
        if (size < 8U || size > bytes.size() - offset)
            return Result<std::map<std::string, G2dBlock>>::failure(
                invalid("battle effect G2D block is out of bounds"));
        blocks.emplace(magic, G2dBlock{offset + 8U, size - 8U});
        offset += size;
    }
    return Result<std::map<std::string, G2dBlock>>::success(std::move(blocks));
}

[[nodiscard]] Result<Lit> decode_multi_cell_payload(std::span<const std::byte> bytes,
                                                    const Lit& context) {
    auto blocks = parse_blocks(bytes);
    if (!blocks)
        return Result<Lit>::failure(blocks.error());
    const auto found = blocks.value().find("MCBK");
    if (found == blocks.value().end())
        return Result<Lit>::failure(invalid("battle effect multi-cell block is missing"));
    const std::span<const std::byte> block =
        bytes.subspan(found->second.offset, found->second.size);
    if (block.size() < 20U)
        return Result<Lit>::failure(invalid("battle effect multi-cell block is truncated"));
    const auto u16le = [&block](std::size_t at) {
        return static_cast<std::uint32_t>(std::to_integer<unsigned char>(block[at])) |
               (static_cast<std::uint32_t>(std::to_integer<unsigned char>(block[at + 1U])) << 8U);
    };
    const auto u32le = [&](std::size_t at) { return u16le(at) | (u16le(at + 2U) << 16U); };
    const std::uint32_t cell_count = u16le(0);
    const std::uint32_t cells_offset = u32le(4);
    const std::uint32_t data_offset = u32le(8);
    const std::uint32_t extended_offset = u32le(16);
    if (cells_offset > block.size() || cell_count > (block.size() - cells_offset) / 8U ||
        data_offset > block.size() || (extended_offset != 0U && extended_offset >= block.size()))
        return Result<Lit>::failure(invalid("battle effect multi-cell table exceeds the block"));
    std::vector<Lit> cells;
    for (std::uint32_t index = 0; index < cell_count; ++index) {
        const std::size_t entry_at =
            static_cast<std::size_t>(cells_offset) + static_cast<std::size_t>(index) * 8U;
        const std::uint32_t count = u16le(entry_at);
        const std::uint32_t attributes = u16le(entry_at + 2U);
        const std::uint32_t relative = u32le(entry_at + 4U);
        if (relative >= block.size() - static_cast<std::size_t>(data_offset))
            return Result<Lit>::failure(
                invalid("battle effect multi-cell data offset exceeds the block"));
        const std::size_t cell_data_offset = static_cast<std::size_t>(data_offset) + relative;
        if (cell_data_offset >= block.size())
            return Result<Lit>::failure(
                invalid("battle effect multi-cell data offset exceeds the block"));
        cells.push_back(
            rec({{"count", num(count)},
                 {"attributes", num(attributes)},
                 {"dataOffset", num_signed(static_cast<std::int64_t>(cell_data_offset))},
                 {"data", literal_string(bytes_string(block.subspan(cell_data_offset)))}}));
    }
    return Result<Lit>::success(rec({{"format", str("NMCR")},
                                     {"cellCount", num(cell_count)},
                                     {"cells", literal_array(std::move(cells))},
                                     {"extendedDataOffset", num(extended_offset)},
                                     {"source", context}}));
}

[[nodiscard]] Result<Lit> decode_multi_animation_payload(std::span<const std::byte> bytes,
                                                         const Lit& context) {
    auto blocks = parse_blocks(bytes);
    if (!blocks)
        return Result<Lit>::failure(blocks.error());
    const auto found = blocks.value().find("ABNK");
    if (found == blocks.value().end())
        return Result<Lit>::failure(invalid("battle effect multi-animation block is missing"));
    const std::span<const std::byte> block =
        bytes.subspan(found->second.offset, found->second.size);
    if (block.size() < 0x18U)
        return Result<Lit>::failure(invalid("battle effect multi-animation block is truncated"));
    const auto u16le = [&block](std::size_t at) {
        return static_cast<std::uint32_t>(std::to_integer<unsigned char>(block[at])) |
               (static_cast<std::uint32_t>(std::to_integer<unsigned char>(block[at + 1U])) << 8U);
    };
    const auto u32le = [&](std::size_t at) { return u16le(at) | (u16le(at + 2U) << 16U); };
    const std::uint32_t animation_count = u16le(0);
    const std::uint32_t frame_count = u16le(2);
    const std::uint32_t animations_offset = u32le(4);
    const std::uint32_t frames_offset = u32le(8);
    const std::uint32_t frame_data_offset = u32le(12);
    if (animations_offset > block.size() ||
        animation_count > (block.size() - animations_offset) / 16U ||
        frames_offset > block.size() || frame_count > (block.size() - frames_offset) / 8U)
        return Result<Lit>::failure(
            invalid("battle effect multi-animation table exceeds the block"));
    std::vector<Lit> animations;
    for (std::uint32_t index = 0; index < animation_count; ++index) {
        const std::size_t at =
            static_cast<std::size_t>(animations_offset) + static_cast<std::size_t>(index) * 16U;
        const std::uint32_t count = u16le(at);
        const std::uint32_t loop_start = u16le(at + 2U);
        const std::uint32_t animation_type = u32le(at + 4U);
        const std::uint32_t play_mode = u32le(at + 8U);
        const std::uint32_t relative_frames = u32le(at + 12U);
        if (frames_offset > block.size() || relative_frames > block.size() - frames_offset)
            return Result<Lit>::failure(
                invalid("battle effect multi-animation frame range is invalid"));
        const std::size_t first_frame = static_cast<std::size_t>(frames_offset) + relative_frames;
        if (count == 0U || loop_start >= count || count > (block.size() - first_frame) / 8U)
            return Result<Lit>::failure(
                invalid("battle effect multi-animation frame range is invalid"));
        std::vector<Lit> frames;
        for (std::uint32_t frame_index = 0; frame_index < count; ++frame_index) {
            const std::size_t frame_at = first_frame + static_cast<std::size_t>(frame_index) * 8U;
            const std::uint32_t relative_data = u32le(frame_at);
            if (frame_data_offset > block.size() ||
                relative_data >= block.size() - static_cast<std::size_t>(frame_data_offset))
                return Result<Lit>::failure(
                    invalid("battle effect multi-animation frame data is out of bounds"));
            const std::size_t data = static_cast<std::size_t>(frame_data_offset) + relative_data;
            if (data >= block.size())
                return Result<Lit>::failure(
                    invalid("battle effect multi-animation frame data is out of bounds"));
            frames.push_back(rec({{"dataOffset", num_signed(static_cast<std::int64_t>(data))},
                                  {"duration", num(u16le(frame_at + 4U))}}));
        }
        animations.push_back(rec({{"frameCount", num(count)},
                                  {"loopStart", num(loop_start)},
                                  {"animationType", num(animation_type)},
                                  {"playMode", num(play_mode)},
                                  {"frames", literal_array(std::move(frames))}}));
    }
    return Result<Lit>::success(rec({{"format", str("NANR")},
                                     {"animationCount", num(animation_count)},
                                     {"frameCount", num(frame_count)},
                                     {"animations", literal_array(std::move(animations))},
                                     {"source", context}}));
}

[[nodiscard]] Result<std::optional<std::string>>
managed_resource_key(EffectState& state, const std::vector<std::uint32_t>& operands,
                     const std::string& slot, std::int64_t identity) {
    std::optional<std::string> resource_key;
    bool slot_present = false;
    const auto manager = state.managed_resources.find(static_cast<std::int64_t>(operands[0]));
    if (manager != state.managed_resources.end()) {
        const auto slot_found = manager->second.find(slot);
        if (slot_found != manager->second.end()) {
            slot_present = true;
            const auto found = slot_found->second.find(identity);
            if (found != slot_found->second.end())
                resource_key = found->second;
        }
    }
    const bool optional = slot == "multiCell" || slot == "multiAnimation";
    if (!resource_key && !(optional && !slot_present))
        return Result<std::optional<std::string>>::failure(
            invalid("battle effect managed sprite resource identity is unresolved"));
    return Result<std::optional<std::string>>::success(resource_key);
}

[[nodiscard]] Result<Lit> resolve_manager_capacities(EffectState& state,
                                                     const std::vector<std::uint32_t>& operands) {
    if (operands.size() != 8U)
        return Result<Lit>::failure(
            invalid("battle effect sprite manager capacity frame is invalid"));
    for (std::size_t index = 2; index < 8U; ++index)
        if (operands[index] > 0x7fffffffU)
            return Result<Lit>::failure(
                invalid("battle effect sprite manager capacity is invalid"));
    const std::int64_t manager = static_cast<std::int64_t>(operands[0]);
    if (state.managed_capacities.contains(manager))
        return Result<Lit>::failure(
            invalid("battle effect sprite manager is initialized more than once"));
    const bool multi = operands[6] > 0U && operands[7] > 0U;
    state.managed_capacities.emplace(manager, std::make_pair(multi, multi));
    return Result<Lit>::success(literal_record({}));
}

[[nodiscard]] Result<Lit> resolve_manager_disposal(EffectState& state,
                                                   const std::vector<std::uint32_t>& operands) {
    if (operands.size() != 1U)
        return Result<Lit>::failure(
            invalid("battle effect sprite manager disposal frame is invalid"));
    state.managed_capacities.erase(static_cast<std::int64_t>(operands[0]));
    state.managed_resources.erase(static_cast<std::int64_t>(operands[0]));
    return Result<Lit>::success(literal_record({}));
}

[[nodiscard]] Result<DecodedParticle*> load_particle(EffectState& state, const std::string& archive,
                                                     std::uint32_t member_id,
                                                     const std::string& particle_key) {
    const auto found = state.decoded_particles.find(particle_key);
    if (found != state.decoded_particles.end())
        return Result<DecodedParticle*>::success(&found->second);
    auto stored = state.member_stored(archive, member_id);
    if (!stored)
        return Result<DecodedParticle*>::failure(stored.error());
    auto compiled = particle::compile_embedded(stored.value());
    if (!compiled)
        return Result<DecodedParticle*>::failure(
            invalid("battle effect particle member uses unavailable vocabulary"));
    DecodedParticle decoded;
    decoded.bytes.assign(stored.value().begin(), stored.value().end());
    decoded.compiled = std::move(compiled).value();
    decoded.archive_symbol = archive;
    decoded.member_id = member_id;
    auto inserted = state.decoded_particles.emplace(particle_key, std::move(decoded));
    return Result<DecodedParticle*>::success(&inserted.first->second);
}

[[nodiscard]] Result<Lit>
resolve_battler_particle_resource(EffectState& state, const std::vector<std::uint32_t>& operands) {
    Resolution selection =
        resolve_selection(state.operation.effect_sources, "battler-particle-resource", operands);
    const Literal* definition = source_input(state.operation.effect_sources, 51);
    if (definition == nullptr)
        return Result<Lit>::failure(invalid("battle effect particle definition is missing"));
    const auto operand_count = lit_int(lit_get(*definition, "operandCount"));
    const auto member_operand_field = lit_int(lit_get(*definition, "memberOperand"));
    const auto archive_field = lit_string(lit_get(*definition, "archiveSymbol"));
    const auto decoder_field = lit_string(lit_get(*definition, "decoder"));
    if (!operand_count || !member_operand_field || !archive_field || !decoder_field)
        return Result<Lit>::failure(invalid("battle effect particle definition is incomplete"));
    if (static_cast<std::int64_t>(operands.size()) != *operand_count)
        return Result<Lit>::failure(invalid("battle effect particle resource shape is invalid"));
    const std::int64_t member_operand = *member_operand_field;
    const std::uint32_t member_id =
        member_operand >= 1 && static_cast<std::size_t>(member_operand) <= operands.size()
            ? operands[static_cast<std::size_t>(member_operand) - 1]
            : 0U;
    std::string archive = *archive_field;
    std::string decoder = *decoder_field;
    std::optional<std::string> particle_key;
    if (selection.resolved) {
        const Literal* selections_table = lit_get(selection.value, "sourceSelections");
        if (const Literal* selected =
                selections_table != nullptr ? lit_get(*selections_table, "particle") : nullptr) {
            archive = lit_string(lit_get(*selected, "archiveSymbol")).value_or(archive);
            decoder = lit_string(lit_get(*selected, "decoder")).value_or(decoder);
        }
        if (const Literal* resource_keys = lit_get(selection.value, "resourceKeys"))
            particle_key = lit_string(lit_get(*resource_keys, "particle"));
    }
    if (decoder != "spl")
        return Result<Lit>::failure(invalid("battle effect particle source has no SPL decoder"));
    if (!particle_key) {
        particle_key = resolve_particle_resource(state.operation.effect_sources, member_id);
    }
    DecodedParticle* particle = nullptr;
    if (particle_key) {
        const auto found = state.decoded_particles.find(*particle_key);
        if (found != state.decoded_particles.end())
            particle = &found->second;
    }
    if (particle == nullptr) {
        auto stored = state.member_stored(archive, member_id);
        if (!stored)
            return Result<Lit>::failure(invalid("battle effect particle member is absent"));
        if (!particle_key)
            particle_key = "battle/particle/content/" +
                           codec::sha1_hex(std::span<const std::byte>(stored.value()));
        auto loaded = load_particle(state, archive, member_id, *particle_key);
        if (!loaded)
            return Result<Lit>::failure(loaded.error());
    }
    if (!particle_key)
        return Result<Lit>::failure(invalid("battle effect particle resource is unresolved"));
    state.particle_by_battler[static_cast<std::int64_t>(operands[0])] = *particle_key;
    return Result<Lit>::success(rec({{"resourceKeys", rec({{"particle", str(*particle_key)}})}}));
}

[[nodiscard]] Result<Lit>
resolve_configured_sprite_staging(EffectState& state, const std::vector<std::uint32_t>& operands) {
    Resolution selection =
        resolve_selection(state.operation.effect_sources, "configured-sprite-action", operands);
    if (!selection.resolved) {
        const std::string reason = selection.reason.empty()
                                       ? "battle effect configured sprite is unresolved"
                                       : selection.reason;
        return Result<Lit>::failure(invalid(reason.c_str()));
    }
    const Literal* definition = source_input(state.operation.effect_sources, 78);
    if (definition == nullptr)
        return Result<Lit>::failure(
            invalid("battle effect configured sprite definition is missing"));
    const auto capacities = state.managed_capacities.find(static_cast<std::int64_t>(operands[0]));
    if (capacities == state.managed_capacities.end())
        return Result<Lit>::failure(
            invalid("battle effect configured sprite manager has no capacity record"));
    std::vector<std::pair<std::string, Lit>> resource_keys;
    const Literal* slots = lit_get(*definition, "resourceSlots");
    const Literal* resource_operands_table = lit_get(*definition, "resourceOperands");
    if (slots != nullptr && lit_is_table(*slots)) {
        for (std::int64_t position = 1;; ++position) {
            const auto slot = lit_string(lit_idx(*slots, position));
            if (!slot)
                break;
            const bool enabled = *slot == "multiCell"        ? capacities->second.first
                                 : *slot == "multiAnimation" ? capacities->second.second
                                                             : true;
            if (!enabled)
                continue;
            const std::int64_t operand_index =
                resource_operands_table != nullptr
                    ? lit_int(lit_get(*resource_operands_table, slot->c_str())).value_or(0)
                    : 0;
            const std::int64_t identity =
                operand_index >= 1 && static_cast<std::size_t>(operand_index) <= operands.size()
                    ? static_cast<std::int64_t>(
                          operands[static_cast<std::size_t>(operand_index) - 1])
                    : 0;
            auto key = managed_resource_key(state, operands, *slot, identity);
            if (!key)
                return Result<Lit>::failure(key.error());
            if (const auto& key_value = key.value(); key_value)
                resource_keys.emplace_back(*slot, str(*key_value));
        }
    }
    Lit output = rec({{"resourceKeys", literal_record(std::move(resource_keys))},
                      {"taskKind", *lit_get(selection.value, "taskKind")},
                      {"context", *lit_get(selection.value, "context")},
                      {"parameters", *lit_get(selection.value, "parameters")}});
    return Result<Lit>::success(std::move(output));
}

[[nodiscard]] Result<Lit> resolve_managed_template(EffectState& state,
                                                   const std::vector<std::uint32_t>& operands) {
    if (operands.size() != 8U)
        return Result<Lit>::failure(
            invalid("battle effect managed sprite template shape is invalid"));
    const Literal* slots =
        source_table(state.operation.effect_sources, "BPS.MANAGED_SPRITE_TEMPLATE_SLOTS");
    std::vector<std::pair<std::string, Lit>> resource_keys;
    if (slots != nullptr && lit_is_table(*slots)) {
        for (std::int64_t position = 1;; ++position) {
            const auto slot = lit_string(lit_idx(*slots, position));
            if (!slot)
                break;
            const std::uint32_t reference = operands[static_cast<std::size_t>(position) + 1U];
            if (position > 4 && reference == 0xffffffffU)
                continue;
            auto key =
                managed_resource_key(state, operands, *slot, static_cast<std::int64_t>(reference));
            if (!key)
                return Result<Lit>::failure(key.error());
            if (const auto& key_value = key.value(); key_value)
                resource_keys.emplace_back(*slot, str(*key_value));
        }
    }
    return Result<Lit>::success(rec({{"resourceKeys", literal_record(std::move(resource_keys))}}));
}

[[nodiscard]] bool emitter_ordinal_valid(const DecodedParticle& particle, std::int64_t ordinal) {
    return lit_idx(particle.compiled.emitters, ordinal + 1) != nullptr;
}

[[nodiscard]] Result<Lit>
resolve_particle_action_staging(EffectState& state, const std::vector<std::uint32_t>& operands) {
    Resolution selection =
        resolve_selection(state.operation.effect_sources, "battler-particle-action", operands);
    if (!selection.resolved)
        return Result<Lit>::failure(invalid("battle effect particle action is unresolved"));
    const Literal* selections = lit_get(selection.value, "sourceEmitterSelections");
    if (selections == nullptr)
        return Result<Lit>::failure(
            invalid("battle effect particle action has no emitter selections"));
    const auto particle_found =
        state.particle_by_battler.find(static_cast<std::int64_t>(operands[0]));
    const DecodedParticle* particle = nullptr;
    if (particle_found != state.particle_by_battler.end()) {
        const auto decoded = state.decoded_particles.find(particle_found->second);
        if (decoded != state.decoded_particles.end())
            particle = &decoded->second;
    }
    if (particle == nullptr)
        return Result<Lit>::failure(
            invalid("battle effect particle action has no earlier particle selection"));
    std::vector<std::pair<std::string, Lit>> fields{
        {"actionProfile", *lit_get(selection.value, "actionProfile")},
        {"taskKind", *lit_get(selection.value, "taskKind")}};
    if (const Literal* runtime_selection = lit_get(selection.value, "runtimeSelection"))
        fields.emplace_back("runtimeSelection", *runtime_selection);
    if (const Literal* callback_cases = lit_get(selection.value, "callbackCases"))
        fields.emplace_back("callbackCases", *callback_cases);
    if (const Literal* emitter = lit_get(*selections, "emitter")) {
        const std::int64_t ordinal = lit_int(emitter).value_or(-1);
        if (!emitter_ordinal_valid(*particle, ordinal))
            return Result<Lit>::failure(
                invalid("battle effect particle emitter ordinal is unresolved"));
        fields.emplace_back("emitter", literal_number(ordinal));
    } else {
        std::vector<std::pair<std::string, Lit>> cases;
        for (const LitEntry* entry : sorted_entries(*selections)) {
            const auto* key = std::get_if<std::string>(&entry->key.value);
            if (key == nullptr)
                continue;
            if (lit_string(&entry->value) == std::string("source-assert")) {
                cases.emplace_back(*key, str("source-assert"));
            } else {
                const std::int64_t ordinal = lit_int(&entry->value).value_or(-1);
                if (!emitter_ordinal_valid(*particle, ordinal))
                    return Result<Lit>::failure(
                        invalid("battle effect particle emitter ordinal is unresolved"));
                cases.emplace_back(*key, literal_number(ordinal));
            }
        }
        fields.emplace_back("emitterCases", literal_record(std::move(cases)));
    }
    return Result<Lit>::success(literal_record(std::move(fields)));
}

[[nodiscard]] static Result<Lit> resolve_callback_operation(const Lit& selection) {
    const std::string op_name = lit_string(lit_get(selection, "op")).value_or("");
    if (op_name == "noop")
        return Result<Lit>::success(rec({{"op", str("noop")}}));
    const bool picture_op = op_name == "set-pokemon-picture-vanished";
    const bool palette_op = op_name == "restore-main-background-from-grayscale" ||
                            op_name == "grayscale-main-background-fade-buffer";
    if (!picture_op && !palette_op)
        return Result<Lit>::failure(invalid("battle effect callback direct operation is invalid"));
    if (picture_op) {
        const Literal* sets = lit_get(selection, "pictureSets");
        const Literal* vanished = lit_get(selection, "vanished");
        if (sets == nullptr || !lit_is_table(*sets) || vanished == nullptr ||
            !std::holds_alternative<bool>(vanished->value))
            return Result<Lit>::failure(
                invalid("battle effect callback direct operation is invalid"));
        return Result<Lit>::success(
            rec({{"op", str(op_name)}, {"pictureSets", *sets}, {"vanished", *vanished}}));
    }
    if (lit_get(selection, "pictureSets") != nullptr || lit_get(selection, "vanished") != nullptr)
        return Result<Lit>::failure(
            invalid("battle effect palette callback carries unexpected fields"));
    return Result<Lit>::success(rec({{"op", str(op_name)}}));
}

struct StagedSources final {
    Lit resource_keys;
    Lit selections;
};

[[nodiscard]] Result<Lit>
decode_animation_source(EffectState& state, const std::string& archive_symbol,
                        std::uint32_t member_id, const std::string& decoder,
                        std::span<const std::byte> initial_bytes, const std::string& role,
                        const std::string& slot) {
    const Lit context_record =
        rec({{"effectKey", str(state.effect_key)}, {"role", str(role)}, {"slot", str(slot)}});
    if (decoder == "multiCell")
        return decode_multi_cell_payload(initial_bytes, context_record);
    if (decoder == "multiCellAnimation")
        return decode_multi_animation_payload(initial_bytes, context_record);
    auto plain = state.member_plain(archive_symbol, member_id);
    if (!plain)
        return Result<Lit>::failure(plain.error());
    if (decoder == "char")
        return decode_char_payload(plain.value());
    if (decoder == "palette")
        return decode_palette_payload(plain.value());
    if (decoder == "screen")
        return decode_screen_payload(plain.value());
    if (decoder == "cell")
        return decode_cell_payload(plain.value());
    if (decoder == "animation")
        return decode_animation_payload(plain.value());
    return Result<Lit>::failure(invalid("battle effect animation source has no decoder"));
}

[[nodiscard]] Result<StagedSources>
stage_selected_sources(EffectState& state, const std::string& role, const Lit& source_selections) {
    std::vector<std::pair<std::string, Lit>> resource_keys;
    std::vector<std::pair<std::string, Lit>> selections;
    for (const std::string& slot : sorted_keys(source_selections)) {
        const Lit& source = *lit_get(source_selections, slot.c_str());
        const std::string archive = lit_string(lit_get(source, "archiveSymbol")).value_or("");
        const std::uint32_t member_id =
            static_cast<std::uint32_t>(lit_int(lit_get(source, "memberId")).value_or(0));
        const std::string decoder = lit_string(lit_get(source, "decoder")).value_or("");
        std::string kind = lit_string(lit_get(source, "kind")).value_or("");
        auto stored = state.member_stored(archive, member_id);
        if (!stored)
            return Result<StagedSources>::failure(
                invalid("battle effect selected member is absent"));
        auto decoded =
            decode_animation_source(state, archive, member_id, decoder, stored.value(), role, slot);
        if (!decoded)
            return Result<StagedSources>::failure(decoded.error());
        const std::string identity = codec::sha1_hex(std::span<const std::byte>(stored.value()));
        std::string kebab = slot;
        std::string collapsed;
        for (std::size_t index = 0; index < kebab.size(); ++index) {
            const char character = kebab[index];
            if (character >= 'A' && character <= 'Z') {
                collapsed += '-';
                collapsed += static_cast<char>(character - 'A' + 'a');
            } else {
                collapsed += character;
            }
        }
        std::string resource_key = "battle/animation/";
        resource_key += role;
        resource_key += "/";
        resource_key += collapsed;
        resource_key += "/";
        resource_key += identity;
        if (is_tile_plane_slot(role, slot))
            kind = "tiles";
        auto added = state.add_resource(resource_key, kind, identity, decoded.value(),
                                        state.payload_path_for(resource_key));
        if (!added)
            return Result<StagedSources>::failure(added.error());
        resource_keys.emplace_back(slot, str(resource_key));
        selections.emplace_back(slot, rec({{"archiveSymbol", str(archive)},
                                           {"memberId", num(member_id)},
                                           {"decoder", str(decoder)}}));
    }
    return Result<StagedSources>::success(StagedSources{literal_record(std::move(resource_keys)),
                                                        literal_record(std::move(selections))});
}

[[nodiscard]] Result<std::monostate>
register_managed_resource(EffectState& state, const std::string& role,
                          const std::vector<std::uint32_t>& operands, const Lit& resource_keys) {
    const Literal* slot_table =
        source_table(state.operation.effect_sources, "BPS.MANAGED_SPRITE_SLOT_BY_ROLE");
    const auto slot =
        slot_table != nullptr ? lit_string(lit_get(*slot_table, role.c_str())) : std::nullopt;
    if (!slot)
        return Result<std::monostate>::success();
    const auto key = lit_string(lit_get(resource_keys, slot->c_str()));
    if (!key || operands.size() < 2U)
        return Result<std::monostate>::success();
    auto& by_slot = state.managed_resources[static_cast<std::int64_t>(operands[0])][*slot];
    const std::int64_t identity = static_cast<std::int64_t>(operands[1]);
    const auto previous = by_slot.find(identity);
    if (previous != by_slot.end() && previous->second != *key)
        return Result<std::monostate>::failure(
            invalid("battle effect managed sprite identity is ambiguous"));
    by_slot.emplace(identity, *key);
    return Result<std::monostate>::success();
}

void queue_character_raster(EffectState& state, const std::string& role, const Lit& resource_keys,
                            const Lit& selections) {
    const auto character_key = lit_string(lit_get(resource_keys, "character"));
    const Literal* character_selection = lit_get(selections, "character");
    if (!character_key || character_selection == nullptr ||
        lit_string(lit_get(*character_selection, "decoder")) != std::string("char"))
        return;
    const auto descriptor = state.resolved_resources.find(*character_key);
    if (descriptor == state.resolved_resources.end() || descriptor->second.kind != "texture")
        return;
    const auto payload_found = state.resource_payloads.find(descriptor->second.payload);
    if (payload_found == state.resource_payloads.end())
        return;
    const Literal& payload = payload_found->second;
    const Literal* tiles = lit_get(payload, "tiles");
    if (tiles == nullptr || !std::get_if<std::string>(&tiles->value))
        return;
    if (state.pending_characters.contains(*character_key))
        return;
    PendingCharacter pending;
    pending.payload_path = descriptor->second.payload;
    pending.chars = payload;
    pending.palette_key = lit_string(lit_get(resource_keys, "palette"));
    pending.role = role;
    state.pending_characters.emplace(*character_key, std::move(pending));
}

[[nodiscard]] Result<Lit> resolve_selected_source(EffectState& state, const std::string& role,
                                                  const std::vector<std::uint32_t>& operands) {
    Resolution selection = resolve_selection(state.operation.effect_sources, role, operands);
    if (!selection.resolved) {
        const std::string reason = selection.reason.empty()
                                       ? "battle effect source selection is not established"
                                       : selection.reason;
        return Result<Lit>::failure(invalid(reason.c_str()));
    }
    if (role == "battler-particle-action")
        return resolve_particle_action_staging(state, operands);
    const bool callback_plan = role == "battle-animation-callback";
    if (callback_plan) {
        if (lit_get(selection.value, "op") != nullptr)
            return resolve_callback_operation(selection.value);
        const auto callback = lit_string(lit_get(selection.value, "callback"));
        const auto task_kind = lit_string(lit_get(selection.value, "taskKind"));
        const auto context = lit_string(lit_get(selection.value, "context"));
        const Literal* parameters = lit_get(selection.value, "parameters");
        if (!callback || callback->empty() || !task_kind || task_kind->empty() || !context ||
            context->empty() || parameters == nullptr || !lit_is_table(*parameters))
            return Result<Lit>::failure(
                invalid("battle effect callback plan has no semantic task"));
    }
    const Lit empty_table = literal_record({});
    const Lit& source_selections = lit_get(selection.value, "sourceSelections") != nullptr
                                       ? *lit_get(selection.value, "sourceSelections")
                                       : empty_table;
    const bool has_target = lit_get(selection.value, "battlerTarget") != nullptr;
    if (lit_entry_count(source_selections) == 0 && !has_target && !callback_plan)
        return Result<Lit>::failure(
            invalid("battle effect source plan carries no semantic output"));
    auto staged = stage_selected_sources(state, role, source_selections);
    if (!staged)
        return Result<Lit>::failure(staged.error());
    auto registered =
        register_managed_resource(state, role, operands, staged.value().resource_keys);
    if (!registered)
        return Result<Lit>::failure(registered.error());
    queue_character_raster(state, role, staged.value().resource_keys, staged.value().selections);
    std::vector<std::pair<std::string, Lit>> output{{"resourceKeys", staged.value().resource_keys}};
    for (const char* field : {"runtimeSelection", "battlerTarget", "taskKind", "callback",
                              "actionProfile", "callbackCases", "args"}) {
        if (const Literal* value = lit_get(selection.value, field))
            output.emplace_back(field, *value);
    }
    if (callback_plan) {
        if (const Literal* value = lit_get(selection.value, "context"))
            output.emplace_back("context", *value);
        if (const Literal* value = lit_get(selection.value, "parameters"))
            output.emplace_back("parameters", *value);
    }
    return Result<Lit>::success(literal_record(std::move(output)));
}

// Decodes one background palette cycle (battle_anim_system.c
// BattleAnimBackground_StartPaletteCycle): the member table at the
// background id's cycle member holds 0xFF-terminated palette
// offsets and u16 durations at byte 0x80 (0xFF98-terminated), and
// the following member holds the NCLR palettes each offset indexes
// into sixteen-color steps. Backgrounds outside the pinned map
// cycle member 0, like the native switch.
[[nodiscard]] Result<Lit>
resolve_background_palette_cycle(EffectState& state, const std::vector<std::uint32_t>& operands) {
    if (operands.size() != 1U)
        return Result<Lit>::failure(
            invalid("battle background palette cycle needs one background id"));
    const Literal* members =
        source_table(state.operation.effect_sources, "BAS.BACKGROUND_PALETTE_CYCLE_MEMBERS");
    if (members == nullptr)
        return Result<Lit>::failure(invalid("battle background palette cycle members are missing"));
    const std::int64_t member =
        lit_int(lit_idx(*members, static_cast<std::int64_t>(operands[0]))).value_or(0);
    if (member < 0)
        return Result<Lit>::failure(invalid("battle background palette cycle member is invalid"));
    constexpr const char* cycle_archive = "NARC_a_0_0_9";
    auto table_bytes = state.member_plain(cycle_archive, static_cast<std::uint32_t>(member));
    if (!table_bytes)
        return Result<Lit>::failure(table_bytes.error());
    const std::vector<std::byte>& table = table_bytes.value();
    if (table.size() < 0x82U)
        return Result<Lit>::failure(invalid("battle background palette cycle table is truncated"));
    const auto byte_at = [&table](std::size_t index) {
        return static_cast<std::uint32_t>(std::to_integer<unsigned char>(table[index]));
    };
    std::vector<std::uint32_t> offsets;
    for (std::size_t index = 0;; ++index) {
        if (index >= table.size() || offsets.size() >= 128U)
            return Result<Lit>::failure(
                invalid("battle background palette cycle offsets are unterminated"));
        const std::uint32_t offset = byte_at(index);
        if (offset == 0xffU)
            break;
        offsets.push_back(offset);
    }
    if (offsets.empty())
        return Result<Lit>::failure(invalid("battle background palette cycle carries no steps"));
    std::vector<std::uint32_t> durations;
    for (std::size_t at = 0x80U;; at += 2U) {
        if (at + 2U > table.size() || durations.size() >= 128U)
            return Result<Lit>::failure(
                invalid("battle background palette cycle durations are unterminated"));
        const std::uint32_t duration = byte_at(at) | (byte_at(at + 1U) << 8U);
        if (duration == 0xff98U)
            break;
        durations.push_back(duration);
    }
    if (durations.size() != offsets.size())
        return Result<Lit>::failure(
            invalid("battle background palette cycle step counts disagree"));
    auto palette_bytes = state.member_plain(cycle_archive, static_cast<std::uint32_t>(member) + 1U);
    if (!palette_bytes)
        return Result<Lit>::failure(palette_bytes.error());
    auto palette = decode_palette_payload(palette_bytes.value());
    if (!palette)
        return Result<Lit>::failure(palette.error());
    const Literal* colors = lit_get(palette.value(), "colors");
    if (colors == nullptr || !lit_is_table(*colors))
        return Result<Lit>::failure(
            invalid("battle background palette cycle palettes are missing"));
    const std::size_t color_count = lit_array_size(*colors);
    std::vector<Lit> steps;
    steps.reserve(offsets.size());
    for (std::size_t step_index = 0; step_index < offsets.size(); ++step_index) {
        const std::size_t start = static_cast<std::size_t>(offsets[step_index]) * 16U;
        if (start + 16U > color_count)
            return Result<Lit>::failure(
                invalid("battle background palette cycle step exceeds its palettes"));
        std::vector<Lit> step_colors;
        step_colors.reserve(16U);
        for (std::size_t slot = 0; slot < 16U; ++slot) {
            const Literal* color = lit_idx(*colors, static_cast<std::int64_t>(start + slot + 1U));
            if (color == nullptr || lit_get(*color, "r") == nullptr ||
                lit_get(*color, "g") == nullptr || lit_get(*color, "b") == nullptr)
                return Result<Lit>::failure(
                    invalid("battle background palette cycle colors are malformed"));
            step_colors.push_back(rec({{"r", *lit_get(*color, "r")},
                                       {"g", *lit_get(*color, "g")},
                                       {"b", *lit_get(*color, "b")}}));
        }
        steps.push_back(rec({{"offset", num(offsets[step_index])},
                             {"duration", num(durations[step_index])},
                             {"colors", literal_array(std::move(step_colors))}}));
    }
    return Result<Lit>::success(rec({{"paletteCycle", literal_array(std::move(steps))}}));
}

[[nodiscard]] Result<Lit> resolve_source_input(EffectState& state, const std::string& role,
                                               const std::vector<std::uint32_t>& operands) {
    if (role == "managed-sprite-manager-capacities")
        return resolve_manager_capacities(state, operands);
    if (role == "managed-sprite-manager-disposal")
        return resolve_manager_disposal(state, operands);
    if (role == "battler-particle-resource")
        return resolve_battler_particle_resource(state, operands);
    if (role == "configured-sprite-action")
        return resolve_configured_sprite_staging(state, operands);
    if (role == "managed-sprite-template")
        return resolve_managed_template(state, operands);
    if (role == "battle-background-palette-cycle")
        return resolve_background_palette_cycle(state, operands);
    return resolve_selected_source(state, role, operands);
}

[[nodiscard]] Result<std::vector<std::int64_t>> read_signed_words(EffectState& state,
                                                                  const Lit& source,
                                                                  std::size_t entry_bytes,
                                                                  std::size_t count) {
    if (entry_bytes == 0U || entry_bytes > 8U)
        return Result<std::vector<std::int64_t>>::failure(
            invalid("battle effect word size is invalid"));
    auto bytes = state.overlay_slice(source, entry_bytes * count);
    if (!bytes)
        return Result<std::vector<std::int64_t>>::failure(bytes.error());
    std::vector<std::int64_t> values;
    values.reserve(count);
    for (std::size_t index = 0; index < count; ++index) {
        std::uint64_t raw = 0;
        std::uint64_t multiplier = 1;
        for (std::size_t byte = 0; byte < entry_bytes; ++byte) {
            raw += static_cast<std::uint64_t>(
                       std::to_integer<unsigned char>(bytes.value()[index * entry_bytes + byte])) *
                   multiplier;
            multiplier *= 256U;
        }
        const std::uint64_t sign = entry_bytes >= 8U ? 0U : (1ULL << (entry_bytes * 8U - 1U));
        std::int64_t value = static_cast<std::int64_t>(raw);
        if (sign != 0U && raw >= sign)
            value = static_cast<std::int64_t>(raw) -
                    static_cast<std::int64_t>(1ULL << (entry_bytes * 8U));
        values.push_back(value);
    }
    return Result<std::vector<std::int64_t>>::success(std::move(values));
}

[[nodiscard]] static Lit axis_row_record(const std::vector<std::int64_t>& words, std::size_t at) {
    return rec({{"x", literal_number(static_cast<double>(words[at * 4U]) / 4096.0)},
                {"y", literal_number(static_cast<double>(words[at * 4U + 1U]) / 4096.0)},
                {"z", literal_number(static_cast<double>(words[at * 4U + 2U]) / 4096.0)},
                {"mirrorFlag", literal_number(words[at * 4U + 3U])}});
}

[[nodiscard]] Result<Lit> read_emitter_axis_table(EffectState& state, const Lit& source) {
    const std::size_t count =
        static_cast<std::size_t>(lit_int(lit_get(source, "entryCount")).value_or(0));
    const std::size_t vector_bytes =
        static_cast<std::size_t>(lit_int(lit_get(source, "vectorBytes")).value_or(0));
    auto bytes = state.overlay_slice(source, count * vector_bytes);
    if (!bytes)
        return Result<Lit>::failure(bytes.error());
    const auto fx32 = [&bytes](std::size_t at) {
        std::uint32_t raw = 0;
        for (std::size_t index = 0; index < 4U; ++index)
            raw |= static_cast<std::uint32_t>(
                       std::to_integer<unsigned char>(bytes.value()[at + index]))
                   << (index * 8U);
        return static_cast<double>(signed32_of(raw)) / 4096.0;
    };
    std::vector<Lit> axes;
    for (std::size_t index = 0; index < count; ++index) {
        const std::size_t at = index * vector_bytes;
        axes.push_back(rec({{"x", literal_number(fx32(at))},
                            {"y", literal_number(fx32(at + 4U))},
                            {"z", literal_number(fx32(at + 8U))}}));
    }
    return Result<Lit>::success(literal_array(std::move(axes)));
}

[[nodiscard]] Result<Lit> read_emitter_placements(EffectState& state) {
    const Lit& source = *source_table(state.operation.effect_sources, "BAS.EMITTER_PLACEMENTS");
    const std::size_t row_bytes =
        static_cast<std::size_t>(lit_int(lit_get(source, "vectorsPerBattlerType")).value_or(0)) *
        static_cast<std::size_t>(lit_int(lit_get(source, "vectorBytes")).value_or(0));
    const std::size_t total =
        static_cast<std::size_t>(lit_int(lit_get(source, "battlerTypeCount")).value_or(0)) *
        row_bytes;
    auto bytes = state.overlay_slice(source, total);
    if (!bytes)
        return Result<Lit>::failure(bytes.error());
    const auto fx32 = [&bytes](std::size_t at) {
        std::uint32_t raw = 0;
        for (std::size_t index = 0; index < 4U; ++index)
            raw |= static_cast<std::uint32_t>(
                       std::to_integer<unsigned char>(bytes.value()[at + index]))
                   << (index * 8U);
        return static_cast<double>(signed32_of(raw)) / 4096.0;
    };
    const std::size_t kind_count =
        static_cast<std::size_t>(lit_int(lit_get(source, "vectorsPerBattlerType")).value_or(0)) /
        static_cast<std::size_t>(lit_int(lit_get(source, "perspectiveCount")).value_or(1));
    const std::size_t vector_bytes =
        static_cast<std::size_t>(lit_int(lit_get(source, "vectorBytes")).value_or(0));
    const std::size_t perspective_count =
        static_cast<std::size_t>(lit_int(lit_get(source, "perspectiveCount")).value_or(1));
    std::vector<std::pair<std::string, Lit>> placements;
    for (std::uint32_t battler_type = 0; battler_type < 6U; ++battler_type) {
        const auto position =
            resolve_battler_position(state.operation.effect_sources, battler_type);
        if (!position)
            return Result<Lit>::failure(invalid("battle effect battler type has no position"));
        std::vector<Lit> kinds;
        for (std::size_t kind = 0; kind < kind_count; ++kind) {
            std::vector<Lit> perspectives;
            for (std::size_t perspective = 0; perspective < perspective_count; ++perspective) {
                const std::size_t at = battler_type * row_bytes +
                                       (kind * perspective_count + perspective) * vector_bytes;
                perspectives.push_back(rec({{"x", literal_number(fx32(at))},
                                            {"y", literal_number(fx32(at + 4U))},
                                            {"z", literal_number(fx32(at + 8U))}}));
            }
            kinds.push_back(literal_array(std::move(perspectives)));
        }
        placements.emplace_back(*position, literal_array(std::move(kinds)));
    }
    return Result<Lit>::success(literal_record(std::move(placements)));
}

[[nodiscard]] Result<Lit> read_camera_angles(EffectState& state, const Lit& source) {
    const std::size_t count =
        static_cast<std::size_t>(lit_int(lit_get(source, "tripleCount")).value_or(0));
    auto bytes = state.overlay_slice(source, count * 6U);
    if (!bytes)
        return Result<Lit>::failure(bytes.error());
    std::vector<Lit> triples;
    for (std::size_t index = 0; index < count; ++index) {
        const std::size_t at = index * 6U;
        const auto u16le = [&bytes, at](std::size_t offset) {
            return static_cast<std::uint32_t>(
                       std::to_integer<unsigned char>(bytes.value()[at + offset])) |
                   (static_cast<std::uint32_t>(
                        std::to_integer<unsigned char>(bytes.value()[at + offset + 1U]))
                    << 8U);
        };
        triples.push_back(rec({{"x", num(u16le(0))}, {"y", num(u16le(2))}, {"z", num(u16le(4))}}));
    }
    return Result<Lit>::success(literal_array(std::move(triples)));
}

[[nodiscard]] Result<Lit> read_position_pairs(EffectState& state, const Lit& source) {
    const std::size_t count =
        static_cast<std::size_t>(lit_int(lit_get(source, "pairCount")).value_or(0));
    auto words = read_signed_words(state, source, 4U, count * 2U);
    if (!words)
        return Result<Lit>::failure(words.error());
    std::vector<Lit> pairs;
    pairs.reserve(count);
    for (std::size_t index = 0; index < count; ++index)
        pairs.push_back(rec(
            {{"x", literal_number(static_cast<double>(words.value()[index * 2U]) / 4096.0)},
             {"y", literal_number(static_cast<double>(words.value()[index * 2U + 1U]) / 4096.0)}}));
    return Result<Lit>::success(literal_array(std::move(pairs)));
}

[[nodiscard]] Result<Lit> read_axis_rows(EffectState& state, const Lit& source) {
    const std::size_t rows =
        static_cast<std::size_t>(lit_int(lit_get(source, "rowCount")).value_or(0));
    const std::size_t word_count =
        static_cast<std::size_t>(lit_int(lit_get(source, "wordCount")).value_or(0));
    auto words = read_signed_words(state, source, 4U, rows * word_count);
    if (!words)
        return Result<Lit>::failure(words.error());
    std::vector<Lit> result;
    result.reserve(rows);
    for (std::size_t index = 0; index < rows; ++index)
        result.push_back(axis_row_record(words.value(), index));
    return Result<Lit>::success(literal_array(std::move(result)));
}

[[nodiscard]] Result<std::pair<Lit, Lit>> read_configured_emitter_tables(EffectState& state) {
    std::vector<std::pair<std::string, Lit>> axis_tables;
    for (const auto& [name, table_key] : std::array<std::pair<const char*, const char*>, 8>{
             {{"mode1", "BAS.EMITTER_AXIS_MODE1"},
              {"mode8", "BAS.EMITTER_AXIS_MODE8"},
              {"mode10", "BAS.EMITTER_AXIS_MODE10"},
              {"mode12", "BAS.EMITTER_AXIS_MODE12"},
              {"mode14", "BAS.EMITTER_AXIS_MODE14"},
              {"mode16", "BAS.EMITTER_AXIS_MODE16"},
              {"mode18", "BAS.EMITTER_AXIS_MODE18"},
              {"mode20", "BAS.EMITTER_AXIS_MODE20"}}}) {
        const Lit* source = source_table(state.operation.effect_sources, table_key);
        if (source == nullptr)
            return Result<std::pair<Lit, Lit>>::failure(
                invalid("battle effect emitter axis table is missing"));
        auto table = read_emitter_axis_table(state, *source);
        if (!table)
            return Result<std::pair<Lit, Lit>>::failure(table.error());
        axis_tables.emplace_back(name, table.value());
    }
    std::vector<std::pair<std::string, Lit>> emitter_tables;
    const auto words_array =
        [&emitter_tables](const char* name,
                          Result<std::vector<std::int64_t>> words) -> Result<std::monostate> {
        if (!words)
            return Result<std::monostate>::failure(words.error());
        std::vector<Lit> values;
        for (const std::int64_t value : words.value())
            values.push_back(literal_number(value));
        emitter_tables.emplace_back(name, literal_array(std::move(values)));
        return Result<std::monostate>::success();
    };
    const Lit& offset_x = *source_table(state.operation.effect_sources, "BAS.EMITTER_OFFSET_X");
    const Lit& offset_y = *source_table(state.operation.effect_sources, "BAS.EMITTER_OFFSET_Y");
    auto offset_x_done = words_array(
        "offsetX",
        read_signed_words(
            state, offset_x,
            static_cast<std::size_t>(lit_int(lit_get(offset_x, "entryBytes")).value_or(0)),
            static_cast<std::size_t>(lit_int(lit_get(offset_x, "entryCount")).value_or(0))));
    if (!offset_x_done)
        return Result<std::pair<Lit, Lit>>::failure(offset_x_done.error());
    auto offset_y_done = words_array(
        "offsetY",
        read_signed_words(
            state, offset_y,
            static_cast<std::size_t>(lit_int(lit_get(offset_y, "entryBytes")).value_or(0)),
            static_cast<std::size_t>(lit_int(lit_get(offset_y, "entryCount")).value_or(0))));
    if (!offset_y_done)
        return Result<std::pair<Lit, Lit>>::failure(offset_y_done.error());
    const Lit& axis_base_source =
        *source_table(state.operation.effect_sources, "BAS.EMITTER_AXIS_BASE");
    auto axis_base_words = read_signed_words(
        state, axis_base_source, 4U,
        static_cast<std::size_t>(lit_int(lit_get(axis_base_source, "wordCount")).value_or(0)));
    if (!axis_base_words)
        return Result<std::pair<Lit, Lit>>::failure(axis_base_words.error());
    emitter_tables.emplace_back("axisBase", axis_row_record(axis_base_words.value(), 0));
    auto axis_rows = read_axis_rows(
        state, *source_table(state.operation.effect_sources, "BAS.EMITTER_AXIS_ROWS"));
    if (!axis_rows)
        return Result<std::pair<Lit, Lit>>::failure(axis_rows.error());
    emitter_tables.emplace_back("axisRows", axis_rows.value());
    for (const auto& [name, key] : std::array<std::pair<const char*, const char*>, 3>{
             {{"axisPositions", "BAS.EMITTER_AXIS_POSITIONS"},
              {"position30", "BAS.EMITTER_POSITIONS_MODE30"},
              {"position31", "BAS.EMITTER_POSITIONS_MODE31"}}}) {
        auto pairs = read_position_pairs(state, *source_table(state.operation.effect_sources, key));
        if (!pairs)
            return Result<std::pair<Lit, Lit>>::failure(pairs.error());
        emitter_tables.emplace_back(name, pairs.value());
    }
    auto position32 = read_position_pairs(
        state, *source_table(state.operation.effect_sources, "BAS.EMITTER_POSITIONS_MODE32"));
    if (!position32)
        return Result<std::pair<Lit, Lit>>::failure(position32.error());
    emitter_tables.emplace_back("position32", position32.value());
    auto camera = read_camera_angles(
        state, *source_table(state.operation.effect_sources, "BAS.EMITTER_CAMERA_ANGLES"));
    if (!camera)
        return Result<std::pair<Lit, Lit>>::failure(camera.error());
    emitter_tables.emplace_back("cameraAngles", camera.value());
    return Result<std::pair<Lit, Lit>>::success(
        {literal_record(std::move(axis_tables)), literal_record(std::move(emitter_tables))});
}

[[nodiscard]] Result<Lit> stage_closure_particle(EffectState& state,
                                                 const std::string& resource_key,
                                                 const DecodedParticle& particle,
                                                 const Lit& axis_tables, const Lit& emitter_tables,
                                                 const Lit& placements) {
    const std::string digest = codec::sha1_hex(std::span<const std::byte>(particle.bytes));
    std::vector<Lit> textures;
    const Lit& texture_records = particle.compiled.textures;
    if (lit_is_table(texture_records)) {
        for (std::int64_t position = 1;; ++position) {
            const Literal* texture = lit_idx(texture_records, position);
            if (texture == nullptr)
                break;
            const std::uint32_t texture_id =
                static_cast<std::uint32_t>(lit_int(lit_get(*texture, "id")).value_or(0));
            const std::string texture_key =
                "battle/particle/texture/" + digest + "-" + std::to_string(texture_id);
            const std::string source_hash =
                lit_string(lit_get(*texture, "sourceHash")).value_or("");
            Lit pixels = lit_get(*texture, "pixels") != nullptr ? *lit_get(*texture, "pixels")
                                                                : literal_string("");
            auto added =
                state.add_resource(texture_key, "texture", source_hash,
                                   rec({{"width", *lit_get(*texture, "width")},
                                        {"height", *lit_get(*texture, "height")},
                                        {"rgba8888", std::move(pixels)},
                                        {"sampler", *lit_get(*texture, "sampler")}}),
                                   state.operation.resources.directory + "effect/content/" +
                                       source_hash + state.operation.resources.suffix);
            if (!added)
                return Result<Lit>::failure(added.error());
            textures.push_back(rec({{"id", num(texture_id)},
                                    {"format", *lit_get(*texture, "format")},
                                    {"width", *lit_get(*texture, "width")},
                                    {"height", *lit_get(*texture, "height")},
                                    {"image", str(texture_key)},
                                    {"sampler", *lit_get(*texture, "sampler")},
                                    {"alphaUsage", *lit_get(*texture, "alphaUsage")}}));
        }
    }
    Lit payload = rec({{"emitters", particle.compiled.emitters},
                       {"textures", literal_array(std::move(textures))},
                       {"placements", placements},
                       {"axisTables", axis_tables},
                       {"emitterTables", emitter_tables}});
    const std::string& particle_identity = digest;
    auto added = state.add_resource(resource_key, "particle", particle_identity, payload,
                                    state.operation.resources.directory + "effect/content/" +
                                        particle_identity + state.operation.resources.suffix);
    if (!added)
        return Result<Lit>::failure(added.error());
    return Result<Lit>::success(std::move(payload));
}

[[nodiscard]] Result<std::monostate> stage_closure_particles(EffectState& state,
                                                             const std::vector<Lit>& instructions) {
    std::set<std::string> resource_keys;
    for (const Lit& instruction : instructions) {
        if (lit_string(lit_get(instruction, "op")) != std::string("create-battler-effect"))
            continue;
        if (const auto resource = lit_string(lit_get(instruction, "resource")))
            resource_keys.insert(*resource);
    }
    std::optional<std::pair<Lit, Lit>> emitter_tables;
    std::optional<Lit> emitter_placements;
    for (const std::string& resource_key : resource_keys) {
        const auto found = state.decoded_particles.find(resource_key);
        const DecodedParticle* particle =
            found != state.decoded_particles.end() ? &found->second : nullptr;
        std::string archive;
        std::uint32_t member_id = 0;
        if (particle == nullptr) {
            const Literal* source =
                resolve_particle_source(state.operation.effect_sources, resource_key);
            if (source == nullptr ||
                lit_string(lit_get(*source, "decoder")) != std::string("spl") ||
                lit_string(lit_get(*source, "kind")) != std::string("particle"))
                return Result<std::monostate>::failure(
                    invalid("battle effect particle resource has no typed source"));
            archive = lit_string(lit_get(*source, "archiveSymbol")).value_or("");
            member_id =
                static_cast<std::uint32_t>(lit_int(lit_get(*source, "memberId")).value_or(0));
            auto loaded = load_particle(state, archive, member_id, resource_key);
            if (!loaded)
                return Result<std::monostate>::failure(loaded.error());
            particle = loaded.value();
        }
        if (!emitter_tables) {
            auto tables = read_configured_emitter_tables(state);
            if (!tables)
                return Result<std::monostate>::failure(tables.error());
            auto placements = read_emitter_placements(state);
            if (!placements)
                return Result<std::monostate>::failure(placements.error());
            emitter_placements = placements.value();
            emitter_tables = tables.value();
        }
        if (!emitter_tables || !emitter_placements)
            return Result<std::monostate>::failure(
                invalid("battle effect emitter tables are unavailable"));
        auto staged = stage_closure_particle(state, resource_key, *particle, emitter_tables->first,
                                             emitter_tables->second, *emitter_placements);
        if (!staged)
            return Result<std::monostate>::failure(staged.error());
    }
    return Result<std::monostate>::success();
}

static Lit rename_resource_keys(const Lit& value,
                                const std::map<std::string, std::string>& renames) {
    if (const auto* text = std::get_if<std::string>(&value.value)) {
        const auto rename = renames.find(*text);
        return rename != renames.end() ? literal_string(rename->second) : value;
    }
    const auto* owner = std::get_if<Lit::TableOwner>(&value.value);
    if (owner == nullptr || *owner == nullptr)
        return value;
    auto table = std::make_shared<Lit::Table>();
    table->entries.reserve((*owner)->entries.size());
    for (const LitEntry& entry : (*owner)->entries)
        table->entries.push_back(LitEntry{entry.key, rename_resource_keys(entry.value, renames)});
    return Lit{Lit::TableOwner(std::move(table))};
}

// The drawable identity is the character and palette pair: effects pairing
// one character set with different palettes publish distinct shared
// resources instead of contradicting one content-addressed artifact.
[[nodiscard]] Result<std::monostate>
character_palette_pairs(EffectState& state, const std::vector<Lit>& instructions,
                        std::map<std::string, std::string>& pair_by_character) {
    for (const Lit& instruction : instructions) {
        const Literal* resource_keys = lit_get(instruction, "resourceKeys");
        if (resource_keys == nullptr || !lit_is_table(*resource_keys))
            continue;
        std::vector<std::string> characters;
        std::vector<std::string> palettes;
        for (const LitEntry* entry : sorted_entries(*resource_keys)) {
            const auto key = lit_string(&entry->value);
            if (!key)
                continue;
            if (state.pending_characters.contains(*key)) {
                characters.push_back(*key);
            } else {
                const auto descriptor = state.resolved_resources.find(*key);
                if (descriptor != state.resolved_resources.end() &&
                    descriptor->second.kind == "palette")
                    palettes.push_back(*key);
            }
        }
        if (palettes.size() == 1U)
            for (const std::string& character_key : characters) {
                const auto previous = pair_by_character.find(character_key);
                if (previous != pair_by_character.end() && previous->second != palettes.front())
                    return Result<std::monostate>::failure(
                        invalid("battle effect character pairs with more than one palette"));
                pair_by_character.emplace(character_key, palettes.front());
            }
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
rasterize_pending_character(EffectState& state, const std::string& character_key,
                            const PendingCharacter& pending,
                            const std::map<std::string, std::string>& pair_by_character,
                            std::map<std::string, std::string>& renames) {
    const std::optional<std::string> palette_key = pending.palette_key.has_value()
                                                       ? pending.palette_key
                                                       : [&]() -> std::optional<std::string> {
        const auto found = pair_by_character.find(character_key);
        return found != pair_by_character.end() ? std::optional<std::string>(found->second)
                                                : std::nullopt;
    }();
    const Literal* palette_payload = nullptr;
    if (palette_key) {
        const auto descriptor = state.resolved_resources.find(*palette_key);
        if (descriptor != state.resolved_resources.end()) {
            const auto payload = state.resource_payloads.find(descriptor->second.payload);
            if (payload != state.resource_payloads.end())
                palette_payload = &payload->second;
        }
    }
    const Literal* colors =
        palette_payload != nullptr ? lit_get(*palette_payload, "colors") : nullptr;
    if (colors == nullptr || !lit_is_table(*colors) || lit_idx(*colors, 1) == nullptr ||
        lit_get(*lit_idx(*colors, 1), "r") == nullptr)
        return Result<std::monostate>::failure(
            invalid("battle effect character has no paired palette"));
    const std::uint32_t depth =
        static_cast<std::uint32_t>(lit_int(lit_get(pending.chars, "depth")).value_or(0));
    const std::string tiles = lit_string(lit_get(pending.chars, "tiles")).value_or("");
    const std::size_t tile_size = depth == 3U ? 32U : 64U;
    if (tile_size == 0U || tiles.size() % tile_size != 0U)
        return Result<std::monostate>::failure(
            invalid("battle effect character tiles are invalid"));
    const std::uint32_t tile_count = static_cast<std::uint32_t>(tiles.size() / tile_size);
    std::vector<g2d::PaletteColor> palette_colors;
    for (std::int64_t position = 1;; ++position) {
        const Literal* color = lit_idx(*colors, position);
        if (color == nullptr)
            break;
        palette_colors.push_back(g2d::PaletteColor{
            static_cast<std::uint8_t>(lit_int(lit_get(*color, "r")).value_or(0)),
            static_cast<std::uint8_t>(lit_int(lit_get(*color, "g")).value_or(0)),
            static_cast<std::uint8_t>(lit_int(lit_get(*color, "b")).value_or(0)), 255U});
    }
    std::vector<g2d::TilePlacement> placements;
    placements.reserve(tile_count);
    for (std::uint32_t index = 0; index < tile_count; ++index)
        placements.push_back(g2d::TilePlacement{index, index, 0U, 0U, false, false, {}});
    auto raster = g2d::render_tile_arrangement(std::as_bytes(std::span(tiles)), depth,
                                               palette_colors, tile_count == 0U ? 1U : tile_count,
                                               1U, placements, state.accounting);
    if (!raster)
        return Result<std::monostate>::failure(raster.error());
    auto decoded = raster::decode_g4im(raster.value()->bytes());
    if (!decoded)
        return Result<std::monostate>::failure(decoded.error());
    if (!palette_key)
        return Result<std::monostate>::failure(
            invalid("battle effect character has no paired palette"));
    const auto palette_descriptor = state.resolved_resources.find(*palette_key);
    const auto character_descriptor = state.resolved_resources.find(character_key);
    if (palette_descriptor == state.resolved_resources.end() ||
        character_descriptor == state.resolved_resources.end())
        return Result<std::monostate>::failure(
            invalid("battle effect rasterized character and palette descriptors are staged"));
    const std::string raster_key =
        character_key + "/palette/" + palette_descriptor->second.content_identity;
    const std::string raster_path = state.payload_path_for(raster_key);
    const std::string identity_input = character_descriptor->second.content_identity + ":" +
                                       palette_descriptor->second.content_identity;
    const std::string raster_identity = codec::sha1_hex(
        std::as_bytes(std::span<const char>(identity_input.data(), identity_input.size())));
    const ResolvedResource raster_resource{character_descriptor->second.kind, raster_identity,
                                           raster_path};
    state.resource_payloads.erase(pending.payload_path);
    state.resolved_resources.erase(character_key);
    state.resolved_resources.emplace(raster_key, raster_resource);
    state.resource_payloads[raster_path] = rec({
        {"width", num(decoded.value().width)},
        {"height", num(decoded.value().height)},
        {"rgba8888",
         literal_string(bytes_string(std::as_bytes(std::span(decoded.value().pixels))))},
    });
    renames.emplace(character_key, raster_key);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> rasterize_pending_characters(EffectState& state,
                                                                  std::vector<Lit>& instructions) {
    if (state.pending_characters.empty())
        return Result<std::monostate>::success();
    std::map<std::string, std::string> pair_by_character;
    std::map<std::string, std::string> renames;
    if (auto checked = character_palette_pairs(state, instructions, pair_by_character); !checked)
        return Result<std::monostate>::failure(checked.error());
    for (const auto& entry : state.pending_characters) {
        if (auto checked = rasterize_pending_character(state, entry.first, entry.second,
                                                       pair_by_character, renames);
            !checked)
            return Result<std::monostate>::failure(checked.error());
    }
    for (Lit& instruction : instructions)
        instruction = rename_resource_keys(instruction, renames);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::pair<bool, bool>> root_display_policy(EffectState& state,
                                                                const EffectRoute& route) {
    if (route.kind == "battle-animation") {
        const Literal* policies =
            source_table(state.operation.effect_sources, "BPS.FEEDBACK_DISPLAY_POLICY");
        const Literal* policy =
            policies != nullptr ? lit_idx(*policies, route.animation_category) : nullptr;
        if (policy == nullptr)
            return Result<std::pair<bool, bool>>::success({false, false});
        const bool suspend =
            std::holds_alternative<bool>(lit_get(*policy, "suspendHealthbarUpdates")->value) &&
            std::get<bool>(lit_get(*policy, "suspendHealthbarUpdates")->value);
        const bool update =
            std::holds_alternative<bool>(lit_get(*policy, "updateBattlerG3")->value) &&
            std::get<bool>(lit_get(*policy, "updateBattlerG3")->value);
        return Result<std::pair<bool, bool>>::success({suspend, update});
    }
    auto stored = state.member_stored("NARC_poketool_waza_waza_tbl", route.member_id);
    if (!stored || stored.value().size() < 12U)
        return Result<std::pair<bool, bool>>::failure(
            invalid("battle effect move flags member is absent"));
    const std::uint32_t flags = std::to_integer<unsigned char>(stored.value()[11]);
    return Result<std::pair<bool, bool>>::success({flags % 128U < 64U, flags % 256U >= 128U});
}

static void collect_required_context(const Lit& node,
                                     std::map<std::string, std::string>& required) {
    static const std::map<std::string, std::vector<std::string>> callback_context{
        {"pokemon-picture-affine-blend-palette-transition", {"spriteContextTable"}},
        {"battle-particle-emitter-battler-sine-motion", {"battlerTopology"}},
        {"battle-particle-emitter-battler-vertical-path", {"battlerTopology"}},
        {"battle-sprite-stepwise-drop", {"battlerTopology", "spriteContextTable"}},
        {"battle-background-alpha-scroll-transition", {"battlerTopology"}},
        {"battle-background-sprite-slide-transition", {"battlerTopology"}},
        {"pokemon-picture-selected-position-offset-transition", {"battlerTopology"}},
        {"pokemon-picture-offset-transition", {"battlerTopology"}},
        {"pokemon-picture-stretch-battler-transition", {"battlerTopology"}},
        {"pokemon-picture-linear-offscreen-transition", {"battlerTopology"}},
        {"battle-background-four-picture-move-power-transition", {"movePower"}},
    };
    static const std::map<std::string, std::string> context_types{
        {"battlerTopology", "battle-animation-battler-topology"},
        {"spriteContextTable", "battle-animation-sprite-context-table"},
        {"movePower", "battle-animation-move-power-u16"},
    };
    if (!lit_is_table(node))
        return;
    if (lit_string(lit_get(node, "op")) == std::string("set-pokemon-picture-vanished"))
        required.emplace("battlerTopology", context_types.at("battlerTopology"));
    if (const Literal* parameters = lit_get(node, "parameters");
        parameters != nullptr && lit_is_table(*parameters)) {
        if (lit_get(*parameters, "spriteContextSlot") != nullptr ||
            lit_get(*parameters, "oamModeSpriteSlots") != nullptr)
            required.emplace("spriteContextTable", context_types.at("spriteContextTable"));
        if (lit_get(*parameters, "pictureSets") != nullptr)
            required.emplace("battlerTopology", context_types.at("battlerTopology"));
    }
    if (const auto callback = lit_string(lit_get(node, "callback")); callback) {
        const auto found = callback_context.find(*callback);
        if (found != callback_context.end())
            for (const std::string& name : found->second)
                required.emplace(name, context_types.at(name));
    }
    const auto* owner = std::get_if<Lit::TableOwner>(&node.value);
    for (const LitEntry& entry : (*owner)->entries)
        collect_required_context(entry.value, required);
}

} // namespace

Result<Operation> decode_battle_effect(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!empty_record(sources) ||
        !exact_fields(parameters, {"archivePaths", "versionId", "effectSchema", "effectSources"}) ||
        !exact_fields(outputs, {"resources"}))
        return Result<Operation>::failure(invalid("battle effect inputs are invalid"));
    BattleEffectOperation operation;
    const InputValue::Table& params = parameters.as_table();
    if (!input_string(field(params, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver") ||
        !input_string(field(params, "effectSchema"), operation.effect_schema) ||
        operation.effect_schema.empty())
        return Result<Operation>::failure(invalid("battle effect parameters are invalid"));
    std::vector<const InputValue*> rows;
    if (!input_array(field(params, "archivePaths"), rows) || rows.empty() || rows.size() > 32U)
        return Result<Operation>::failure(invalid("battle effect archive paths are invalid"));
    for (const InputValue* row : rows) {
        BattleEffectArchivePath entry;
        if (row == nullptr || !exact_fields(*row, {"symbol", "path"}) ||
            !input_string(field(row->as_table(), "symbol"), entry.symbol) || entry.symbol.empty() ||
            !input_string(field(row->as_table(), "path"), entry.path) ||
            !valid_rom_file_path(entry.path) ||
            (!operation.archive_paths.empty() &&
             operation.archive_paths.back().symbol >= entry.symbol))
            return Result<Operation>::failure(invalid("battle effect archive paths are invalid"));
        operation.archive_paths.push_back(std::move(entry));
    }
    const InputValue* sources_value = field(params, "effectSources");
    auto decoded_sources =
        sources_value != nullptr
            ? decode_plain_literal(*sources_value)
            : Result<LiteralValue>::failure(invalid("battle effect source tables are invalid"));
    if (!decoded_sources)
        return Result<Operation>::failure(decoded_sources.error());
    operation.effect_sources = decoded_sources.value();
    // Every table the resolvers read must arrive from Lua; a missing key
    // is a malformed parameter, never a silent default.
    static constexpr std::array<const char*, 51> required_source_tables{
        "BAS.ANIMATION_NARCS",
        "BAS.BACKGROUND_MEMBER_ROWS",
        "BAS.BACKGROUND_PALETTE_CYCLE_MEMBERS",
        "BAS.BATTLER_PICTURE_TARGETS",
        "BAS.CONFIGURED_SPRITE_TASK_COUNT",
        "BAS.DISPATCH_ENTRIES",
        "BAS.DISPATCH_EXTENT_BYTES",
        "BAS.EFFECT_SOUND_BANKS",
        "BAS.EMITTER_AXIS_BASE",
        "BAS.EMITTER_AXIS_MODE1",
        "BAS.EMITTER_AXIS_MODE10",
        "BAS.EMITTER_AXIS_MODE12",
        "BAS.EMITTER_AXIS_MODE14",
        "BAS.EMITTER_AXIS_MODE16",
        "BAS.EMITTER_AXIS_MODE18",
        "BAS.EMITTER_AXIS_MODE20",
        "BAS.EMITTER_AXIS_MODE8",
        "BAS.EMITTER_AXIS_POSITIONS",
        "BAS.EMITTER_AXIS_ROWS",
        "BAS.EMITTER_CAMERA_ANGLES",
        "BAS.EMITTER_OFFSET_X",
        "BAS.EMITTER_OFFSET_Y",
        "BAS.EMITTER_PLACEMENTS",
        "BAS.EMITTER_POSITIONS_MODE30",
        "BAS.EMITTER_POSITIONS_MODE31",
        "BAS.EMITTER_POSITIONS_MODE32",
        "BAS.HANDLER_LABELS",
        "BAS.LOWER_NARC",
        "BAS.MOVE_NARC",
        "BAS.OBJECT_WINDOW_BG_ROWS",
        "BAS.PARTICLE_RESOURCES",
        "BAS.PARTICLE_SOURCE_INPUTS",
        "BAS.SCENE_NARC",
        "BAS.SIDE_MASK_BRANCHES",
        "BAS.SOURCE_INPUTS",
        "BAS.SPRITE_EFFECT_MODES",
        "BAS.SUPPORTING_OVERLAYS",
        "BAS.TRANSITION_NARC",
        "BPS.FEEDBACK_DISPLAY_POLICY",
        "BPS.MAIN_OBJ_PALETTE_BASE",
        "BPS.MANAGED_SPRITE_SLOT_BY_ROLE",
        "BPS.MANAGED_SPRITE_TEMPLATE_SLOTS",
        "MON.moveKeys",
        "SNDSEQ.byId",
        "UP.BATTLER_PARTICLE_CANDIDATES",
        "UP.BATTLER_POSITION_BY_INDEX",
        "UP.BATTLER_POSITION_INDEX",
        "UP.CONFIGURED_SPRITE_PARAMETERS",
        "UP.CONFIGURED_SPRITE_TASKS",
        "UP.NON_MOVE_ANIMATION_ROOTS",
        "UP.PARTICLE_ACTION_PROFILES"};
    for (const char* name : required_source_tables) {
        if (effect_detail::source_table(operation.effect_sources, name) == nullptr)
            return Result<Operation>::failure(invalid("battle effect source tables are invalid"));
    }
    const InputValue* descriptor = field(outputs.as_table(), "resources");
    bool resources_ok = false;
    if (descriptor != nullptr && exact_fields(*descriptor, {"kind", "directory", "suffix"})) {
        const InputValue* kind = field(descriptor->as_table(), "kind");
        const InputValue* directory = field(descriptor->as_table(), "directory");
        const InputValue* suffix = field(descriptor->as_table(), "suffix");
        resources_ok = kind != nullptr && kind->is_string() && kind->as_string() == "key" &&
                       directory != nullptr && directory->is_string() &&
                       directory->as_string() == "data/generated/battle/resources/" &&
                       suffix != nullptr && suffix->is_string() && suffix->as_string() == ".lua" &&
                       valid_generated_file_path("data/generated/battle/resources/key.lua");
        if (resources_ok)
            operation.resources = SelectorIdOutput{directory->as_string(), suffix->as_string()};
    }
    if (!resources_ok)
        return Result<Operation>::failure(invalid("battle effect outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate>
validate_battle_effect_result(const BattleEffectOperation& /*effect_operation*/,
                              const OperationResult& result) {
    const auto* effect_result = std::get_if<BattleEffectResult>(&result);
    const auto is_table = [](const Literal& value) { return lit_is_table(value); };
    if (effect_result == nullptr || effect_result->effect_key.empty() ||
        !is_table(effect_result->record) || !is_table(effect_result->payloads))
        return Result<std::monostate>::failure(invalid("battle effect result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_battle_effect_result(const BattleEffectOperation& effect_operation,
                                                     const OperationSelector& selector,
                                                     const OperationResult& result) {
    const auto* selected = std::get_if<BattleEffectSelector>(&selector);
    const auto* effect_result = std::get_if<BattleEffectResult>(&result);
    if (selected == nullptr || effect_result == nullptr ||
        effect_result->effect_key != selected->effect_key)
        return Result<std::monostate>::failure(invalid("battle effect result selector mismatch"));
    return validate_battle_effect_result(effect_operation, result);
}

Result<std::monostate>
validate_battle_effect_result_paths(const BattleEffectResult& result,
                                    const std::vector<std::string>& output_paths) {
    const std::set<std::string> expected(result.paths.begin(), result.paths.end());
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    if (expected.size() != result.paths.size() || actual != expected)
        return Result<std::monostate>::failure(invalid("battle effect output paths are invalid"));
    return Result<std::monostate>::success();
}

Result<OperationSelector> validate_battle_effect_selector(const InputValue& selector) {
    BattleEffectSelector selected;
    if (!exact_fields(selector, {"effectKey"}) ||
        !input_string(field(selector.as_table(), "effectKey"), selected.effect_key) ||
        !effect_key_shape_valid(selected.effect_key) || selected.effect_key.size() > 128U)
        return Result<OperationSelector>::failure(invalid("battle effect selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

Result<PreparedArtifact> execute_battle_effect(const BattleEffectOperation& operation,
                                               OperationExecutionContext context) {
    const auto* selected = std::get_if<BattleEffectSelector>(&context.selector);
    if (selected == nullptr || !effect_key_shape_valid(selected->effect_key))
        return Result<PreparedArtifact>::failure(invalid("battle effect selector is required"));
    const auto route = resolve_route(operation.effect_sources, selected->effect_key);
    if (!route)
        return Result<PreparedArtifact>::failure(invalid("unknown battle effect key"));
    if (!context.source_owner)
        return Result<PreparedArtifact>::failure(invalid("battle effect requires a verified ROM"));
    EffectState state{operation,
                      context.source_owner,
                      context.accounting,
                      selected->effect_key,
                      {},
                      {},
                      {},
                      {},
                      {},
                      {},
                      {},
                      {},
                      {},
                      {}};
    for (const BattleEffectArchivePath& entry : operation.archive_paths)
        state.archive_paths.emplace(entry.symbol, entry.path);
    auto stream = state.member_stored(route->archive_symbol, route->member_id);
    if (!stream)
        return Result<PreparedArtifact>::failure(invalid("battle effect source member is absent"));
    const std::vector<std::byte> stream_bytes(stream.value().begin(), stream.value().end());
    const SourceResolver resolver =
        [&state](const std::string& role,
                 const std::vector<std::uint32_t>& operands) -> Resolution {
        auto resolved = resolve_source_input(state, role, operands);
        Resolution output;
        if (!resolved) {
            output.reason = resolved.error().context;
            return output;
        }
        output.resolved = true;
        output.value = resolved.value();
        return output;
    };
    auto lowered =
        lower_stream(operation.effect_sources, selected->effect_key, stream_bytes, resolver);
    if (!lowered)
        return Result<PreparedArtifact>::failure(lowered.error());
    auto closure = stage_closure_particles(state, lowered.value().instructions);
    if (!closure)
        return Result<PreparedArtifact>::failure(closure.error());
    auto rasterized = rasterize_pending_characters(state, lowered.value().instructions);
    if (!rasterized)
        return Result<PreparedArtifact>::failure(rasterized.error());
    std::map<std::string, std::string> required{
        {"actors", "battle-actors"},
        {"targets", "target-actors"},
        {"attackerPosition", "battler-position"},
        {"targetPosition", "battler-position"},
    };
    for (const Lit& instruction : lowered.value().instructions)
        collect_required_context(instruction, required);
    auto display = root_display_policy(state, *route);
    if (!display)
        return Result<PreparedArtifact>::failure(display.error());
    std::vector<Lit> task_kinds;
    for (const std::string& task_kind : lowered.value().task_kinds)
        task_kinds.push_back(str(task_kind));
    const Lit program = rec({{"entry", str("main")},
                             {"instructions", literal_array(lowered.value().instructions)},
                             {"subprograms", literal_record({})},
                             {"taskKinds", literal_array(std::move(task_kinds))}});
    std::vector<Lit> dependencies;
    std::vector<std::pair<std::string, Lit>> resources;
    for (const auto& [key, descriptor] : state.resolved_resources) {
        dependencies.push_back(str(key));
        resources.emplace_back(key, rec({{"kind", str(descriptor.kind)},
                                         {"contentIdentity", str(descriptor.content_identity)},
                                         {"payload", str(descriptor.payload)}}));
    }
    std::vector<std::pair<std::string, Lit>> required_context;
    required_context.reserve(required.size());
    for (const auto& [name, type] : required)
        required_context.emplace_back(name, rec({{"type", str(type)}}));
    const std::string rom_sha1 = context.source_owner->sha1();
    const Lit record = rec({
        {"schema", str(operation.effect_schema)},
        {"key", str(selected->effect_key)},
        {"catalogIdentity", str(operation.version_id + ":" + rom_sha1)},
        {"program", program},
        {"dependencies", literal_array(std::move(dependencies))},
        {"resources", literal_record(std::move(resources))},
        {"requiredContext", literal_record(std::move(required_context))},
        {"displayPolicy", rec({{"suspendHealthbarUpdates", boolean(display.value().first)},
                               {"updateBattlerG3", boolean(display.value().second)}})},
    });
    std::vector<std::pair<std::string, Lit>> payload_rows;
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> paths;
    for (const auto& [path, payload] : state.resource_payloads) {
        auto encoded = codec::encode_lua_data(payload);
        if (!encoded)
            return Result<PreparedArtifact>::failure(encoded.error());
        auto buffer = make_buffer(encoded.value(), context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        payload_rows.emplace_back(path, payload);
    }
    BattleEffectResult result;
    result.effect_key = selected->effect_key;
    result.record = record;
    result.payloads = literal_record(std::move(payload_rows));
    result.paths = paths;
    OperationResult operation_result{result};
    auto valid_result =
        validate_battle_effect_result(operation, context.selector, operation_result);
    if (!valid_result)
        return Result<PreparedArtifact>::failure(valid_result.error());
    auto valid_paths = validate_battle_effect_result_paths(result, paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

} // namespace portemon::runtime::producer::operation_detail
