// Indexed portrait plane decoding: see mon_indexed_portrait.hpp for
// the contract. The unscramble LCG and frame unpack mirror
// MonPresentationCompiler.decodeIndexedPortrait +
// compileFrontIndexedFrames (the mon portrait-visual path).
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"

#include "runtime/src/nitro/g2d.hpp"

#include <utility>

namespace portemon::runtime::producer::mon_indexed_portrait {
namespace {

Error invalid(std::string message) { return Error{ErrorCode::invalid_input, std::move(message)}; }

} // namespace

Result<Decoded> decode_indexed_portrait(std::span<const std::byte> character_bytes,
                                        std::span<const std::byte> palette_bytes) {
    auto character = nitro::g2d::decode_ncgr(character_bytes);
    auto palette = nitro::g2d::decode_nclr(palette_bytes);
    if (!character || character.value().depth != 3U || character.value().tiles.size() != 6400U)
        return Result<Decoded>::failure(
            invalid("mon portrait character must contain 160x80 indexed pixels"));
    if (!palette || palette.value().colors.size() != 16U ||
        palette.value().color_words.size() != 16U)
        return Result<Decoded>::failure(
            invalid("mon portrait palette must contain sixteen colors"));
    std::string unscanned(6400U, '\0');
    const auto* source = character.value().tiles.data();
    std::uint32_t seed =
        static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(source[0])) |
        (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(source[1])) << 8U);
    for (std::size_t word_index = 0; word_index < 3200U; ++word_index) {
        const std::uint32_t word =
            static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(source[word_index * 2U])) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(source[word_index * 2U + 1U]))
             << 8U);
        const std::uint32_t plain = word ^ seed;
        unscanned[word_index * 2U] = static_cast<char>(plain & 0xffU);
        unscanned[word_index * 2U + 1U] = static_cast<char>(plain >> 8U);
        seed = seed * 1103515245U + 24691U;
    }
    Decoded decoded;
    for (std::size_t frame = 0; frame < 2U; ++frame) {
        std::string indices(std::size_t{80U} * 80U, '\0');
        for (std::size_t y = 0; y < 80U; ++y) {
            for (std::size_t byte_x = 0; byte_x < 40U; ++byte_x) {
                const std::uint8_t packed = static_cast<std::uint8_t>(
                    unscanned[static_cast<std::size_t>(y) * 80U +
                              static_cast<std::size_t>(frame) * 40U + byte_x]);
                indices[static_cast<std::size_t>(y) * 80U + static_cast<std::size_t>(byte_x) * 2U] =
                    static_cast<char>(packed & 0x0fU);
                indices[static_cast<std::size_t>(y) * 80U + static_cast<std::size_t>(byte_x) * 2U +
                        1U] = static_cast<char>(packed >> 4U);
            }
        }
        decoded.frames.push_back(std::move(indices));
    }
    decoded.palette.reserve(palette.value().colors.size());
    for (std::size_t index = 0; index < palette.value().colors.size(); ++index) {
        const auto& color = palette.value().colors[index];
        decoded.palette.push_back(PaletteEntry{
            static_cast<std::uint8_t>(color.r), static_cast<std::uint8_t>(color.g),
            static_cast<std::uint8_t>(color.b), index == 0U ? std::uint8_t{0} : std::uint8_t{255}});
    }
    return Result<Decoded>::success(std::move(decoded));
}

} // namespace portemon::runtime::producer::mon_indexed_portrait
