// Captured snapshot streaming and whole-candidate rejection using synthetic bytes.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/storage/snapshot.hpp"
#include "runtime/src/storage/snapshot_graph.hpp"
#include "runtime/src/storage/snapshot_result.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>
#include <new>
#include <optional>
#include <span>
#include <stdexcept>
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

std::string index_text(const storage::ImmutableBuffer& archive) {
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

struct ZipEntry final {
    std::string name;
    std::string body;
    std::uint32_t method = 0;
    std::uint32_t logical_size = 0;
    std::optional<std::uint32_t> crc_override;
};

std::vector<ZipEntry> parse_zip_entries(const std::string& bytes) {
    const auto byte_at = [&bytes](std::size_t at) {
        return static_cast<std::size_t>(static_cast<unsigned char>(bytes[at]));
    };
    const auto read_u16 = [&byte_at](std::size_t at) {
        return static_cast<std::uint16_t>(byte_at(at) | (byte_at(at + 1) << 8U));
    };
    const auto read_u32 = [&byte_at](std::size_t at) {
        return static_cast<std::uint32_t>(byte_at(at) | (byte_at(at + 1) << 8U) |
                                          (byte_at(at + 2) << 16U) | (byte_at(at + 3) << 24U));
    };
    std::vector<ZipEntry> entries;
    std::size_t offset = 0;
    while (offset + 30 <= bytes.size() && bytes.compare(offset, 4, "PK\x03\x04", 4) == 0) {
        const std::size_t name_size = read_u16(offset + 26);
        const std::size_t extra_size = read_u16(offset + 28);
        const std::size_t packed_size = read_u32(offset + 18);
        const std::size_t body = offset + 30 + name_size + extra_size;
        PORTEMON_CHECK(body + packed_size <= bytes.size());
        if (body + packed_size > bytes.size())
            break;
        entries.push_back(ZipEntry{
            bytes.substr(offset + 30, name_size), bytes.substr(body, packed_size),
            static_cast<std::uint32_t>(read_u16(offset + 8)), read_u32(offset + 22), std::nullopt});
        offset = body + packed_size;
    }
    return entries;
}

ZipEntry& zip_entry(std::vector<ZipEntry>& entries, std::string_view name) {
    for (ZipEntry& entry : entries) {
        if (entry.name == name)
            return entry;
    }
    PORTEMON_CHECK(false);
    return entries.front();
}

void flip_text(std::string& body, std::string_view needle) {
    const std::size_t offset = body.find(needle);
    PORTEMON_CHECK(offset != std::string::npos);
    if (offset != std::string::npos)
        body[offset] = 'X';
}

void fix_index_crc(std::string& index) {
    if (index.size() < 4)
        return;
    const auto payload = std::as_bytes(std::span(index.data(), index.size() - 4));
    const std::uint32_t crc = codec::crc32(payload);
    for (std::size_t digit = 0; digit < 4; ++digit)
        index[index.size() - 4 + digit] = static_cast<char>((crc >> (digit * 8U)) & 0xffU);
}

storage::ImmutableBuffer build_archive(const std::vector<ZipEntry>& entries) {
    std::vector<std::byte> archive;
    std::vector<codec::ZipMember> members;
    std::vector<std::uint32_t> offsets;
    for (const ZipEntry& entry : entries) {
        const auto body = std::as_bytes(std::span(entry.body.data(), entry.body.size()));
        const codec::ZipMember member{entry.name, entry.logical_size,
                                      static_cast<std::uint32_t>(entry.body.size()),
                                      static_cast<std::uint16_t>(entry.method),
                                      entry.crc_override.value_or(codec::crc32(body))};
        members.push_back(member);
        offsets.push_back(static_cast<std::uint32_t>(archive.size()));
        codec::append_zip_local_header(archive, member);
        archive.insert(archive.end(), body.begin(), body.end());
    }
    const auto central_offset = static_cast<std::uint32_t>(archive.size());
    std::vector<std::byte> central;
    for (std::size_t index = 0; index < members.size(); ++index)
        codec::append_zip_central_header(central, members[index], offsets[index]);
    archive.insert(archive.end(), central.begin(), central.end());
    codec::append_zip_end_record(archive, static_cast<std::uint16_t>(members.size()),
                                 static_cast<std::uint32_t>(central.size()), central_offset);
    std::string text;
    text.reserve(archive.size());
    for (const std::byte byte : archive)
        text.push_back(static_cast<char>(std::to_integer<unsigned char>(byte)));
    return buffer_from(text);
}

// Rebuilds the whole archive from a valid one with one member mutated
// and correct ZIP CRCs, so hydration reaches the validator under test.
template <typename Mutate>
storage::ImmutableBuffer rebuilt_archive(const storage::ImmutableBuffer& source, Mutate&& mutate) {
    auto entries = parse_zip_entries(archive_string(source));
    mutate(entries);
    return build_archive(entries);
}

void expect_hydrate_error(storage::ImmutableBuffer archive,
                          const producer::GenerationIdentity& identity,
                          std::string_view context_part) {
    auto result = storage::hydrate_candidate(std::move(archive), identity);
    if (result) {
        std::cerr << "expected hydrate rejection containing: " << context_part << '\n';
        PORTEMON_CHECK(false);
        return;
    }
    const bool matches = result.error().code == ErrorCode::codec &&
                         result.error().context.find(context_part) != std::string::npos;
    if (!matches)
        std::cerr << "hydrate error: " << result.error().context
                  << " (expected substring: " << context_part << ")\n";
    PORTEMON_CHECK(matches);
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

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        requests_.push_back(Pending{token, std::move(request)});
        return Result<std::monostate>::success();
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

    storage::ImmutableBuffer archive_;
    std::vector<Pending> requests_;
};

void bundle_snapshot_tests() {
    const auto make_cut = [] {
        storage::SnapshotCut cut;
        cut.identity.version_id = "bundle-version";
        cut.identity.rom_sha1 = "bundle-rom";
        cut.identity.asset_revision = "bundle-assets";
        cut.identity.script_api = "bundle-script";
        cut.identity.producer_id = "p:bundle";
        cut.identity.generation_id = "g:bundle";
        cut.revision = 41;
        cut.entries.push_back(
            storage::StoreEntry{"data/generated/bundle/manifest.lua", stored("manifest")});
        cut.entries.push_back(
            storage::StoreEntry{"data/generated/bundle/complete", stored("complete")});
        cut.facts.push_back(storage::ArtifactFact{
            producer::JobRef{"fixture.bundle", ""},
            {},
            {"data/generated/bundle/manifest.lua", "data/generated/bundle/complete"},
            producer::OperationResult{}});
        return cut;
    };
    const auto identity = make_cut().identity;
    auto archive = archive_from(make_cut());
    PORTEMON_CHECK(archive != nullptr);
    std::string manifest;
    if (archive != nullptr)
        manifest = index_text(archive);
    PORTEMON_CHECK(manifest.rfind("PCIX", 0) == 0);
    PORTEMON_CHECK(manifest.find("fixture.bundle") != std::string::npos);
    const auto valid_archive = archive;
    auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        const auto* fact = hydrated.value().store.lookup(producer::JobRef{"fixture.bundle", ""});
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            PORTEMON_CHECK(!fact->has_metadata());
            PORTEMON_CHECK(fact->paths.size() == 2);
        }
    }
    expect_hydrate_error(rebuilt_archive(valid_archive,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             flip_text(index, "bundle-version");
                                             fix_index_crc(index);
                                         }),
                         identity, "snapshot identity does not match");
    expect_hydrate_error(rebuilt_archive(valid_archive,
                                         [](std::vector<ZipEntry>& entries) {
                                             zip_entry(entries, "cache-index.bin").body.resize(6);
                                         }),
                         identity, "snapshot index is truncated");
}

void raster_compose_snapshot_tests() {
    const auto make_compose_cut = [] {
        storage::SnapshotCut cut;
        cut.identity.version_id = "raster-version";
        cut.identity.rom_sha1 = "raster-rom";
        cut.identity.asset_revision = "raster-assets";
        cut.identity.script_api = "raster-script";
        cut.identity.producer_id = "p:raster";
        cut.identity.generation_id = "g:raster";
        cut.revision = 7;
        cut.entries.push_back(
            storage::StoreEntry{"assets/generated/raster/out.g4im", stored("pixels")});
        cut.facts.push_back(
            storage::ArtifactFact{producer::JobRef{"fixture.compose", ""},
                                  {},
                                  {"assets/generated/raster/out.g4im"},
                                  producer::OperationResult{producer::RasterComposeResult{
                                      "assets/generated/raster/out.g4im", 2, 2}}});
        return cut;
    };
    const auto identity = make_compose_cut().identity;
    auto archive = archive_from(make_compose_cut());
    PORTEMON_CHECK(archive != nullptr);
    std::string manifest;
    if (archive != nullptr)
        manifest = index_text(archive);
    PORTEMON_CHECK(manifest.rfind("PCIX", 0) == 0);
    const auto valid_archive = archive;
    auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        const auto* fact = hydrated.value().store.lookup(producer::JobRef{"fixture.compose", ""});
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            auto decoded_result = fact->result();
            PORTEMON_CHECK(decoded_result);
            const auto* result =
                decoded_result
                    ? std::get_if<producer::RasterComposeResult>(decoded_result.value().get())
                    : nullptr;
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr)
                PORTEMON_CHECK(result->path == "assets/generated/raster/out.g4im" &&
                               result->width == 2 && result->height == 2);
        }
    }
    expect_hydrate_error(rebuilt_archive(valid_archive,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             flip_text(index, "raster-version");
                                             fix_index_crc(index);
                                         }),
                         identity, "snapshot identity does not match");
}

void raster_pack_snapshot_tests() {
    const auto make_pack_cut = [] {
        storage::SnapshotCut cut;
        cut.identity.version_id = "raster-version";
        cut.identity.rom_sha1 = "raster-rom";
        cut.identity.asset_revision = "raster-assets";
        cut.identity.script_api = "raster-script";
        cut.identity.producer_id = "p:raster";
        cut.identity.generation_id = "g:raster";
        cut.revision = 7;
        cut.entries.push_back(
            storage::StoreEntry{"assets/generated/raster/packed.g4im", stored("pixels")});
        cut.facts.push_back(
            storage::ArtifactFact{producer::JobRef{"fixture.pack", ""},
                                  {},
                                  {"assets/generated/raster/packed.g4im"},
                                  producer::OperationResult{producer::RasterPackResult{
                                      "assets/generated/raster/packed.g4im",
                                      3U,
                                      4U,
                                      {producer::RasterPackFrameResult{0U, 0U, 2U, 2U},
                                       producer::RasterPackFrameResult{0U, 2U, 2U, 2U}}}}});
        return cut;
    };
    const auto identity = make_pack_cut().identity;
    {
        auto pack_archive = archive_from(make_pack_cut());
        PORTEMON_CHECK(pack_archive != nullptr);
        std::string pack_manifest;
        if (pack_archive != nullptr)
            pack_manifest = index_text(pack_archive);
        PORTEMON_CHECK(pack_manifest.rfind("PCIX", 0) == 0);
        auto pack_hydrated = storage::hydrate_candidate(std::move(pack_archive), identity);
        PORTEMON_CHECK(pack_hydrated);
        if (pack_hydrated) {
            const auto* fact =
                pack_hydrated.value().store.lookup(producer::JobRef{"fixture.pack", ""});
            PORTEMON_CHECK(fact != nullptr);
            if (fact != nullptr) {
                auto decoded_result = fact->result();
                PORTEMON_CHECK(decoded_result);
                const auto* result =
                    decoded_result
                        ? std::get_if<producer::RasterPackResult>(decoded_result.value().get())
                        : nullptr;
                PORTEMON_CHECK(result != nullptr);
                if (result != nullptr)
                    PORTEMON_CHECK(result->path == "assets/generated/raster/packed.g4im" &&
                                   result->width == 3U && result->height == 4U &&
                                   result->frames.size() == 2 && result->frames[1].y == 2U);
            }
        }
    }
}

void raster_metrics_snapshot_tests() {
    const auto make_metrics_cut = [] {
        storage::SnapshotCut cut;
        cut.identity.version_id = "raster-version";
        cut.identity.rom_sha1 = "raster-rom";
        cut.identity.asset_revision = "raster-assets";
        cut.identity.script_api = "raster-script";
        cut.identity.producer_id = "p:raster";
        cut.identity.generation_id = "g:raster";
        cut.revision = 9;
        cut.facts.push_back(
            storage::ArtifactFact{producer::JobRef{"fixture.metrics", ""},
                                  {},
                                  {},
                                  producer::OperationResult{producer::RasterMetricsResult{
                                      {{3, 2}, {3, 2}},
                                      producer::raster::Rect{0, 0, 3, 2},
                                      {{10, 20, 30}, {40, 50, 60}}}}});
        return cut;
    };
    const auto identity = make_metrics_cut().identity;
    auto metrics_archive = archive_from(make_metrics_cut());
    PORTEMON_CHECK(metrics_archive != nullptr);
    std::string metrics_manifest;
    if (metrics_archive != nullptr)
        metrics_manifest = index_text(metrics_archive);
    PORTEMON_CHECK(metrics_manifest.rfind("PCIX", 0) == 0);
    const auto valid_metrics_archive = metrics_archive;
    auto metrics_hydrated = storage::hydrate_candidate(std::move(metrics_archive), identity);
    PORTEMON_CHECK(metrics_hydrated);
    if (metrics_hydrated) {
        const auto* fact =
            metrics_hydrated.value().store.lookup(producer::JobRef{"fixture.metrics", ""});
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            auto decoded_result = fact->result();
            PORTEMON_CHECK(decoded_result);
            const auto* result =
                decoded_result
                    ? std::get_if<producer::RasterMetricsResult>(decoded_result.value().get())
                    : nullptr;
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->image_sizes.size() == 2);
                PORTEMON_CHECK(result->opaque_bounds.has_value() &&
                               result->opaque_bounds->width == 3);
                PORTEMON_CHECK(result->bottom_edge_colors.size() == 2 &&
                               result->bottom_edge_colors[1].r == 40);
            }
        }
    }
    expect_hydrate_error(rebuilt_archive(valid_metrics_archive,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             flip_text(index, "raster-rom");
                                             fix_index_crc(index);
                                         }),
                         identity, "snapshot identity does not match");
}

void raster_result_snapshot_tests() {
    raster_compose_snapshot_tests();
    raster_pack_snapshot_tests();
    raster_metrics_snapshot_tests();
}

storage::SnapshotCut g2d_identity_cut() {
    storage::SnapshotCut cut;
    cut.identity.version_id = "g2d-version";
    cut.identity.rom_sha1 = "g2d-rom";
    cut.identity.asset_revision = "g2d-assets";
    cut.identity.script_api = "g2d-script";
    cut.identity.producer_id = "p:g2d";
    cut.identity.generation_id = "g:g2d";
    cut.revision = 3;
    return cut;
}

template <typename Verify>
void g2d_round_trip(const producer::JobRef& job, const std::vector<std::string>& files,
                    const producer::OperationResult& result, Verify verify) {
    auto cut = g2d_identity_cut();
    for (const std::string& file : files)
        cut.entries.push_back(storage::StoreEntry{file, stored("pixels")});
    cut.facts.push_back(storage::ArtifactFact{job, {}, files, result});
    const auto identity = cut.identity;
    auto archive = archive_from(cut);
    PORTEMON_CHECK(archive != nullptr);
    if (archive == nullptr)
        return;
    const std::string manifest = index_text(archive);
    PORTEMON_CHECK(manifest.rfind("PCIX", 0) == 0);
    auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        const auto* fact = hydrated.value().store.lookup(job);
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            auto decoded_fact = fact->result();
            PORTEMON_CHECK(decoded_fact);
            if (decoded_fact)
                verify(*decoded_fact.value());
        }
    }
}

void g2d_extension_round_trip_tests_a() {
    g2d_round_trip(producer::JobRef{"fixture.cell", ""}, {"assets/generated/g2d/cell.g4im"},
                   producer::OperationResult{
                       producer::G2dCellResult{"assets/generated/g2d/cell.g4im", 8, 8, -8, 4}},
                   [](const producer::OperationResult& result) {
                       const auto* decoded = std::get_if<producer::G2dCellResult>(&result);
                       PORTEMON_CHECK(decoded != nullptr && decoded->width == 8 &&
                                      decoded->origin_x == -8 && decoded->origin_y == 4);
                   });
    g2d_round_trip(producer::JobRef{"fixture.tiles", ""}, {"assets/generated/g2d/tiles.g4im"},
                   producer::OperationResult{
                       producer::G2dTilesResult{"assets/generated/g2d/tiles.g4im", 16, 24}},
                   [](const producer::OperationResult& result) {
                       const auto* decoded = std::get_if<producer::G2dTilesResult>(&result);
                       PORTEMON_CHECK(decoded != nullptr && decoded->height == 24);
                   });
    g2d_round_trip(producer::JobRef{"fixture.animation", ""},
                   {"assets/generated/g2d/frames/0.g4im", "assets/generated/g2d/frames/1.g4im"},
                   producer::OperationResult{producer::G2dAnimationResult{
                       "forward_loop",
                       1,
                       {{"assets/generated/g2d/frames/1.g4im", 1, 8, 8, -2, 0, 5, true},
                        {"assets/generated/g2d/frames/0.g4im", 0, 8, 8, 0, 0, 3, false}}}},
                   [](const producer::OperationResult& result) {
                       const auto* decoded = std::get_if<producer::G2dAnimationResult>(&result);
                       PORTEMON_CHECK(
                           decoded != nullptr && decoded->play_mode == "forward_loop" &&
                           decoded->loop_start_frame_idx == 1 && decoded->frames.size() == 2 &&
                           decoded->frames[0].frame_id == 1 && decoded->frames[0].origin_x == -2 &&
                           decoded->frames[0].empty_cell && !decoded->frames[1].empty_cell);
                   });
    // A blank empty-cell frame (0x0, no path or hashes) is a shape
    // producer validation commits; the snapshot must round-trip it.
    g2d_round_trip(
        producer::JobRef{"fixture.animation-blank", ""}, {"assets/generated/g2d/frames/0.g4im"},
        producer::OperationResult{producer::G2dAnimationResult{
            "forward",
            0,
            {{"assets/generated/g2d/frames/0.g4im", 0, 8, 8, 0, 0, 3, false},
             {"", 1, 0, 0, 0, 0, 4, true}}}},
        [](const producer::OperationResult& result) {
            const auto* decoded = std::get_if<producer::G2dAnimationResult>(&result);
            PORTEMON_CHECK(decoded != nullptr && decoded->frames.size() == 2 &&
                           decoded->frames[1].empty_cell && decoded->frames[1].width == 0 &&
                           decoded->frames[1].height == 0 && decoded->frames[1].path.empty() &&
                           decoded->frames[1].duration == 4 && !decoded->frames[0].empty_cell);
        });
    g2d_round_trip(producer::JobRef{"fixture.palette", ""}, {},
                   producer::OperationResult{producer::G2dPaletteResult{
                       {{1, 17, 0, 0, 255, 255}, {0, 1, 255, 0, 0, 255}}}},
                   [](const producer::OperationResult& result) {
                       const auto* decoded = std::get_if<producer::G2dPaletteResult>(&result);
                       PORTEMON_CHECK(decoded != nullptr && decoded->entries.size() == 2 &&
                                      decoded->entries[0].index == 17 &&
                                      decoded->entries[0].b == 255);
                   });
    g2d_round_trip(producer::JobRef{"fixture.messages", ""}, {},
                   producer::OperationResult{producer::MessageEntriesResult{
                       {{0, "A", {0x41, 0xffff, 1}}, {2, "B\n", {0x42, 0xffff, 2, 0xffff, 1}}}}},
                   [](const producer::OperationResult& result) {
                       const auto* decoded = std::get_if<producer::MessageEntriesResult>(&result);
                       PORTEMON_CHECK(decoded != nullptr && decoded->entries.size() == 2 &&
                                      decoded->entries[1].tokens.size() == 5);
                   });
    g2d_round_trip(producer::JobRef{"fixture.animation-metadata", ""}, {},
                   producer::OperationResult{producer::G2dAnimationMetadataResult{
                       {{0,
                         "forward_loop",
                         1,
                         {{0, 0, 3, -2, 3, "none", 1, 1, 0, {}},
                          {1, 1, -4, 5, 5, "translate", 1, 1, 0, {}}}}}}},
                   [](const producer::OperationResult& result) {
                       const auto* decoded =
                           std::get_if<producer::G2dAnimationMetadataResult>(&result);
                       PORTEMON_CHECK(decoded != nullptr && decoded->sequences.size() == 1 &&
                                      decoded->sequences[0].frames.size() == 2 &&
                                      decoded->sequences[0].frames[1].cell == 1 &&
                                      decoded->sequences[0].frames[1].translate_x == -4 &&
                                      decoded->sequences[0].frames[1].element == "translate" &&
                                      decoded->sequences[0].frames[0].scale_x == 1.0);
                   });
    // Source animation frames may carry duration zero; producer
    // validation commits them, so the snapshot must round-trip them.
    g2d_round_trip(producer::JobRef{"fixture.animation-metadata-zero-duration", ""}, {},
                   producer::OperationResult{producer::G2dAnimationMetadataResult{
                       {{0,
                         "forward",
                         0,
                         {{0, 0, 3, -2, 0, "none", 1, 1, 0, {}},
                          {1, 1, -4, 5, 5, "translate", 1, 1, 0, {}}}}}}},
                   [](const producer::OperationResult& result) {
                       const auto* decoded =
                           std::get_if<producer::G2dAnimationMetadataResult>(&result);
                       PORTEMON_CHECK(decoded != nullptr && decoded->sequences.size() == 1 &&
                                      decoded->sequences[0].frames.size() == 2 &&
                                      decoded->sequences[0].frames[0].duration == 0 &&
                                      decoded->sequences[0].frames[1].duration == 5);
                   });
    g2d_round_trip(
        producer::JobRef{"fixture.resdat-frames", ""},
        {"assets/generated/resdat/3-1.g4im", "assets/generated/resdat/first.g4im"},
        producer::OperationResult{
            producer::ResdatFramesResult{{220, 8, false, std::string(40, 'a')},
                                         {220, 7, false, std::string(40, 'b')},
                                         {220, 9, true, std::string(40, 'c')},
                                         {220, 10, false, std::string(40, 'd')},
                                         {{3,
                                           "forward",
                                           0,
                                           {{"assets/generated/resdat/3-1.g4im", 3, 0, 0, 2,
                                             "translate", 1, 1, 0, 4, -3, 8, 8, -2, 5}}}},
                                         "assets/generated/resdat/first.g4im"}},
        [](const producer::OperationResult& result) {
            const auto* decoded = std::get_if<producer::ResdatFramesResult>(&result);
            PORTEMON_CHECK(decoded != nullptr && decoded->character.file_id == 8U &&
                           decoded->cell.compressed && decoded->sequences.size() == 1 &&
                           decoded->sequences[0].frames[0].path ==
                               "assets/generated/resdat/3-1.g4im" &&
                           decoded->sequences[0].frames[0].element == "translate" &&
                           decoded->sequences[0].frames[0].origin_y == 5 &&
                           decoded->first_frame_path == "assets/generated/resdat/first.g4im");
        });
}

void g2d_extension_round_trip_tests_b() {
    {
        auto descriptor_table = std::make_shared<producer::LiteralValue::Table>();
        descriptor_table->entries.push_back({producer::LiteralKey{std::string("key")},
                                             producer::LiteralValue{std::string("bag.male")}});
        producer::LiteralValue::Table inner;
        inner.entries.push_back(
            {producer::LiteralKey{std::int64_t{1}}, producer::LiteralValue{1.5}});
        inner.entries.push_back(
            {producer::LiteralKey{std::int64_t{2}}, producer::LiteralValue{true}});
        auto inner_owner = std::make_shared<producer::LiteralValue::Table>(std::move(inner));
        descriptor_table->entries.push_back(
            {producer::LiteralKey{std::string("nodes")},
             producer::LiteralValue{producer::LiteralValue::TableOwner(inner_owner)}});
        producer::G3dModelResult model_result;
        model_result.descriptor =
            producer::LiteralValue{producer::LiteralValue::TableOwner(descriptor_table)};
        model_result.model_sha1 = std::string(40, 'a');
        model_result.model_name = "fixture-model";
        model_result.geometry_paths = {"assets/generated/model-bank/ab.g4gx"};
        model_result.texture_paths = {"assets/generated/texture-bank/cd.g4tx"};
        g2d_round_trip(
            producer::JobRef{"fixture.g3d-model", ""},
            {"assets/generated/model-bank/ab.g4gx", "assets/generated/texture-bank/cd.g4tx"},
            producer::OperationResult{std::move(model_result)},
            [](const producer::OperationResult& result) {
                const auto* decoded = std::get_if<producer::G3dModelResult>(&result);
                PORTEMON_CHECK(decoded != nullptr && decoded->geometry_paths.size() == 1 &&
                               decoded->texture_paths.size() == 1);
                if (decoded == nullptr)
                    return;
                const auto* table =
                    std::get_if<producer::LiteralValue::TableOwner>(&decoded->descriptor.value);
                PORTEMON_CHECK(table != nullptr && *table != nullptr &&
                               (*table)->entries.size() == 2);
            });
    }
}

void g2d_extension_result_snapshot_tests() {
    g2d_extension_round_trip_tests_a();
    g2d_extension_round_trip_tests_b();
}

storage::SnapshotCut extended_identity_cut() {
    storage::SnapshotCut cut;
    cut.identity.version_id = "extended-version";
    cut.identity.rom_sha1 = "extended-rom";
    cut.identity.asset_revision = "extended-assets";
    cut.identity.script_api = "extended-script";
    cut.identity.producer_id = "p:extended";
    cut.identity.generation_id = "g:extended";
    cut.revision = 5;
    return cut;
}

void extended_variant_round_trip(const producer::JobRef& job, const std::vector<std::string>& files,
                                 const producer::OperationResult& result) {
    auto cut = extended_identity_cut();
    for (const std::string& file : files)
        cut.entries.push_back(storage::StoreEntry{file, stored("bytes")});
    const producer::OperationResult& expected = result;
    cut.facts.push_back(storage::ArtifactFact{job, {}, files, result});
    const auto identity = cut.identity;
    auto archive = archive_from(cut);
    PORTEMON_CHECK(archive != nullptr);
    if (archive == nullptr)
        return;
    const std::string manifest = index_text(archive);
    PORTEMON_CHECK(manifest.rfind("PCIX", 0) == 0);
    auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        const auto* fact = hydrated.value().store.lookup(job);
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            auto restored = fact->result();
            PORTEMON_CHECK(restored);
            if (restored)
                PORTEMON_CHECK(*restored.value() == expected);
        }
    }
}

void extended_variant_round_trip_tests_a() {
    const std::string sha1_a(40, 'a');
    const std::string sha1_b(40, 'b');
    extended_variant_round_trip(
        producer::JobRef{"fixture.audio-catalog", ""}, {},
        producer::OperationResult{producer::AudioCatalogResult{"fixture-audio-catalog"}});
    extended_variant_round_trip(
        producer::JobRef{"fixture.audio-summary", ""}, {},
        producer::OperationResult{producer::AudioSummaryResult{"fixture-audio-summary", {1U, 2U}}});
    {
        producer::BattleEffectResult result;
        result.effect_key = "fixture-effect";
        result.paths = {"assets/generated/battle/effect.bin"};
        extended_variant_round_trip(producer::JobRef{"fixture.battle-effect", ""},
                                    {"assets/generated/battle/effect.bin"},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::BattleSceneResult result;
        result.scene_key = "fixture-scene";
        result.paths = {"assets/generated/battle/scene.bin"};
        extended_variant_round_trip(producer::JobRef{"fixture.battle-scene", ""},
                                    {"assets/generated/battle/scene.bin"},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::BuildingModelResult result;
        result.texture_pack_sha1 = sha1_a;
        producer::BuildingSelectionResult selection;
        selection.model_member_id = 1U;
        selection.identity_key = "fixture-building";
        selection.model_sha1 = sha1_b;
        selection.anim_list_sha1 = sha1_b;
        selection.source_hashes = {{0U, sha1_a}, {1U, sha1_a}, {2U, sha1_a}};
        result.selections = {std::move(selection)};
        result.geometry_paths = {"assets/generated/building/model.g4gx"};
        extended_variant_round_trip(producer::JobRef{"fixture.building-model", ""},
                                    {"assets/generated/building/model.g4gx"},
                                    producer::OperationResult{std::move(result)});
    }
    extended_variant_round_trip(
        producer::JobRef{"fixture.actor-loader-visuals", ""}, {},
        producer::OperationResult{producer::FieldActorLoaderVisualsResult{}});
    {
        producer::FieldActorVisualsResult result;
        producer::FieldActorArchiveFact archive;
        archive.symbol = "fixture-symbol";
        archive.alias = "fixture-alias";
        archive.narc_id = 81U;
        archive.file_id = 210U;
        archive.path = "a/0/8/1";
        archive.sha1 = sha1_a;
        result.archive = archive;
        result.static_archive = archive;
        result.follower_params = archive;
        result.overlay_span_sha1 = sha1_a;
        result.effect_flags_sha1 = sha1_a;
        extended_variant_round_trip(producer::JobRef{"fixture.actor-visuals", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::FieldCellResult result;
        result.schema = "g4-field-cell-v5";
        result.matrix_member_id = 11;
        result.index = 3;
        result.x = 1;
        result.z = 1;
        result.map_header_id = 61;
        result.origin = {32, -1.0, 32};
        result.altitude = 0;
        result.land_data_member_id = 9;
        result.area_data_member_id = 4;
        result.collision = {32, 32, "data/generated/field/cells/11/3/collision.g4collision"};
        result.terrain = {"g4-terrain-surfaces-v1", "data/generated/field/cells/11/3/terrain.lua"};
        result.terrain_animations.texture_srt = false;
        result.calibration = {1.0, 1.0, 0.0625};
        extended_variant_round_trip(producer::JobRef{"fixture.field-cell", ""},
                                    {"data/generated/field/cells/11/3/cell.lua",
                                     "data/generated/field/cells/11/3/collision.g4collision",
                                     "data/generated/field/cells/11/3/terrain.lua"},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::FieldFontResult result;
        result.sha1 = sha1_a;
        result.focus_indicator_member_sha1 = sha1_a;
        result.palette_member_sha1 = sha1_a;
        result.archive_sha1 = sha1_a;
        result.archive_symbol = "fixture-symbol";
        result.archive_alias = "fixture-alias";
        result.archive_path = "fixture/path.narc";
        result.glyph_count = 1U;
        result.atlas_width = 1U;
        result.atlas_height = 1U;
        result.atlas_base_height = 1U;
        result.glyphs_per_row = 1U;
        result.atlas_path = "assets/generated/font/atlas.g4im";
        result.mask_atlas_path = "assets/generated/font/mask.g4im";
        result.focus_indicators_path = "assets/generated/font/focus.g4im";
        producer::FieldFontGlyphResult first;
        first.code = 1U;
        first.advance = 7U;
        producer::FieldFontGlyphResult second;
        second.code = 2U;
        result.glyphs = {first, second};
        result.palette.assign(16, producer::FieldFontPaletteResult{});
        extended_variant_round_trip(producer::JobRef{"fixture.field-font", ""},
                                    {"assets/generated/font/atlas.g4im",
                                     "assets/generated/font/mask.g4im",
                                     "assets/generated/font/focus.g4im"},
                                    producer::OperationResult{std::move(result)});
    }
}

void extended_variant_round_trip_tests_b() {
    const std::string sha1_a(40, 'a');
    extended_variant_round_trip(
        producer::JobRef{"fixture.follower-catalog", ""}, {},
        producer::OperationResult{producer::FollowerInteractionsCatalogResult{}});
    extended_variant_round_trip(producer::JobRef{"fixture.animation-bank", ""}, {},
                                producer::OperationResult{producer::G2dAnimationBankResult{}});
    {
        producer::G2dArchiveScanResult result;
        producer::G2dArchiveScanMemberResult member;
        member.id = 0U;
        member.kind = "character";
        result.members = {member};
        extended_variant_round_trip(producer::JobRef{"fixture.archive-scan", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::G2dCatalogResourcesResult result;
        producer::G2dCatalogResourceEntryResult entry;
        entry.key = "fixture";
        entry.kind = "tile";
        entry.content_identity = "fixture";
        entry.format = "fixture";
        result.resources = {entry};
        extended_variant_round_trip(producer::JobRef{"fixture.catalog-resources", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::G2dCellBankResult result;
        producer::G2dCellBankCellResult cell;
        cell.path = "assets/generated/g2d/bank-cell.g4im";
        cell.width = 8U;
        cell.height = 8U;
        result.cells = {cell};
        extended_variant_round_trip(producer::JobRef{"fixture.cell-bank", ""},
                                    {"assets/generated/g2d/bank-cell.g4im"},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::G2dScreenResult result;
        result.path = "assets/generated/g2d/screen.g4im";
        result.width = 8U;
        result.height = 8U;
        result.indices_path = "assets/generated/g2d/screen-indices.g4im";
        extended_variant_round_trip(
            producer::JobRef{"fixture.screen", ""},
            {"assets/generated/g2d/screen.g4im", "assets/generated/g2d/screen-indices.g4im"},
            producer::OperationResult{std::move(result)});
    }
    {
        producer::G2dScreenRendersResult result;
        producer::G2dScreenRenderResultEntry entry;
        entry.key = "fixture";
        entry.path = "assets/generated/g2d/render.g4im";
        entry.width = 8U;
        entry.height = 8U;
        result.renders = {entry};
        extended_variant_round_trip(producer::JobRef{"fixture.screen-renders", ""},
                                    {"assets/generated/g2d/render.g4im"},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::RasterIndexedHighlightsResult result;
        producer::RasterHighlightSetResult highlight;
        highlight.width = 8U;
        highlight.height = 8U;
        producer::RasterHighlightFrameResult frame;
        frame.path = "assets/generated/highlight.g4im";
        frame.width = 8U;
        frame.height = 8U;
        highlight.frames = {frame};
        result.highlights = {highlight};
        producer::RasterHitMaskResult mask;
        mask.width = 1U;
        mask.height = 1U;
        mask.rows = {"0"};
        result.hit_masks = {mask};
        extended_variant_round_trip(producer::JobRef{"fixture.indexed-highlights", ""},
                                    {"assets/generated/highlight.g4im"},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::MonCatalogResult result;
        result.version_id = "heartgold";
        result.language = "en";
        result.catalog_digest = sha1_a;
        producer::MonCatalogSpecies species;
        species.key = "fixture-mon";
        species.native_id = 1U;
        species.gender_ratio = 0U;
        species.form_ids = {0U};
        result.species = {species};
        extended_variant_round_trip(
            producer::JobRef{"fixture.mon-catalog", ""},
            {"data/generated/mon/catalog.complete", "data/generated/mon/catalog.lua"},
            producer::OperationResult{std::move(result)});
    }
}

void extended_variant_round_trip_tests_c() {
    const std::string sha1_a(40, 'a');
    const std::string sha1_b(40, 'b');
    {
        producer::MonFootprintAtlasResult result;
        result.path = "assets/generated/mon/footprints.g4im";
        result.width = 8U;
        result.height = 8U;
        extended_variant_round_trip(producer::JobRef{"fixture.mon-footprints", ""},
                                    {"assets/generated/mon/footprints.g4im"},
                                    producer::OperationResult{std::move(result)});
    }
    extended_variant_round_trip(
        producer::JobRef{"fixture.mon-icon-visual", ""}, {},
        producer::OperationResult{producer::MonIconVisualResult{1U, 0U, {}}});
    {
        producer::MonIndexedPortraitResult result;
        result.frames = {std::string(6400, 'x'), std::string(6400, 'y')};
        result.palette.assign(16, producer::MonIndexedPortraitColorResult{});
        extended_variant_round_trip(producer::JobRef{"fixture.mon-indexed-portrait", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::MonLayoutResult result;
        result.version_id = "heartgold";
        result.marker = "fixture-layout";
        result.icon_manifest_digest = sha1_a;
        result.portrait_manifest_digest = sha1_b;
        result.icon_page_ids = {0U};
        result.portrait_page_ids = {0U};
        producer::MonLayoutPagePlan icon_plan;
        icon_plan.page_id = 0U;
        icon_plan.width = 256U;
        icon_plan.height = 128U;
        icon_plan.cell = 32U;
        icon_plan.portraits = false;
        producer::MonLayoutPagePlan portrait_plan;
        portrait_plan.page_id = 0U;
        portrait_plan.width = 640U;
        portrait_plan.height = 320U;
        portrait_plan.cell = 32U;
        portrait_plan.portraits = true;
        result.page_plans = {icon_plan, portrait_plan};
        result.icon_page_markers = {"icon"};
        result.portrait_page_markers = {"portrait"};
        extended_variant_round_trip(producer::JobRef{"fixture.mon-layout", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    extended_variant_round_trip(
        producer::JobRef{"fixture.mon-page-pack", ""}, {},
        producer::OperationResult{producer::MonPagePackResult{0U, 256U, 128U, false, 0U}});
    extended_variant_round_trip(
        producer::JobRef{"fixture.mon-portrait-visual", ""}, {},
        producer::OperationResult{producer::MonPortraitVisualResult{0U, 0U, 0U}});
    extended_variant_round_trip(
        producer::JobRef{"fixture.overlay-words", ""}, {},
        producer::OperationResult{producer::OverlayWordsResult{{1U, 2U, 3U}}});
    {
        producer::PatternModelResult result;
        result.geometry_paths = {"assets/generated/pattern/model.g4gx"};
        result.model_sha1 = sha1_a;
        result.clip_frame_count = 1U;
        extended_variant_round_trip(producer::JobRef{"fixture.pattern-model", ""},
                                    {"assets/generated/pattern/model.g4gx"},
                                    producer::OperationResult{std::move(result)});
    }
    extended_variant_round_trip(producer::JobRef{"fixture.phonebook", ""}, {},
                                producer::OperationResult{producer::PhonebookResult{}});
    {
        producer::PictureTracksResult result;
        result.metadata_sha1 = sha1_a;
        producer::PictureTrackResultEntry track;
        track.key = "fixture";
        track.terminal = true;
        track.samples = {producer::PictureTrackSampleResult{}};
        result.tracks = {track};
        extended_variant_round_trip(producer::JobRef{"fixture.picture-tracks", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::PokedexResult result;
        result.native_language = "en";
        result.species_order = {"fixture-mon"};
        producer::PokedexRegionBoundsResult johto;
        johto.region = "johto";
        johto.width = 1U;
        johto.height = 1U;
        producer::PokedexRegionBoundsResult kanto;
        kanto.region = "kanto";
        kanto.width = 1U;
        kanto.height = 1U;
        result.region_bounds = {johto, kanto};
        extended_variant_round_trip(producer::JobRef{"fixture.pokedex", ""},
                                    {"data/generated/pokedex/bounds.lua",
                                     "data/generated/pokedex/order.lua",
                                     "data/generated/pokedex/text.lua"},
                                    producer::OperationResult{std::move(result)});
    }
}

void extended_variant_round_trip_tests_d() {
    const std::string sha1_a(40, 'a');
    extended_variant_round_trip(producer::JobRef{"fixture.pokemon-care", ""}, {},
                                producer::OperationResult{producer::PokemonCareCatalogResult{}});
    {
        producer::ResdatValidateResult result;
        result.list_record_counts = {1U};
        result.header_record_count = 1U;
        extended_variant_round_trip(producer::JobRef{"fixture.resdat-validate", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    {
        constexpr std::string_view key = "0123456789abcdef0123456789abcdef01234567";
        const std::string marker =
            "script-cache-v8:" + std::string(40, 'a') + ":" + std::string(key);
        const producer::ScriptMemberResult member_result{
            7U,
            std::string(key),
            std::string(key) + ":member:7",
            {{0U, "vanilla.hgss.scr_seq.0007.script_000"}},
            {12U},
            {{0U,
              "vanilla.hgss.scr_seq.0007.script_000",
              12U,
              1U,
              1U,
              {},
              {},
              {},
              {},
              {{2U, "ScrCmd_End", 1U, 0U}}}},
            {},
            {},
            {},
            1U,
            1U,
            {}};
        extended_variant_round_trip(producer::JobRef{"fixture.script-member", ""}, {},
                                    producer::OperationResult{member_result});
        extended_variant_round_trip(
            producer::JobRef{"fixture.script-summary", ""},
            {"data/generated/script/active/coverage.md", "data/generated/script/active/index.lua"},
            producer::OperationResult{
                producer::ScriptSummaryResult{std::string(key), marker, {7U}}});
        producer::SourceInventory inventory;
        inventory.script_member_ids = {7U};
        inventory.script_members = {{7U, {{0U, "vanilla.hgss.scr_seq.0007.script_000"}}}};
        inventory.script_generation_key = key;
        inventory.script_marker = marker;
        inventory.script_member_schema = "g4-script-member-v2";
        extended_variant_round_trip(producer::JobRef{"fixture.source-inventory", ""}, {},
                                    producer::OperationResult{std::move(inventory)});
    }
    {
        producer::SourceFactsResult result;
        producer::SourceFactResult fact;
        fact.role = "fixture-role";
        fact.sha1 = sha1_a;
        result.facts = {fact};
        extended_variant_round_trip(producer::JobRef{"fixture.source-facts", ""}, {},
                                    producer::OperationResult{std::move(result)});
    }
    {
        producer::SplParticlesResult result;
        result.texture_paths = {"assets/generated/spl/texture.g4tx"};
        result.texture_sha1s = {sha1_a};
        extended_variant_round_trip(producer::JobRef{"fixture.spl-particles", ""},
                                    {"assets/generated/spl/texture.g4tx"},
                                    producer::OperationResult{std::move(result)});
    }
}

void extended_result_snapshot_tests() {
    extended_variant_round_trip_tests_a();
    extended_variant_round_trip_tests_b();
    extended_variant_round_trip_tests_c();
    extended_variant_round_trip_tests_d();
}

} // namespace

namespace {

void snapshot_freeze_tests() {
    storage::GenerationStore store;
    auto initial =
        store.commit(artifact("fixture.before-cut", "data/generated/before.bin", "before"));
    PORTEMON_CHECK(initial);
    if (initial) {
        auto frozen = store.freeze();
        PORTEMON_CHECK(frozen->revision == store.revision());
        PORTEMON_CHECK(frozen->entries.size() == 1);
        PORTEMON_CHECK(frozen->facts.size() == 1);
        auto later =
            store.commit(artifact("fixture.after-cut", "data/generated/after.bin", "after"));
        PORTEMON_CHECK(later);
        PORTEMON_CHECK(frozen->entries.size() == 1);
        PORTEMON_CHECK(frozen->facts.size() == 1);
    }
}

void snapshot_write_tests() {
    storage::SnapshotCut cut;
    cut.revision = 17;
    cut.entries.push_back(storage::StoreEntry{"data/generated/captured.bin", stored("captured")});
    cut.facts.push_back(storage::ArtifactFact{
        producer::JobRef{"fixture.captured", ""}, {}, {"data/generated/captured.bin"}, {}});

    SnapshotHost host;
    auto cursor = std::make_shared<storage::SnapshotCursor>(std::move(cut));
    const producer::IoToken write_token = host.next_token();
    auto write =
        host.submit(write_token, producer::WriteOwned{producer::SessionEpoch{1}, "cache.zip",
                                                      cursor, std::chrono::milliseconds{0}});
    PORTEMON_CHECK(write);
    bool write_succeeded = false;
    if (write) {
        auto completions = host.drain(1);
        PORTEMON_CHECK(completions.size() == 1);
        if (!completions.empty()) {
            PORTEMON_CHECK(std::holds_alternative<producer::WriteOwnedCompletion>(completions[0]));
            const auto& completed = std::get<producer::WriteOwnedCompletion>(completions[0]);
            PORTEMON_CHECK(completed.token == write_token);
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
}

void snapshot_field_cell_tests(const storage::SnapshotCut& identity_cut) {
    storage::SnapshotCut field_cell_cut;
    field_cell_cut.identity = identity_cut.identity;
    field_cell_cut.revision = 31;
    const producer::FieldCellResult field_cell = [] {
        producer::FieldCellResult result;
        result.schema = "g4-field-cell-v5";
        result.matrix_member_id = 11;
        result.index = 3;
        result.x = 1;
        result.z = 1;
        result.map_header_id = 61;
        result.origin = {32, -1.0, 32};
        result.altitude = 0;
        result.land_data_member_id = 9;
        result.area_data_member_id = 4;
        result.collision = {32, 32, "data/generated/field/cells/11/3/collision.g4collision"};
        result.terrain = {"g4-terrain-surfaces-v1", "data/generated/field/cells/11/3/terrain.lua"};
        result.terrain_animations.texture_srt = false;
        result.calibration = {1.0, 1.0, 0.0625};
        // Every field non-default, including material colors: the
        // old JSON codec dropped colors and maps built after a
        // restart differed from cold-built maps.
        producer::FieldCellMaterial material;
        material.id = 7;
        material.name = "fixture-material";
        material.texture = std::string("data/generated/field/textures/7.g4tx");
        material.wrap = {"repeat", "mirror"};
        material.flip = {true, false};
        material.diffuse = producer::FieldCellColor{10, 20, 30, 40};
        material.colors = std::array<std::array<std::uint8_t, 3>, 4>{
            std::array<std::uint8_t, 3>{1, 2, 3}, std::array<std::uint8_t, 3>{4, 5, 6},
            std::array<std::uint8_t, 3>{7, 8, 9}, std::array<std::uint8_t, 3>{10, 11, 12}};
        material.texture_format = 5;
        material.alpha_usage = producer::FieldCellAlphaUsage{true, false, true};
        material.tex_width = 64;
        material.tex_height = 32;
        material.tex_mtx_mode = 2;
        material.srt = producer::FieldCellSrt{
            1, -2, 3, 4, producer::FieldCellSrtRotation{5, -6}, true, false, true};
        material.texture_swap = producer::FieldCellTextureSwap{
            "swap", {{std::string("frame-a"), 3U}, {std::string("frame-b"), 5U}}};
        result.materials = {std::move(material)};
        result.model_key_of = {{11U, "model-a"}, {12U, "model-b"}};
        return result;
    }();
    const producer::JobRef field_cell_job{"hgss.field_cell", "cell:11:3"};
    field_cell_cut.entries = {
        storage::StoreEntry{"data/generated/field/cells/11/3/cell.lua", stored("cell")},
        storage::StoreEntry{"data/generated/field/cells/11/3/collision.g4collision",
                            stored("collision")},
        storage::StoreEntry{"data/generated/field/cells/11/3/terrain.lua", stored("terrain")},
    };
    field_cell_cut.facts.push_back(
        storage::ArtifactFact{field_cell_job,
                              {},
                              {"data/generated/field/cells/11/3/cell.lua",
                               "data/generated/field/cells/11/3/collision.g4collision",
                               "data/generated/field/cells/11/3/terrain.lua"},
                              producer::OperationResult{field_cell}});
    auto field_cell_archive = archive_from(std::move(field_cell_cut));
    PORTEMON_CHECK(field_cell_archive != nullptr);
    auto restored_field_cell =
        storage::hydrate_candidate(std::move(field_cell_archive), identity_cut.identity);
    PORTEMON_CHECK(restored_field_cell);
    if (restored_field_cell) {
        const auto fact = restored_field_cell.value().store.lookup_owner(field_cell_job);
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            auto decoded_projection = fact->result();
            PORTEMON_CHECK(decoded_projection);
            const auto* projection =
                decoded_projection
                    ? std::get_if<producer::FieldCellResult>(decoded_projection.value().get())
                    : nullptr;
            PORTEMON_CHECK(projection != nullptr);
            PORTEMON_CHECK(projection != nullptr && *projection == field_cell);
        }
    }
}

void snapshot_script_tests(const storage::SnapshotCut& identity_cut) {
    const auto make_script_snapshot = [&identity_cut](bool mismatched_summary_digest) {
        storage::SnapshotCut script_cut;
        script_cut.identity = identity_cut.identity;
        script_cut.revision = 33;
        constexpr std::string_view key = "0123456789abcdef0123456789abcdef01234567";
        const std::string marker =
            "script-cache-v8:" + std::string(40, 'a') + ":" + std::string(key);
        producer::SourceInventory inventory;
        inventory.script_member_ids = {7U};
        inventory.script_members = {{7U, {{0U, "vanilla.hgss.scr_seq.0007.script_000"}}}};
        inventory.script_generation_key = key;
        inventory.script_marker = marker;
        inventory.script_member_schema = "g4-script-member-v2";
        const producer::JobRef source_job{"source-plan", ""};
        const producer::JobRef member_job{"script-member", "script-member:7"};
        const producer::JobRef summary_job{"script-summary", ""};
        const std::string member_path =
            "data/generated/script/generations/" + std::string(key) + "/0007.lua";
        const std::string index_path = "data/generated/script/active/index.lua";
        const std::string coverage_path = "data/generated/script/active/coverage.md";
        const producer::ScriptMemberResult member_result{
            7U,
            std::string(key),
            std::string(key) + ":member:7",
            {{0U, "vanilla.hgss.scr_seq.0007.script_000"}},
            {12U},
            {{0U,
              "vanilla.hgss.scr_seq.0007.script_000",
              12U,
              1U,
              1U,
              {},
              {},
              {},
              {},
              {{2U, "ScrCmd_End", 1U, 0U}}}},
            {},
            {},
            {},
            1U,
            1U,
            {}};
        producer::ScriptSummaryResult summary_result{
            mismatched_summary_digest ? std::string(40, 'b') : std::string(key), marker, {7U}};
        script_cut.entries = {storage::StoreEntry{member_path, stored("member")},
                              storage::StoreEntry{index_path, stored("index")},
                              storage::StoreEntry{coverage_path, stored("coverage")}};
        script_cut.facts.push_back(
            storage::ArtifactFact{source_job, {}, {}, producer::OperationResult{inventory}});
        script_cut.facts.push_back(storage::ArtifactFact{
            member_job, {source_job}, {member_path}, producer::OperationResult{member_result}});
        std::vector<producer::JobRef> summary_dependencies{source_job, member_job};
        std::sort(summary_dependencies.begin(), summary_dependencies.end());
        script_cut.facts.push_back(
            storage::ArtifactFact{summary_job,
                                  std::move(summary_dependencies),
                                  {index_path, coverage_path},
                                  producer::OperationResult{summary_result}});
        return script_cut;
    };
    auto script_archive = archive_from(make_script_snapshot(false));
    PORTEMON_CHECK(script_archive != nullptr);
    auto restored_script =
        storage::hydrate_candidate(std::move(script_archive), identity_cut.identity);
    PORTEMON_CHECK(restored_script);
    if (restored_script) {
        const auto member_fact = restored_script.value().store.lookup_owner(
            producer::JobRef{"script-member", "script-member:7"});
        PORTEMON_CHECK(member_fact != nullptr);
        if (member_fact != nullptr) {
            auto decoded_result = member_fact->result();
            PORTEMON_CHECK(decoded_result);
            const auto* result =
                decoded_result
                    ? std::get_if<producer::ScriptMemberResult>(decoded_result.value().get())
                    : nullptr;
            PORTEMON_CHECK(result != nullptr);
            PORTEMON_CHECK(result != nullptr &&
                           result->source_offsets == std::vector<std::uint32_t>{12U});
            PORTEMON_CHECK(result != nullptr && result->resource_facts.size() == 1U &&
                           result->resource_facts.front().opcodes.size() == 1U);
        }
        const auto summary_fact =
            restored_script.value().store.lookup_owner(producer::JobRef{"script-summary", ""});
        PORTEMON_CHECK(summary_fact != nullptr);
        if (summary_fact != nullptr) {
            auto decoded_result = summary_fact->result();
            PORTEMON_CHECK(decoded_result);
            const auto* result =
                decoded_result
                    ? std::get_if<producer::ScriptSummaryResult>(decoded_result.value().get())
                    : nullptr;
            PORTEMON_CHECK(result != nullptr &&
                           result->generation_key == "0123456789abcdef0123456789abcdef01234567");
        }
    }
    // Snapshot hydration is structural: it does not cross-check the
    // script summary digest against the member facts (producer
    // admission owns that), so a mismatched digest loads verbatim.
    auto mismatched_script_archive = archive_from(make_script_snapshot(true));
    PORTEMON_CHECK(mismatched_script_archive != nullptr);
    auto mismatched_script =
        storage::hydrate_candidate(std::move(mismatched_script_archive), identity_cut.identity);
    PORTEMON_CHECK(mismatched_script);
    if (mismatched_script) {
        const auto summary_fact =
            mismatched_script.value().store.lookup_owner(producer::JobRef{"script-summary", ""});
        PORTEMON_CHECK(summary_fact != nullptr);
        if (summary_fact != nullptr) {
            auto decoded_result = summary_fact->result();
            PORTEMON_CHECK(decoded_result);
            const auto* result =
                decoded_result
                    ? std::get_if<producer::ScriptSummaryResult>(decoded_result.value().get())
                    : nullptr;
            PORTEMON_CHECK(result != nullptr && result->generation_key == std::string(40, 'b'));
        }
    }
}

void snapshot_audio_summary_tests(const storage::SnapshotCut& identity_cut) {
    const auto check_audio_summary_round_trip = [&identity_cut](
                                                    std::string selector,
                                                    std::vector<std::uint32_t> bank_ids) {
        storage::SnapshotCut audio_cut;
        audio_cut.identity = identity_cut.identity;
        audio_cut.revision = 32;
        const producer::JobRef source_plan_job{"source-plan", ""};
        const producer::JobRef catalog_job{"audio-catalog", ""};
        const producer::JobRef summary_job{"fixture.audio-summary", std::move(selector)};
        producer::SourceInventory inventory;
        inventory.audio_bank_ids = bank_ids;
        for (const std::uint32_t bank_id : bank_ids)
            inventory.audio_sequences.push_back({4U, std::string("SEQ_FIXTURE"), bank_id});
        audio_cut.facts.push_back(
            storage::ArtifactFact{source_plan_job, {}, {}, producer::OperationResult{inventory}});
        audio_cut.entries.push_back(
            storage::StoreEntry{"data/generated/audio/index.lua", stored("index")});
        audio_cut.facts.push_back(storage::ArtifactFact{
            catalog_job,
            {source_plan_job},
            {"data/generated/audio/index.lua"},
            producer::OperationResult{producer::AudioCatalogResult{"catalog-marker"}}});
        std::vector<producer::JobRef> summary_dependencies{source_plan_job, catalog_job};
        if (!bank_ids.empty()) {
            const producer::JobRef bank_job{"audio-bank",
                                            "audio-bank:" + std::to_string(bank_ids.front())};
            const std::string path = "data/generated/audio/banks/" +
                                     std::string(bank_ids.front() < 10U ? "000" : "") +
                                     std::to_string(bank_ids.front()) + ".lua";
            audio_cut.entries.push_back(storage::StoreEntry{path, stored("bank")});
            audio_cut.facts.push_back(storage::ArtifactFact{
                bank_job, {source_plan_job}, {path}, producer::OperationResult{}});
            summary_dependencies.push_back(bank_job);
        }
        std::sort(summary_dependencies.begin(), summary_dependencies.end());
        auto catalog_record =
            std::find_if(audio_cut.facts.begin(), audio_cut.facts.end(),
                         [&catalog_job](const auto& fact) { return fact.job == catalog_job; });
        std::sort(catalog_record->depends.begin(), catalog_record->depends.end());
        for (auto& fact : audio_cut.facts)
            std::sort(fact.depends.begin(), fact.depends.end());
        const producer::AudioSummaryResult expected{"summary-marker", std::move(bank_ids)};
        audio_cut.facts.push_back(storage::ArtifactFact{
            summary_job, std::move(summary_dependencies), {}, producer::OperationResult{expected}});
        auto archive = archive_from(std::move(audio_cut));
        PORTEMON_CHECK(archive != nullptr);
        auto restored = storage::hydrate_candidate(std::move(archive), identity_cut.identity);
        PORTEMON_CHECK(restored);
        if (restored) {
            const auto catalog_fact = restored.value().store.lookup_owner(catalog_job);
            PORTEMON_CHECK(catalog_fact != nullptr);
            if (catalog_fact != nullptr) {
                auto decoded_projection = catalog_fact->result();
                PORTEMON_CHECK(decoded_projection);
                const auto* projection = decoded_projection
                                             ? std::get_if<producer::AudioCatalogResult>(
                                                   decoded_projection.value().get())
                                             : nullptr;
                PORTEMON_CHECK(projection != nullptr);
                PORTEMON_CHECK(projection != nullptr && projection->marker == "catalog-marker");
            }
            const auto summary_fact = restored.value().store.lookup_owner(summary_job);
            PORTEMON_CHECK(summary_fact != nullptr);
            if (summary_fact != nullptr) {
                auto decoded_projection = summary_fact->result();
                PORTEMON_CHECK(decoded_projection);
                const auto* projection = decoded_projection
                                             ? std::get_if<producer::AudioSummaryResult>(
                                                   decoded_projection.value().get())
                                             : nullptr;
                PORTEMON_CHECK(projection != nullptr);
                PORTEMON_CHECK(projection != nullptr && *projection == expected);
            }
        }
    };
    check_audio_summary_round_trip("selected", {17U});
    check_audio_summary_round_trip("empty", {});
}

void snapshot_layout_and_dependency_tests(const storage::SnapshotCut& identity_cut) {
    {
        storage::SnapshotCut layout_cut;
        layout_cut.identity = identity_cut.identity;
        layout_cut.revision = identity_cut.revision;
        const producer::MonLayoutResult expected{
            "heartgold",
            "mon-cache-v5:" + std::string(40, 'a') + ":" + std::string(40, 'b'),
            std::string(40, 'c'),
            std::string(40, 'd'),
            {0U},
            {0U},
            {{0U, 256U, 128U, 32U, false, {{0U, 0U, false, 0U, 0U, {"icon:NONE:0"}}}},
             {0U, 640U, 320U, 80U, true, {{0U, 0U, false, 0U, 0U, {"portrait:NONE:0:male"}}}}},
            {"mon-cache-v5:" + std::string(40, 'a') + ":" + std::string(40, 'b')},
            {"mon-cache-v5:" + std::string(40, 'a') + ":" + std::string(40, 'b')}};
        const producer::JobRef job{"mon-layout", ""};
        const std::vector<std::string> paths{"data/generated/mon/icons.lua",
                                             "data/generated/mon/portraits.lua",
                                             "data/generated/mon/layout.complete"};
        for (const std::string& path : paths)
            layout_cut.entries.push_back(storage::StoreEntry{path, stored(path)});
        layout_cut.facts.push_back(
            storage::ArtifactFact{job, {}, paths, producer::OperationResult{expected}});
        auto layout_archive = archive_from(std::move(layout_cut));
        PORTEMON_CHECK(layout_archive != nullptr);
        auto restored =
            storage::hydrate_candidate(std::move(layout_archive), identity_cut.identity);
        PORTEMON_CHECK(restored);
        if (restored) {
            const auto fact = restored.value().store.lookup_owner(job);
            PORTEMON_CHECK(fact != nullptr);
            if (fact != nullptr) {
                auto decoded_actual = fact->result();
                PORTEMON_CHECK(decoded_actual);
                const auto* actual =
                    decoded_actual
                        ? std::get_if<producer::MonLayoutResult>(decoded_actual.value().get())
                        : nullptr;
                PORTEMON_CHECK(actual != nullptr);
                PORTEMON_CHECK(actual != nullptr && *actual == expected);
            }
        }
    }

    {
        storage::SnapshotCut summary_cut;
        summary_cut.identity = identity_cut.identity;
        summary_cut.revision = identity_cut.revision;
        const producer::MonPagePackResult expected{0U, 256U, 128U, false, 0U};
        const producer::JobRef job{"mon-icon-page.pack", "mon-icon-page.pack:0"};
        const std::vector<std::string> paths{"assets/generated/mon/icons/0.g4im"};
        for (const std::string& path : paths)
            summary_cut.entries.push_back(storage::StoreEntry{path, stored(path)});
        summary_cut.facts.push_back(
            storage::ArtifactFact{job, {}, paths, producer::OperationResult{expected}});
        auto summary_archive = archive_from(std::move(summary_cut));
        PORTEMON_CHECK(summary_archive != nullptr);
        auto restored =
            storage::hydrate_candidate(std::move(summary_archive), identity_cut.identity);
        PORTEMON_CHECK(restored);
        if (restored) {
            const auto fact = restored.value().store.lookup_owner(job);
            PORTEMON_CHECK(fact != nullptr);
            if (fact != nullptr) {
                auto decoded_actual = fact->result();
                PORTEMON_CHECK(decoded_actual);
                const auto* actual =
                    decoded_actual
                        ? std::get_if<producer::MonPagePackResult>(decoded_actual.value().get())
                        : nullptr;
                PORTEMON_CHECK(actual != nullptr);
                PORTEMON_CHECK(actual != nullptr && *actual == expected);
            }
        }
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
}

void snapshot_zip_mutation_tests(const storage::SnapshotCut& identity_cut,
                                 const storage::ImmutableBuffer& zip_mutation_source) {
    // Damaged archives are rebuilt from the valid archive with correct
    // ZIP and index CRCs (except where the CRC itself is the damage), so
    // each rejection comes from the validator the case names.
    expect_hydrate_error(rebuilt_archive(zip_mutation_source,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             flip_text(index, "synthetic-version");
                                             fix_index_crc(index);
                                         }),
                         identity_cut.identity, "snapshot identity does not match");
    expect_hydrate_error(rebuilt_archive(zip_mutation_source,
                                         [](std::vector<ZipEntry>& entries) {
                                             zip_entry(entries, "cache-index.bin").body.resize(6);
                                         }),
                         identity_cut.identity, "snapshot index is truncated");
    expect_hydrate_error(rebuilt_archive(zip_mutation_source,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             flip_text(index, "synthetic-version");
                                         }),
                         identity_cut.identity, "snapshot index checksum is invalid");
    expect_hydrate_error(rebuilt_archive(zip_mutation_source,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             index[0] = 'X';
                                             fix_index_crc(index);
                                         }),
                         identity_cut.identity, "snapshot index magic is invalid");
    expect_hydrate_error(rebuilt_archive(zip_mutation_source,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             index[4] = static_cast<char>(3);
                                             fix_index_crc(index);
                                         }),
                         identity_cut.identity, "snapshot index format is unsupported");
    expect_hydrate_error(rebuilt_archive(zip_mutation_source,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             index.insert(index.size() - 4, 1, 'x');
                                             fix_index_crc(index);
                                         }),
                         identity_cut.identity, "snapshot index has trailing bytes");
    expect_hydrate_error(rebuilt_archive(zip_mutation_source,
                                         [](std::vector<ZipEntry>& entries) {
                                             auto& index =
                                                 zip_entry(entries, "cache-index.bin").body;
                                             index.resize(index.size() / 2);
                                             fix_index_crc(index);
                                         }),
                         identity_cut.identity, "snapshot index");
    expect_hydrate_error(
        rebuilt_archive(zip_mutation_source,
                        [](std::vector<ZipEntry>& entries) {
                            auto& results = zip_entry(entries, "results.bin");
                            const auto crc = codec::crc32(
                                std::as_bytes(std::span(results.body.data(), results.body.size())));
                            results.crc_override = crc;
                            results.body[0] = static_cast<char>(results.body[0] ^ 0xFF);
                        }),
        identity_cut.identity, "snapshot results checksum is invalid");
    expect_hydrate_error(
        rebuilt_archive(zip_mutation_source,
                        [](std::vector<ZipEntry>& entries) {
                            auto& entry = zip_entry(entries, "data/generated/round-trip.bin");
                            const auto crc = codec::crc32(
                                std::as_bytes(std::span(entry.body.data(), entry.body.size())));
                            entry.crc_override = crc;
                            entry.body[0] = static_cast<char>(entry.body[0] ^ 0xFF);
                        }),
        identity_cut.identity, "snapshot entry packed checksum is invalid");
    expect_hydrate_error(
        rebuilt_archive(zip_mutation_source,
                        [](std::vector<ZipEntry>& entries) {
                            entries.push_back(ZipEntry{"extra.bin", "extra", 0, 5, std::nullopt});
                        }),
        identity_cut.identity, "snapshot has unlisted members");
}

void snapshot_staging_tests(const storage::SnapshotCut& identity_cut) {
    auto staging_state = std::make_shared<storage::GenerationStore::State>();
    constexpr std::size_t staging_count = 128;
    constexpr std::size_t staging_path_length = static_cast<std::size_t>(16 * 1024);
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
    const std::string staging_index = index_text(archive_from(accounting_cut));
    PORTEMON_CHECK(!staging_index.empty());
    PORTEMON_CHECK(minimum_staging_bytes > 0);
    constexpr std::uint64_t maximum = std::numeric_limits<std::uint64_t>::max();
    auto accounting = std::make_shared<storage::ByteAccounting>();
    // One byte of headroom: the cursor's first charge beyond it must fail.
    const std::uint64_t seeded_bytes = maximum - 1;
    PORTEMON_CHECK(accounting->acquire(storage::ByteCategory::snapshot_extra, seeded_bytes));
    bool staging_charge_overflowed = false;
    try {
        storage::SnapshotCursor accounting_cursor(std::move(accounting_cut), accounting);
    } catch (const std::exception&) {
        staging_charge_overflowed = true;
    }
    PORTEMON_CHECK(staging_charge_overflowed);
    PORTEMON_CHECK(accounting->get(storage::ByteCategory::snapshot_extra) == seeded_bytes);
    accounting->release(storage::ByteCategory::snapshot_extra, seeded_bytes);

    {
        // Duplicate index members reject the whole candidate.
        const std::string index_body = index_text(archive_from(identity_cut));
        const auto body_bytes = std::as_bytes(std::span(index_body.data(), index_body.size()));
        const codec::ZipMember member{
            "cache-index.bin", static_cast<std::uint32_t>(index_body.size()),
            static_cast<std::uint32_t>(index_body.size()), 0, codec::crc32(body_bytes)};
        std::vector<std::byte> archive;
        codec::append_zip_local_header(archive, member);
        archive.insert(archive.end(), body_bytes.begin(), body_bytes.end());
        const auto second_offset = static_cast<std::uint32_t>(archive.size());
        codec::append_zip_local_header(archive, member);
        archive.insert(archive.end(), body_bytes.begin(), body_bytes.end());
        const auto central_offset = static_cast<std::uint32_t>(archive.size());
        std::vector<std::byte> central;
        codec::append_zip_central_header(central, member, 0);
        codec::append_zip_central_header(central, member, second_offset);
        archive.insert(archive.end(), central.begin(), central.end());
        codec::append_zip_end_record(archive, 2, static_cast<std::uint32_t>(central.size()),
                                     central_offset);
        auto created = storage::BufferBuilder::create(archive.size());
        PORTEMON_CHECK(created);
        if (created) {
            auto builder = std::move(created).value();
            PORTEMON_CHECK(builder.append(archive));
            auto sealed = std::move(builder).seal();
            PORTEMON_CHECK(sealed);
            if (sealed) {
                expect_hydrate_error(std::move(sealed).value(), identity_cut.identity,
                                     "snapshot contains duplicate members");
            }
        }
    }

    auto foreign_archive = archive_from(identity_cut);
    const std::weak_ptr<const storage::BufferAllocation> foreign_archive_owner = foreign_archive;
    producer::GenerationIdentity foreign_identity = identity_cut.identity;
    foreign_identity.generation_id = "g:foreign";
    expect_hydrate_error(std::move(foreign_archive), foreign_identity,
                         "snapshot identity does not match");
    PORTEMON_CHECK(foreign_archive_owner.expired());
}

void snapshot_damaged_archive_tests(const storage::SnapshotCut& identity_cut,
                                    const storage::ImmutableBuffer& zip_mutation_source) {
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

    {
        const std::string valid_bytes = archive_string(zip_mutation_source);
        for (std::size_t length = 0; length < valid_bytes.size(); ++length) {
            auto truncated = storage::hydrate_candidate(buffer_from(valid_bytes.substr(0, length)),
                                                        identity_cut.identity);
            PORTEMON_CHECK(!truncated);
        }
    }
}

void snapshot_corrupt_result_tests(const storage::SnapshotCut& identity_cut) {
    auto null_result_archive = archive_from(identity_cut);
    auto corrupt_result_archive =
        rebuilt_archive(null_result_archive, [](std::vector<ZipEntry>& entries) {
            auto& results = zip_entry(entries, "results.bin").body;
            PORTEMON_CHECK(!results.empty());
            if (!results.empty())
                results[0] = static_cast<char>(results[0] ^ 0xFF);
        });
    PORTEMON_CHECK(corrupt_result_archive != nullptr);
    const std::weak_ptr<const storage::BufferAllocation> corrupt_result_owner =
        corrupt_result_archive;
    expect_hydrate_error(std::move(corrupt_result_archive), identity_cut.identity,
                         "snapshot result block checksum is invalid");
    PORTEMON_CHECK(corrupt_result_owner.expired());
}

// The graph and sweep order persist next to the scopes and come back whole.
void snapshot_graph_tests(const storage::SnapshotCut& identity_cut) {
    const std::vector<std::string> names{"g.leaf", "g.bundle", "g.root"};
    std::vector<producer::Family> families;
    for (const std::string& name : names) {
        producer::Family family;
        family.name = name;
        families.push_back(std::move(family));
    }
    const producer::FamilyIndex index(families);
    const producer::JobRef leaf{"g.leaf", "a"};
    const producer::JobRef other{"g.leaf", "b"};
    const producer::JobRef bundle{"g.bundle", ""};
    const producer::JobRef root{"g.root", ""};
    producer::JobGraph graph;
    graph.add(leaf, 0, false, {});
    graph.add(other, 0, false, {});
    const std::array<producer::NodeId, 2> both{0, 1};
    graph.add(bundle, 1, true, both);
    const std::array<producer::NodeId, 2> mixed{0, 2};
    graph.add(root, 2, false, mixed);
    const std::vector<producer::NodeId> sweep_order{3, 1};

    auto cut = identity_cut;
    cut.scopes = storage::SnapshotCut::Scopes{{{"first", {leaf}}}, {other, root}};
    cut.graph =
        std::make_shared<storage::SnapshotGraph>(storage::encode_graph(graph, names, sweep_order));
    auto archive = archive_from(cut);
    PORTEMON_CHECK(archive != nullptr);
    auto hydrated = storage::hydrate_candidate(std::move(archive), cut.identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        PORTEMON_CHECK(hydrated.value().scopes.has_value() && hydrated.value().graph != nullptr);
        if (hydrated.value().graph != nullptr) {
            const std::string& bytes = hydrated.value().graph->bytes();
            auto restored = storage::decode_graph(std::as_bytes(std::span(bytes)), index);
            PORTEMON_CHECK(restored);
            if (restored) {
                const auto& back = restored.value().graph;
                PORTEMON_CHECK(back.size() == graph.size() &&
                               back.edge_count() == graph.edge_count());
                for (producer::NodeId node = 0; node < graph.size() && node < back.size(); ++node) {
                    PORTEMON_CHECK(back.ref(node) == graph.ref(node));
                    PORTEMON_CHECK(back.family(node) == graph.family(node));
                    PORTEMON_CHECK(back.finalizer(node) == graph.finalizer(node));
                    PORTEMON_CHECK(std::ranges::equal(back.depends(node), graph.depends(node)));
                }
                PORTEMON_CHECK(restored.value().sweep_order == sweep_order);
            }
        }
    }

    // A graph record with a different shape is refused whole.
    const auto expect_refused = [&](const std::string& bytes, const producer::FamilyIndex& known) {
        auto refused = storage::decode_graph(std::as_bytes(std::span(bytes)), known);
        PORTEMON_CHECK(!refused);
        if (!refused)
            PORTEMON_CHECK(refused.error().code == ErrorCode::codec);
    };
    const std::string good = storage::encode_graph(graph, names, sweep_order);
    expect_refused(good.substr(0, good.size() - 1), index);
    expect_refused(good + "x", index);
    expect_refused("", index);
    std::vector<producer::Family> fewer(families.begin(), families.begin() + 2);
    expect_refused(good, producer::FamilyIndex(fewer));
    expect_refused(storage::encode_graph(graph, names, std::vector<producer::NodeId>{1, 1}), index);
    expect_refused(storage::encode_graph(graph, names, std::vector<producer::NodeId>{4}), index);
    // A node repeated under another number is not a distinct job.
    producer::JobGraph twin;
    twin.add(leaf, 0, false, {});
    twin.add(leaf, 0, false, {});
    expect_refused(storage::encode_graph(twin, names, {}), index);

    // Scopes and graph persist together or not at all.
    auto scopes_only = identity_cut;
    scopes_only.scopes = storage::SnapshotCut::Scopes{{}, {root}};
    bool refused_cut = false;
    try {
        static_cast<void>(archive_from(scopes_only));
    } catch (const std::overflow_error&) {
        refused_cut = true;
    }
    PORTEMON_CHECK(refused_cut);
}
} // namespace

void storage_snapshot_tests() {
    raster_result_snapshot_tests();
    g2d_extension_result_snapshot_tests();
    bundle_snapshot_tests();
    extended_result_snapshot_tests();
    snapshot_freeze_tests();
    snapshot_write_tests();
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
    const std::string identity_manifest = index_text(identity_archive);
    PORTEMON_CHECK(identity_manifest.rfind("PCIX", 0) == 0);
    PORTEMON_CHECK(identity_manifest.find("synthetic-version") != std::string::npos);
    PORTEMON_CHECK(archive_string(identity_archive).find("results.bin") != std::string::npos);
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

    snapshot_field_cell_tests(identity_cut);
    snapshot_script_tests(identity_cut);
    snapshot_audio_summary_tests(identity_cut);
    snapshot_layout_and_dependency_tests(identity_cut);
    snapshot_zip_mutation_tests(identity_cut, zip_mutation_source);
    snapshot_staging_tests(identity_cut);
    snapshot_damaged_archive_tests(identity_cut, zip_mutation_source);
    snapshot_corrupt_result_tests(identity_cut);
    snapshot_graph_tests(identity_cut);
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
