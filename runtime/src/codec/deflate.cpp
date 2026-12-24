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
constexpr std::size_t chunk_size = 16U * 1024U;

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

Result<std::vector<std::byte>> inflate_exact(std::span<const std::byte> input,
                                             std::size_t expected_size) {
    InflateStream owner;
    if (!owner.initialize()) {
        return Result<std::vector<std::byte>>::failure(
            codec_error("could not initialize raw inflate"));
    }
    auto& stream = owner.get();
    std::vector<std::byte> output;
    std::array<std::byte, chunk_size> chunk{};
    std::size_t input_offset = 0;
    try {
        output.reserve(expected_size);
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
            const int status = inflate(&stream, Z_NO_FLUSH);
            const std::size_t produced = chunk.size() - stream.avail_out;
            if (produced > expected_size - output.size()) {
                return Result<std::vector<std::byte>>::failure(
                    codec_error("raw DEFLATE output exceeds its declared size"));
            }
            output.insert(output.end(), chunk.begin(),
                          chunk.begin() +
                              static_cast<std::vector<std::byte>::difference_type>(produced));
            if (status == Z_STREAM_END) {
                if (output.size() != expected_size ||
                    input_offset - stream.avail_in != input.size()) {
                    return Result<std::vector<std::byte>>::failure(
                        codec_error("raw DEFLATE input or output length is invalid"));
                }
                return Result<std::vector<std::byte>>::success(std::move(output));
            }
            if (status != Z_OK ||
                (produced == 0 && stream.avail_in == 0 && input_offset == input.size())) {
                return Result<std::vector<std::byte>>::failure(
                    codec_error("raw DEFLATE stream is truncated or invalid"));
            }
        }
    } catch (const std::bad_alloc&) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::allocation_failed, "could not allocate inflated bytes"});
    } catch (const std::length_error&) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::allocation_failed, "could not allocate inflated bytes"});
    }
}
} // namespace portemon::runtime::codec
