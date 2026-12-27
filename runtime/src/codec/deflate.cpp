// Checked raw-DEFLATE wrappers with output bounded by the stored representation.
#include "runtime/src/codec/deflate.hpp"

#include <zlib.h>

#include <algorithm>
#include <array>
#include <limits>
#include <new>
#include <utility>

namespace portemon::runtime::codec {
namespace {
constexpr std::size_t chunk_size = std::size_t{16U} * 1024U;

Error codec_error(const char* context) { return Error{ErrorCode::codec, context}; }

Bytef* zlib_buffer(std::byte* bytes) noexcept {
    return static_cast<Bytef*>(static_cast<void*>(bytes));
}

Bytef* zlib_input(std::span<const std::byte> bytes) noexcept {
    return zlib_buffer(const_cast<std::byte*>(bytes.data()));
}

class DeflateStream final {
  public:
    DeflateStream() = default;
    DeflateStream(const DeflateStream&) = delete;
    DeflateStream& operator=(const DeflateStream&) = delete;
    DeflateStream(DeflateStream&&) = delete;
    DeflateStream& operator=(DeflateStream&&) = delete;
    ~DeflateStream() {
        if (initialized_)
            deflateEnd(&stream_);
    }
    [[nodiscard]] bool initialize() noexcept {
        initialized_ = deflateInit2_(&stream_, 1, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                                     ZLIB_VERSION, static_cast<int>(sizeof(z_stream))) == Z_OK;
        return initialized_;
    }
    [[nodiscard]] z_stream& get() noexcept { return stream_; }

  private:
    z_stream stream_{};
    bool initialized_ = false;
};

class InflateStream final {
  public:
    InflateStream() = default;
    InflateStream(const InflateStream&) = delete;
    InflateStream& operator=(const InflateStream&) = delete;
    InflateStream(InflateStream&&) = delete;
    InflateStream& operator=(InflateStream&&) = delete;
    ~InflateStream() {
        if (initialized_)
            inflateEnd(&stream_);
    }
    [[nodiscard]] bool initialize() noexcept {
        initialized_ = inflateInit2_(&stream_, -MAX_WBITS, ZLIB_VERSION,
                                     static_cast<int>(sizeof(z_stream))) == Z_OK;
        return initialized_;
    }
    [[nodiscard]] z_stream& get() noexcept { return stream_; }

  private:
    z_stream stream_{};
    bool initialized_ = false;
};
} // namespace

Result<std::optional<std::vector<std::byte>>> try_deflate_smaller(std::span<const std::byte> input,
                                                                  std::size_t stored_size) {
    if (stored_size == 0)
        return Result<std::optional<std::vector<std::byte>>>::success(std::nullopt);
    DeflateStream owner;
    if (!owner.initialize()) {
        return Result<std::optional<std::vector<std::byte>>>::failure(
            codec_error("could not initialize raw DEFLATE"));
    }
    auto& stream = owner.get();
    std::vector<std::byte> output;
    std::array<std::byte, chunk_size> chunk{};
    std::size_t input_offset = 0;
    try {
        while (true) {
            if (stream.avail_in == 0 && input_offset < input.size()) {
                const std::size_t count =
                    std::min(input.size() - input_offset,
                             static_cast<std::size_t>(std::numeric_limits<uInt>::max()));
                stream.next_in = zlib_input(input.subspan(input_offset, count));
                stream.avail_in = static_cast<uInt>(count);
                input_offset += count;
            }
            stream.next_out = zlib_buffer(chunk.data());
            stream.avail_out = static_cast<uInt>(chunk.size());
            const int status =
                deflate(&stream, input_offset == input.size() ? Z_FINISH : Z_NO_FLUSH);
            const std::size_t produced = chunk.size() - stream.avail_out;
            if (produced >= stored_size - output.size()) {
                return Result<std::optional<std::vector<std::byte>>>::success(std::nullopt);
            }
            output.insert(output.end(), chunk.begin(),
                          chunk.begin() +
                              static_cast<std::vector<std::byte>::difference_type>(produced));
            if (status == Z_STREAM_END) {
                return Result<std::optional<std::vector<std::byte>>>::success(
                    std::optional<std::vector<std::byte>>(std::move(output)));
            }
            if (status != Z_OK) {
                return Result<std::optional<std::vector<std::byte>>>::failure(
                    codec_error("raw DEFLATE failed"));
            }
        }
    } catch (const std::bad_alloc&) {
        return Result<std::optional<std::vector<std::byte>>>::failure(
            Error{ErrorCode::allocation_failed, "could not allocate compressed bytes"});
    } catch (const std::length_error&) {
        // 32-bit builds report oversized reserves as length_error.
        return Result<std::optional<std::vector<std::byte>>>::failure(
            Error{ErrorCode::allocation_failed, "could not allocate compressed bytes"});
    }
}

Result<std::monostate> inflate_into(std::span<const std::byte> input, std::span<std::byte> output) {
    InflateStream owner;
    if (!owner.initialize()) {
        return Result<std::monostate>::failure(codec_error("could not initialize raw inflate"));
    }
    auto& stream = owner.get();
    std::size_t input_offset = 0;
    std::size_t produced_total = 0;
    std::array<std::byte, 1> scratch{}; // lets an empty output reach stream end
    while (true) {
        if (stream.avail_in == 0 && input_offset < input.size()) {
            const std::size_t count =
                std::min(input.size() - input_offset,
                         static_cast<std::size_t>(std::numeric_limits<uInt>::max()));
            stream.next_in = zlib_input(input.subspan(input_offset, count));
            stream.avail_in = static_cast<uInt>(count);
            input_offset += count;
        }
        const std::size_t room = output.size() - produced_total;
        const std::size_t window =
            room == 0 ? scratch.size()
                      : std::min(room, static_cast<std::size_t>(std::numeric_limits<uInt>::max()));
        stream.next_out = zlib_buffer(room == 0 ? scratch.data() : output.data() + produced_total);
        stream.avail_out = static_cast<uInt>(window);
        const int status = inflate(&stream, Z_NO_FLUSH);
        const std::size_t produced = window - stream.avail_out;
        if (room == 0 && produced > 0) {
            return Result<std::monostate>::failure(
                codec_error("raw DEFLATE output exceeds its declared size"));
        }
        produced_total += produced;
        if (status == Z_STREAM_END) {
            if (produced_total != output.size() || input_offset - stream.avail_in != input.size()) {
                return Result<std::monostate>::failure(
                    codec_error("raw DEFLATE input or output length is invalid"));
            }
            return Result<std::monostate>::success();
        }
        if (status != Z_OK ||
            (produced == 0 && stream.avail_in == 0 && input_offset == input.size())) {
            return Result<std::monostate>::failure(
                codec_error("raw DEFLATE stream is truncated or invalid"));
        }
        if (produced == 0 && produced_total == output.size() && stream.avail_in == 0 &&
            input_offset == input.size()) {
            // Full output with the stream still open and no input
            // left to reach its end from: truncated.
            return Result<std::monostate>::failure(
                codec_error("raw DEFLATE stream is truncated or invalid"));
        }
    }
}

Result<std::vector<std::byte>> inflate_exact(std::span<const std::byte> input,
                                             std::size_t expected_size) {
    auto allocated =
        allocate_or_error([&expected_size] { return std::vector<std::byte>(expected_size); },
                          "could not allocate inflated bytes");
    if (!allocated)
        return Result<std::vector<std::byte>>::failure(allocated.error());
    auto output = std::move(allocated).value();
    auto inflated = inflate_into(input, std::span<std::byte>(output));
    if (!inflated)
        return Result<std::vector<std::byte>>::failure(inflated.error());
    return Result<std::vector<std::byte>>::success(std::move(output));
}
} // namespace portemon::runtime::codec
