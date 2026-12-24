// One generation's authoritative bytes, facts, and revision.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/storage/blob.hpp"

#include <atomic>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

namespace portemon::runtime::producer {
class Session;
struct SessionTestAccess;
} // namespace portemon::runtime::producer

namespace portemon::runtime::storage {

struct SnapshotCut;
class GenerationStore;

// One job result kept as its packed block inside an owner buffer
// (a share of results.bin for restored facts, its own buffer for
// freshly committed ones). Decoding happens on first use.
struct EncodedResultBlock final {
    ImmutableBuffer owner;
    std::uint64_t offset = 0;
    std::uint64_t packed_size = 0;
    std::uint64_t size = 0;
    std::uint32_t packed_crc32 = 0;
    std::uint32_t method = 0;
    std::uint32_t type_index = 0;
};

struct ArtifactFact final {
    producer::JobRef job;
    std::vector<producer::JobRef> depends;
    std::vector<std::string> paths;

    ArtifactFact() = default;
    // Encodes the result into its packed block and keeps it decoded.
    // Throws std::runtime_error when the result cannot be encoded;
    // the store commit path encodes through a Result instead.
    ArtifactFact(producer::JobRef job_ref, std::vector<producer::JobRef> dependencies,
                 std::vector<std::string> output_paths, producer::OperationResult result);
    [[nodiscard]] static ArtifactFact restored(producer::JobRef job_ref,
                                               std::vector<producer::JobRef> dependencies,
                                               std::vector<std::string> output_paths,
                                               EncodedResultBlock block);
    [[nodiscard]] static ArtifactFact
    committed(producer::JobRef job_ref, std::vector<producer::JobRef> dependencies,
              std::vector<std::string> output_paths, EncodedResultBlock block,
              std::shared_ptr<const producer::OperationResult> decoded);
    // Decodes the packed block on first use and keeps the result.
    // An undecodable block fails here, naming this fact's job.
    [[nodiscard]] Result<std::shared_ptr<const producer::OperationResult>> result() const;
    // Transient decode for restore validation; does not populate
    // the first-use cache.
    [[nodiscard]] Result<producer::OperationResult> decode_result() const;
    [[nodiscard]] bool has_encoded_result() const noexcept { return has_block_; }
    [[nodiscard]] bool has_metadata() const noexcept { return block_.type_index != 0; }
    [[nodiscard]] std::uint32_t result_type_index() const noexcept { return block_.type_index; }
    [[nodiscard]] const EncodedResultBlock& encoded_block() const noexcept { return block_; }

  private:
    struct DecodeState final {
        std::once_flag decoded_once;
        std::shared_ptr<const producer::OperationResult> decoded;
        std::optional<Error> decode_error;
    };
    EncodedResultBlock block_;
    bool has_block_ = false;
    mutable std::shared_ptr<DecodeState> decode_state_ = std::make_shared<DecodeState>();
};

struct StoreEntry final {
    std::string path;
    StoredBlob blob;
};

struct CommitResult final {
    std::uint64_t revision = 0;
};

struct StoreReference final {
    std::string source_id;
    std::string content_id;
    std::string path;
    std::uint64_t size = 0;
    std::uint32_t method = 0;
    StoredBlob body;
    std::uint32_t unsigned_crc32 = 0;
};

struct StoreInfo final {
    std::string type;
    std::uint64_t size = 0;
};

class StoreHandle final {
  public:
    [[nodiscard]] std::string version_id() const;
    [[nodiscard]] std::string source_id() const;
    [[nodiscard]] std::optional<StoreReference> resolve_asset(const std::string& path) const;
    [[nodiscard]] std::vector<std::string> paths(const std::string& prefix) const;
    [[nodiscard]] std::vector<std::string> get_directory_items(const std::string& path) const;
    [[nodiscard]] bool exists(const std::string& path, const std::string& expected_type) const;
    [[nodiscard]] std::optional<StoreInfo> get_info(const std::string& path) const;
    void close() noexcept;

  private:
    friend class producer::Session;
    StoreHandle(std::shared_ptr<const producer::Session> session, std::string version_id,
                std::string generation_id, std::shared_ptr<std::atomic<bool>> epoch);
    [[nodiscard]] bool active() const noexcept;
    std::shared_ptr<const producer::Session> session_owner_;
    std::shared_ptr<std::atomic<bool>> epoch_;
    bool closed_ = false;
    std::string version_id_;
    std::string generation_id_;
    std::string source_id_;
};

class GenerationStore final {
  public:
    struct State final {
        std::map<std::string, StoreEntry> entries;
        std::map<producer::JobRef, std::shared_ptr<const ArtifactFact>> facts;
        std::uint64_t revision = 0;
    };

    class PreparedCommit final {
      public:
        PreparedCommit() = default;
        PreparedCommit(PreparedCommit&& other) noexcept;
        PreparedCommit& operator=(PreparedCommit&& other) noexcept;
        PreparedCommit(const PreparedCommit&) = delete;
        PreparedCommit& operator=(const PreparedCommit&) = delete;
        ~PreparedCommit();
        void rollback() noexcept;

      private:
        friend class GenerationStore;
        friend class producer::Session;
        std::shared_ptr<const State> basis_;
        bool basis_frozen_ = false;
        std::shared_ptr<State> replacement_;
        std::map<std::string, StoreEntry> entries_;
        std::map<producer::JobRef, std::shared_ptr<const ArtifactFact>> facts_;
        std::vector<ImmutableBuffer> new_buffers_;
        std::vector<ImmutableBuffer> transferred_;
        bool published_ = false;
    };

    // Installs a fully validated restored state (snapshot hydration).
    [[nodiscard]] static GenerationStore from_state(State state);
    [[nodiscard]] Result<CommitResult> commit(producer::PreparedArtifact artifact);
    [[nodiscard]] Result<PreparedCommit> prepare_commit(producer::PreparedArtifact artifact,
                                                        const std::shared_ptr<const State>& basis,
                                                        bool basis_frozen) const;
    [[nodiscard]] Result<std::monostate> rebase_commit(PreparedCommit& prepared) const;
    [[nodiscard]] bool publish_commit(PreparedCommit&& prepared) noexcept;
    [[nodiscard]] std::shared_ptr<const State> state_owner() const noexcept;
    [[nodiscard]] std::shared_ptr<const State> working_owner() const noexcept;
    [[nodiscard]] bool state_frozen() const noexcept { return state_frozen_; }
    [[nodiscard]] static std::vector<std::string> paths(const State& state,
                                                        const std::string& prefix);
    [[nodiscard]] Result<bool> omit(const std::vector<producer::JobRef>& jobs);
    [[nodiscard]] std::shared_ptr<const State> freeze() const noexcept;
    [[nodiscard]] const StoreEntry* resolve_asset(const std::string& path) const noexcept;
    [[nodiscard]] std::vector<std::string> paths(const std::string& prefix) const;
    [[nodiscard]] const ArtifactFact* lookup(const producer::JobRef& ref) const noexcept;
    [[nodiscard]] std::shared_ptr<const ArtifactFact>
    lookup_owner(const producer::JobRef& ref) const noexcept;
    [[nodiscard]] std::uint64_t revision() const noexcept;
    [[nodiscard]] std::uint64_t fact_count() const noexcept;
    // Drop resident ownership allocation-free and idempotently:
    // the pre-staged empty state takes over, so releasing under
    // memory pressure can never terminate by allocating.
    void release() noexcept;

  private:
    friend struct producer::SessionTestAccess;
    mutable std::shared_ptr<State> state_ = std::make_shared<State>();
    mutable std::shared_ptr<State> empty_state_ = std::make_shared<State>();
    mutable bool state_frozen_ = false;
    // Whole-index clones performed for frozen bases; read by tests
    // to prove transient lookups never force one.
    mutable std::size_t clone_count_ = 0;
};

} // namespace portemon::runtime::storage
