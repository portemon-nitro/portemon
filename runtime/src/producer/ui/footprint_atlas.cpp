// Footprint atlas rendering: see footprint_atlas.hpp for the
// contract. Member unwrap mirrors the oracle loader: a 0x10 lead byte
// attempts an LZ10 decode, malformed streams fail.
#include "runtime/src/producer/ui/footprint_atlas.hpp"

#include "runtime/src/codec/lz.hpp"
#include "runtime/src/nitro/g2d.hpp"

#include <algorithm>
#include <utility>

namespace portemon::runtime::producer::footprint_atlas {
namespace {

Error invalid(std::string message) { return Error{ErrorCode::invalid_input, std::move(message)}; }

} // namespace

Result<raster::Image> render_atlas(const MemberView& member_at, std::uint32_t member_count,
                                   const std::vector<std::uint32_t>& ordered_native_ids,
                                   std::uint32_t cols, std::uint32_t member_base) {
    if (cols == 0U || cols > 4096U || member_count == 0U)
        return Result<raster::Image>::failure(invalid("footprint atlas inputs are invalid"));
    auto palette_bytes = member_at(0U);
    if (!palette_bytes)
        return Result<raster::Image>::failure(palette_bytes.error());
    auto palette = nitro::g2d::decode_nclr(palette_bytes.value());
    if (!palette || palette.value().colors.size() < 16U)
        return Result<raster::Image>::failure(invalid("footprint palette carries no bank 0"));
    const std::uint32_t rows =
        std::max(1U, static_cast<std::uint32_t>((ordered_native_ids.size() + cols - 1U) / cols));
    const std::uint64_t width = static_cast<std::uint64_t>(cols) * 16U;
    const std::uint64_t height = static_cast<std::uint64_t>(rows) * 16U;
    if (width > 65536U || height > 65536U || width * height > 67108864ULL)
        return Result<raster::Image>::failure(invalid("footprint atlas canvas is out of range"));
    raster::Image image{
        static_cast<std::uint32_t>(width), static_cast<std::uint32_t>(height),
        std::vector<std::uint8_t>(static_cast<std::size_t>(width * height * 4U), 0U)};
    for (std::size_t index = 0; index < ordered_native_ids.size(); ++index) {
        const std::uint64_t member_id =
            static_cast<std::uint64_t>(ordered_native_ids[index]) + member_base;
        if (member_id >= member_count)
            return Result<raster::Image>::failure(
                invalid("footprint member is unavailable for a species in dex order"));
        auto stored_view = member_at(static_cast<std::uint32_t>(member_id));
        if (!stored_view)
            return Result<raster::Image>::failure(
                invalid("footprint member is unavailable for a species in dex order"));
        const std::span<const std::byte> stored = stored_view.value();
        std::vector<std::byte> plain;
        std::span<const std::byte> effective = stored;
        if (!stored.empty() && stored.front() == std::byte{0x10}) {
            auto decoded = codec::decode_lz10(stored);
            if (!decoded)
                return Result<raster::Image>::failure(decoded.error());
            plain = std::move(decoded).value();
            effective = plain;
        }
        auto graphic = nitro::g2d::decode_ncgr(effective);
        if (!graphic || graphic.value().depth != 3U || graphic.value().tiles.size() < 0xC0U)
            return Result<raster::Image>::failure(
                invalid("footprint graphic is not a complete 4bpp 16x16 tile pair"));
        const std::span<const std::byte> tiles = graphic.value().tiles;
        const std::uint32_t base_x = static_cast<std::uint32_t>((index % cols) * 16U);
        const std::uint32_t base_y = static_cast<std::uint32_t>((index / cols) * 16U);
        // Halves swap: stored tiles [4,5,0,1] form the 2x2 block.
        static constexpr std::uint32_t k_tile_order[4] = {4U, 5U, 0U, 1U};
        for (std::uint32_t y = 0; y < 16U; ++y) {
            for (std::uint32_t x = 0; x < 16U; ++x) {
                const std::uint32_t half_tile = (y >= 8U ? 2U : 0U) + (x >= 8U ? 1U : 0U);
                const std::uint32_t source_tile = k_tile_order[half_tile];
                const std::uint32_t px = x % 8U;
                const std::uint32_t py = y % 8U;
                const std::size_t offset = static_cast<std::size_t>(source_tile) * 32U +
                                           static_cast<std::size_t>(py) * 4U + px / 2U;
                const std::uint8_t packed = std::to_integer<std::uint8_t>(tiles[offset]);
                const std::uint32_t nibble = (px % 2U == 0U) ? packed & 0x0fU : packed >> 4U;
                if (nibble == 0U)
                    continue;
                const auto& color = palette.value().colors[nibble];
                const std::size_t destination =
                    (static_cast<std::size_t>(base_y + y) * static_cast<std::size_t>(width) +
                     (base_x + x)) *
                    4U;
                image.pixels[destination] = static_cast<std::uint8_t>(color.r);
                image.pixels[destination + 1U] = static_cast<std::uint8_t>(color.g);
                image.pixels[destination + 2U] = static_cast<std::uint8_t>(color.b);
                image.pixels[destination + 3U] = 255U;
            }
        }
    }
    return Result<raster::Image>::success(std::move(image));
}

} // namespace portemon::runtime::producer::footprint_atlas
