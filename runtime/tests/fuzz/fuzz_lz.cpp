// libFuzzer target: bounded LZ10/LZ11 decompression of untrusted bytes.
#include "runtime/src/codec/lz.hpp"

#include <cstddef>
#include <cstdint>
#include <span>

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    if (size > (std::size_t{1} << 20)) {
        return 0;
    }
    const auto input = std::span<const std::byte>(reinterpret_cast<const std::byte*>(data), size);
    static_cast<void>(portemon::runtime::codec::decode_lz10(input));
    static_cast<void>(portemon::runtime::codec::decode_lz11(input));
    return 0;
}
