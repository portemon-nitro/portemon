// Immutable cuts and bounded streaming of a generation snapshot.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/storage/store.hpp"

#include <cstddef>
#include <cstdint>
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
    std::optional<std::string> first_play_scope;
};

class SnapshotCursor final : public producer::ByteStream {
  public:
    explicit SnapshotCursor(SnapshotCut cut, std::shared_ptr<ByteAccounting> accounting = {});
    SnapshotCursor(const SnapshotCursor&) = delete;
    SnapshotCursor& operator=(const SnapshotCursor&) = delete;
    SnapshotCursor(SnapshotCursor&&) = delete;
    SnapshotCursor& operator=(SnapshotCursor&&) = delete;
    ~SnapshotCursor() override;
    [[nodiscard]] Result<producer::StreamChunk> next(std::size_t maximum_bytes) override;

  private:
    enum class Stage : std::uint8_t {
        manifest_header,
        manifest_body,
        entry_header,
        entry_body,
        central_directory,
        end_record,
        done
    };
    [[nodiscard]] Result<producer::StreamChunk> owned_chunk(std::vector<std::byte> bytes,
                                                            std::size_t maximum_bytes);

    SnapshotCut cut_;
    std::string manifest_;
    std::vector<std::uint32_t> local_offsets_;
    std::vector<std::byte> central_directory_;
    ImmutableBuffer pending_;
    std::size_t pending_offset_ = 0;
    std::size_t central_offset_ = 0;
    std::size_t member_index_ = 0;
    std::size_t body_offset_ = 0;
    std::uint64_t archive_offset_ = 0;
    Stage stage_ = Stage::manifest_header;
    std::shared_ptr<ByteAccounting> accounting_;
    std::uint64_t extra_capacity_ = 0;
    std::size_t retained_capacity_ = 0;
    [[nodiscard]] bool charge_extra(std::size_t capacity) noexcept;
    [[nodiscard]] bool charge_stream_capacity() noexcept;
};

struct HydratedCandidate final {
    GenerationStore store;
    std::uint64_t revision = 0;
    std::optional<SnapshotCut::Scopes> scopes;
    std::optional<std::string> first_play_scope;
};

[[nodiscard]] Result<HydratedCandidate>
hydrate_candidate(ImmutableBuffer archive, const producer::GenerationIdentity& expected_identity,
                  const std::shared_ptr<ByteAccounting>& accounting = {});

} // namespace portemon::runtime::storage
