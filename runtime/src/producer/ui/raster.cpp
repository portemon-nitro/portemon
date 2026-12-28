// Shared RGBA raster primitives; see raster.hpp for the contract.
#include "runtime/src/producer/ui/raster.hpp"

#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <utility>

namespace portemon::runtime::producer::raster {
namespace {

Error invalid(std::string message) { return Error{ErrorCode::invalid_input, std::move(message)}; }

bool valid_image(const Image& image) noexcept {
    return image.width > 0U && image.height > 0U && image.width <= k_max_side &&
           image.height <= k_max_side &&
           static_cast<std::uint64_t>(image.width) * image.height * 4U == image.pixels.size();
}

// Blends one straight-alpha source pixel over the destination buffer.
// Transparent sources leave the destination intact, opaque sources replace
// it, and partial alpha follows the shared RgbaImage rounding stages.
void blend_over(std::vector<std::uint8_t>& buffer, std::size_t offset, std::uint8_t source_r,
                std::uint8_t source_g, std::uint8_t source_b, std::uint8_t source_a) {
    if (source_a == 0U)
        return;
    if (source_a == 255U) {
        buffer[offset] = source_r;
        buffer[offset + 1U] = source_g;
        buffer[offset + 2U] = source_b;
        buffer[offset + 3U] = 255U;
        return;
    }
    // Exact integer form of the shared rounding stages: every
    // division is a rational floor(x + 1/2) computed without floats.
    const std::uint64_t destination_a = buffer[offset + 3U];
    const std::uint64_t inverse_a = 255U - source_a;
    const std::uint64_t output_a = source_a + (2U * destination_a * inverse_a + 255U) / 510U;
    if (output_a == 0U)
        return;
    const auto blend_channel = [source_a, inverse_a, destination_a,
                                output_a](std::uint8_t source, std::uint8_t destination) {
        const std::uint64_t numerator =
            static_cast<std::uint64_t>(source) * source_a * 255U +
            static_cast<std::uint64_t>(destination) * destination_a * inverse_a;
        const std::uint64_t denominator = 255U * output_a;
        return static_cast<std::uint8_t>(
            std::min<std::uint64_t>((2U * numerator + denominator) / (2U * denominator), 255U));
    };
    buffer[offset] = blend_channel(source_r, buffer[offset]);
    buffer[offset + 1U] = blend_channel(source_g, buffer[offset + 1U]);
    buffer[offset + 2U] = blend_channel(source_b, buffer[offset + 2U]);
    buffer[offset + 3U] = static_cast<std::uint8_t>(output_a);
}

} // namespace

Result<Image> make_image(std::uint32_t width, std::uint32_t height) {
    if (width == 0U || height == 0U || width > k_max_side || height > k_max_side)
        return Result<Image>::failure(invalid("raster dimensions are invalid"));
    const std::uint64_t count = static_cast<std::uint64_t>(width) * height;
    if (count > (64ULL * 1024ULL * 1024ULL) / 4ULL)
        return Result<Image>::failure(invalid("raster is too large"));
    auto pixels = allocate_or_error(
        [count]() { return std::vector<std::uint8_t>(static_cast<std::size_t>(count) * 4U, 0U); },
        "raster allocation failed");
    if (!pixels)
        return Result<Image>::failure(pixels.error());
    return Result<Image>::success(Image{width, height, std::move(pixels).value()});
}

Result<Image> decode_g4im(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto magic = reader.ascii(0, 4);
    const auto version = reader.u16le(4);
    const auto mode = reader.u16le(6);
    const auto width = reader.u32le(8);
    const auto height = reader.u32le(12);
    const auto colors = reader.u32le(16);
    const auto size = reader.u32le(20);
    if (!magic || magic.value() != "G4IM" || !version || version.value() != 1U || !mode || !width ||
        !height || !colors || !size || width.value() == 0U || height.value() == 0U ||
        width.value() > k_max_side || height.value() > k_max_side)
        return Result<Image>::failure(invalid("raster header is invalid"));
    const std::uint64_t count = static_cast<std::uint64_t>(width.value()) * height.value();
    if (count > (64ULL * 1024ULL * 1024ULL) / 4ULL)
        return Result<Image>::failure(invalid("raster is too large"));
    // The bound above keeps count inside size_t even on 32-bit targets.
    const std::size_t pixel_count = static_cast<std::size_t>(count);
    if (mode.value() == 1U) {
        const std::uint64_t palette_bytes = static_cast<std::uint64_t>(colors.value()) * 4U;
        if (colors.value() == 0U || colors.value() > 256U ||
            palette_bytes + count > bytes.size() - 24ULL || size.value() != palette_bytes + count ||
            bytes.size() != 24ULL + size.value())
            return Result<Image>::failure(invalid("indexed raster is truncated"));
        auto made = make_image(width.value(), height.value());
        if (!made)
            return made;
        Image image = std::move(made).value();
        const std::size_t palette_offset = static_cast<std::size_t>(palette_bytes);
        for (std::size_t index = 0; index < pixel_count; ++index) {
            const std::uint8_t slot =
                std::to_integer<std::uint8_t>(bytes[24U + palette_offset + index]);
            if (slot >= colors.value())
                return Result<Image>::failure(invalid("raster index is invalid"));
            const std::size_t at = 24U + static_cast<std::size_t>(slot) * 4U;
            for (std::size_t channel = 0; channel < 4U; ++channel)
                image.pixels[index * 4U + channel] =
                    std::to_integer<std::uint8_t>(bytes[at + channel]);
        }
        return Result<Image>::success(std::move(image));
    }
    if (mode.value() == 2U) {
        if (size.value() != count * 4U || 24ULL + count * 4U != bytes.size())
            return Result<Image>::failure(invalid("RGBA raster is truncated"));
        auto made = make_image(width.value(), height.value());
        if (!made)
            return made;
        Image image = std::move(made).value();
        const std::size_t pixel_bytes = pixel_count * 4U;
        for (std::size_t index = 0; index < pixel_bytes; ++index)
            image.pixels[index] = std::to_integer<std::uint8_t>(bytes[24U + index]);
        return Result<Image>::success(std::move(image));
    }
    return Result<Image>::failure(invalid("raster representation is unknown"));
}

Result<std::string> encode_g4im(const Image& image) {
    if (!valid_image(image))
        return Result<std::string>::failure(invalid("raster dimensions are invalid"));
    const std::uint32_t width = image.width;
    const std::uint32_t height = image.height;
    const std::span<const std::uint8_t> pixels(image.pixels);
    // Canonical G4IM encode: first-seen palette order, indexed branch up to
    // 256 distinct colors, raw RGBA otherwise.
    // Flat 1024-entry hash table (at most 256 colours are ever stored)
    // plus a last-colour cache for runs; no per-pixel tree lookup.
    struct Slot final {
        std::uint32_t word = 0;
        std::uint8_t index = 0;
        bool occupied = false;
    };
    std::array<Slot, 1024U> slots{};
    std::vector<std::array<std::uint8_t, 4>> palette;
    std::vector<std::uint8_t> indices;
    indices.reserve(static_cast<std::size_t>(width) * height);
    bool overflow = false;
    std::uint32_t last_word = 0;
    std::uint8_t last_index = 0;
    bool have_last = false;
    for (std::size_t index = 0; index < pixels.size(); index += 4U) {
        const std::uint32_t word = static_cast<std::uint32_t>(pixels[index]) |
                                   (static_cast<std::uint32_t>(pixels[index + 1U]) << 8U) |
                                   (static_cast<std::uint32_t>(pixels[index + 2U]) << 16U) |
                                   (static_cast<std::uint32_t>(pixels[index + 3U]) << 24U);
        if (have_last && word == last_word) {
            indices.push_back(last_index);
            continue;
        }
        std::size_t slot = (word * 0x9e3779b1U) >> 22U;
        bool found = false;
        while (slots[slot].occupied) {
            if (slots[slot].word == word) {
                found = true;
                break;
            }
            slot = (slot + 1U) & 1023U;
        }
        if (found) {
            last_word = word;
            last_index = slots[slot].index;
            have_last = true;
            indices.push_back(last_index);
        } else if (palette.size() < 256U) {
            const auto assigned = static_cast<std::uint8_t>(palette.size());
            slots[slot] = Slot{word, assigned, true};
            palette.push_back(
                {pixels[index], pixels[index + 1U], pixels[index + 2U], pixels[index + 3U]});
            indices.push_back(assigned);
            last_word = word;
            last_index = assigned;
            have_last = true;
        } else {
            overflow = true;
            break;
        }
    }
    std::string encoded;
    encoded.append("G4IM", 4);
    encoded.push_back(static_cast<char>(1));
    encoded.push_back(static_cast<char>(0));
    const auto append_u16 = [&encoded](std::uint32_t value) {
        encoded.push_back(static_cast<char>(value & 0xffU));
        encoded.push_back(static_cast<char>((value >> 8U) & 0xffU));
    };
    const auto append_u32 = [&encoded](std::uint32_t value) {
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

Result<Image> crop(const Image& image, const Rect& rect) {
    if (!valid_image(image))
        return Result<Image>::failure(invalid("crop source is malformed"));
    if (rect.width == 0U || rect.height == 0U || rect.x > image.width || rect.y > image.height ||
        rect.width > image.width - rect.x || rect.height > image.height - rect.y)
        return Result<Image>::failure(invalid("crop escapes its source image"));
    std::vector<std::uint8_t> pixels(static_cast<std::size_t>(rect.width) *
                                     static_cast<std::size_t>(rect.height) * 4U);
    for (std::uint32_t row = 0; row < rect.height; ++row) {
        const std::size_t source =
            (static_cast<std::size_t>(rect.y + row) * image.width + rect.x) * 4U;
        const std::size_t destination = static_cast<std::size_t>(row) * rect.width * 4U;
        std::copy(image.pixels.begin() + static_cast<std::ptrdiff_t>(source),
                  image.pixels.begin() + static_cast<std::ptrdiff_t>(
                                             source + static_cast<std::size_t>(rect.width) * 4U),
                  pixels.begin() + static_cast<std::ptrdiff_t>(destination));
    }
    return Result<Image>::success(Image{rect.width, rect.height, std::move(pixels)});
}

Result<Image> compose(std::uint32_t width, std::uint32_t height,
                      std::span<const PlacedLayer> layers) {
    if (width == 0U || height == 0U || width > 4096U || height > 4096U || layers.empty())
        return Result<Image>::failure(invalid("composition canvas or layers are invalid"));
    Image output{width, height,
                 std::vector<std::uint8_t>(static_cast<std::size_t>(width) * height * 4U, 0U)};
    for (const PlacedLayer& layer : layers) {
        if (!valid_image(layer.image))
            return Result<Image>::failure(invalid("composition layer is malformed"));
        const std::int64_t origin_x = layer.offset_x;
        const std::int64_t origin_y = layer.offset_y;
        for (std::uint32_t row = 0; row < layer.image.height; ++row) {
            const std::int64_t canvas_y = origin_y + row;
            if (canvas_y < 0 || canvas_y >= height)
                continue;
            for (std::uint32_t column = 0; column < layer.image.width; ++column) {
                const std::int64_t canvas_x = origin_x + column;
                if (canvas_x < 0 || canvas_x >= width)
                    continue;
                const std::size_t source =
                    (static_cast<std::size_t>(row) * layer.image.width + column) * 4U;
                const std::size_t destination = (static_cast<std::size_t>(canvas_y) * width +
                                                 static_cast<std::size_t>(canvas_x)) *
                                                4U;
                if (layer.composition == Composition::replace) {
                    for (std::size_t channel = 0; channel < 4U; ++channel)
                        output.pixels[destination + channel] = layer.image.pixels[source + channel];
                } else if (layer.composition == Composition::weighted) {
                    if (layer.blend_divisor == 0U)
                        return Result<Image>::failure(invalid("weighted blend divisor is zero"));
                    if (layer.image.pixels[source + 3U] == 0U)
                        continue;
                    for (std::size_t channel = 0; channel < 3U; ++channel) {
                        const std::uint32_t blended =
                            (static_cast<std::uint32_t>(layer.image.pixels[source + channel]) *
                                 layer.blend_a +
                             static_cast<std::uint32_t>(output.pixels[destination + channel]) *
                                 layer.blend_b) /
                            layer.blend_divisor;
                        output.pixels[destination + channel] =
                            static_cast<std::uint8_t>(std::min<std::uint32_t>(blended, 255U));
                    }
                    output.pixels[destination + 3U] =
                        std::max(output.pixels[destination + 3U], layer.image.pixels[source + 3U]);
                } else {
                    blend_over(output.pixels, destination, layer.image.pixels[source],
                               layer.image.pixels[source + 1U], layer.image.pixels[source + 2U],
                               layer.image.pixels[source + 3U]);
                }
            }
        }
    }
    return Result<Image>::success(std::move(output));
}

Result<PackedImage> pack(std::uint32_t width, std::span<const Image> images) {
    if (width > k_max_side || images.empty() || images.size() > 4096U)
        return Result<PackedImage>::failure(invalid("atlas packing inputs are invalid"));
    if (width == 0U) {
        std::uint64_t summed = 0U;
        for (const Image& image : images) {
            if (!valid_image(image))
                return Result<PackedImage>::failure(invalid("atlas frame is malformed"));
            summed += image.width;
        }
        if (summed > k_max_side)
            return Result<PackedImage>::failure(invalid("packed atlas is too large"));
        width = static_cast<std::uint32_t>(summed);
    }
    PackedImage packed;
    packed.frames.reserve(images.size());
    std::uint32_t cursor_x = 0;
    std::uint32_t cursor_y = 0;
    std::uint32_t row_height = 0;
    for (const Image& image : images) {
        if (!valid_image(image) || image.width > width)
            return Result<PackedImage>::failure(invalid("atlas frame is malformed or too wide"));
        if (cursor_x + image.width > width) {
            cursor_x = 0;
            cursor_y += row_height;
            row_height = 0;
        }
        packed.frames.push_back(Rect{cursor_x, cursor_y, image.width, image.height});
        cursor_x += image.width;
        row_height = std::max(row_height, image.height);
    }
    const std::uint32_t height = cursor_y + row_height;
    if (height == 0U || height > k_max_side ||
        static_cast<std::uint64_t>(width) * height * 4U > 64ULL * 1024ULL * 1024ULL)
        return Result<PackedImage>::failure(invalid("packed atlas is too large"));
    Image canvas{width, height,
                 std::vector<std::uint8_t>(static_cast<std::size_t>(width) * height * 4U, 0U)};
    for (std::size_t index = 0; index < images.size(); ++index) {
        const Image& image = images[index];
        const Rect& frame = packed.frames[index];
        for (std::uint32_t row = 0; row < image.height; ++row) {
            const std::size_t source = static_cast<std::size_t>(row) * image.width * 4U;
            const std::size_t destination =
                (static_cast<std::size_t>(frame.y + row) * width + frame.x) * 4U;
            std::copy(image.pixels.begin() + static_cast<std::ptrdiff_t>(source),
                      image.pixels.begin() +
                          static_cast<std::ptrdiff_t>(source +
                                                      static_cast<std::size_t>(image.width) * 4U),
                      canvas.pixels.begin() + static_cast<std::ptrdiff_t>(destination));
        }
    }
    packed.image = std::move(canvas);
    return Result<PackedImage>::success(std::move(packed));
}

Result<std::optional<Rect>> opaque_bounds(const Image& image) {
    if (!valid_image(image))
        return Result<std::optional<Rect>>::failure(invalid("metrics source is malformed"));
    std::uint32_t min_x = image.width;
    std::uint32_t min_y = image.height;
    std::uint32_t max_x = 0;
    std::uint32_t max_y = 0;
    bool found = false;
    for (std::uint32_t y = 0; y < image.height; ++y) {
        for (std::uint32_t x = 0; x < image.width; ++x) {
            if (image.pixels[(static_cast<std::size_t>(y) * image.width + x) * 4U + 3U] == 0U)
                continue;
            found = true;
            min_x = std::min(min_x, x);
            min_y = std::min(min_y, y);
            max_x = std::max(max_x, x);
            max_y = std::max(max_y, y);
        }
    }
    if (!found)
        return Result<std::optional<Rect>>::success(std::nullopt);
    return Result<std::optional<Rect>>::success(
        Rect{min_x, min_y, max_x - min_x + 1U, max_y - min_y + 1U});
}

Result<Rect> union_opaque_bounds(std::span<const Image> images) {
    if (images.empty())
        return Result<Rect>::failure(invalid("metrics need at least one image"));
    std::optional<Rect> combined;
    for (const Image& image : images) {
        auto bounds = opaque_bounds(image);
        if (!bounds)
            return Result<Rect>::failure(bounds.error());
        const std::optional<Rect>& rect_value = bounds.value();
        if (!rect_value)
            continue;
        const Rect& rect = *rect_value;
        if (!combined) {
            combined = rect;
            continue;
        }
        const std::uint32_t right = std::max(combined->x + combined->width, rect.x + rect.width);
        const std::uint32_t bottom = std::max(combined->y + combined->height, rect.y + rect.height);
        combined->x = std::min(combined->x, rect.x);
        combined->y = std::min(combined->y, rect.y);
        combined->width = right - combined->x;
        combined->height = bottom - combined->y;
    }
    if (!combined)
        return Result<Rect>::failure(invalid("images carry no opaque pixels"));
    return Result<Rect>::success(*combined);
}

Result<Color> bottom_edge_color(const Image& image) {
    if (!valid_image(image))
        return Result<Color>::failure(invalid("metrics source is malformed"));
    std::int64_t bottom_y = -1;
    for (std::uint32_t y = 0; y < image.height; ++y) {
        for (std::uint32_t x = 0; x < image.width; ++x) {
            if (image.pixels[(static_cast<std::size_t>(y) * image.width + x) * 4U + 3U] > 0U)
                bottom_y = static_cast<std::int64_t>(y);
        }
    }
    if (bottom_y < 0)
        return Result<Color>::failure(invalid("image carries no opaque pixels"));
    std::map<std::uint32_t, std::uint32_t> counts;
    std::uint32_t best_key = 0;
    std::uint32_t best_count = 0;
    const std::size_t row =
        static_cast<std::size_t>(static_cast<std::uint32_t>(bottom_y)) * image.width;
    for (std::uint32_t x = 0; x < image.width; ++x) {
        const std::size_t at = (row + x) * 4U;
        if (image.pixels[at + 3U] == 0U)
            continue;
        const std::uint32_t key = static_cast<std::uint32_t>(image.pixels[at]) |
                                  (static_cast<std::uint32_t>(image.pixels[at + 1U]) << 8U) |
                                  (static_cast<std::uint32_t>(image.pixels[at + 2U]) << 16U);
        const std::uint32_t count = ++counts[key];
        if (count > best_count) {
            best_count = count;
            best_key = key;
        }
    }
    if (best_count == 0U)
        return Result<Color>::failure(invalid("image bottom edge is empty"));
    return Result<Color>::success(Color{static_cast<std::uint8_t>(best_key & 0xffU),
                                        static_cast<std::uint8_t>((best_key >> 8U) & 0xffU),
                                        static_cast<std::uint8_t>((best_key >> 16U) & 0xffU)});
}

void key_out(Image& image, const Color& color) {
    for (std::size_t at = 0; at + 3U < image.pixels.size(); at += 4U) {
        if (image.pixels[at] == color.r && image.pixels[at + 1U] == color.g &&
            image.pixels[at + 2U] == color.b)
            image.pixels[at + 3U] = 0U;
    }
}

Result<std::monostate> flatten_interior(Image& image, std::uint32_t inset_left,
                                        std::uint32_t inset_top, std::uint32_t inset_right,
                                        std::uint32_t inset_bottom, std::uint32_t sample_x,
                                        std::int32_t sample_y) {
    const auto failure = []() {
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "raster flatten arguments are invalid"});
    };
    if (!valid_image(image) ||
        static_cast<std::uint64_t>(inset_left) + inset_right >= image.width ||
        static_cast<std::uint64_t>(inset_top) + inset_bottom >= image.height ||
        sample_x >= image.width)
        return failure();
    const std::uint32_t sample_row =
        sample_y < 0 ? image.height / 2U : static_cast<std::uint32_t>(sample_y);
    if (sample_row >= image.height)
        return failure();
    const std::size_t sample = (static_cast<std::size_t>(sample_row) * image.width + sample_x) * 4U;
    const std::uint8_t r = image.pixels[sample];
    const std::uint8_t g = image.pixels[sample + 1U];
    const std::uint8_t b = image.pixels[sample + 2U];
    for (std::uint32_t y = inset_top; y + inset_bottom < image.height; ++y) {
        for (std::uint32_t x = inset_left; x + inset_right < image.width; ++x) {
            const std::size_t at = (static_cast<std::size_t>(y) * image.width + x) * 4U;
            image.pixels[at] = r;
            image.pixels[at + 1U] = g;
            image.pixels[at + 2U] = b;
            image.pixels[at + 3U] = 255U;
        }
    }
    return Result<std::monostate>::success();
}

namespace {

bool ink_rows_valid(std::span<const std::string> rows) {
    if (rows.empty() || rows.size() > 4096U)
        return false;
    const std::size_t width = rows.front().size();
    if (width == 0U || width > 4096U)
        return false;
    for (const std::string& row : rows) {
        if (row.size() != width)
            return false;
        for (const char ch : row) {
            if (ch != '#' && ch != '.')
                return false;
        }
    }
    return true;
}

} // namespace

Result<std::monostate> stamp_ink(Image& image, std::span<const std::string> rows,
                                 const Rect& interior, const Color& fill,
                                 std::span<const Color> bevels) {
    if (!valid_image(image) || !ink_rows_valid(rows) || bevels.size() != 3U ||
        interior.width == 0U || interior.height == 0U || interior.x > image.width ||
        interior.y > image.height || interior.width > image.width - interior.x ||
        interior.height > image.height - interior.y)
        return Result<std::monostate>::failure(invalid("ink stamp inputs are invalid"));
    const std::uint32_t ink_width = static_cast<std::uint32_t>(rows.front().size());
    const std::uint32_t ink_height = static_cast<std::uint32_t>(rows.size());
    std::uint32_t left = ink_width;
    std::uint32_t top = ink_height;
    std::uint32_t right = 0U;
    std::uint32_t bottom = 0U;
    bool found = false;
    for (std::uint32_t y = 0; y < ink_height; ++y) {
        for (std::uint32_t x = 0; x < ink_width; ++x) {
            if (rows[y][x] != '#')
                continue;
            found = true;
            left = std::min(left, x);
            right = std::max(right, x);
            top = std::min(top, y);
            bottom = std::max(bottom, y);
        }
    }
    if (!found)
        return Result<std::monostate>::failure(invalid("ink stamp mark carries no ink"));
    const std::uint32_t mark_width = right - left + 1U;
    const std::uint32_t mark_height = bottom - top + 1U;
    if (mark_width > interior.width || mark_height > interior.height)
        return Result<std::monostate>::failure(invalid("ink stamp mark leaves its interior"));
    const auto put = [&image](std::uint32_t x, std::uint32_t y, const Color& color) {
        const std::size_t at = (static_cast<std::size_t>(y) * image.width + x) * 4U;
        image.pixels[at] = color.r;
        image.pixels[at + 1U] = color.g;
        image.pixels[at + 2U] = color.b;
        image.pixels[at + 3U] = 255U;
    };
    for (std::uint32_t y = 0; y < interior.height; ++y)
        for (std::uint32_t x = 0; x < interior.width; ++x)
            put(interior.x + x, interior.y + y, fill);
    const std::uint32_t dest_left = interior.x + (interior.width - mark_width) / 2U;
    const std::uint32_t dest_top = interior.y + (interior.height - mark_height) / 2U;
    for (std::uint32_t row = 0; row < mark_height; ++row) {
        const std::uint32_t band = std::min<std::uint32_t>(row * 3U / mark_height, 2U);
        for (std::uint32_t column = 0; column < mark_width; ++column) {
            if (rows[top + row][left + column] == '#')
                put(dest_left + column, dest_top + row, bevels[band]);
        }
    }
    return Result<std::monostate>::success();
}

Result<Image> render_ink_key(std::span<const std::string> rows, const Color& ink,
                             const Color& shadow, bool trim) {
    if (!ink_rows_valid(rows))
        return Result<Image>::failure(invalid("ink key rows are invalid"));
    const std::uint32_t width = static_cast<std::uint32_t>(rows.front().size());
    const std::uint32_t height = static_cast<std::uint32_t>(rows.size());
    const auto is_ink = [&rows](std::uint32_t x, std::uint32_t y) { return rows[y][x] == '#'; };
    std::uint64_t ink_count = 0U;
    for (const std::string& row : rows)
        for (const char ch : row)
            if (ch == '#')
                ++ink_count;
    if (ink_count == 0U)
        return Result<Image>::failure(invalid("ink key carries no outline ink"));
    std::vector<std::uint8_t> exterior(static_cast<std::size_t>(width) * height, 0U);
    std::vector<std::pair<std::uint32_t, std::uint32_t>> queue;
    const auto seed = [&](std::uint32_t x, std::uint32_t y) {
        if (x >= width || y >= height)
            return;
        const std::size_t index = static_cast<std::size_t>(y) * width + x;
        if (is_ink(x, y) || exterior[index] != 0U)
            return;
        exterior[index] = 1U;
        queue.emplace_back(x, y);
    };
    for (std::uint32_t x = 0; x < width; ++x) {
        seed(x, 0U);
        seed(x, height - 1U);
    }
    for (std::uint32_t y = 0; y < height; ++y) {
        seed(0U, y);
        seed(width - 1U, y);
    }
    for (std::size_t head = 0; head < queue.size(); ++head) {
        const auto [x, y] = queue[head];
        if (x > 0U)
            seed(x - 1U, y);
        seed(x + 1U, y);
        if (y > 0U)
            seed(x, y - 1U);
        seed(x, y + 1U);
    }
    Image image{width, height,
                std::vector<std::uint8_t>(static_cast<std::size_t>(width) * height * 4U, 0U)};
    std::uint64_t enclosed = 0U;
    const auto put = [&image](std::uint32_t x, std::uint32_t y, const Color& color,
                              std::uint8_t a) {
        const std::size_t at = (static_cast<std::size_t>(y) * image.width + x) * 4U;
        image.pixels[at] = color.r;
        image.pixels[at + 1U] = color.g;
        image.pixels[at + 2U] = color.b;
        image.pixels[at + 3U] = a;
    };
    for (std::uint32_t y = 0; y < height; ++y) {
        for (std::uint32_t x = 0; x < width; ++x) {
            const std::size_t index = static_cast<std::size_t>(y) * width + x;
            if (is_ink(x, y)) {
                put(x, y, ink, 255U);
            } else if (exterior[index] == 0U) {
                ++enclosed;
            }
        }
    }
    if (enclosed == 0U)
        return Result<Image>::failure(invalid("ink key outline leaks: no enclosed fill"));
    for (std::uint32_t y = 0; y + 1U < height; ++y) {
        for (std::uint32_t x = 0; x + 1U < width; ++x) {
            if (is_ink(x, y) && !is_ink(x + 1U, y + 1U))
                put(x + 1U, y + 1U, shadow, 255U);
        }
    }
    if (!trim)
        return Result<Image>::success(std::move(image));
    std::uint32_t left = width;
    std::uint32_t top = height;
    std::uint32_t right = 0U;
    std::uint32_t bottom = 0U;
    bool found = false;
    for (std::uint32_t y = 0; y < height; ++y) {
        for (std::uint32_t x = 0; x < width; ++x) {
            if (image.pixels[(static_cast<std::size_t>(y) * width + x) * 4U + 3U] == 0U)
                continue;
            found = true;
            left = std::min(left, x);
            right = std::max(right, x);
            top = std::min(top, y);
            bottom = std::max(bottom, y);
        }
    }
    if (!found)
        return Result<Image>::failure(invalid("ink key trimmed image carries no art"));
    left = left > 0U ? left - 1U : 0U;
    top = top > 0U ? top - 1U : 0U;
    right = std::min(right + 1U, width - 1U);
    bottom = std::min(bottom + 1U, height - 1U);
    return crop(image, Rect{left, top, right - left + 1U, bottom - top + 1U});
}

} // namespace portemon::runtime::producer::raster
