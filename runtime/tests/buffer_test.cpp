// Buffer ownership, bounds and failure behavior.
#include "runtime/src/storage/buffer.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <array>
#include <cstddef>
#include <limits>
#include <memory>

namespace portemon::runtime::tests {

void buffer_tests() {
    using storage::BufferBuilder;
    const std::array source = {std::byte{0x11}, std::byte{0x22}, std::byte{0x33}};
    auto created = BufferBuilder::create(1);
    PORTEMON_CHECK(created);
    if (!created) {
        return;
    }
    BufferBuilder builder = std::move(created).value();
    PORTEMON_CHECK(builder.capacity() == 1);
    auto appended = builder.append(source);
    PORTEMON_CHECK(appended);
    PORTEMON_CHECK(builder.size() == source.size());
    PORTEMON_CHECK(builder.capacity() >= builder.size());
    PORTEMON_CHECK(builder.capacity() > builder.size());

    auto exact_range = builder.writable_range(source.size(), 0);
    PORTEMON_CHECK(exact_range);
    auto invalid_range = builder.writable_range(std::numeric_limits<std::size_t>::max(), 1);
    PORTEMON_CHECK(!invalid_range);

    BufferBuilder destination = std::move(builder);
    // Exercise the builder's explicit moved-from failure contract.
    auto moved_from_seal =
        std::move(builder).seal(); // NOLINT(clang-analyzer-cplusplus.Move, bugprone-use-after-move)
    PORTEMON_CHECK(!moved_from_seal);
    const std::byte* allocation = destination.writable_range(0, source.size()).value().data();
    auto sealed = std::move(destination).seal();
    PORTEMON_CHECK(sealed);
    if (!sealed) {
        return;
    }
    storage::ImmutableBuffer bytes = std::move(sealed).value();
    PORTEMON_CHECK(bytes->bytes().data() == allocation);
    PORTEMON_CHECK(bytes->size() == source.size());
    PORTEMON_CHECK(bytes->capacity() >= source.size());
    PORTEMON_CHECK(bytes->capacity() > bytes->size());
    PORTEMON_CHECK(std::equal(bytes->bytes().begin(), bytes->bytes().end(), source.begin()));

    auto empty_a = BufferBuilder::create(0);
    auto empty_b = BufferBuilder::create(0);
    PORTEMON_CHECK(empty_a && empty_b);
    if (empty_a && empty_b) {
        auto sealed_a = std::move(empty_a).value().seal();
        auto sealed_b = std::move(empty_b).value().seal();
        PORTEMON_CHECK(sealed_a && sealed_b);
        if (sealed_a && sealed_b) {
            PORTEMON_CHECK(sealed_a.value().get() != sealed_b.value().get());
        }
    }
}

} // namespace portemon::runtime::tests
