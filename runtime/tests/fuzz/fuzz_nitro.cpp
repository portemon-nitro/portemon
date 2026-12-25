// libFuzzer target: Nitro/NNS decode entry points over untrusted bytes.
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/nitro/g3d.hpp"

#include <cstddef>
#include <cstdint>
#include <span>

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    if (size > (std::size_t{1} << 20)) {
        return 0;
    }
    const auto input = std::span<const std::byte>(reinterpret_cast<const std::byte*>(data), size);
    using namespace portemon::runtime::nitro::g3d;
    using namespace portemon::runtime::nitro::g2d;
    static_cast<void>(decode_file(input));
    static_cast<void>(decode_nsbta(input));
    static_cast<void>(decode_nsbca(input));
    static_cast<void>(decode_nsbtp(input));
    static_cast<void>(decode_nsbma(input));
    static_cast<void>(decode_sbc(input));
    static_cast<void>(decode_dictionary(input));
    static_cast<void>(decode_tex0(input));
    static_cast<void>(decode_btx0(input));
    static_cast<void>(decode_ncgr(input));
    static_cast<void>(decode_nclr(input));
    static_cast<void>(decode_nscr(input));
    static_cast<void>(decode_ncer(input));
    static_cast<void>(decode_nanr(input));
    return 0;
}
