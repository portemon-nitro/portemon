// libFuzzer target: snapshot/result and selector decoders over untrusted bytes.
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/storage/snapshot.hpp"
#include "runtime/src/storage/snapshot_result.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace {

using namespace portemon::runtime;

ImmutableBuffer buffer_from(std::string_view value) {
    auto created = storage::BufferBuilder::create(value.size());
    if (!created)
        return nullptr;
    auto builder = std::move(created).value();
    if (!builder.append(std::as_bytes(std::span(value.data(), value.size()))))
        return nullptr;
    auto sealed = std::move(builder).seal();
    return sealed ? std::move(sealed).value() : nullptr;
}

struct Fixture final {
    producer::GenerationIdentity identity;
    std::string archive_bytes;
};

const Fixture& fixture() {
    static const Fixture value = [] {
        Fixture fixture;
        fixture.identity.version_id = "fuzz-version";
        fixture.identity.rom_sha1 = "fuzz-rom";
        fixture.identity.asset_revision = "fuzz-assets";
        fixture.identity.script_api = "fuzz-script";
        fixture.identity.producer_id = "p:fuzz";
        fixture.identity.generation_id = "g:fuzz";
        storage::SnapshotCut cut;
        cut.identity = fixture.identity;
        cut.revision = 1;
        const std::string path = "data/generated/fuzz.bin";
        if (auto packed = storage::StoredBlob::pack(buffer_from("fuzz"))) {
            cut.entries.push_back(storage::StoreEntry{path, std::move(packed).value()});
            cut.facts.push_back(
                storage::ArtifactFact{producer::JobRef{"fixture.fuzz", ""}, {}, {path}, {}});
            storage::SnapshotCursor cursor(std::move(cut));
            std::string bytes;
            for (;;) {
                auto next = cursor.next(37);
                if (!next || next.value().bytes.empty() && !next.value().end)
                    break;
                const auto chunk = next.value().bytes;
                bytes.append(reinterpret_cast<const char*>(chunk.data()), chunk.size());
                if (next.value().end)
                    break;
            }
            fixture.archive_bytes = std::move(bytes);
        }
        return fixture;
    }();
    return value;
}

} // namespace

extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t* data, std::size_t size) {
    if (size > (std::size_t{1} << 20)) {
        return 0;
    }
    const auto input = std::span<const std::byte>(reinterpret_cast<const std::byte*>(data), size);
    static_cast<void>(storage::snapshot_detail::decode_operation_result(input));
    static_cast<void>(
        producer::decode_selector(std::string_view(reinterpret_cast<const char*>(data), size)));
    const Fixture& valid = fixture();
    if (!valid.archive_bytes.empty()) {
        if (auto direct = buffer_from(std::string_view(reinterpret_cast<const char*>(data), size));
            direct != nullptr && direct->size() > 0) {
            static_cast<void>(storage::hydrate_candidate(std::move(direct), valid.identity));
        }
        std::string mutated = valid.archive_bytes;
        const std::size_t overlay = std::min(size, mutated.size());
        for (std::size_t index = 0; index < overlay; ++index)
            mutated[index] =
                static_cast<char>(static_cast<unsigned char>(mutated[index]) ^ data[index]);
        if (auto archive = buffer_from(mutated); archive != nullptr) {
            static_cast<void>(storage::hydrate_candidate(std::move(archive), valid.identity));
        }
    }
    return 0;
}
