// Captured snapshot streaming and whole-candidate rejection using synthetic bytes.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/storage/snapshot.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>
#include <new>
#include <span>
#include <string>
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

std::uint32_t checksum(std::span<const std::byte> bytes) {
    std::uint32_t value = 0xFFFFFFFFU;
    for (const std::byte byte : bytes) {
        value ^= std::to_integer<std::uint8_t>(byte);
        for (unsigned bit = 0; bit < 8; ++bit) {
            const std::uint32_t mask = 0U - (value & 1U);
            value = (value >> 1U) ^ (0xEDB88320U & mask);
        }
    }
    return ~value;
}

void write_u32(std::string& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index) {
        bytes[offset + index] = static_cast<char>((value >> (index * 8U)) & 0xffU);
    }
}

void write_u16(std::string& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<char>(value & 0xffU);
    bytes[offset + 1] = static_cast<char>((value >> 8U) & 0xffU);
}

std::string archive_string(const storage::ImmutableBuffer& archive) {
    if (archive == nullptr)
        return {};
    const auto* bytes = static_cast<const char*>(static_cast<const void*>(archive->bytes().data()));
    return std::string(bytes, archive->size());
}

std::string manifest_text(const storage::ImmutableBuffer& archive) {
    const std::string bytes = archive_string(archive);
    constexpr std::string_view signature{"PK\x03\x04", 4};
    if (bytes.size() < 30 || bytes.compare(0, signature.size(), signature) != 0)
        return {};
    const auto read_u16 = [&bytes](std::size_t offset) {
        return static_cast<std::uint16_t>(
            static_cast<std::uint16_t>(static_cast<unsigned char>(bytes[offset])) |
            static_cast<std::uint16_t>(static_cast<unsigned char>(bytes[offset + 1]) << 8U));
    };
    const auto read_u32 = [&bytes](std::size_t offset) {
        std::uint32_t value = 0;
        for (std::size_t index = 0; index < 4; ++index)
            value |= static_cast<std::uint32_t>(static_cast<unsigned char>(bytes[offset + index]))
                     << (index * 8U);
        return value;
    };
    const std::size_t name_size = read_u16(26);
    const std::size_t extra_size = read_u16(28);
    const std::size_t body = 30 + name_size + extra_size;
    const std::size_t body_size = read_u32(18);
    if (body > bytes.size() || body_size > bytes.size() - body)
        return {};
    return bytes.substr(body, body_size);
}

storage::ImmutableBuffer archive_with_manifest(std::string_view manifest) {
    std::vector<std::byte> archive;
    const auto manifest_bytes = std::as_bytes(std::span(manifest.data(), manifest.size()));
    const codec::ZipMember member{"cache-index.json", static_cast<std::uint32_t>(manifest.size()),
                                  static_cast<std::uint32_t>(manifest.size()), 0,
                                  codec::crc32(manifest_bytes)};
    codec::append_zip_local_header(archive, member);
    archive.insert(archive.end(), manifest_bytes.begin(), manifest_bytes.end());
    const auto central_offset = static_cast<std::uint32_t>(archive.size());
    std::vector<std::byte> central;
    codec::append_zip_central_header(central, member, 0);
    archive.insert(archive.end(), central.begin(), central.end());
    codec::append_zip_end_record(archive, 1, static_cast<std::uint32_t>(central.size()),
                                 central_offset);
    auto created = storage::BufferBuilder::create(archive.size());
    PORTEMON_CHECK(created);
    if (!created)
        return nullptr;
    auto builder = std::move(created).value();
    auto appended = builder.append(archive);
    PORTEMON_CHECK(appended);
    if (!appended)
        return nullptr;
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

storage::ImmutableBuffer archive_with_non_null_result(const storage::ImmutableBuffer& source) {
    if (source == nullptr)
        return nullptr;
    const auto* source_bytes =
        static_cast<const char*>(static_cast<const void*>(source->bytes().data()));
    std::string bytes(source_bytes, source->size());
    constexpr std::string_view marker = "\"result\":null";
    const std::size_t json_marker = bytes.find(marker);
    PORTEMON_CHECK(json_marker != std::string::npos);
    if (json_marker == std::string::npos)
        return nullptr;
    bytes.replace(json_marker + marker.size() - 4, 4, "true");

    constexpr std::string_view local_signature{"PK\x03\x04", 4};
    const std::size_t local = bytes.find(local_signature);
    PORTEMON_CHECK(local != std::string::npos);
    if (local == std::string::npos || local + 30 > bytes.size())
        return nullptr;
    const auto read_u16 = [&bytes](std::size_t offset) {
        return static_cast<std::uint16_t>(
            static_cast<std::uint16_t>(static_cast<unsigned char>(bytes[offset])) |
            static_cast<std::uint16_t>(static_cast<unsigned char>(bytes[offset + 1]) << 8U));
    };
    const auto read_u32 = [&bytes](std::size_t offset) {
        std::uint32_t value = 0;
        for (std::size_t index = 0; index < 4; ++index) {
            value |= static_cast<std::uint32_t>(static_cast<unsigned char>(bytes[offset + index]))
                     << (index * 8U);
        }
        return value;
    };
    const std::size_t name_size = read_u16(local + 26);
    const std::size_t extra_size = read_u16(local + 28);
    const std::size_t body = local + 30 + name_size + extra_size;
    const std::size_t body_size = read_u32(local + 18);
    if (body > bytes.size() || body_size > bytes.size() - body)
        return nullptr;
    const auto manifest = std::as_bytes(std::span(bytes.data() + body, body_size));
    const std::uint32_t crc = checksum(manifest);
    write_u32(bytes, local + 14, crc);

    constexpr std::string_view name = "cache-index.json";
    const std::size_t central_name = bytes.find(name, body + body_size);
    PORTEMON_CHECK(central_name != std::string::npos);
    if (central_name == std::string::npos || central_name < 46)
        return nullptr;
    const std::size_t central = central_name - 46;
    PORTEMON_CHECK(bytes.compare(central, 4, "PK\x01\x02", 4) == 0);
    if (bytes.compare(central, 4, "PK\x01\x02", 4) != 0)
        return nullptr;
    write_u32(bytes, central + 16, crc);
    return buffer_from(bytes);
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

storage::ImmutableBuffer archive_from(storage::SnapshotCut cut) {
    auto created = storage::BufferBuilder::create(0);
    PORTEMON_CHECK(created);
    if (!created) {
        return nullptr;
    }
    auto builder = std::move(created).value();
    storage::SnapshotCursor cursor(std::move(cut));
    for (;;) {
        auto next = cursor.next(37);
        PORTEMON_CHECK(next);
        if (!next) {
            return nullptr;
        }
        if (!next.value().bytes.empty()) {
            auto appended = builder.append(next.value().bytes);
            PORTEMON_CHECK(appended);
            if (!appended) {
                return nullptr;
            }
        }
        if (next.value().end) {
            break;
        }
    }
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

producer::PreparedArtifact artifact(std::string family, std::string path, std::string_view bytes) {
    producer::PreparedOutput output{std::move(path), stored(bytes)};
    return producer::PreparedArtifact{
        producer::JobRef{std::move(family), ""}, {}, {std::move(output)}, {}};
}

class SnapshotHost final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()>) override {}

    Result<producer::IoToken> submit(producer::IoRequest request) override {
        const producer::IoToken token = next_token_++;
        requests_.push_back(Pending{token, std::move(request)});
        return Result<producer::IoToken>::success(token);
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum_completions) override {
        std::vector<producer::IoCompletion> result;
        result.reserve(std::min(maximum_completions, requests_.size()));
        while (result.size() < maximum_completions && !requests_.empty()) {
            Pending pending = std::move(requests_.front());
            requests_.erase(requests_.begin());
            if (auto* write = std::get_if<producer::WriteOwned>(&pending.request);
                write != nullptr) {
                auto created = storage::BufferBuilder::create(0);
                if (!created) {
                    result.emplace_back(producer::WriteOwnedCompletion{
                        pending.token, write->owner,
                        Result<producer::ClosedStage>::failure(created.error())});
                    continue;
                }
                auto builder = std::move(created).value();
                Result<std::monostate> stream_result = Result<std::monostate>::success();
                for (;;) {
                    auto chunk = write->stream->next(31);
                    if (!chunk) {
                        stream_result = Result<std::monostate>::failure(chunk.error());
                        break;
                    }
                    auto appended = builder.append(chunk.value().bytes);
                    if (!appended) {
                        stream_result = std::move(appended);
                        break;
                    }
                    if (chunk.value().end) {
                        break;
                    }
                }
                if (!stream_result) {
                    result.emplace_back(producer::WriteOwnedCompletion{
                        pending.token, write->owner,
                        Result<producer::ClosedStage>::failure(stream_result.error())});
                    continue;
                }
                auto sealed = std::move(builder).seal();
                if (!sealed) {
                    result.emplace_back(producer::WriteOwnedCompletion{
                        pending.token, write->owner,
                        Result<producer::ClosedStage>::failure(sealed.error())});
                    continue;
                }
                archive_ = std::move(sealed).value();
                writes.push_back(write->relative_path);
                result.emplace_back(producer::WriteOwnedCompletion{
                    pending.token, write->owner,
                    Result<producer::ClosedStage>::success(producer::ClosedStage{
                        write->relative_path, static_cast<std::uint64_t>(archive_->size())})});
                continue;
            }
        }
        return result;
    }

    void cancel(producer::IoToken) override {}

    Result<std::monostate> close() override { return Result<std::monostate>::success(); }

    [[nodiscard]] const storage::ImmutableBuffer& archive() const noexcept { return archive_; }

    std::vector<std::string> writes;

  private:
    struct Pending final {
        producer::IoToken token;
        producer::IoRequest request;
    };

    producer::IoToken next_token_ = 1;
    storage::ImmutableBuffer archive_;
    std::vector<Pending> requests_;
};

} // namespace

void storage_snapshot_tests() {
    storage::GenerationStore store;
    auto initial =
        store.commit(artifact("fixture.before-cut", "data/generated/before.bin", "before"));
    PORTEMON_CHECK(initial);
    if (initial) {
        auto captured = store.capture();
        PORTEMON_CHECK(captured.revision == store.revision());
        PORTEMON_CHECK(captured.entries.size() == 1);
        PORTEMON_CHECK(captured.facts.size() == 1);
        auto later =
            store.commit(artifact("fixture.after-cut", "data/generated/after.bin", "after"));
        PORTEMON_CHECK(later);
        PORTEMON_CHECK(captured.entries.size() == 1);
        PORTEMON_CHECK(captured.facts.size() == 1);
    }

    storage::SnapshotCut cut;
    cut.revision = 17;
    cut.entries.push_back(storage::StoreEntry{"data/generated/captured.bin", stored("captured")});
    cut.facts.push_back(storage::ArtifactFact{
        producer::JobRef{"fixture.captured", ""}, {}, {"data/generated/captured.bin"}, {}});

    SnapshotHost host;
    auto cursor = std::make_shared<storage::SnapshotCursor>(std::move(cut));
    auto write = host.submit(producer::WriteOwned{producer::SessionEpoch{1}, "cache.zip", cursor,
                                                  std::chrono::milliseconds{0}});
    PORTEMON_CHECK(write);
    bool write_succeeded = false;
    if (write) {
        auto completions = host.drain(1);
        PORTEMON_CHECK(completions.size() == 1);
        if (!completions.empty()) {
            PORTEMON_CHECK(std::holds_alternative<producer::WriteOwnedCompletion>(completions[0]));
            const auto& completed = std::get<producer::WriteOwnedCompletion>(completions[0]);
            PORTEMON_CHECK(completed.token == write.value());
            PORTEMON_CHECK(completed.result);
            write_succeeded = completed.result.has_value();
        }
    }
    if (write_succeeded) {
        PORTEMON_CHECK(host.writes == std::vector<std::string>{"cache.zip"});
        PORTEMON_CHECK(host.archive() != nullptr);
        PORTEMON_CHECK(host.archive()->size() > 0);
    } else {
        PORTEMON_CHECK(host.writes.empty());
        PORTEMON_CHECK(host.archive() == nullptr);
    }

    auto malformed = buffer_from("not a ZIP archive");
    auto rejected =
        storage::hydrate_candidate(std::move(malformed), producer::GenerationIdentity{});
    PORTEMON_CHECK(!rejected);
    if (!rejected) {
        PORTEMON_CHECK(rejected.error().code != ErrorCode::terminal);
    }

    storage::SnapshotCut identity_cut;
    identity_cut.identity.version_id = "synthetic-version";
    identity_cut.identity.rom_sha1 = "synthetic-rom";
    identity_cut.identity.asset_revision = "synthetic-assets";
    identity_cut.identity.script_api = "synthetic-script";
    identity_cut.identity.producer_id = "p:synthetic";
    identity_cut.identity.generation_id = "g:synthetic";
    identity_cut.revision = 29;
    identity_cut.entries.push_back(
        storage::StoreEntry{"data/generated/round-trip.bin", stored("round-trip bytes")});
    identity_cut.facts.push_back(storage::ArtifactFact{
        producer::JobRef{"fixture.round-trip", ""}, {}, {"data/generated/round-trip.bin"}, {}});
    auto identity_archive = archive_from(identity_cut);
    PORTEMON_CHECK(identity_archive != nullptr);
    const auto zip_mutation_source = archive_from(identity_cut);
    const std::string identity_manifest = manifest_text(identity_archive);
    PORTEMON_CHECK(identity_manifest.find("\"localHeaderOffset\":") != std::string::npos);
    PORTEMON_CHECK(
        identity_manifest.find("\"compressedSha256\":\"" +
                               codec::sha256_hex(stored("round-trip bytes").buffer->bytes()) +
                               "\"") != std::string::npos);
    PORTEMON_CHECK(identity_manifest.find("\"files\":[0]") != std::string::npos);
    const std::weak_ptr<const storage::BufferAllocation> identity_archive_owner = identity_archive;
    auto hydrated = storage::hydrate_candidate(std::move(identity_archive), identity_cut.identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        PORTEMON_CHECK(hydrated.value().revision == 29);
        const auto* entry = hydrated.value().store.resolve_asset("data/generated/round-trip.bin");
        PORTEMON_CHECK(entry != nullptr);
        PORTEMON_CHECK(hydrated.value().store.lookup(producer::JobRef{"fixture.round-trip", ""}) !=
                       nullptr);
        PORTEMON_CHECK(identity_archive_owner.expired());
    }

    storage::SnapshotCut dependency_cut;
    dependency_cut.identity = identity_cut.identity;
    dependency_cut.revision = 30;
    dependency_cut.entries.push_back(storage::StoreEntry{"data/generated/a.bin", stored("a")});
    dependency_cut.entries.push_back(storage::StoreEntry{"data/generated/z.bin", stored("z")});
    dependency_cut.facts.push_back(storage::ArtifactFact{producer::JobRef{"fixture.a", ""},
                                                         {producer::JobRef{"fixture.z", ""}},
                                                         {"data/generated/a.bin"},
                                                         {}});
    dependency_cut.facts.push_back(
        storage::ArtifactFact{producer::JobRef{"fixture.z", ""}, {}, {"data/generated/z.bin"}, {}});
    auto dependency_archive = archive_from(std::move(dependency_cut));
    auto dependency_candidate =
        storage::hydrate_candidate(std::move(dependency_archive), identity_cut.identity);
    PORTEMON_CHECK(dependency_candidate);
    if (dependency_candidate) {
        PORTEMON_CHECK(dependency_candidate.value().store.lookup(
                           producer::JobRef{"fixture.a", ""}) != nullptr);
        PORTEMON_CHECK(dependency_candidate.value().store.lookup(
                           producer::JobRef{"fixture.z", ""}) != nullptr);
    }

    constexpr std::string_view empty_manifest =
        R"({"schema":"portemon-cache-zip-v3","identity":{"schema":3,"versionId":"synthetic-version","romSha1":"synthetic-rom","assetRevision":"synthetic-assets","scriptApi":"synthetic-script","producerId":"p:synthetic","generationId":"g:synthetic"},"revision":29,"entries":[],"artifacts":[],"scopes":null,"recordedFirstPlayScope":null})";
    std::string incomplete_identity(empty_manifest);
    constexpr std::string_view full_identity =
        R"({"schema":3,"versionId":"synthetic-version","romSha1":"synthetic-rom","assetRevision":"synthetic-assets","scriptApi":"synthetic-script","producerId":"p:synthetic","generationId":"g:synthetic"})";
    const std::size_t identity_offset = incomplete_identity.find(full_identity);
    PORTEMON_CHECK(identity_offset != std::string::npos);
    if (identity_offset != std::string::npos) {
        incomplete_identity.replace(identity_offset, full_identity.size(),
                                    R"({"schema":3,"generationId":"g:synthetic"})");
        auto incomplete = archive_with_manifest(incomplete_identity);
        PORTEMON_CHECK(!storage::hydrate_candidate(std::move(incomplete), identity_cut.identity));
    }
    std::string wrong_identity_types(empty_manifest);
    constexpr std::string_view version_field = "\"versionId\":\"synthetic-version\"";
    const std::size_t version_offset = wrong_identity_types.find(version_field);
    PORTEMON_CHECK(version_offset != std::string::npos);
    if (version_offset != std::string::npos) {
        wrong_identity_types.replace(version_offset, version_field.size(), "\"versionId\":1");
        auto wrong_types = archive_with_manifest(wrong_identity_types);
        PORTEMON_CHECK(!storage::hydrate_candidate(std::move(wrong_types), identity_cut.identity));
    }
    std::string inconsistent_identity(empty_manifest);
    constexpr std::string_view valid_version = "\"versionId\":\"synthetic-version\"";
    constexpr std::string_view mismatched_version = "\"versionId\":\"forged-version-12\"";
    PORTEMON_CHECK(valid_version.size() == mismatched_version.size());
    const std::size_t valid_version_offset = inconsistent_identity.find(valid_version);
    PORTEMON_CHECK(valid_version_offset != std::string::npos);
    if (valid_version_offset != std::string::npos &&
        valid_version.size() == mismatched_version.size()) {
        inconsistent_identity.replace(valid_version_offset, valid_version.size(),
                                      mismatched_version);
        auto inconsistent = archive_with_manifest(inconsistent_identity);
        PORTEMON_CHECK(!storage::hydrate_candidate(std::move(inconsistent), identity_cut.identity));
    }
    for (const std::string_view invalid_revision : {"-1", "1.5"}) {
        std::string malformed_revision(empty_manifest);
        constexpr std::string_view revision = "\"revision\":29";
        const std::size_t revision_offset = malformed_revision.find(revision);
        PORTEMON_CHECK(revision_offset != std::string::npos);
        if (revision_offset != std::string::npos) {
            malformed_revision.replace(revision_offset, revision.size(),
                                       "\"revision\":" + std::string(invalid_revision));
            auto candidate = archive_with_manifest(malformed_revision);
            PORTEMON_CHECK(
                !storage::hydrate_candidate(std::move(candidate), identity_cut.identity));
        }
    }

    auto staging_state = std::make_shared<storage::GenerationStore::State>();
    constexpr std::size_t staging_count = 128;
    constexpr std::size_t staging_path_length = 16 * 1024;
    std::uint64_t minimum_staging_bytes = 0;
    for (std::size_t index = 0; index < staging_count; ++index) {
        const std::string suffix = std::to_string(index);
        const std::string path =
            "data/generated/" + std::string(staging_path_length, 'p') + "/" + suffix + ".bin";
        const producer::JobRef job{"fixture.staging." + suffix, ""};
        staging_state->entries.emplace(path, storage::StoreEntry{path, stored("x")});
        auto fact =
            std::make_shared<storage::ArtifactFact>(storage::ArtifactFact{job, {}, {path}, {}});
        staging_state->facts.emplace(job, std::move(fact));
        minimum_staging_bytes += sizeof(storage::StoreEntry) + path.size() +
                                 sizeof(std::shared_ptr<const storage::ArtifactFact>);
    }

    storage::SnapshotCut accounting_cut;
    accounting_cut.identity.version_id = "accounting-version";
    accounting_cut.identity.rom_sha1 = "accounting-rom";
    accounting_cut.identity.asset_revision = "accounting-assets";
    accounting_cut.identity.script_api = "accounting-script";
    accounting_cut.identity.producer_id = "p:accounting";
    accounting_cut.identity.generation_id = "g:accounting";
    accounting_cut.store_owner = staging_state;
    const std::string staging_manifest = manifest_text(archive_from(accounting_cut));
    PORTEMON_CHECK(!staging_manifest.empty());
    const std::uint64_t manifest_bytes = static_cast<std::uint64_t>(staging_manifest.size());
    constexpr std::uint64_t headroom = 64 * 1024;
    const std::uint64_t maximum = std::numeric_limits<std::uint64_t>::max();
    PORTEMON_CHECK(minimum_staging_bytes > 2 * headroom);
    PORTEMON_CHECK(manifest_bytes < maximum - minimum_staging_bytes - headroom);
    const std::uint64_t remaining = manifest_bytes + headroom + minimum_staging_bytes / 2;
    auto accounting = std::make_shared<storage::ByteAccounting>();
    const std::uint64_t seeded_bytes = maximum - remaining;
    PORTEMON_CHECK(accounting->acquire(storage::ByteCategory::snapshot_extra, seeded_bytes));
    bool staging_charge_overflowed = false;
    try {
        storage::SnapshotCursor accounting_cursor(std::move(accounting_cut), accounting);
    } catch (const std::bad_alloc&) {
        staging_charge_overflowed = true;
    }
    PORTEMON_CHECK(staging_charge_overflowed);
    PORTEMON_CHECK(accounting->get(storage::ByteCategory::snapshot_extra) == seeded_bytes);
    accounting->release(storage::ByteCategory::snapshot_extra, seeded_bytes);

    const std::string duplicate_member_manifest =
        R"({"schema":"portemon-cache-zip-v3","schema":"portemon-cache-zip-v3","identity":{"schema":3,"versionId":"synthetic-version","romSha1":"synthetic-rom","assetRevision":"synthetic-assets","scriptApi":"synthetic-script","producerId":"p:synthetic","generationId":"g:synthetic"},"revision":29,"entries":[],"artifacts":[],"scopes":null,"recordedFirstPlayScope":null})";
    auto duplicate_member = archive_with_manifest(duplicate_member_manifest);
    PORTEMON_CHECK(!storage::hydrate_candidate(std::move(duplicate_member), identity_cut.identity));

    std::string deeply_nested_manifest(empty_manifest);
    const std::string_view scopes_null = "\"scopes\":null";
    const std::size_t scopes_offset = deeply_nested_manifest.find(scopes_null);
    PORTEMON_CHECK(scopes_offset != std::string::npos);
    if (scopes_offset != std::string::npos) {
        std::string deeply_nested = "\"scopes\":";
        deeply_nested.append(65, '[');
        deeply_nested += "null";
        deeply_nested.append(65, ']');
        deeply_nested_manifest.replace(scopes_offset, scopes_null.size(), deeply_nested);
        auto too_deep = archive_with_manifest(deeply_nested_manifest);
        auto too_deep_candidate =
            storage::hydrate_candidate(std::move(too_deep), identity_cut.identity);
        PORTEMON_CHECK(!too_deep_candidate);
        if (!too_deep_candidate) {
            PORTEMON_CHECK(too_deep_candidate.error().context != "snapshot scopes are invalid");
        }
    }

    auto foreign_archive = archive_from(identity_cut);
    const std::weak_ptr<const storage::BufferAllocation> foreign_archive_owner = foreign_archive;
    producer::GenerationIdentity foreign_identity = identity_cut.identity;
    foreign_identity.generation_id = "g:foreign";
    auto foreign = storage::hydrate_candidate(std::move(foreign_archive), foreign_identity);
    PORTEMON_CHECK(!foreign);
    PORTEMON_CHECK(foreign_archive_owner.expired());

    auto damaged_archive = buffer_from("PK\x03\x04 truncated synthetic candidate");
    const std::weak_ptr<const storage::BufferAllocation> damaged_archive_owner = damaged_archive;
    auto damaged = storage::hydrate_candidate(std::move(damaged_archive), identity_cut.identity);
    PORTEMON_CHECK(!damaged);
    PORTEMON_CHECK(damaged_archive_owner.expired());

    const auto rejected_zip_mutation = [&identity_cut](const storage::ImmutableBuffer& source,
                                                       auto mutate) {
        std::string bytes = archive_string(source);
        mutate(bytes);
        return !storage::hydrate_candidate(buffer_from(bytes), identity_cut.identity);
    };
    PORTEMON_CHECK(rejected_zip_mutation(zip_mutation_source,
                                         [](std::string& bytes) { bytes.push_back('x'); }));
    PORTEMON_CHECK(rejected_zip_mutation(zip_mutation_source, [](std::string& bytes) {
        const std::size_t central = bytes.find("PK\x01\x02", 0, 4);
        PORTEMON_CHECK(central != std::string::npos);
        if (central != std::string::npos) {
            const auto flags = static_cast<std::uint16_t>(
                static_cast<unsigned char>(bytes[central + 8]) |
                static_cast<std::uint16_t>(static_cast<unsigned char>(bytes[central + 9]) << 8U));
            write_u16(bytes, central + 8, static_cast<std::uint16_t>(flags | 1U));
            write_u16(bytes, 6, 1U);
        }
    }));
    PORTEMON_CHECK(rejected_zip_mutation(zip_mutation_source, [](std::string& bytes) {
        const std::size_t central = bytes.find("PK\x01\x02", 0, 4);
        PORTEMON_CHECK(central != std::string::npos);
        if (central != std::string::npos) {
            const auto flags = static_cast<std::uint16_t>(
                static_cast<unsigned char>(bytes[central + 8]) |
                static_cast<std::uint16_t>(static_cast<unsigned char>(bytes[central + 9]) << 8U));
            write_u16(bytes, central + 8, static_cast<std::uint16_t>(flags | 8U));
            write_u16(bytes, 6, 8U);
        }
    }));
    PORTEMON_CHECK(rejected_zip_mutation(zip_mutation_source, [](std::string& bytes) {
        const std::size_t end = bytes.rfind("PK\x05\x06", std::string::npos, 4);
        PORTEMON_CHECK(end != std::string::npos);
        if (end != std::string::npos)
            write_u16(bytes, end + 4, 1U);
    }));

    auto null_result_archive = archive_from(identity_cut);
    auto non_null_result_archive = archive_with_non_null_result(null_result_archive);
    PORTEMON_CHECK(non_null_result_archive != nullptr);
    const std::weak_ptr<const storage::BufferAllocation> non_null_result_owner =
        non_null_result_archive;
    auto non_null_result =
        storage::hydrate_candidate(std::move(non_null_result_archive), identity_cut.identity);
    PORTEMON_CHECK(!non_null_result);
    PORTEMON_CHECK(non_null_result_owner.expired());
}

void storage_blob_tests() {
    const std::string_view small = "stored synthetic body";
    auto small_buffer = buffer_from(small);
    auto store_blob = storage::StoredBlob::pack(small_buffer);
    PORTEMON_CHECK(store_blob);
    if (store_blob) {
        PORTEMON_CHECK(store_blob.value().method == 0);
        PORTEMON_CHECK(store_blob.value().buffer->capacity() == store_blob.value().buffer->size());
        auto borrowed = store_blob.value().materialize();
        PORTEMON_CHECK(borrowed);
        PORTEMON_CHECK(borrowed && borrowed.value() == store_blob.value().buffer);
    }

    const std::string compressible(8192, 'x');
    auto oversized = storage::BufferBuilder::create(16384);
    PORTEMON_CHECK(oversized);
    if (!oversized) {
        return;
    }
    auto builder = std::move(oversized).value();
    auto appended =
        builder.append(std::as_bytes(std::span(compressible.data(), compressible.size())));
    PORTEMON_CHECK(appended);
    auto logical = std::move(builder).seal();
    PORTEMON_CHECK(logical);
    if (!logical) {
        return;
    }
    auto packed = storage::StoredBlob::pack(logical.value());
    PORTEMON_CHECK(packed);
    if (packed) {
        PORTEMON_CHECK(packed.value().method == 8);
        PORTEMON_CHECK(packed.value().buffer->size() < logical.value()->size());
        PORTEMON_CHECK(packed.value().buffer->capacity() == packed.value().buffer->size());
        const auto retained_body = packed.value().buffer;
        auto materialized = packed.value().materialize();
        PORTEMON_CHECK(materialized);
        PORTEMON_CHECK(materialized && materialized.value() != retained_body);
        if (materialized) {
            const auto unpacked = materialized.value()->bytes();
            const auto original = logical.value()->bytes();
            PORTEMON_CHECK(unpacked.size() == original.size());
            PORTEMON_CHECK(std::equal(unpacked.begin(), unpacked.end(), original.begin()));
        }
        packed.value().buffer.reset();
        PORTEMON_CHECK(retained_body->bytes().size() > 0);
    }
}

} // namespace portemon::runtime::tests
