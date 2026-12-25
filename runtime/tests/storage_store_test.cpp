// Atomic publication, exact conflict handling, and path-index relationships.
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/allocation_failure_seam.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstddef>
#include <cstdint>
#include <new>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {
namespace {

storage::ImmutableBuffer buffer_from(std::string_view value) {
    auto created = storage::BufferBuilder::create(value.size());
    PORTEMON_CHECK(created);
    if (!created) {
        return nullptr;
    }
    auto builder = std::move(created).value();
    auto resized = builder.resize(value.size());
    PORTEMON_CHECK(resized);
    if (!resized) {
        return nullptr;
    }
    auto bytes = builder.writable_range(0, value.size());
    PORTEMON_CHECK(bytes);
    if (!bytes) {
        return nullptr;
    }
    for (std::size_t index = 0; index < value.size(); ++index) {
        bytes.value()[index] = static_cast<std::byte>(static_cast<unsigned char>(value[index]));
    }
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

storage::StoredBlob stored(std::string_view value) {
    auto buffer = buffer_from(value);
    std::uint32_t checksum = 0xFFFFFFFFU;
    for (const char character : value) {
        checksum ^= static_cast<std::uint8_t>(character);
        for (unsigned bit = 0; bit < 8; ++bit) {
            const std::uint32_t mask = 0U - (checksum & 1U);
            checksum = (checksum >> 1U) ^ (0xEDB88320U & mask);
        }
    }
    checksum = ~checksum;
    return storage::StoredBlob{std::move(buffer), static_cast<std::uint64_t>(value.size()), 0,
                               static_cast<std::uint32_t>(checksum)};
}

producer::PreparedArtifact artifact(std::string family,
                                    std::vector<producer::PreparedOutput> outputs) {
    return producer::PreparedArtifact{
        producer::JobRef{std::move(family), ""}, {}, std::move(outputs), {}};
}

producer::PreparedOutput output(std::string path, std::string_view bytes) {
    return producer::PreparedOutput{std::move(path), stored(bytes)};
}

} // namespace

void storage_store_tests() {
    storage::GenerationStore store;
    const std::string item_path = "data/generated/menu/item.bin";
    const std::string menus_path = "data/generated/menus/item.bin";
    auto first = store.commit(artifact("fixture.first", {output(item_path, "original")}));
    PORTEMON_CHECK(first);
    if (!first) {
        return;
    }
    PORTEMON_CHECK(store.revision() == 1);
    const auto* original = store.resolve_asset(item_path);
    PORTEMON_CHECK(original != nullptr);
    PORTEMON_CHECK(store.lookup(producer::JobRef{"fixture.first", ""}) != nullptr);

    const auto original_owner =
        original == nullptr ? storage::ImmutableBuffer{} : original->blob.buffer;
    auto equivalent = store.commit(artifact("fixture.equivalent", {output(item_path, "original")}));
    PORTEMON_CHECK(equivalent);
    const auto* shared = store.resolve_asset(item_path);
    PORTEMON_CHECK(shared != nullptr);
    PORTEMON_CHECK(shared != nullptr && shared->blob.buffer == original_owner);
    PORTEMON_CHECK(store.lookup(producer::JobRef{"fixture.equivalent", ""}) != nullptr);

    const std::uint64_t before_conflict = store.revision();
    auto conflicting_output = output(item_path, "different");
    conflicting_output.blob.crc32 = original == nullptr ? 0 : original->blob.crc32;
    auto conflict = store.commit(
        artifact("fixture.conflict", {output("data/generated/new.bin", "must roll back"),
                                      std::move(conflicting_output)}));
    PORTEMON_CHECK(!conflict);
    PORTEMON_CHECK(store.revision() == before_conflict);
    PORTEMON_CHECK(store.resolve_asset("data/generated/new.bin") == nullptr);
    PORTEMON_CHECK(store.lookup(producer::JobRef{"fixture.conflict", ""}) == nullptr);
    const auto* retained = store.resolve_asset(item_path);
    PORTEMON_CHECK(retained != nullptr && retained->blob.buffer == original_owner);

    auto sibling = store.commit(artifact("fixture.menus", {output(menus_path, "sibling")}));
    PORTEMON_CHECK(sibling);
    const auto expected = std::vector<std::string>{item_path};
    PORTEMON_CHECK(store.paths("data/generated/menu/") == expected);
    const auto all_generated = store.paths("data/generated/");
    PORTEMON_CHECK(all_generated.size() == 2);
    PORTEMON_CHECK(all_generated.size() == 2 && all_generated[0] == item_path);
    PORTEMON_CHECK(all_generated.size() == 2 && all_generated[1] == menus_path);

    const auto live_view = store.state_owner();
    auto after_view = store.commit(
        artifact("fixture.after_view", {output("data/generated/after-view.bin", "later")}));
    PORTEMON_CHECK(after_view);
    PORTEMON_CHECK(!live_view->entries.contains("data/generated/after-view.bin"));
    PORTEMON_CHECK(store.resolve_asset("data/generated/after-view.bin") != nullptr);

    storage::GenerationStore frozen_store;
    const std::string frozen_path = "data/generated/frozen.bin";
    const std::string later_path = "data/generated/later.bin";
    auto frozen_commit =
        frozen_store.commit(artifact("fixture.frozen", {output(frozen_path, "frozen fact")}));
    PORTEMON_CHECK(frozen_commit);
    if (!frozen_commit) {
        return;
    }
    const auto frozen_owner = frozen_store.freeze();
    auto later_commit =
        frozen_store.commit(artifact("fixture.later", {output(later_path, "later fact")}));
    PORTEMON_CHECK(later_commit);
    if (!later_commit) {
        return;
    }
    PORTEMON_CHECK(frozen_owner->entries.contains(frozen_path));
    PORTEMON_CHECK(!frozen_owner->entries.contains(later_path));
    PORTEMON_CHECK(frozen_owner->facts.contains(producer::JobRef{"fixture.frozen", ""}));
    PORTEMON_CHECK(!frozen_owner->facts.contains(producer::JobRef{"fixture.later", ""}));
    const auto live_owner = frozen_store.working_owner();
    PORTEMON_CHECK(live_owner->entries.contains(frozen_path));
    PORTEMON_CHECK(live_owner->entries.contains(later_path));
    PORTEMON_CHECK(live_owner->facts.contains(producer::JobRef{"fixture.frozen", ""}));
    PORTEMON_CHECK(live_owner->facts.contains(producer::JobRef{"fixture.later", ""}));

#ifdef PORTEMON_TEST_ALLOCATION_SEAM
    bool saw_injected_failure = false;
    bool committed = false;
    for (std::size_t allocation = 0; allocation < 64; ++allocation) {
        storage::GenerationStore candidate;
        const auto base =
            candidate.commit(artifact("fixture.base", {output("data/generated/base.bin", "base")}));
        PORTEMON_CHECK(base);
        const auto prior_revision = candidate.revision();
        auto pending = artifact("fixture.atomic", {output("data/generated/atomic.bin", "atomic")});
        AllocationFailureSeam::fail_after(allocation);
        bool commit_succeeded = false;
        try {
            commit_succeeded = candidate.commit(std::move(pending)).has_value();
        } catch (const std::bad_alloc&) {
        }
        const bool injected = AllocationFailureSeam::triggered();
        AllocationFailureSeam::disable();
        if (injected) {
            saw_injected_failure = true;
            PORTEMON_CHECK(candidate.revision() == prior_revision);
            PORTEMON_CHECK(candidate.resolve_asset("data/generated/atomic.bin") == nullptr);
            PORTEMON_CHECK(candidate.lookup(producer::JobRef{"fixture.atomic", ""}) == nullptr);
            const auto* base_entry = candidate.resolve_asset("data/generated/base.bin");
            PORTEMON_CHECK(base_entry != nullptr);
            PORTEMON_CHECK(base_entry != nullptr && base_entry->blob.buffer->size() == 4);
            PORTEMON_CHECK(base_entry != nullptr &&
                           base_entry->blob.buffer->bytes()[0] == std::byte{'b'});
            PORTEMON_CHECK(candidate.lookup(producer::JobRef{"fixture.base", ""}) != nullptr);
        }
        if (commit_succeeded) {
            committed = true;
            PORTEMON_CHECK(candidate.revision() == prior_revision + 1);
            PORTEMON_CHECK(candidate.resolve_asset("data/generated/atomic.bin") != nullptr);
            PORTEMON_CHECK(candidate.lookup(producer::JobRef{"fixture.atomic", ""}) != nullptr);
            break;
        }
        PORTEMON_CHECK(candidate.revision() == prior_revision);
        PORTEMON_CHECK(candidate.resolve_asset("data/generated/atomic.bin") == nullptr);
        PORTEMON_CHECK(candidate.lookup(producer::JobRef{"fixture.atomic", ""}) == nullptr);
    }
    PORTEMON_CHECK(saw_injected_failure);
    PORTEMON_CHECK(committed);
#endif
}

} // namespace portemon::runtime::tests
