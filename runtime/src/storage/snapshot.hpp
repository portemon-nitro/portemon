// Immutable cuts and bounded streaming of a generation snapshot.
//
// The archive carries a small binary index (cache-index.bin), one
// member holding every job result as its own packed block
// (results.bin), then the asset file members. Results stay packed
// until a fact decodes its block on first use.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/storage/snapshot_graph.hpp"
#include "runtime/src/storage/store.hpp"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace portemon::runtime::storage {

struct SnapshotCut final {
    producer::GenerationIdentity identity;
    std::uint64_t revision = 0;
    std::shared_ptr<const GenerationStore::State> store_owner;
    std::vector<StoreEntry> entries;
    std::vector<ArtifactFact> facts;
    std::vector<std::shared_ptr<const ArtifactFact>> fact_owners;
    struct Scopes final {
        std::vector<std::pair<std::string, std::vector<producer::JobRef>>> milestones;
        std::vector<producer::JobRef> complete;
    };
    std::optional<Scopes> scopes;
    // Present exactly when `scopes` is: the graph the scopes were sealed over.
    std::shared_ptr<const SnapshotGraph> graph;
    std::optional<std::string> first_play_scope;
};

class SnapshotCursor final : public producer::ByteStream {
  public:
    // Builds a cursor without throwing: preparation failures
    // (accounting overflow, inconsistent cut) return as Errors.
    [[nodiscard]] static Result<std::shared_ptr<SnapshotCursor>>
    create(SnapshotCut cut, const std::shared_ptr<ByteAccounting>& accounting = {});
    explicit SnapshotCursor(SnapshotCut cut, std::shared_ptr<ByteAccounting> accounting = {});
    SnapshotCursor(const SnapshotCursor&) = delete;
    SnapshotCursor& operator=(const SnapshotCursor&) = delete;
    SnapshotCursor(SnapshotCursor&&) = delete;
    SnapshotCursor& operator=(SnapshotCursor&&) = delete;
    ~SnapshotCursor() override;
    [[nodiscard]] Result<producer::StreamChunk> next(std::size_t maximum_bytes) override;

  private:
    enum class Stage : std::uint8_t {
        index_header,
        index_body,
        results_header,
        results_body,
        entry_header,
        entry_body,
        central_directory,
        end_record,
        done
    };
    [[nodiscard]] Result<producer::StreamChunk> owned_chunk(std::vector<std::byte> bytes,
                                                            std::size_t maximum_bytes);
    // One streaming stage: a nullopt chunk means the stage produced no
    // bytes and `next` should advance to the following stage.
    [[nodiscard]] Result<std::optional<producer::StreamChunk>>
    header_stage(std::size_t maximum_bytes);
    [[nodiscard]] Result<std::optional<producer::StreamChunk>>
    index_body_stage(std::size_t maximum_bytes);
    [[nodiscard]] Result<std::optional<producer::StreamChunk>>
    results_body_stage(std::size_t maximum_bytes);
    [[nodiscard]] Result<std::optional<producer::StreamChunk>>
    entry_body_stage(std::size_t maximum_bytes);
    [[nodiscard]] Result<std::optional<producer::StreamChunk>>
    central_directory_stage(std::size_t maximum_bytes);
    [[nodiscard]] Result<std::optional<producer::StreamChunk>>
    end_record_stage(std::size_t maximum_bytes, std::size_t members);

    SnapshotCut cut_;
    std::vector<StoreEntry> sorted_entries_;
    std::vector<std::shared_ptr<const ArtifactFact>> sorted_facts_;
    std::vector<std::byte> index_;
    ImmutableBuffer results_;
    std::vector<std::uint32_t> local_offsets_;
    std::vector<std::byte> central_directory_;
    ImmutableBuffer pending_;
    std::size_t pending_offset_ = 0;
    std::size_t central_offset_ = 0;
    std::size_t member_index_ = 0;
    std::size_t body_offset_ = 0;
    std::uint64_t archive_offset_ = 0;
    Stage stage_ = Stage::index_header;
    std::shared_ptr<ByteAccounting> accounting_;
    std::uint64_t extra_capacity_ = 0;
    [[nodiscard]] bool charge_extra(std::size_t capacity) noexcept;
    [[nodiscard]] bool charge_stream_capacity() noexcept;
};

struct HydratedCandidate final {
    GenerationStore store;
    std::uint64_t revision = 0;
    std::optional<SnapshotCut::Scopes> scopes;
    // The encoded graph record, present exactly when `scopes` is.
    std::shared_ptr<const SnapshotGraph> graph;
    std::optional<std::string> first_play_scope;
};

[[nodiscard]] Result<HydratedCandidate>
hydrate_candidate(ImmutableBuffer archive, const producer::GenerationIdentity& expected_identity,
                  const std::shared_ptr<ByteAccounting>& accounting = {});

} // namespace portemon::runtime::storage
