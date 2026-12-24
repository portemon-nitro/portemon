#include "runtime/src/storage/store.hpp"
#include "runtime/src/producer/session.hpp"

#include "runtime/src/storage/snapshot_result.hpp"

#include <algorithm>
#include <limits>
#include <new>
#include <set>
#include <stdexcept>
#include <string_view>
#include <utility>

namespace portemon::runtime::storage {
namespace {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

bool confined_path(const std::string& path) noexcept {
    const bool rooted =
        path.starts_with("data/generated/") || path.starts_with("assets/generated/");
    if (!rooted || path.back() == '/' || path.find('\\') != std::string::npos)
        return false;
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view part(path.data() + start,
                                    (end == std::string::npos ? path.size() : end) - start);
        if (part.empty() || part == "." || part == "..")
            return false;
        if (end == std::string::npos)
            break;
        start = end + 1;
    }
    return true;
}

} // namespace

GenerationStore::PreparedCommit::PreparedCommit(PreparedCommit&& other) noexcept
    : basis_(std::move(other.basis_)), basis_frozen_(other.basis_frozen_),
      replacement_(std::move(other.replacement_)), entries_(std::move(other.entries_)),
      facts_(std::move(other.facts_)), new_buffers_(std::move(other.new_buffers_)),
      transferred_(std::move(other.transferred_)),
      published_(std::exchange(other.published_, true)) {}

GenerationStore::PreparedCommit&
GenerationStore::PreparedCommit::operator=(PreparedCommit&& other) noexcept {
    if (this != &other) {
        rollback();
        basis_ = std::move(other.basis_);
        basis_frozen_ = other.basis_frozen_;
        replacement_ = std::move(other.replacement_);
        entries_ = std::move(other.entries_);
        facts_ = std::move(other.facts_);
        new_buffers_ = std::move(other.new_buffers_);
        transferred_ = std::move(other.transferred_);
        published_ = std::exchange(other.published_, true);
    }
    return *this;
}

void GenerationStore::PreparedCommit::rollback() noexcept {
    if (!published_) {
        for (const ImmutableBuffer& buffer : transferred_)
            static_cast<void>(buffer->transfer_charge(ByteCategory::prepared));
    }
    published_ = true;
}

GenerationStore::PreparedCommit::~PreparedCommit() { rollback(); }

std::shared_ptr<const GenerationStore::State> GenerationStore::state_owner() const noexcept {
    state_frozen_ = true;
    return state_;
}

std::shared_ptr<const GenerationStore::State> GenerationStore::working_owner() const noexcept {
    return state_;
}

Result<GenerationStore::PreparedCommit>
GenerationStore::prepare_commit(producer::PreparedArtifact artifact,
                                const std::shared_ptr<const State>& basis,
                                bool basis_frozen) const {
    if (basis == nullptr)
        return Result<PreparedCommit>::failure(invalid("store state is unavailable"));
    if (basis->revision == std::numeric_limits<std::uint64_t>::max())
        return Result<PreparedCommit>::failure(
            Error{ErrorCode::overflow, "store revision overflow"});
    if (basis->facts.contains(artifact.job))
        return Result<PreparedCommit>::failure(
            Error{ErrorCode::conflict, "job fact is already committed"});

    PreparedCommit prepared;
    prepared.basis_ = basis;
    prepared.basis_frozen_ = basis_frozen;
    {
        std::vector<std::string> paths;
        paths.reserve(artifact.outputs.size());
        for (producer::PreparedOutput& output : artifact.outputs) {
            if (!confined_path(output.path) || output.blob.buffer == nullptr)
                return Result<PreparedCommit>::failure(
                    invalid("artifact output path or body is invalid"));
            const auto existing = prepared.basis_->entries.find(output.path);
            if (existing != prepared.basis_->entries.end()) {
                if (!existing->second.blob.logical_equivalent(output.blob))
                    return Result<PreparedCommit>::failure(
                        Error{ErrorCode::conflict, "artifact conflicts with a committed asset"});
            } else {
                const auto staged = prepared.entries_.find(output.path);
                if (staged != prepared.entries_.end()) {
                    if (!staged->second.blob.logical_equivalent(output.blob))
                        return Result<PreparedCommit>::failure(Error{
                            ErrorCode::conflict, "artifact contains conflicting output paths"});
                } else {
                    const auto [inserted, _] = prepared.entries_.emplace(
                        output.path, StoreEntry{output.path, std::move(output.blob)});
                    prepared.new_buffers_.push_back(inserted->second.blob.buffer);
                }
            }
            paths.push_back(output.path);
        }
        std::sort(paths.begin(), paths.end());
        paths.erase(std::unique(paths.begin(), paths.end()), paths.end());
        auto valid_paths = producer::validate_operation_result_paths(artifact.result, paths);
        if (!valid_paths)
            return Result<PreparedCommit>::failure(valid_paths.error());
        // Encode before commit: a result that cannot be stored
        // fails its own job here instead of the whole snapshot.
        auto encoded = snapshot_detail::encode_result_block(artifact.result);
        if (!encoded)
            return Result<PreparedCommit>::failure(encoded.error());
        auto fact = std::make_shared<const ArtifactFact>(ArtifactFact::committed(
            std::move(artifact.job), std::move(artifact.depends), std::move(paths),
            std::move(encoded).value(),
            std::make_shared<const producer::OperationResult>(artifact.result)));
        prepared.facts_.emplace(fact->job, std::move(fact));

        if (basis_frozen) {
            prepared.replacement_ = std::make_shared<State>(*prepared.basis_);
            ++clone_count_;
            while (!prepared.entries_.empty()) {
                auto node = prepared.entries_.extract(prepared.entries_.begin());
                const auto inserted = prepared.replacement_->entries.insert(std::move(node));
                assert(inserted.inserted);
            }
            while (!prepared.facts_.empty()) {
                auto node = prepared.facts_.extract(prepared.facts_.begin());
                const auto inserted = prepared.replacement_->facts.insert(std::move(node));
                assert(inserted.inserted);
            }
            ++prepared.replacement_->revision;
        }

        prepared.transferred_.reserve(prepared.new_buffers_.size());
        for (const ImmutableBuffer& buffer : prepared.new_buffers_) {
            if (!buffer->transfer_charge(ByteCategory::resident_packed))
                return Result<PreparedCommit>::failure(
                    Error{ErrorCode::overflow, "resident byte accounting overflow"});
            prepared.transferred_.push_back(buffer);
        }
    }
    return Result<PreparedCommit>::success(std::move(prepared));
}

Result<std::monostate> GenerationStore::rebase_commit(PreparedCommit& prepared) const {
    if (prepared.replacement_ != nullptr)
        return Result<std::monostate>::success();
    prepared.replacement_ = std::make_shared<State>(*prepared.basis_);
    ++clone_count_;
    while (!prepared.entries_.empty()) {
        auto node = prepared.entries_.extract(prepared.entries_.begin());
        const auto inserted = prepared.replacement_->entries.insert(std::move(node));
        assert(inserted.inserted);
    }
    while (!prepared.facts_.empty()) {
        auto node = prepared.facts_.extract(prepared.facts_.begin());
        const auto inserted = prepared.replacement_->facts.insert(std::move(node));
        assert(inserted.inserted);
    }
    ++prepared.replacement_->revision;
    return Result<std::monostate>::success();
}

bool GenerationStore::publish_commit(PreparedCommit&& prepared) noexcept {
    if (state_ != prepared.basis_ || state_frozen_ != prepared.basis_frozen_)
        return false;
    if (prepared.replacement_ != nullptr) {
        state_ = std::move(prepared.replacement_);
    } else {
        assert(!state_frozen_);
        while (!prepared.entries_.empty()) {
            auto node = prepared.entries_.extract(prepared.entries_.begin());
            const auto inserted = state_->entries.insert(std::move(node));
            assert(inserted.inserted);
        }
        while (!prepared.facts_.empty()) {
            auto node = prepared.facts_.extract(prepared.facts_.begin());
            const auto inserted = state_->facts.insert(std::move(node));
            assert(inserted.inserted);
        }
        ++state_->revision;
    }
    state_frozen_ = false;
    prepared.published_ = true;
    return true;
}

GenerationStore GenerationStore::from_state(State state) {
    GenerationStore store;
    store.state_ = std::make_shared<State>(std::move(state));
    store.empty_state_ = std::make_shared<State>();
    return store;
}

Result<CommitResult> GenerationStore::commit(producer::PreparedArtifact artifact) {
    const auto basis = working_owner();
    const bool basis_frozen = state_frozen_;
    auto prepared = prepare_commit(std::move(artifact), basis, basis_frozen);
    if (!prepared)
        return Result<CommitResult>::failure(prepared.error());
    if (!publish_commit(std::move(prepared).value()))
        return Result<CommitResult>::failure(
            Error{ErrorCode::conflict, "store changed while artifact was prepared"});
    return Result<CommitResult>::success(CommitResult{state_->revision});
}

Result<bool> GenerationStore::omit(const std::vector<producer::JobRef>& jobs) {
    auto target = std::make_shared<State>(*state_);
    std::set<producer::JobRef> omitted;
    for (const producer::JobRef& job : jobs) {
        if (target->facts.contains(job))
            omitted.insert(job);
    }
    if (omitted.empty())
        return Result<bool>::success(false);
    bool advanced = true;
    while (advanced) {
        advanced = false;
        for (const auto& [ref, fact] : target->facts) {
            if (omitted.contains(ref))
                continue;
            if (std::any_of(fact->depends.begin(), fact->depends.end(),
                            [&omitted](const producer::JobRef& dependency) {
                                return omitted.contains(dependency);
                            }))
                advanced = omitted.insert(ref).second || advanced;
        }
    }
    for (const producer::JobRef& ref : omitted)
        target->facts.erase(ref);
    std::set<std::string> referenced_paths;
    for (const auto& [_, fact] : target->facts)
        referenced_paths.insert(fact->paths.begin(), fact->paths.end());
    for (auto entry = target->entries.begin(); entry != target->entries.end();) {
        if (!referenced_paths.contains(entry->first))
            entry = target->entries.erase(entry);
        else
            ++entry;
    }
    state_ = std::move(target);
    return Result<bool>::success(true);
}

std::shared_ptr<const GenerationStore::State> GenerationStore::freeze() const noexcept {
    return state_owner();
}

const StoreEntry* GenerationStore::resolve_asset(const std::string& path) const noexcept {
    const auto found = state_->entries.find(path);
    return found == state_->entries.end() ? nullptr : &found->second;
}

std::vector<std::string> GenerationStore::paths(const std::string& prefix) const {
    return paths(*state_, prefix);
}

std::vector<std::string> GenerationStore::paths(const State& state, const std::string& prefix) {
    std::string normalized = prefix;
    if (!normalized.empty() && normalized.back() != '/')
        normalized.push_back('/');
    std::vector<std::string> result;
    for (auto found = state.entries.lower_bound(normalized);
         found != state.entries.end() && found->first.starts_with(normalized); ++found) {
        result.push_back(found->first);
    }
    return result;
}

const ArtifactFact* GenerationStore::lookup(const producer::JobRef& ref) const noexcept {
    const auto found = state_->facts.find(ref);
    return found == state_->facts.end() ? nullptr : found->second.get();
}

std::shared_ptr<const ArtifactFact>
GenerationStore::lookup_owner(const producer::JobRef& ref) const noexcept {
    const auto found = state_->facts.find(ref);
    return found == state_->facts.end() ? nullptr : found->second;
}

std::uint64_t GenerationStore::revision() const noexcept { return state_->revision; }

std::uint64_t GenerationStore::fact_count() const noexcept {
    return static_cast<std::uint64_t>(state_->facts.size());
}

void GenerationStore::release() noexcept {
    state_ = empty_state_;
    state_frozen_ = false;
}

StoreHandle::StoreHandle(std::shared_ptr<const producer::Session> session, std::string version_id,
                         std::string generation_id, std::shared_ptr<std::atomic<bool>> epoch)
    : session_owner_(std::move(session)), epoch_(std::move(epoch)),
      version_id_(std::move(version_id)), generation_id_(std::move(generation_id)),
      source_id_("base:" + generation_id_) {}

bool StoreHandle::active() const noexcept {
    return !closed_ && epoch_ != nullptr && epoch_->load();
}

std::string StoreHandle::version_id() const { return version_id_; }

std::string StoreHandle::source_id() const { return source_id_; }

std::optional<StoreReference> StoreHandle::resolve_asset(const std::string& path) const {
    if (!active() || session_owner_ == nullptr)
        return std::nullopt;
    const auto session = session_owner_;
    // Copy the entry under the session lock: transient reader access
    // must not freeze the whole index for the next commit.
    StoredBlob blob;
    {
        std::lock_guard lock(session->mutex_);
        const auto state = session->store_.working_owner();
        const auto entry = state->entries.find(path);
        if (entry == state->entries.end())
            return std::nullopt;
        blob = entry->second.blob;
    }
    std::string content_id = generation_id_;
    content_id.push_back('\0');
    content_id += path;
    const std::uint32_t crc32 = blob.crc32;
    return StoreReference{source_id_,  std::move(content_id), path, blob.logical_size,
                          blob.method, std::move(blob),       crc32};
}

std::vector<std::string> StoreHandle::paths(const std::string& prefix) const {
    if (!active() || session_owner_ == nullptr)
        return {};
    const auto session = session_owner_;
    std::lock_guard lock(session->mutex_);
    const auto state = session->store_.working_owner();
    return GenerationStore::paths(*state, prefix);
}

std::vector<std::string> StoreHandle::get_directory_items(const std::string& path) const {
    if (!active() || session_owner_ == nullptr)
        return {};
    const auto session = session_owner_;
    std::lock_guard lock(session->mutex_);
    const auto state = session->store_.working_owner();
    std::string prefix = path;
    while (!prefix.empty() && prefix.back() == '/')
        prefix.pop_back();
    if (!prefix.empty())
        prefix.push_back('/');
    std::vector<std::string> items;
    for (const std::string& entry : GenerationStore::paths(*state, path)) {
        const std::string_view remainder(entry.data() + prefix.size(),
                                         entry.size() - prefix.size());
        const std::size_t slash = remainder.find('/');
        const std::string child(remainder.substr(0, slash));
        if (std::find(items.begin(), items.end(), child) == items.end())
            items.push_back(child);
    }
    std::sort(items.begin(), items.end());
    return items;
}

bool StoreHandle::exists(const std::string& path, const std::string& expected_type) const {
    if (!active() || session_owner_ == nullptr)
        return false;
    const auto session = session_owner_;
    std::lock_guard lock(session->mutex_);
    const auto state = session->store_.working_owner();
    if (expected_type == "file")
        return state->entries.contains(path);
    if (expected_type == "directory") {
        std::string prefix = path;
        if (!prefix.empty() && prefix.back() != '/')
            prefix.push_back('/');
        const auto found = state->entries.lower_bound(prefix);
        return found != state->entries.end() && found->first.starts_with(prefix);
    }
    return false;
}

std::optional<StoreInfo> StoreHandle::get_info(const std::string& path) const {
    if (!active() || session_owner_ == nullptr)
        return std::nullopt;
    const auto session = session_owner_;
    std::lock_guard lock(session->mutex_);
    const auto state = session->store_.working_owner();
    if (const auto entry = state->entries.find(path); entry != state->entries.end())
        return StoreInfo{"file", entry->second.blob.logical_size};
    std::string prefix = path;
    if (!prefix.empty() && prefix.back() != '/')
        prefix.push_back('/');
    const auto child = state->entries.lower_bound(prefix);
    if (child != state->entries.end() && child->first.starts_with(prefix))
        return StoreInfo{"directory", 0};
    return std::nullopt;
}

void StoreHandle::close() noexcept {
    closed_ = true;
    session_owner_.reset();
}

ArtifactFact::ArtifactFact(producer::JobRef job_ref, std::vector<producer::JobRef> dependencies,
                           std::vector<std::string> output_paths, producer::OperationResult result)
    : job(std::move(job_ref)), depends(std::move(dependencies)), paths(std::move(output_paths)) {
    auto encoded = snapshot_detail::encode_result_block(result);
    if (!encoded)
        throw std::runtime_error(encoded.error().context);
    block_ = std::move(encoded).value();
    has_block_ = true;
    if (decode_state_ == nullptr)
        decode_state_ = std::make_shared<DecodeState>();
    decode_state_->decoded = std::make_shared<const producer::OperationResult>(std::move(result));
}

ArtifactFact ArtifactFact::restored(producer::JobRef job_ref,
                                    std::vector<producer::JobRef> dependencies,
                                    std::vector<std::string> output_paths,
                                    EncodedResultBlock block) {
    ArtifactFact fact;
    fact.job = std::move(job_ref);
    fact.depends = std::move(dependencies);
    fact.paths = std::move(output_paths);
    fact.block_ = std::move(block);
    fact.has_block_ = true;
    return fact;
}

ArtifactFact ArtifactFact::committed(producer::JobRef job_ref,
                                     std::vector<producer::JobRef> dependencies,
                                     std::vector<std::string> output_paths,
                                     EncodedResultBlock block,
                                     std::shared_ptr<const producer::OperationResult> decoded) {
    ArtifactFact fact = restored(std::move(job_ref), std::move(dependencies),
                                 std::move(output_paths), std::move(block));
    if (fact.decode_state_ == nullptr)
        fact.decode_state_ = std::make_shared<DecodeState>();
    fact.decode_state_->decoded = std::move(decoded);
    return fact;
}

Result<producer::OperationResult> ArtifactFact::decode_result() const {
    if (decode_state_ != nullptr && decode_state_->decoded != nullptr)
        return Result<producer::OperationResult>::success(*decode_state_->decoded);
    if (!has_block_)
        return Result<producer::OperationResult>::failure(
            Error{ErrorCode::codec, "snapshot result block is missing"});
    return snapshot_detail::decode_result_block(block_);
}

Result<std::shared_ptr<const producer::OperationResult>> ArtifactFact::result() const {
    if (decode_state_ == nullptr)
        decode_state_ = std::make_shared<DecodeState>();
    std::call_once(decode_state_->decoded_once, [this] {
        if (decode_state_->decoded != nullptr)
            return;
        if (!has_block_) {
            decode_state_->decode_error =
                Error{ErrorCode::codec, "snapshot result block is missing"};
            return;
        }
        auto decoded = snapshot_detail::decode_result_block(block_);
        if (!decoded) {
            decode_state_->decode_error = decoded.error();
            return;
        }
        decode_state_->decoded =
            std::make_shared<const producer::OperationResult>(std::move(decoded).value());
    });
    if (decode_state_->decode_error.has_value())
        return Result<std::shared_ptr<const producer::OperationResult>>::failure(
            Error{decode_state_->decode_error->code, "snapshot result for job " + job.family + ":" +
                                                         job.selector + " is " +
                                                         decode_state_->decode_error->context});
    return Result<std::shared_ptr<const producer::OperationResult>>::success(
        decode_state_->decoded);
}

} // namespace portemon::runtime::storage
