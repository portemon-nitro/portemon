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

void bundle_definition_snapshot_tests() {
    const std::string digest(64, 'b');
    const auto make_cut = [&digest] {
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
            producer::OperationResult{producer::BundleDefinitionResult{digest}}});
        return cut;
    };
    const auto identity = make_cut().identity;
    auto archive = archive_from(make_cut());
    PORTEMON_CHECK(archive != nullptr);
    std::string manifest;
    if (archive != nullptr)
        manifest = manifest_text(archive);
    PORTEMON_CHECK(manifest.find("\"type\":\"bundle_definition\"") != std::string::npos);
    PORTEMON_CHECK(manifest.find("\"definitionDigest\":\"" + digest + "\"") != std::string::npos);
    auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        const auto* fact = hydrated.value().store.lookup(producer::JobRef{"fixture.bundle", ""});
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            const auto* result = std::get_if<producer::BundleDefinitionResult>(&fact->result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr)
                PORTEMON_CHECK(result->definition_digest == digest);
        }
    }
    {
        std::string corrupt = manifest;
        const std::size_t offset = corrupt.find(digest);
        PORTEMON_CHECK(offset != std::string::npos);
        if (offset != std::string::npos) {
            corrupt[offset] = 'g';
            auto damaged = archive_with_manifest(corrupt);
            PORTEMON_CHECK(!storage::hydrate_candidate(std::move(damaged), identity));
        }
    }
    {
        std::string short_digest = manifest;
        const std::string field = "\"definitionDigest\":\"" + digest + "\"";
        const std::size_t offset = short_digest.find(field);
        PORTEMON_CHECK(offset != std::string::npos);
        if (offset != std::string::npos) {
            short_digest.replace(offset, field.size(),
                                 "\"definitionDigest\":\"" + std::string(63, 'b') + "\"");
            auto damaged = archive_with_manifest(short_digest);
            PORTEMON_CHECK(!storage::hydrate_candidate(std::move(damaged), identity));
        }
    }
}

void raster_result_snapshot_tests() {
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
        manifest = manifest_text(archive);
    PORTEMON_CHECK(manifest.find("\"type\":\"raster_compose\"") != std::string::npos);
    auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
    PORTEMON_CHECK(hydrated);
    if (hydrated) {
        const auto* fact = hydrated.value().store.lookup(producer::JobRef{"fixture.compose", ""});
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            const auto* result = std::get_if<producer::RasterComposeResult>(&fact->result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr)
                PORTEMON_CHECK(result->path == "assets/generated/raster/out.g4im" &&
                               result->width == 2 && result->height == 2);
        }
    }
    {
        std::string corrupt = manifest;
        const std::string field = "\"width\":2";
        const std::size_t offset = corrupt.find(field);
        PORTEMON_CHECK(offset != std::string::npos);
        if (offset != std::string::npos) {
            corrupt.replace(offset, field.size(), "\"width\":0");
            auto damaged = archive_with_manifest(corrupt);
            PORTEMON_CHECK(!storage::hydrate_candidate(std::move(damaged), identity));
        }
    }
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
    {
        auto pack_archive = archive_from(make_pack_cut());
        PORTEMON_CHECK(pack_archive != nullptr);
        std::string pack_manifest;
        if (pack_archive != nullptr)
            pack_manifest = manifest_text(pack_archive);
        PORTEMON_CHECK(pack_manifest.find("\"type\":\"raster_pack\"") != std::string::npos);
        auto pack_hydrated = storage::hydrate_candidate(std::move(pack_archive), identity);
        PORTEMON_CHECK(pack_hydrated);
        if (pack_hydrated) {
            const auto* fact =
                pack_hydrated.value().store.lookup(producer::JobRef{"fixture.pack", ""});
            PORTEMON_CHECK(fact != nullptr);
            if (fact != nullptr) {
                const auto* result = std::get_if<producer::RasterPackResult>(&fact->result);
                PORTEMON_CHECK(result != nullptr);
                if (result != nullptr)
                    PORTEMON_CHECK(result->path == "assets/generated/raster/packed.g4im" &&
                                   result->width == 3U && result->height == 4U &&
                                   result->frames.size() == 2 && result->frames[1].y == 2U);
            }
        }
    }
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
    auto metrics_archive = archive_from(make_metrics_cut());
    PORTEMON_CHECK(metrics_archive != nullptr);
    std::string metrics_manifest;
    if (metrics_archive != nullptr)
        metrics_manifest = manifest_text(metrics_archive);
    PORTEMON_CHECK(metrics_manifest.find("\"type\":\"raster_metrics\"") != std::string::npos);
    auto metrics_hydrated = storage::hydrate_candidate(std::move(metrics_archive), identity);
    PORTEMON_CHECK(metrics_hydrated);
    if (metrics_hydrated) {
        const auto* fact =
            metrics_hydrated.value().store.lookup(producer::JobRef{"fixture.metrics", ""});
        PORTEMON_CHECK(fact != nullptr);
        if (fact != nullptr) {
            const auto* result = std::get_if<producer::RasterMetricsResult>(&fact->result);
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
    {
        std::string corrupt = metrics_manifest;
        const std::string field = "\"bottomEdgeColors\"";
        const std::size_t offset = corrupt.find(field);
        PORTEMON_CHECK(offset != std::string::npos);
        if (offset != std::string::npos) {
            corrupt.replace(offset, field.size(), "\"bottomEdgeColorz\"");
            auto damaged = archive_with_manifest(corrupt);
            PORTEMON_CHECK(!storage::hydrate_candidate(std::move(damaged), identity));
        }
    }
}

void g2d_extension_result_snapshot_tests() {
    const auto identity_cut = [] {
        storage::SnapshotCut cut;
        cut.identity.version_id = "g2d-version";
        cut.identity.rom_sha1 = "g2d-rom";
        cut.identity.asset_revision = "g2d-assets";
        cut.identity.script_api = "g2d-script";
        cut.identity.producer_id = "p:g2d";
        cut.identity.generation_id = "g:g2d";
        cut.revision = 3;
        return cut;
    };
    const auto round_trip = [&](const producer::JobRef& job, const std::vector<std::string>& files,
                                producer::OperationResult result, std::string_view marker,
                                auto verify) {
        auto cut = identity_cut();
        for (const std::string& file : files)
            cut.entries.push_back(storage::StoreEntry{file, stored("pixels")});
        cut.facts.push_back(storage::ArtifactFact{job, {}, files, std::move(result)});
        const auto identity = cut.identity;
        auto archive = archive_from(cut);
        PORTEMON_CHECK(archive != nullptr);
        if (archive == nullptr)
            return;
        const std::string manifest = manifest_text(archive);
        PORTEMON_CHECK(manifest.find(marker) != std::string::npos);
        auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
        PORTEMON_CHECK(hydrated);
        if (hydrated) {
            const auto* fact = hydrated.value().store.lookup(job);
            PORTEMON_CHECK(fact != nullptr);
            if (fact != nullptr)
                verify(fact->result);
        }
    };
    round_trip(producer::JobRef{"fixture.cell", ""}, {"assets/generated/g2d/cell.g4im"},
               producer::OperationResult{
                   producer::G2dCellResult{"assets/generated/g2d/cell.g4im", 8, 8, -8, 4}},
               "\"type\":\"g2d_cell\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::G2dCellResult>(&result);
                   PORTEMON_CHECK(decoded != nullptr && decoded->width == 8 &&
                                  decoded->origin_x == -8 && decoded->origin_y == 4);
               });
    round_trip(producer::JobRef{"fixture.tiles", ""}, {"assets/generated/g2d/tiles.g4im"},
               producer::OperationResult{
                   producer::G2dTilesResult{"assets/generated/g2d/tiles.g4im", 16, 24}},
               "\"type\":\"g2d_tiles\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::G2dTilesResult>(&result);
                   PORTEMON_CHECK(decoded != nullptr && decoded->height == 24);
               });
    round_trip(producer::JobRef{"fixture.animation", ""},
               {"assets/generated/g2d/frames/0.g4im", "assets/generated/g2d/frames/1.g4im"},
               producer::OperationResult{producer::G2dAnimationResult{
                   "forward_loop",
                   1,
                   {{"assets/generated/g2d/frames/1.g4im", 1, 8, 8, -2, 0, 5, true},
                    {"assets/generated/g2d/frames/0.g4im", 0, 8, 8, 0, 0, 3, false}}}},
               "\"type\":\"g2d_animation\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::G2dAnimationResult>(&result);
                   PORTEMON_CHECK(decoded != nullptr && decoded->play_mode == "forward_loop" &&
                                  decoded->loop_start_frame_idx == 1 &&
                                  decoded->frames.size() == 2 && decoded->frames[0].frame_id == 1 &&
                                  decoded->frames[0].origin_x == -2 &&
                                  decoded->frames[0].empty_cell && !decoded->frames[1].empty_cell);
               });
    // A blank empty-cell frame (0x0, no path or hashes) is a shape
    // producer validation commits; the snapshot must round-trip it.
    round_trip(
        producer::JobRef{"fixture.animation-blank", ""}, {"assets/generated/g2d/frames/0.g4im"},
        producer::OperationResult{producer::G2dAnimationResult{
            "forward",
            0,
            {{"assets/generated/g2d/frames/0.g4im", 0, 8, 8, 0, 0, 3, false},
             {"", 1, 0, 0, 0, 0, 4, true}}}},
        "\"type\":\"g2d_animation\"", [](const producer::OperationResult& result) {
            const auto* decoded = std::get_if<producer::G2dAnimationResult>(&result);
            PORTEMON_CHECK(decoded != nullptr && decoded->frames.size() == 2 &&
                           decoded->frames[1].empty_cell && decoded->frames[1].width == 0 &&
                           decoded->frames[1].height == 0 && decoded->frames[1].path.empty() &&
                           decoded->frames[1].duration == 4 && !decoded->frames[0].empty_cell);
        });
    round_trip(producer::JobRef{"fixture.palette", ""}, {},
               producer::OperationResult{
                   producer::G2dPaletteResult{{{1, 17, 0, 0, 255, 255}, {0, 1, 255, 0, 0, 255}}}},
               "\"type\":\"g2d_palette\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::G2dPaletteResult>(&result);
                   PORTEMON_CHECK(decoded != nullptr && decoded->entries.size() == 2 &&
                                  decoded->entries[0].index == 17 && decoded->entries[0].b == 255);
               });
    round_trip(producer::JobRef{"fixture.messages", ""}, {},
               producer::OperationResult{producer::MessageEntriesResult{
                   {{0, "A", {0x41, 0xffff, 1}}, {2, "B\n", {0x42, 0xffff, 2, 0xffff, 1}}}}},
               "\"type\":\"message_entries\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::MessageEntriesResult>(&result);
                   PORTEMON_CHECK(decoded != nullptr && decoded->entries.size() == 2 &&
                                  decoded->entries[1].tokens.size() == 5);
               });
    round_trip(producer::JobRef{"fixture.animation-metadata", ""}, {},
               producer::OperationResult{producer::G2dAnimationMetadataResult{
                   {{0,
                     "forward_loop",
                     1,
                     {{0, 0, 3, -2, 3, "none", 1, 1, 0, {}},
                      {1, 1, -4, 5, 5, "translate", 1, 1, 0, {}}}}}}},
               "\"type\":\"g2d_animation_metadata\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::G2dAnimationMetadataResult>(&result);
                   PORTEMON_CHECK(decoded != nullptr && decoded->sequences.size() == 1 &&
                                  decoded->sequences[0].frames.size() == 2 &&
                                  decoded->sequences[0].frames[1].cell == 1 &&
                                  decoded->sequences[0].frames[1].translate_x == -4 &&
                                  decoded->sequences[0].frames[1].element == "translate" &&
                                  decoded->sequences[0].frames[0].scale_x == 1.0);
               });
    // Source animation frames may carry duration zero; producer
    // validation commits them, so the snapshot must round-trip them.
    round_trip(producer::JobRef{"fixture.animation-metadata-zero-duration", ""}, {},
               producer::OperationResult{producer::G2dAnimationMetadataResult{
                   {{0,
                     "forward",
                     0,
                     {{0, 0, 3, -2, 0, "none", 1, 1, 0, {}},
                      {1, 1, -4, 5, 5, "translate", 1, 1, 0, {}}}}}}},
               "\"type\":\"g2d_animation_metadata\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::G2dAnimationMetadataResult>(&result);
                   PORTEMON_CHECK(decoded != nullptr && decoded->sequences.size() == 1 &&
                                  decoded->sequences[0].frames.size() == 2 &&
                                  decoded->sequences[0].frames[0].duration == 0 &&
                                  decoded->sequences[0].frames[1].duration == 5);
               });
    round_trip(producer::JobRef{"fixture.resdat-frames", ""},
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
               "\"type\":\"g2d_resdat_frames\"", [](const producer::OperationResult& result) {
                   const auto* decoded = std::get_if<producer::ResdatFramesResult>(&result);
                   PORTEMON_CHECK(
                       decoded != nullptr && decoded->character.file_id == 8U &&
                       decoded->cell.compressed && decoded->sequences.size() == 1 &&
                       decoded->sequences[0].frames[0].path == "assets/generated/resdat/3-1.g4im" &&
                       decoded->sequences[0].frames[0].element == "translate" &&
                       decoded->sequences[0].frames[0].origin_y == 5 &&
                       decoded->first_frame_path == "assets/generated/resdat/first.g4im");
               });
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
        round_trip(producer::JobRef{"fixture.g3d-model", ""},
                   {"assets/generated/model-bank/ab.g4gx", "assets/generated/texture-bank/cd.g4tx"},
                   producer::OperationResult{std::move(model_result)}, "\"type\":\"g3d_model\"",
                   [](const producer::OperationResult& result) {
                       const auto* decoded = std::get_if<producer::G3dModelResult>(&result);
                       PORTEMON_CHECK(decoded != nullptr && decoded->geometry_paths.size() == 1 &&
                                      decoded->texture_paths.size() == 1);
                       if (decoded == nullptr)
                           return;
                       const auto* table = std::get_if<producer::LiteralValue::TableOwner>(
                           &decoded->descriptor.value);
                       PORTEMON_CHECK(table != nullptr && *table != nullptr &&
                                      (*table)->entries.size() == 2);
                   });
    }
    // Corrupt variants reject the whole candidate.
    const auto corrupt_rejected = [&](producer::JobRef job, const std::vector<std::string>& files,
                                      producer::OperationResult result, std::string_view from,
                                      std::string_view to) {
        auto cut = identity_cut();
        for (const std::string& file : files)
            cut.entries.push_back(storage::StoreEntry{file, stored("pixels")});
        cut.facts.push_back(storage::ArtifactFact{std::move(job), {}, files, std::move(result)});
        const auto identity = cut.identity;
        auto archive = archive_from(cut);
        PORTEMON_CHECK(archive != nullptr);
        if (archive == nullptr)
            return;
        std::string corrupt = manifest_text(archive);
        const std::size_t offset = corrupt.find(from);
        PORTEMON_CHECK(offset != std::string::npos);
        if (offset != std::string::npos) {
            corrupt.replace(offset, from.size(), to);
            auto damaged = archive_with_manifest(corrupt);
            PORTEMON_CHECK(!storage::hydrate_candidate(std::move(damaged), identity));
        }
    };
    corrupt_rejected(producer::JobRef{"fixture.cell", ""}, {"assets/generated/g2d/cell.g4im"},
                     producer::OperationResult{
                         producer::G2dCellResult{"assets/generated/g2d/cell.g4im", 8, 8, 0, 0}},
                     "\"width\":8", "\"width\":0");
    corrupt_rejected(
        producer::JobRef{"fixture.palette", ""}, {},
        producer::OperationResult{producer::G2dPaletteResult{{{0, 1, 255, 0, 0, 255}}}},
        "\"r\":255", "\"r\":256");
    corrupt_rejected(producer::JobRef{"fixture.messages", ""}, {},
                     producer::OperationResult{producer::MessageEntriesResult{{{0, "A", {65}}}}},
                     "\"tokens\"", "\"tokenz\"");
}

void extended_result_snapshot_tests() {
    const auto identity_cut = [] {
        storage::SnapshotCut cut;
        cut.identity.version_id = "extended-version";
        cut.identity.rom_sha1 = "extended-rom";
        cut.identity.asset_revision = "extended-assets";
        cut.identity.script_api = "extended-script";
        cut.identity.producer_id = "p:extended";
        cut.identity.generation_id = "g:extended";
        cut.revision = 5;
        return cut;
    };
    // One valid round-trip plus one unknown-tag corruption per variant;
    // the corrupt candidate must be rejected whole.
    const auto variant_round_trip = [&](const producer::JobRef& job,
                                        const std::vector<std::string>& files,
                                        producer::OperationResult result, std::string_view tag) {
        auto cut = identity_cut();
        for (const std::string& file : files)
            cut.entries.push_back(storage::StoreEntry{file, stored("bytes")});
        cut.facts.push_back(storage::ArtifactFact{job, {}, files, std::move(result)});
        const auto identity = cut.identity;
        auto archive = archive_from(cut);
        PORTEMON_CHECK(archive != nullptr);
        if (archive == nullptr)
            return;
        const std::string manifest = manifest_text(archive);
        const std::string marker = "\"type\":\"" + std::string(tag) + "\"";
        PORTEMON_CHECK(manifest.find(marker) != std::string::npos);
        auto hydrated = storage::hydrate_candidate(std::move(archive), identity);
        PORTEMON_CHECK(hydrated);
        if (hydrated)
            PORTEMON_CHECK(hydrated.value().store.lookup(job) != nullptr);
        std::string corrupt = manifest;
        const std::size_t offset = corrupt.find(marker);
        PORTEMON_CHECK(offset != std::string::npos);
        if (offset != std::string::npos) {
            corrupt.replace(offset, marker.size(), "\"type\":\"" + std::string(tag) + "_corrupt\"");
            auto damaged = archive_with_manifest(corrupt);
            PORTEMON_CHECK(!storage::hydrate_candidate(std::move(damaged), identity));
        }
    };
    const std::string sha1_a(40, 'a');
    const std::string sha1_b(40, 'b');
    variant_round_trip(
        producer::JobRef{"fixture.audio-catalog", ""}, {},
        producer::OperationResult{producer::AudioCatalogResult{"fixture-audio-catalog"}},
        "audio_catalog");
    variant_round_trip(
        producer::JobRef{"fixture.audio-summary", ""}, {},
        producer::OperationResult{producer::AudioSummaryResult{"fixture-audio-summary", {1U, 2U}}},
        "audio_summary");
    {
        producer::BattleEffectResult result;
        result.effect_key = "fixture-effect";
        result.paths = {"assets/generated/battle/effect.bin"};
        variant_round_trip(producer::JobRef{"fixture.battle-effect", ""},
                           {"assets/generated/battle/effect.bin"},
                           producer::OperationResult{std::move(result)}, "battle_effect");
    }
    {
        producer::BattleSceneResult result;
        result.scene_key = "fixture-scene";
        result.paths = {"assets/generated/battle/scene.bin"};
        variant_round_trip(producer::JobRef{"fixture.battle-scene", ""},
                           {"assets/generated/battle/scene.bin"},
                           producer::OperationResult{std::move(result)}, "battle_scene");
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
        variant_round_trip(producer::JobRef{"fixture.building-model", ""},
                           {"assets/generated/building/model.g4gx"},
                           producer::OperationResult{std::move(result)}, "building_model");
    }
    variant_round_trip(producer::JobRef{"fixture.actor-loader-visuals", ""}, {},
                       producer::OperationResult{producer::FieldActorLoaderVisualsResult{}},
                       "field_actor_loader_visuals");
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
        variant_round_trip(producer::JobRef{"fixture.actor-visuals", ""}, {},
                           producer::OperationResult{std::move(result)}, "field_actor_visuals");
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
        variant_round_trip(producer::JobRef{"fixture.field-cell", ""},
                           {"data/generated/field/cells/11/3/cell.lua",
                            "data/generated/field/cells/11/3/collision.g4collision",
                            "data/generated/field/cells/11/3/terrain.lua"},
                           producer::OperationResult{std::move(result)}, "field_cell");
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
        variant_round_trip(producer::JobRef{"fixture.field-font", ""},
                           {"assets/generated/font/atlas.g4im", "assets/generated/font/mask.g4im",
                            "assets/generated/font/focus.g4im"},
                           producer::OperationResult{std::move(result)}, "field_font");
    }
    variant_round_trip(producer::JobRef{"fixture.follower-catalog", ""}, {},
                       producer::OperationResult{producer::FollowerInteractionsCatalogResult{}},
                       "follower_interactions_catalog");
    variant_round_trip(producer::JobRef{"fixture.animation-bank", ""}, {},
                       producer::OperationResult{producer::G2dAnimationBankResult{}},
                       "g2d_animation_bank");
    {
        producer::G2dArchiveScanResult result;
        producer::G2dArchiveScanMemberResult member;
        member.id = 0U;
        member.kind = "character";
        result.members = {member};
        variant_round_trip(producer::JobRef{"fixture.archive-scan", ""}, {},
                           producer::OperationResult{std::move(result)}, "g2d_archive_scan");
    }
    variant_round_trip(producer::JobRef{"fixture.catalog-resource", ""}, {},
                       producer::OperationResult{producer::G2dCatalogResourceResult{}},
                       "g2d_catalog_resource");
    {
        producer::G2dCatalogResourcesResult result;
        producer::G2dCatalogResourceEntryResult entry;
        entry.key = "fixture";
        entry.kind = "tile";
        entry.content_identity = "fixture";
        entry.format = "fixture";
        result.resources = {entry};
        variant_round_trip(producer::JobRef{"fixture.catalog-resources", ""}, {},
                           producer::OperationResult{std::move(result)}, "g2d_catalog_resources");
    }
    {
        producer::G2dCellBankResult result;
        producer::G2dCellBankCellResult cell;
        cell.path = "assets/generated/g2d/bank-cell.g4im";
        cell.width = 8U;
        cell.height = 8U;
        result.cells = {cell};
        variant_round_trip(producer::JobRef{"fixture.cell-bank", ""},
                           {"assets/generated/g2d/bank-cell.g4im"},
                           producer::OperationResult{std::move(result)}, "g2d_cell_bank");
    }
    {
        producer::G2dScreenResult result;
        result.path = "assets/generated/g2d/screen.g4im";
        result.width = 8U;
        result.height = 8U;
        result.indices_path = "assets/generated/g2d/screen-indices.g4im";
        variant_round_trip(
            producer::JobRef{"fixture.screen", ""},
            {"assets/generated/g2d/screen.g4im", "assets/generated/g2d/screen-indices.g4im"},
            producer::OperationResult{std::move(result)}, "g2d_screen");
    }
    {
        producer::G2dScreenRendersResult result;
        producer::G2dScreenRenderResultEntry entry;
        entry.key = "fixture";
        entry.path = "assets/generated/g2d/render.g4im";
        entry.width = 8U;
        entry.height = 8U;
        result.renders = {entry};
        variant_round_trip(producer::JobRef{"fixture.screen-renders", ""},
                           {"assets/generated/g2d/render.g4im"},
                           producer::OperationResult{std::move(result)}, "g2d_screen_renders");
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
        variant_round_trip(producer::JobRef{"fixture.indexed-highlights", ""},
                           {"assets/generated/highlight.g4im"},
                           producer::OperationResult{std::move(result)}, "indexed_highlights");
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
        variant_round_trip(
            producer::JobRef{"fixture.mon-catalog", ""},
            {"data/generated/mon/catalog.complete", "data/generated/mon/catalog.lua"},
            producer::OperationResult{std::move(result)}, "mon_catalog");
    }
    {
        producer::MonFootprintAtlasResult result;
        result.path = "assets/generated/mon/footprints.g4im";
        result.width = 8U;
        result.height = 8U;
        variant_round_trip(producer::JobRef{"fixture.mon-footprints", ""},
                           {"assets/generated/mon/footprints.g4im"},
                           producer::OperationResult{std::move(result)}, "mon_footprint_atlas");
    }
    variant_round_trip(producer::JobRef{"fixture.mon-icon-visual", ""}, {},
                       producer::OperationResult{producer::MonIconVisualResult{1U, 0U, {}}},
                       "mon_icon_visual");
    {
        producer::MonIndexedPortraitResult result;
        result.frames = {std::string(6400, 'x'), std::string(6400, 'y')};
        result.palette.assign(16, producer::MonIndexedPortraitColorResult{});
        variant_round_trip(producer::JobRef{"fixture.mon-indexed-portrait", ""}, {},
                           producer::OperationResult{std::move(result)}, "mon_indexed_portrait");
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
        variant_round_trip(producer::JobRef{"fixture.mon-layout", ""}, {},
                           producer::OperationResult{std::move(result)}, "mon_layout");
    }
    variant_round_trip(
        producer::JobRef{"fixture.mon-page-pack", ""}, {},
        producer::OperationResult{producer::MonPagePackResult{0U, 256U, 128U, false, 0U}},
        "mon_page_pack");
    variant_round_trip(producer::JobRef{"fixture.mon-portrait-visual", ""}, {},
                       producer::OperationResult{producer::MonPortraitVisualResult{0U, 0U, 0U}},
                       "mon_portrait_visual");
    variant_round_trip(producer::JobRef{"fixture.overlay-words", ""}, {},
                       producer::OperationResult{producer::OverlayWordsResult{{1U, 2U, 3U}}},
                       "overlay_words");
    {
        producer::PatternModelResult result;
        result.geometry_paths = {"assets/generated/pattern/model.g4gx"};
        result.model_sha1 = sha1_a;
        result.clip_frame_count = 1U;
        variant_round_trip(producer::JobRef{"fixture.pattern-model", ""},
                           {"assets/generated/pattern/model.g4gx"},
                           producer::OperationResult{std::move(result)}, "pattern_model");
    }
    variant_round_trip(producer::JobRef{"fixture.phonebook", ""}, {},
                       producer::OperationResult{producer::PhonebookResult{}}, "phonebook_records");
    {
        producer::PictureTracksResult result;
        result.metadata_sha1 = sha1_a;
        producer::PictureTrackResultEntry track;
        track.key = "fixture";
        track.terminal = true;
        track.samples = {producer::PictureTrackSampleResult{}};
        result.tracks = {track};
        variant_round_trip(producer::JobRef{"fixture.picture-tracks", ""}, {},
                           producer::OperationResult{std::move(result)}, "picture_tracks");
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
        variant_round_trip(producer::JobRef{"fixture.pokedex", ""},
                           {"data/generated/pokedex/bounds.lua", "data/generated/pokedex/order.lua",
                            "data/generated/pokedex/text.lua"},
                           producer::OperationResult{std::move(result)}, "pokedex");
    }
    variant_round_trip(producer::JobRef{"fixture.pokemon-care", ""}, {},
                       producer::OperationResult{producer::PokemonCareCatalogResult{}},
                       "pokemon_care_catalog");
    {
        producer::ResdatValidateResult result;
        result.list_record_counts = {1U};
        result.header_record_count = 1U;
        variant_round_trip(producer::JobRef{"fixture.resdat-validate", ""}, {},
                           producer::OperationResult{std::move(result)}, "resdat_validate");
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
        variant_round_trip(producer::JobRef{"fixture.script-member", ""}, {},
                           producer::OperationResult{member_result}, "script_member");
        variant_round_trip(
            producer::JobRef{"fixture.script-summary", ""},
            {"data/generated/script/active/coverage.md", "data/generated/script/active/index.lua"},
            producer::OperationResult{
                producer::ScriptSummaryResult{std::string(key), marker, {7U}}},
            "script_summary");
        producer::SourceInventory inventory;
        inventory.script_member_ids = {7U};
        inventory.script_members = {{7U, {{0U, "vanilla.hgss.scr_seq.0007.script_000"}}}};
        inventory.script_generation_key = key;
        inventory.script_marker = marker;
        inventory.script_member_schema = "g4-script-member-v1";
        variant_round_trip(producer::JobRef{"fixture.source-inventory", ""}, {},
                           producer::OperationResult{std::move(inventory)}, "source_inventory");
    }
    {
        producer::SourceFactsResult result;
        producer::SourceFactResult fact;
        fact.role = "fixture-role";
        fact.sha1 = sha1_a;
        result.facts = {fact};
        variant_round_trip(producer::JobRef{"fixture.source-facts", ""}, {},
                           producer::OperationResult{std::move(result)}, "source_facts");
    }
    {
        producer::SplParticlesResult result;
        result.texture_paths = {"assets/generated/spl/texture.g4tx"};
        result.texture_sha1s = {sha1_a};
        variant_round_trip(producer::JobRef{"fixture.spl-particles", ""},
                           {"assets/generated/spl/texture.g4tx"},
                           producer::OperationResult{std::move(result)}, "spl_particles");
    }
}

void storage_snapshot_tests() {
    raster_result_snapshot_tests();
    g2d_extension_result_snapshot_tests();
    bundle_definition_snapshot_tests();
    extended_result_snapshot_tests();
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
            const auto* projection = std::get_if<producer::FieldCellResult>(&fact->result);
            PORTEMON_CHECK(projection != nullptr);
            PORTEMON_CHECK(projection != nullptr && *projection == field_cell);
        }
    }

    const auto make_script_snapshot = [&identity_cut](bool wrong_summary_digest) {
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
        inventory.script_member_schema = "g4-script-member-v1";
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
            wrong_summary_digest ? std::string(40, 'b') : std::string(key), marker, {7U}};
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
            const auto* result = std::get_if<producer::ScriptMemberResult>(&member_fact->result);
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
            const auto* result = std::get_if<producer::ScriptSummaryResult>(&summary_fact->result);
            PORTEMON_CHECK(result != nullptr &&
                           result->generation_key == "0123456789abcdef0123456789abcdef01234567");
        }
    }
    auto wrong_script_archive = archive_from(make_script_snapshot(true));
    PORTEMON_CHECK(wrong_script_archive != nullptr);
    auto wrong_script =
        storage::hydrate_candidate(std::move(wrong_script_archive), identity_cut.identity);
    PORTEMON_CHECK(!wrong_script);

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
                const auto* projection =
                    std::get_if<producer::AudioCatalogResult>(&catalog_fact->result);
                PORTEMON_CHECK(projection != nullptr);
                PORTEMON_CHECK(projection != nullptr && projection->marker == "catalog-marker");
            }
            const auto summary_fact = restored.value().store.lookup_owner(summary_job);
            PORTEMON_CHECK(summary_fact != nullptr);
            if (summary_fact != nullptr) {
                const auto* projection =
                    std::get_if<producer::AudioSummaryResult>(&summary_fact->result);
                PORTEMON_CHECK(projection != nullptr);
                PORTEMON_CHECK(projection != nullptr && *projection == expected);
            }
        }
    };
    check_audio_summary_round_trip("selected", {17U});
    check_audio_summary_round_trip("empty", {});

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
            {{0U, 256U, 128U, 32U, false, {{0U, 0U, false, 0U, 0U, {"icon:NONE:0"}}}, {}},
             {0U, 640U, 320U, 80U, true, {{0U, 0U, false, 0U, 0U, {"portrait:NONE:0:male"}}}, {}}},
            {"mon-cache-v5:" + std::string(40, 'a') + ":" + std::string(40, 'b')},
            {"mon-cache-v5:" + std::string(40, 'a') + ":" + std::string(40, 'b')}};
        const producer::JobRef job{"mon-layout", ""};
        const std::vector<std::string> paths{"data/generated/mon/icons.lua",
                                             "data/generated/mon/portraits.lua",
                                             "data/generated/mon/layout.complete",
                                             "data/generated/producer/mon-layout/index.lua",
                                             "data/generated/producer/mon-layout/icons/0.lua",
                                             "data/generated/producer/mon-layout/portraits/0.lua"};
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
                const auto* actual = std::get_if<producer::MonLayoutResult>(&fact->result);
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
                const auto* actual = std::get_if<producer::MonPagePackResult>(&fact->result);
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
