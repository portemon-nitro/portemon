// libFuzzer target: snapshot/result and selector decoders over untrusted bytes.
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/storage/snapshot.hpp"
#include "runtime/src/storage/snapshot_result.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string_view>

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    if (size > (std::size_t{1} << 20)) {
        return 0;
    }
    const auto input = std::span<const std::byte>(reinterpret_cast<const std::byte*>(data), size);
    using namespace portemon::runtime;
    static_cast<void>(storage::snapshot_detail::decode_operation_result(input));
    static_cast<void>(
        producer::decode_selector(std::string_view(reinterpret_cast<const char*>(data), size)));
    if (auto created = storage::BufferBuilder::create(size); created) {
        auto builder = std::move(created).value();
        if (builder.append(input)) {
            if (auto sealed = std::move(builder).seal(); sealed) {
                static_cast<void>(storage::hydrate_candidate(std::move(sealed).value(),
                                                             producer::GenerationIdentity{}));
            }
        }
    }
    return 0;
}
