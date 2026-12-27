#include "runtime/src/producer/session.hpp"

#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/storage/snapshot.hpp"

#include <algorithm>
#include <charconv>
#include <cstdio>
#include <cstring>
#include <limits>
#include <map>
#include <new>
#include <set>
#include <string_view>
#include <type_traits>
#include <utility>
#include <variant>

#if defined(__linux__) && defined(__GLIBC__)
#include <malloc.h>
#endif

namespace portemon::runtime::producer {
namespace {

// `groups` lists each scope group's root nodes (milestones in order, the
// complete group last); `has_fact` tells whether a node is committed.
template <typename HasFact>
ScopeTrackerBuild build_scope_tracker(const std::vector<std::vector<NodeId>>& groups,
                                      HasFact has_fact) {
    ScopeTrackerBuild build;
    build.remaining.reserve(groups.size());
    build.failed.assign(groups.size(), 0);
    for (std::size_t group = 0; group < groups.size(); ++group) {
        std::size_t remaining = 0;
        for (const NodeId root : groups[group]) {
            build.root_groups[root].push_back(group);
            if (!has_fact(root))
                ++remaining;
        }
        build.remaining.push_back(remaining);
    }
    return build;
}

// Fact owners and their outputs, copied under the session lock.
// Results decode afterwards, outside the lock, on the dispatch
// path (see schedule_jobs).
struct ResolvedDependency final {
    JobRef ref;
    std::shared_ptr<const storage::ArtifactFact> fact;
    std::vector<DependencyOutput> outputs;
};

Result<std::vector<ResolvedDependency>>
resolve_dependency_owners(const storage::GenerationStore::State& state,
                          const std::vector<JobRef>& dependencies) {
    std::vector<ResolvedDependency> resolved;
    resolved.reserve(dependencies.size());
    for (const JobRef& ref : dependencies) {
        const auto fact_entry = state.facts.find(ref);
        if (fact_entry == state.facts.end())
            return Result<std::vector<ResolvedDependency>>::failure(
                Error{ErrorCode::terminal, "admitted job dependency has no committed fact"});
        const auto& fact = fact_entry->second;
        ResolvedDependency dependency{ref, fact, {}};
        dependency.outputs.reserve(fact->paths.size());
        for (const std::string& path : fact->paths) {
            const auto output = state.entries.find(path);
            if (output == state.entries.end())
                return Result<std::vector<ResolvedDependency>>::failure(
                    Error{ErrorCode::terminal, "committed dependency output is missing"});
            dependency.outputs.push_back({path, output->second.blob});
        }
        resolved.push_back(std::move(dependency));
    }
    return Result<std::vector<ResolvedDependency>>::success(std::move(resolved));
}

// Family and selector are checked for every restored fact without
// decoding its result: blocks are already CRC-covered and their
// identity includes the producer id, so full result validation
// happens on first use (decode + operation validation at lookup /
// dependency resolution), where a failure names the job instead of
// stalling every startup on a full-store decode that is then
// thrown away.
Result<std::monostate> check_restored_selectors(const storage::GenerationStore::State& state,
                                                const std::vector<Family>& families,
                                                const FamilyIndex& family_index) {
    for (const auto& [ref, fact] : state.facts) {
        static_cast<void>(fact);
        const auto position = family_index.find(ref.family);
        if (!position)
            return Result<std::monostate>::failure(
                Error{ErrorCode::codec, "snapshot job family is absent from selected profile"});
        const Family* family = &families[*position];
        auto selector_input = decode_selector(ref.selector);
        if (!selector_input)
            return Result<std::monostate>::failure(
                Error{ErrorCode::codec, "snapshot job selector is invalid"});
        auto selector = validate_selector(family->operation, selector_input.value());
        if (!selector)
            return Result<std::monostate>::failure(
                Error{ErrorCode::codec, "snapshot selector does not match selected operation"});
    }
    return Result<std::monostate>::success();
}

// Return freed allocator pages to the OS once a snapshot write has
// completed and the store is idle again (the background build's
// peak otherwise stays resident for the rest of the session).
void release_idle_memory() noexcept {
#if defined(__linux__) && defined(__GLIBC__)
    static_cast<void>(malloc_trim(0));
#endif
}

bool bundle_reference_path_valid(std::string_view path) noexcept {
    if (!(path.starts_with("data/generated/") || path.starts_with("assets/generated/")) ||
        path.empty() || path.back() == '/' || path.find('\\') != std::string_view::npos)
        return false;
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view component =
            path.substr(start, (end == std::string_view::npos ? path.size() : end) - start);
        if (component.empty() || component == "." || component == "..")
            return false;
        if (end == std::string_view::npos)
            break;
        start = end + 1;
    }
    return true;
}

Result<std::monostate> validate_bundle_finalize(const EmitBundle& bundle, const JobRef& ref,
                                                const std::vector<JobRef>& depends,
                                                const BundleFinalize& finalize,
                                                const storage::GenerationStore& store) {
    const auto invalid = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
    std::set<std::string> roles;
    for (const BundleOutput& output : bundle.outputs)
        roles.insert(output.role);
    std::set<std::string> record_roles;
    for (const BundleRecord& record : finalize.records) {
        if (!record_roles.insert(record.role).second)
            return invalid("finalize records contain a duplicate role");
        if (record.bytes_kind) {
            if (record.bytes == nullptr)
                return invalid("finalize bytes record is outside the marker bounds");
            const auto& bytes = record.bytes;
            if (bytes->size() > 4096U ||
                !std::all_of(bytes->bytes().begin(), bytes->bytes().end(), [](std::byte value) {
                    const auto character = static_cast<unsigned char>(value);
                    return character >= 0x20U && character <= 0x7eU;
                }))
                return invalid("finalize bytes record is outside the marker bounds");
        }
    }
    if (record_roles != roles)
        return invalid("finalize records do not cover the frozen output roles");
    if (!std::is_sorted(finalize.references.begin(), finalize.references.end()) ||
        std::adjacent_find(finalize.references.begin(), finalize.references.end()) !=
            finalize.references.end())
        return invalid("finalize references must be sorted and unique");
    for (const JobRef& dependency : depends) {
        if (store.lookup(dependency) == nullptr)
            return invalid("finalize dependencies must be committed before admission");
    }
    std::set<std::string> resolvable;
    for (const BundleOutput& output : bundle.outputs) {
        if (output.id_binding.has_value()) {
            const auto& binding = output.id_binding.value();
            // Admission resolves id-bound paths through the same
            // authority execution uses (bundle_id_stem over the
            // validated selector), never a second parse of canonical
            // selector text.
            auto selector_input = decode_selector(ref.selector);
            if (!selector_input)
                return invalid("finalize id output requires a valid selector");
            auto selected = validate_selector(Operation{bundle}, selector_input.value());
            if (!selected)
                return invalid("finalize id output requires a valid selector");
            auto stem = bundle_id_stem(selected.value());
            if (!stem)
                return Result<std::monostate>::failure(stem.error());
            resolvable.insert(binding.directory + std::move(stem).value() + binding.suffix);
        } else {
            resolvable.insert(output.path);
        }
    }
    std::set<JobRef> visited;
    std::vector<JobRef> pending(depends.begin(), depends.end());
    while (!pending.empty()) {
        const JobRef member = pending.back();
        pending.pop_back();
        if (!visited.insert(member).second)
            continue;
        const auto* fact = store.lookup(member);
        if (fact == nullptr)
            return invalid("finalize dependencies must be committed before admission");
        resolvable.insert(fact->paths.begin(), fact->paths.end());
        pending.insert(pending.end(), fact->depends.begin(), fact->depends.end());
    }
    for (const std::string& reference : finalize.references) {
        if (!bundle_reference_path_valid(reference) || !resolvable.contains(reference))
            return invalid("finalize reference is not confined to the committed closure");
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<InputValue> selector_input_value(const JobRef& ref) { return decode_selector(ref.selector); }

Session::Session(rom::SourceOwner source)
    : source_(std::move(source)), accounting_(std::make_shared<storage::ByteAccounting>()) {
    if (source_ != nullptr && source_->bytes() != nullptr)
        static_cast<void>(
            source_->bytes()->ensure_charge(accounting_, storage::ByteCategory::source));
}

Session::Session(GenerationIdentity identity)
    : accounting_(std::make_shared<storage::ByteAccounting>()), identity_(std::move(identity)),
      producer_fingerprint_(std::make_shared<const std::string>(identity_.producer_id)),
      version_id_(std::make_shared<const std::string>(identity_.version_id)) {}

Session::Session(std::shared_ptr<HostIo> host, Profile profile, GenerationIdentity identity,
                 std::optional<SourceBinding> binding,
                 std::shared_ptr<storage::ByteAccounting> accounting,
                 std::shared_ptr<JobExecutor> executor, Mode mode, Restore restore,
                 std::uint64_t epoch)
    : host_(std::move(host)),
      accounting_(accounting != nullptr ? std::move(accounting)
                                        : std::make_shared<storage::ByteAccounting>()),
      executor_(std::move(executor)), mode_(mode), families_(std::move(profile.families)),
      family_index_(families_),
      binding_(binding ? std::make_shared<const SourceBinding>(std::move(*binding)) : nullptr),
      restore_(std::move(restore)), epoch_{epoch}, identity_(std::move(identity)),
      producer_fingerprint_(std::make_shared<const std::string>(identity_.producer_id)),
      version_id_(std::make_shared<const std::string>(identity_.version_id)) {}

Session::~Session() = default;

const Family* Session::find_family(std::string_view name) const {
    const auto position = family_index_.find(name);
    return position ? &families_[*position] : nullptr;
}

Family* Session::find_family(std::string_view name) {
    const auto position = family_index_.find(name);
    return position ? &families_[*position] : nullptr;
}

void Session::fail_snapshot(Error error) noexcept {
    snapshot_.state = SnapshotState::failed;
    snapshot_error_ = std::move(error);
    snapshot_.writing_revision.reset();
}

Session::TrackedSubmission Session::submit_tracked(std::optional<IoToken>& slot,
                                                   IoRequest request) {
    const IoToken token = host_->next_token();
    {
        std::lock_guard lock(mutex_);
        slot = token;
    }
    auto submitted = host_->submit(token, std::move(request));
    TrackedSubmission outcome;
    outcome.token = token;
    outcome.result = std::move(submitted);
    bool cancel = false;
    {
        std::lock_guard lock(mutex_);
        outcome.current = slot.has_value() && *slot == token;
        cancel = retired_;
        if (!outcome.result && outcome.current)
            slot.reset();
    }
    if (outcome.result && cancel)
        host_->cancel(token);
    return outcome;
}

void Session::start_hydration() {
    const std::string path = identity_.version_id + "/cache.zip";
    {
        std::lock_guard lock(mutex_);
        if (retired_ || hydration_pending_ || hydration_token_)
            return;
        hydration_pending_ = true;
    }
    auto submitted = submit_tracked(hydration_token_, ReadOwned{epoch_, path});
    if (!submitted.result && submitted.current) {
        std::lock_guard lock(mutex_);
        hydration_pending_ = false;
        fail_snapshot(submitted.result.error());
    }
}

void Session::submit_remove_stage(const std::string& stage_path) noexcept {
    // Fire-and-forget stage cleanup: a leftover stage must never
    // block the next snapshot write. The completion is ignored by
    // process_completion.
    const IoToken token = host_ != nullptr ? host_->next_token() : 0;
    if (host_ != nullptr)
        static_cast<void>(host_->submit(token, RemoveOwned{epoch_, stage_path}));
}

void Session::process_completion(IoCompletion completion) noexcept {
    if (auto* read = std::get_if<ReadFullyCompletion>(&completion)) {
        process_read_fully(std::move(*read));
        launch_source_check();
        kick();
        return;
    }
    if (auto* read = std::get_if<ReadOwnedCompletion>(&completion)) {
        process_read_owned(*read);
        return;
    }
    if (auto* written = std::get_if<WriteOwnedCompletion>(&completion)) {
        process_write_owned(std::move(*written));
        return;
    }
    if (auto* rotated = std::get_if<RotateOwnedCompletion>(&completion)) {
        process_rotate_owned(std::move(*rotated));
        launch_source_check();
        return;
    }
}

namespace {

// Rebuilds the sealed graph of a hydrated candidate against the selected
// profile and maps its scopes onto nodes: every node names a profile family
// with a valid selector, and every scope root is a node.
Result<RestoredJobGraph> restore_job_graph(const storage::HydratedCandidate& candidate,
                                           const std::vector<Family>& families,
                                           const FamilyIndex& family_index) {
    if (!candidate.scopes || candidate.graph == nullptr)
        return Result<RestoredJobGraph>::failure(
            Error{ErrorCode::codec, "snapshot job graph is missing"});
    const std::string& record = candidate.graph->bytes();
    auto decoded = storage::decode_graph(std::as_bytes(std::span(record)), family_index);
    if (!decoded)
        return Result<RestoredJobGraph>::failure(decoded.error());
    RestoredJobGraph restored;
    restored.graph = std::move(decoded.value().graph);
    restored.sweep_order = std::move(decoded.value().sweep_order);
    const std::size_t count = restored.graph.size();
    restored.sizes.reserve(count);
    restored.committed.reserve(count);
    for (std::size_t index = 0; index < count; ++index) {
        const auto node = static_cast<NodeId>(index);
        const Family& family = families[restored.graph.family(node)];
        const JobRef& ref = restored.graph.ref(node);
        auto selector_input = decode_selector(ref.selector);
        if (!selector_input || !validate_selector(family.operation, selector_input.value()))
            return Result<RestoredJobGraph>::failure(Error{
                ErrorCode::codec, "snapshot graph selector does not match selected operation"});
        if (restored.graph.finalizer(node) != std::holds_alternative<EmitBundle>(family.operation))
            return Result<RestoredJobGraph>::failure(Error{
                ErrorCode::codec, "snapshot graph finalizer does not match selected operation"});
        restored.sizes.push_back(family.size);
        restored.committed.push_back(candidate.store.lookup(ref) != nullptr ? 1 : 0);
    }
    const auto& scopes = *candidate.scopes;
    const auto roots_of = [&restored](const std::vector<JobRef>& roots,
                                      std::vector<NodeId>& nodes) {
        nodes.reserve(roots.size());
        for (const JobRef& root : roots) {
            const auto node = restored.graph.find(root);
            if (!node)
                return false;
            nodes.push_back(*node);
        }
        return true;
    };
    restored.scope_groups.resize(scopes.milestones.size() + 1);
    bool rooted = true;
    for (std::size_t index = 0; index < scopes.milestones.size(); ++index)
        rooted = rooted && roots_of(scopes.milestones[index].second, restored.scope_groups[index]);
    rooted = rooted && roots_of(scopes.complete, restored.scope_groups.back());
    if (!rooted)
        return Result<RestoredJobGraph>::failure(
            Error{ErrorCode::codec, "snapshot scope root is not a graph job"});
    return Result<RestoredJobGraph>::success(std::move(restored));
}

// Decode and validate the snapshot archive with no session lock
// held, so status() and the other verbs stay responsive for the
// whole restore.
HydrationOutcome decode_hydration(const ReadOwnedCompletion& read,
                                  const GenerationIdentity& identity,
                                  const std::vector<Family>& families,
                                  const FamilyIndex& family_index, const Restore& restore,
                                  const std::shared_ptr<storage::ByteAccounting>& accounting) {
    HydrationOutcome outcome;
    if (!read.result) {
        outcome.failure = read.result.error();
        return outcome;
    }
    auto archive = read.result.value();
    if (!archive->ensure_charge(accounting, storage::ByteCategory::snapshot_extra)) {
        outcome.failure = Error{ErrorCode::overflow, "snapshot accounting overflow"};
        return outcome;
    }
    auto hydrated = storage::hydrate_candidate(std::move(archive), identity, accounting);
    if (!hydrated) {
        outcome.failure = hydrated.error();
        return outcome;
    }
    auto& store = hydrated.value().store;
    const auto restored_state = store.state_owner();
    auto selectors = check_restored_selectors(*restored_state, families, family_index);
    if (!selectors) {
        outcome.failure = selectors.error();
        return outcome;
    }
    auto restored_omit = store.omit(restore.omit);
    if (!restored_omit) {
        outcome.failure = restored_omit.error();
        return outcome;
    }
    outcome.omitted_facts = restored_omit.value();
    if (hydrated.value().graph != nullptr) {
        auto graph = restore_job_graph(hydrated.value(), families, family_index);
        if (!graph) {
            outcome.failure = graph.error();
            return outcome;
        }
        outcome.graph = std::move(graph).value();
    }
    outcome.candidate = std::move(hydrated).value();
    return outcome;
}

// Derive the sealed-scope views of a hydrated candidate outside
// the session lock.
PreparedHydration prepare_hydration(const HydrationOutcome& outcome) {
    PreparedHydration prepared;
    if (!outcome.candidate || !outcome.candidate->scopes || !outcome.graph)
        return prepared;
    const auto& candidate = *outcome.candidate;
    const auto& restored_scopes = *candidate.scopes;
    const RestoredJobGraph& restored = *outcome.graph;
    ScopePlan scopes;
    scopes.milestones.reserve(restored_scopes.milestones.size());
    prepared.statuses.reserve(restored_scopes.milestones.size());
    for (const auto& [name, roots] : restored_scopes.milestones) {
        scopes.milestones.push_back(ScopeRoots{name, roots});
        prepared.statuses.push_back(MilestoneStatus{name, "pending", std::nullopt});
    }
    prepared.tracker = build_scope_tracker(
        restored.scope_groups, [&restored](NodeId node) { return restored.committed[node] != 0; });
    scopes.complete = restored_scopes.complete;
    prepared.scopes = std::make_shared<const ScopePlan>(std::move(scopes));
    if (candidate.first_play_scope)
        prepared.first_play = std::make_shared<const std::string>(*candidate.first_play_scope);
    return prepared;
}

} // namespace

void Session::process_read_owned(const ReadOwnedCompletion& completion) noexcept {
    try {
        {
            std::lock_guard lock(mutex_);
            if (!hydration_token_ || completion.token != *hydration_token_)
                return;
        }
        HydrationOutcome outcome = decode_hydration(completion, identity_, families_, family_index_,
                                                    restore_, accounting_);
        PreparedHydration prepared = prepare_hydration(outcome);
        rom::SourceOwner pending_source;
        {
            std::lock_guard lock(mutex_);
            if (pending_offered_source_)
                pending_source = *pending_offered_source_;
        }
        const bool pending_source_charged =
            pending_source == nullptr ||
            pending_source->bytes()->ensure_charge(accounting_, storage::ByteCategory::source);
        apply_hydration(std::move(outcome), std::move(prepared), pending_source_charged,
                        completion.token);
        launch_source_check();
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (...) {
        std::abort();
    }
}

void Session::apply_hydration(HydrationOutcome outcome, PreparedHydration prepared,
                              bool pending_source_charged, IoToken token) noexcept {
    try {
        const SourceStatus pending_not_needed{"not_needed", std::nullopt};
        const SourceStatus pending_failed{"failed",
                                          Error{ErrorCode::overflow, "source accounting overflow"}};
        const SourceStatus pending_ready{"ready", std::nullopt};
        const SourceStatus missing_binding{
            "failed", Error{ErrorCode::source_required, "boot source is not bound"}};
        const bool snapshot_missing =
            outcome.failure.has_value() && outcome.failure.value().code == ErrorCode::not_found;
        std::unique_lock lock(mutex_);
        // The token was verified before decoding; re-verify under the
        // publishing lock because a completion for a superseded token
        // must never publish.
        if (!hydration_token_.has_value() || hydration_token_.value() != token)
            return;
        hydration_token_.reset();
        hydration_pending_ = false;
        if (retired_) {
            snapshot_.state = SnapshotState::closed;
            return;
        }
        if (outcome.candidate) {
            auto& candidate = *outcome.candidate;
            store_ = std::move(candidate.store);
            snapshot_.revision = candidate.revision;
            snapshot_.durable_revision = outcome.omitted_facts
                                             ? std::nullopt
                                             : std::optional<std::uint64_t>(candidate.revision);
            snapshot_.state = SnapshotState::clean;
            snapshot_error_.reset();
            if (candidate.scopes && outcome.graph && prepared.tracker) {
                RestoredJobGraph& restored = *outcome.graph;
                scheduler_.install(std::move(restored.graph), std::move(restored.sizes),
                                   restored.committed);
                scheduler_.set_sweep_order(
                    std::make_shared<const std::vector<NodeId>>(std::move(restored.sweep_order)));
                graph_known_ = true;
                graph_section_ = candidate.graph;
                scope_status_.sealed = true;
                scopes_owner_ = std::move(prepared.scopes);
                scope_status_.milestones = std::move(prepared.statuses);
                first_play_owner_ = std::move(prepared.first_play);
                scope_root_groups_ = std::move(prepared.tracker->root_groups);
                scope_group_remaining_ = std::move(prepared.tracker->remaining);
                scope_group_failed_ = std::move(prepared.tracker->failed);
                scope_tracker_ready_ = true;
                update_scope_status();
                if (first_play_owner_ != nullptr) {
                    const auto recorded = std::find_if(
                        scope_status_.milestones.begin(), scope_status_.milestones.end(),
                        [this](const MilestoneStatus& milestone) {
                            return milestone.name == *first_play_owner_;
                        });
                    if (recorded == scope_status_.milestones.end() || recorded->state != "ready")
                        first_play_owner_.reset();
                }
            }
        } else if (outcome.failure.has_value() && !snapshot_missing) {
            // An unreadable existing snapshot is not "no snapshot":
            // latch the failure (visible through snapshot_status).
            // Only an io read failure refuses later flushes, so a
            // transient disk or permission error cannot destroy a
            // good cache; identity and parse failures mean the file
            // on disk is not a usable snapshot for this profile and
            // rebuilding (overwriting it) is the recovery path.
            if (outcome.failure.value().code == ErrorCode::io)
                snapshot_read_failed_ = true;
            fail_snapshot(std::move(outcome.failure).value());
        }
        if (outcome.omitted_facts)
            snapshot_.durable_revision.reset();
        if (pending_offered_source_) {
            if (scope_status_.sealed && scope_status_.complete == "ready") {
                pending_offered_source_.reset();
                if (source_check_requested_)
                    source_status_ = pending_not_needed;
            } else if (!pending_source_charged) {
                pending_offered_source_.reset();
                source_status_ = pending_failed;
            } else {
                source_ = std::move(*pending_offered_source_);
                pending_offered_source_.reset();
                source_status_ = pending_ready;
            }
        }
        if (source_check_requested_) {
            source_check_requested_ = false;
            source_status_ = SourceStatus{};
            begin_source_check_locked(missing_binding);
        }
        update_scope_status();
        lock.unlock();
        kick();
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (...) {
        std::abort();
    }
}

void Session::process_write_owned(WriteOwnedCompletion completion) noexcept {
    const std::string base = identity_.version_id + "/cache.zip";
    const std::string stage_path = base + ".new";
    bool retired = false;
    bool failed = false;
    Error write_failure{ErrorCode::persistence, "snapshot write failed"};
    EpochPermit permit;
    {
        std::lock_guard lock(mutex_);
        if (!write_token_ || completion.token != *write_token_)
            return;
        write_token_.reset();
        retired = retired_;
        if (!completion.result) {
            failed = true;
            write_failure = completion.result.error();
        }
        if (!retired && !failed)
            permit = snapshot_permit_;
        if (retired) {
            snapshot_.state = SnapshotState::closed;
            snapshot_.writing_revision.reset();
        } else if (failed) {
            fail_snapshot(std::move(write_failure));
        }
    }
    if (retired || failed) {
        // A cancelled or failed write may leave the stage file
        // behind; remove it so it can never block a later save.
        submit_remove_stage(stage_path);
        return;
    }
    auto rotation = submit_tracked(rotate_token_, RotateOwned{completion.owner, base, stage_path,
                                                              base + ".bak", std::move(permit)});
    if (!rotation.result) {
        if (rotation.current) {
            std::lock_guard lock(mutex_);
            if (!retired_)
                fail_snapshot(rotation.result.error());
        }
        submit_remove_stage(stage_path);
        return;
    }
}

void Session::process_rotate_owned(RotateOwnedCompletion completion) noexcept {
    const std::string stage_path = identity_.version_id + "/cache.zip.new";
    bool remove_stage = false;
    bool published_idle = false;
    {
        std::lock_guard lock(mutex_);
        if (!rotate_token_ || completion.token != *rotate_token_)
            return;
        rotate_token_.reset();
        if (!completion.result || !completion.result.value().published) {
            if (retired_) {
                snapshot_.state = SnapshotState::closed;
                snapshot_.writing_revision.reset();
            } else {
                fail_snapshot(completion.result
                                  ? Error{ErrorCode::persistence, "snapshot rotation failed"}
                                  : completion.result.error());
            }
            remove_stage = true;
        } else if (!retired_) {
            snapshot_.durable_revision = snapshot_.writing_revision;
            snapshot_.state = snapshot_.revision > snapshot_.durable_revision.value_or(0)
                                  ? SnapshotState::dirty
                                  : SnapshotState::clean;
            snapshot_error_.reset();
            published_idle = snapshot_.state == SnapshotState::clean;
        } else {
            snapshot_.state = SnapshotState::closed;
        }
        snapshot_.writing_revision.reset();
    }
    if (remove_stage)
        submit_remove_stage(stage_path);
    if (published_idle)
        release_idle_memory();
}

void Session::finish_source_bytes(storage::ImmutableBuffer sealed) noexcept {
    std::optional<std::string> zip_entry;
    {
        std::lock_guard lock(mutex_);
        zip_entry = std::move(source_zip_entry_);
    }
    try {
        auto verified = rom::verify_source(std::move(sealed), identity_.rom_sha1,
                                           std::move(zip_entry), accounting_);
        std::lock_guard lock(mutex_);
        if (!verified) {
            source_status_ = SourceStatus{"failed", std::move(verified.error())};
            return;
        }
        auto indexed_owner = std::shared_ptr<rom::VerifiedSource>(
            new rom::VerifiedSource(std::move(verified).value(), identity_.rom_sha1));
        if (auto indexed = rom::index_verified_source(indexed_owner); !indexed) {
            source_status_ = SourceStatus{"failed", indexed.error()};
        } else {
            pending_verified_source_ = std::move(indexed_owner);
        }
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (const std::exception& error) {
        std::lock_guard lock(mutex_);
        source_status_ = SourceStatus{"failed", Error{ErrorCode::terminal, error.what()}};
    } catch (...) {
        std::lock_guard lock(mutex_);
        source_status_ =
            SourceStatus{"failed", Error{ErrorCode::terminal, "source verification failed"}};
    }
}

void Session::process_read_fully(ReadFullyCompletion completion) noexcept {
    storage::ImmutableBuffer bytes;
    bool retired = false;
    {
        std::lock_guard lock(mutex_);
        if (!source_token_ || completion.token != *source_token_)
            return;
        source_token_.reset();
        retired = retired_;
        if (!completion.result) {
            if (active_source_tasks_ != 0)
                --active_source_tasks_;
            source_status_ = SourceStatus{"failed", completion.result.error()};
            release_resident_store_locked();
            return;
        }
        bytes = std::move(completion.result).value();
    }
    if (!retired)
        finish_source_bytes(std::move(bytes));
    std::lock_guard lock(mutex_);
    if (active_source_tasks_ != 0)
        --active_source_tasks_;
    if (retired) {
        pending_verified_source_.reset();
    } else if (pending_verified_source_) {
        source_ = std::move(*pending_verified_source_);
        pending_verified_source_.reset();
        source_status_ = SourceStatus{"ready", std::nullopt};
    }
    // The read this completion settles may have been the last
    // physical source task: a retired shell drops its resident
    // store now instead of waiting for a barrier poll to notice.
    release_resident_store_locked();
}

SessionStatus Session::status() const noexcept {
    SessionStatus result;
    bool retired = false;
    bool failed = false;
    bool hydrating = false;
    {
        std::lock_guard lock(mutex_);
        retired = retired_;
        failed = terminal_error_.has_value();
        hydrating = hydration_pending_;
        result.source = source_status_;
        result.scopes = scope_status_;
        result.error = terminal_error_;
        if (first_play_owner_ != nullptr)
            result.first_play_recorded = *first_play_owner_;
    }
    result.retired = retired;
    result.failed = failed;
    result.state = retired ? "retired" : (failed ? "failed" : (hydrating ? "selecting" : "active"));
    result.identity = identity_;
    return result;
}

std::optional<Error> Session::unusable_locked() const {
    if (retired_)
        return Error{ErrorCode::closed, "session is retired"};
    if (hydration_pending_)
        return Error{ErrorCode::session_not_ready, "SESSION_NOT_READY"};
    return std::nullopt;
}

bool Session::known_job(const JobRef& ref) const {
    return scheduler_.graph().find(ref).has_value() || store_.lookup(ref) != nullptr;
}

std::vector<JobRef> Session::depends_of_locked(NodeId node) const {
    const JobGraph& graph = scheduler_.graph();
    std::vector<JobRef> refs;
    refs.reserve(graph.depends(node).size());
    for (const NodeId dependency : graph.depends(node))
        refs.push_back(graph.ref(dependency));
    std::sort(refs.begin(), refs.end());
    return refs;
}

NodeId Session::declare_committed_locked(const JobRef& ref) {
    if (const auto found = scheduler_.graph().find(ref))
        return *found;
    const auto* fact = store_.lookup(ref);
    assert(fact != nullptr);
    std::vector<NodeId> depends;
    depends.reserve(fact->depends.size());
    for (const JobRef& dependency : fact->depends)
        depends.push_back(declare_committed_locked(dependency));
    std::sort(depends.begin(), depends.end());
    const std::size_t position = family_index_.position_of(ref.family);
    const Family& family = families_[position];
    return scheduler_.declare(ref, static_cast<std::uint32_t>(position), family.size,
                              std::holds_alternative<EmitBundle>(family.operation), depends, true,
                              false);
}

Result<std::monostate> Session::declare(std::vector<DeclaredJob> jobs) {
    const auto invalid = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
    std::lock_guard lock(mutex_);
    if (auto unusable = unusable_locked())
        return Result<std::monostate>::failure(std::move(*unusable));
    const JobGraph& graph = scheduler_.graph();
    // The whole batch validates before any node is added, so a refused
    // declare leaves the graph untouched. New nodes of the batch take the
    // ids graph.size() + position, in order.
    struct Planned final {
        JobRef ref;
        std::uint32_t family = 0;
        JobSize size = JobSize::normal;
        bool finalizer = false;
        std::vector<NodeId> depends;
        bool committed = false;
    };
    std::vector<Planned> planned;
    std::unordered_map<JobRef, NodeId, JobRefHash> batch;
    std::size_t new_edges = 0;
    for (DeclaredJob& job : jobs) {
        const auto position = family_index_.find(job.ref.family);
        if (!position)
            return invalid("declare references an unknown family");
        const Family& family = families_[*position];
        auto selector_input = decode_selector(job.ref.selector);
        if (!selector_input)
            return Result<std::monostate>::failure(selector_input.error());
        auto selector = validate_selector(family.operation, selector_input.value());
        if (!selector)
            return Result<std::monostate>::failure(selector.error());
        const bool is_bundle = std::holds_alternative<EmitBundle>(family.operation);
        if (job.finalizer != is_bundle)
            return invalid("finalizer is required exactly for emit.bundle");
        std::sort(job.depends.begin(), job.depends.end());
        job.depends.erase(std::unique(job.depends.begin(), job.depends.end()), job.depends.end());
        std::vector<AssetRef> asset_refs;
        collect_asset_refs(family.operation, asset_refs);
        if (auto asset_refs_valid = validate_asset_refs(asset_refs, job.depends); !asset_refs_valid)
            return Result<std::monostate>::failure(asset_refs_valid.error());
        const auto find_node = [&graph, &batch](const JobRef& ref) -> std::optional<NodeId> {
            if (const auto found = graph.find(ref))
                return found;
            if (const auto found = batch.find(ref); found != batch.end())
                return found->second;
            return std::nullopt;
        };
        std::vector<NodeId> depends;
        depends.reserve(job.depends.size());
        for (const JobRef& dependency : job.depends) {
            const auto node = find_node(dependency);
            if (!node)
                return invalid("declare dependency is not declared");
            depends.push_back(*node);
        }
        std::sort(depends.begin(), depends.end());
        if (const auto existing = find_node(job.ref)) {
            const bool declared = *existing < graph.size();
            const std::span<const NodeId> current =
                declared ? graph.depends(*existing)
                         : std::span<const NodeId>(planned[*existing - graph.size()].depends);
            if (!std::equal(current.begin(), current.end(), depends.begin(), depends.end()))
                return Result<std::monostate>::failure(
                    Error{ErrorCode::conflict, "declare conflicts with an existing job"});
            continue;
        }
        if (graph_known_)
            return Result<std::monostate>::failure(
                Error{ErrorCode::conflict, "the job graph is sealed"});
        const auto* fact = store_.lookup(job.ref);
        if (fact != nullptr && fact->depends != job.depends)
            return Result<std::monostate>::failure(
                Error{ErrorCode::conflict, "declare conflicts with a committed job"});
        new_edges += depends.size();
        if (!graph.has_room(planned.size() + 1, new_edges))
            return Result<std::monostate>::failure(
                Error{ErrorCode::overflow, "the job graph is full"});
        batch.emplace(job.ref, static_cast<NodeId>(graph.size() + planned.size()));
        planned.push_back(Planned{std::move(job.ref), static_cast<std::uint32_t>(*position),
                                  family.size, is_bundle, std::move(depends), fact != nullptr});
    }
    for (Planned& job : planned)
        scheduler_.declare(std::move(job.ref), job.family, job.size, job.finalizer, job.depends,
                           job.committed, false);
    return Result<std::monostate>::success();
}

Result<std::monostate> Session::demand(const std::vector<JobRef>& roots, Urgency urgency) {
    {
        std::lock_guard lock(mutex_);
        if (auto unusable = unusable_locked())
            return Result<std::monostate>::failure(std::move(*unusable));
        if (executor_ == nullptr)
            return Result<std::monostate>::failure(
                Error{ErrorCode::terminal, "session has no job executor"});
        std::vector<NodeId> nodes;
        nodes.reserve(roots.size());
        for (const JobRef& root : roots) {
            const auto node = scheduler_.graph().find(root);
            if (!node)
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input, "demand root is not declared"});
            nodes.push_back(*node);
        }
        scheduler_.demand(nodes, urgency, true);
    }
    kick();
    return Result<std::monostate>::success();
}

Result<std::monostate> Session::set_sweep(SweepMode mode) {
    {
        std::lock_guard lock(mutex_);
        if (auto unusable = unusable_locked())
            return Result<std::monostate>::failure(std::move(*unusable));
        if (executor_ == nullptr)
            return Result<std::monostate>::failure(
                Error{ErrorCode::terminal, "session has no job executor"});
        if (mode != SweepMode::off && !graph_known_)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "the sweep needs a complete job graph"});
        scheduler_.set_sweep(mode);
    }
    kick();
    return Result<std::monostate>::success();
}

PollResult Session::poll(std::size_t max_builds) {
    PollResult result;
    std::lock_guard lock(mutex_);
    result.state =
        retired_ ? "retired"
                 : (terminal_error_ ? "failed" : (hydration_pending_ ? "selecting" : "active"));
    result.error = terminal_error_;
    result.source = source_status_;
    if (!identity_reported_) {
        result.identity = identity_;
        identity_reported_ = true;
    }
    result.graph = graph_known_;
    result.sealed = scope_status_.sealed;
    result.complete = scope_status_.complete;
    result.sweep_settled = scheduler_.sweep_settled();
    if (const Error* failure = scheduler_.sweep_failure())
        result.sweep_failure = *failure;
    result.snapshot.state = snapshot_.state;
    result.snapshot.revision = snapshot_.revision;
    result.snapshot.durable_revision = snapshot_.durable_revision;
    result.snapshot.writing_revision = snapshot_.writing_revision;
    result.snapshot.error = snapshot_error_;
    if (retired_ || hydration_pending_)
        return result;
    const JobGraph& graph = scheduler_.graph();
    for (const Settlement& settlement : scheduler_.drain_settled()) {
        SettledRoot root{graph.ref(settlement.node), settlement.ready, std::nullopt};
        if (!settlement.ready)
            root.error = scheduler_.error(settlement.node);
        result.settled.push_back(std::move(root));
    }
    if (max_builds != 0) {
        for (const NodeId node : scheduler_.take_builds(max_builds))
            result.builds.push_back(graph.ref(node));
    }
    return result;
}

Result<std::monostate> Session::finalize(const JobRef& ref, BundleFinalize payload) {
    {
        std::lock_guard lock(mutex_);
        if (auto unusable = unusable_locked())
            return Result<std::monostate>::failure(std::move(*unusable));
        const auto node = scheduler_.graph().find(ref);
        if (!node)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "finalize references an undeclared job"});
        switch (scheduler_.state(*node)) {
        case NodeState::building:
            break;
        case NodeState::ready:
        case NodeState::running:
        case NodeState::committed:
        case NodeState::failed:
            // The first payload wins; a late one is ignored.
            return Result<std::monostate>::success();
        case NodeState::idle:
        case NodeState::waiting:
        case NodeState::needs_build:
            return Result<std::monostate>::failure(
                Error{ErrorCode::conflict, "finalize was not requested for this job"});
        }
        const Family& family = families_[scheduler_.graph().family(*node)];
        auto valid = validate_bundle_finalize(std::get<EmitBundle>(family.operation), ref,
                                              depends_of_locked(*node), payload, store_);
        if (!valid)
            return valid;
        payloads_.emplace(*node, std::move(payload));
        const bool supplied = scheduler_.payload_supplied(*node);
        assert(supplied);
        static_cast<void>(supplied);
    }
    kick();
    return Result<std::monostate>::success();
}

Result<std::monostate> Session::fail_build(const JobRef& ref, std::string message) {
    {
        std::lock_guard lock(mutex_);
        if (auto unusable = unusable_locked())
            return Result<std::monostate>::failure(std::move(*unusable));
        const auto node = scheduler_.graph().find(ref);
        if (!node)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "failBuild references an undeclared job"});
        const NodeState state = scheduler_.state(*node);
        if (state == NodeState::failed)
            return Result<std::monostate>::success();
        if (state != NodeState::building)
            return Result<std::monostate>::failure(
                Error{ErrorCode::conflict, "failBuild needs a build that poll handed out"});
        scheduler_.fail_build(*node, Error{ErrorCode::terminal, std::move(message)});
        update_scope_status();
    }
    update_ticket_states();
    kick();
    return Result<std::monostate>::success();
}

Result<std::vector<JobFailure>> Session::failures() const {
    std::lock_guard lock(mutex_);
    if (auto unusable = unusable_locked())
        return Result<std::vector<JobFailure>>::failure(std::move(*unusable));
    const JobGraph& graph = scheduler_.graph();
    std::vector<JobFailure> failures;
    for (const NodeId node : scheduler_.wanted_failures()) {
        JobFailure failure{graph.ref(node), scheduler_.error(node), std::nullopt};
        if (scheduler_.cause(node) != invalid_node)
            failure.cause = graph.ref(scheduler_.cause(node));
        failures.push_back(std::move(failure));
    }
    return Result<std::vector<JobFailure>>::success(std::move(failures));
}

Result<std::map<JobRef, JobDefinition>>
Session::collect_request_definitions(const RequestPlan& plan) {
    std::map<JobRef, JobDefinition> definitions;
    for (const JobDefinition& definition : plan.jobs) {
        const auto [found, inserted] = definitions.emplace(definition.ref, definition);
        if (!inserted && found->second.depends != definition.depends)
            return Result<std::map<JobRef, JobDefinition>>::failure(
                Error{ErrorCode::conflict, "request definitions conflict"});
        const auto existing = scheduler_.graph().find(definition.ref);
        const auto* fact = store_.lookup(definition.ref);
        if ((existing && depends_of_locked(*existing) != definition.depends) ||
            (fact != nullptr && fact->depends != definition.depends))
            return Result<std::map<JobRef, JobDefinition>>::failure(
                Error{ErrorCode::conflict, "request definition conflicts with existing job"});
    }
    return Result<std::map<JobRef, JobDefinition>>::success(std::move(definitions));
}

Result<std::monostate>
Session::validate_request_definitions(const RequestPlan& plan,
                                      const std::map<JobRef, JobDefinition>& definitions) const {
    const JobGraph& graph = scheduler_.graph();
    for (const JobRef& root : plan.roots) {
        if (!definitions.contains(root) && !known_job(root))
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "request root has no definition"});
    }
    for (const auto& [_, definition] : definitions) {
        for (const JobRef& dependency : definition.depends) {
            if (!definitions.contains(dependency) && !known_job(dependency))
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input, "request dependency has no definition"});
        }
        const Family* family = find_family(definition.ref.family);
        if (family == nullptr)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "request references an unknown family"});
        auto selector_input = decode_selector(definition.ref.selector);
        if (!selector_input)
            return Result<std::monostate>::failure(selector_input.error());
        auto selector = validate_selector(family->operation, selector_input.value());
        if (!selector)
            return Result<std::monostate>::failure(selector.error());
        // The first definition of a job wins: one that is already registered
        // or committed keeps it, and a repeated finalize payload is ignored.
        const bool known = known_job(definition.ref);
        const bool is_bundle = std::holds_alternative<EmitBundle>(family->operation);
        if (definition.finalize.has_value() && !is_bundle)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "finalize is required only for emit.bundle"});
        if (!known && is_bundle && !definition.finalize.has_value())
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "finalize is required only for emit.bundle"});
        if (is_bundle && !known) {
            auto bundle_valid =
                validate_bundle_finalize(std::get<EmitBundle>(family->operation), definition.ref,
                                         definition.depends, *definition.finalize, store_);
            if (!bundle_valid)
                return Result<std::monostate>::failure(bundle_valid.error());
        }
        std::vector<AssetRef> asset_refs;
        collect_asset_refs(family->operation, asset_refs);
        auto asset_refs_valid = validate_asset_refs(asset_refs, definition.depends);
        if (!asset_refs_valid)
            return Result<std::monostate>::failure(asset_refs_valid.error());
        if (graph_known_ && !graph.find(definition.ref))
            return Result<std::monostate>::failure(
                Error{ErrorCode::conflict, "the job graph is sealed"});
    }
    if (graph_known_) {
        const auto sealed_out = [&](const JobRef& ref) { return !graph.find(ref); };
        if (std::any_of(plan.roots.begin(), plan.roots.end(), sealed_out))
            return Result<std::monostate>::failure(
                Error{ErrorCode::conflict, "the job graph is sealed"});
        for (const auto& [_, definition] : definitions) {
            if (std::any_of(definition.depends.begin(), definition.depends.end(), sealed_out))
                return Result<std::monostate>::failure(
                    Error{ErrorCode::conflict, "the job graph is sealed"});
        }
    }
    return Result<std::monostate>::success();
}

Result<std::vector<JobRef>>
Session::resolve_request_order(const std::map<JobRef, JobDefinition>& definitions) const {
    // Kahn resolution with an in-request reverse index: each
    // definition is visited once per dependency edge instead of
    // once per repeated scan-and-find pass over the whole plan.
    std::map<JobRef, std::size_t> unresolved_deps;
    std::map<JobRef, std::vector<JobRef>> request_dependents;
    std::vector<JobRef> resolved;
    resolved.reserve(definitions.size());
    for (const auto& [ref, definition] : definitions) {
        std::size_t pending = 0;
        for (const JobRef& dependency : definition.depends) {
            if (definitions.contains(dependency) && !scheduler_.graph().find(dependency)) {
                ++pending;
                request_dependents[dependency].push_back(ref);
            }
        }
        unresolved_deps.emplace(ref, pending);
        if (pending == 0)
            resolved.push_back(ref);
    }
    for (std::size_t index = 0; index < resolved.size(); ++index) {
        const auto dependents = request_dependents.find(resolved[index]);
        if (dependents == request_dependents.end())
            continue;
        for (const JobRef& dependent : dependents->second) {
            if (--unresolved_deps[dependent] == 0)
                resolved.push_back(dependent);
        }
    }
    if (resolved.size() < definitions.size())
        return Result<std::vector<JobRef>>::failure(
            Error{ErrorCode::invalid_input, "request dependency graph contains a cycle"});
    return Result<std::vector<JobRef>>::success(std::move(resolved));
}

std::optional<Observation> Session::evaluate_roots(const std::vector<NodeId>& roots) const {
    for (const NodeId root : roots) {
        if (scheduler_.state(root) == NodeState::failed)
            return Observation{"failed", scheduler_.error(root)};
    }
    if (terminal_error_)
        return Observation{"failed", terminal_error_};
    const bool ready = std::all_of(roots.begin(), roots.end(), [this](NodeId root) {
        return scheduler_.state(root) == NodeState::committed;
    });
    if (ready)
        return Observation{"ready", std::nullopt};
    return std::nullopt;
}

Result<Ticket> Session::request(RequestPlan plan, Urgency urgency) {
    // The whole admission (validation + publish) runs under mutex_:
    // it reads the graph and store throughout, and completions must
    // not interleave with a half-published request.
    std::unique_lock lock(mutex_);
    if (auto unusable = unusable_locked())
        return Result<Ticket>::failure(std::move(*unusable));
    if (executor_ == nullptr)
        return Result<Ticket>::failure(Error{ErrorCode::terminal, "session has no job executor"});
    if (plan.roots.empty())
        return Result<Ticket>::failure(Error{ErrorCode::invalid_input, "request has no roots"});
    // Dependencies are a set: canonicalize once at admission so live facts,
    // snapshot serialization, and restored-fact definition equality all
    // share the sorted-unique order the snapshot reader requires.
    for (JobDefinition& definition : plan.jobs) {
        std::sort(definition.depends.begin(), definition.depends.end());
        definition.depends.erase(std::unique(definition.depends.begin(), definition.depends.end()),
                                 definition.depends.end());
    }
    if (next_ticket_ == 0)
        return Result<Ticket>::failure(Error{ErrorCode::overflow, "ticket identity overflow"});
    std::sort(plan.roots.begin(), plan.roots.end());
    plan.roots.erase(std::unique(plan.roots.begin(), plan.roots.end()), plan.roots.end());

    auto collected = collect_request_definitions(plan);
    if (!collected)
        return Result<Ticket>::failure(collected.error());
    const std::map<JobRef, JobDefinition> definitions = std::move(collected).value();
    auto validated = validate_request_definitions(plan, definitions);
    if (!validated)
        return Result<Ticket>::failure(validated.error());
    auto ordered = resolve_request_order(definitions);
    if (!ordered)
        return Result<Ticket>::failure(ordered.error());

    // Roots and dependencies that only exist as committed results become
    // nodes first, then each new definition in dependency order.
    const JobGraph& graph = scheduler_.graph();
    const auto declare_known = [&](const JobRef& ref) {
        if (!definitions.contains(ref) && !graph.find(ref))
            declare_committed_locked(ref);
    };
    for (const JobRef& root : plan.roots)
        declare_known(root);
    for (const auto& [_, definition] : definitions) {
        for (const JobRef& dependency : definition.depends)
            declare_known(dependency);
    }
    for (const JobRef& ref : ordered.value()) {
        if (graph.find(ref))
            continue;
        const JobDefinition& definition = definitions.at(ref);
        std::vector<NodeId> depends;
        depends.reserve(definition.depends.size());
        for (const JobRef& dependency : definition.depends)
            depends.push_back(graph.at(dependency));
        std::sort(depends.begin(), depends.end());
        const std::size_t position = family_index_.position_of(ref.family);
        const Family& family = families_[position];
        const bool committed = store_.lookup(ref) != nullptr;
        const bool payload = definition.finalize.has_value() && !committed;
        const NodeId node = scheduler_.declare(
            ref, static_cast<std::uint32_t>(position), family.size,
            std::holds_alternative<EmitBundle>(family.operation), depends, committed, payload);
        if (payload)
            payloads_.emplace(node, *definition.finalize);
    }
    std::vector<NodeId> roots;
    roots.reserve(plan.roots.size());
    for (const JobRef& root : plan.roots)
        roots.push_back(graph.at(root));
    scheduler_.demand(roots, urgency, false);
    update_scope_status();

    const std::uint64_t id = next_ticket_++;
    auto observation = evaluate_roots(roots);
    auto record =
        std::make_shared<Observation>(observation.value_or(Observation{"pending", std::nullopt}));
    if (!observation) {
        ticket_roots_.emplace(id, std::move(roots));
        pending_observations_.emplace(id, record);
    }
    lock.unlock();
    kick();
    return Result<Ticket>::success(Ticket{id, barrier_owner_, std::move(record)});
}

void Session::kick() {
    bool check_source = false;
    bool post = false;
    {
        std::lock_guard lock(mutex_);
        if (retired_ || hydration_pending_ || executor_ == nullptr || !scheduler_.runnable())
            return;
        if (source_status_.state == "unchecked")
            check_source = true;
        else if (source_status_.state != "checking" && !pump_posted_)
            post = pump_posted_ = true;
    }
    if (check_source) {
        // Settles the source state and kicks again once it is known.
        static_cast<void>(check_boot_source());
        return;
    }
    if (!post)
        return;
    std::weak_ptr<Session> weak = weak_from_this();
    auto posted = executor_->post([weak] {
        if (auto session = weak.lock())
            session->schedule_jobs();
    });
    if (!posted) {
        std::lock_guard lock(mutex_);
        pump_posted_ = false;
    }
}

void Session::schedule_jobs() {
    const auto completion_for = [this]() {
        std::weak_ptr<Session> weak = weak_from_this();
        return [weak](const JobRef& completed_ref, Result<PreparedArtifact> result) mutable {
            if (auto session = weak.lock())
                session->complete_job(completed_ref, std::move(result));
        };
    };
    for (;;) {
        struct Dispatch final {
            NodeId node = invalid_node;
            JobRef ref;
            std::shared_ptr<const Operation> operation;
            std::vector<JobRef> depends;
            OperationSelector selector;
            std::optional<BundleFinalize> finalize;
            std::vector<ResolvedDependency> resolved;
        };
        std::optional<Dispatch> dispatch;
        std::optional<Error> admission_error;
        {
            std::lock_guard lock(mutex_);
            pump_posted_ = false;
            // Nothing is admitted until the source state is known.
            if (retired_ || hydration_pending_ || source_status_.state == "unchecked" ||
                source_status_.state == "checking")
                return;
            const std::size_t capacity = admission_capacity();
            std::optional<NodeId> started;
            if (active_job_tasks_ < capacity)
                started = scheduler_.admit(capacity);
            if (!started)
                return;
            const NodeId node = *started;
            const JobGraph& graph = scheduler_.graph();
            const JobRef& ref = graph.ref(node);
            const Family& family = families_[graph.family(node)];
            const auto fail_admitted = [this, node, &admission_error](const Error& error) {
                fail_node(node, &error, ErrorCode::terminal, {});
                terminal_error_ = error;
                scheduler_.fail_pending(error);
                admission_error = error;
            };
            auto operation = std::make_shared<const Operation>(family.operation);
            auto selector_input = decode_selector(ref.selector);
            if (!selector_input) {
                fail_admitted(selector_input.error());
            } else if (auto selected = validate_selector(*operation, selector_input.value());
                       !selected) {
                fail_admitted(selected.error());
            } else {
                Dispatch pending;
                pending.node = node;
                pending.ref = ref;
                pending.operation = std::move(operation);
                pending.depends = depends_of_locked(node);
                pending.selector = std::move(selected).value();
                if (const auto payload = payloads_.find(node); payload != payloads_.end())
                    pending.finalize = payload->second;
                auto basis = store_.working_owner();
                auto resolved = resolve_dependency_owners(*basis, pending.depends);
                if (!resolved) {
                    fail_admitted(resolved.error());
                } else {
                    pending.resolved = std::move(resolved).value();
                    ++active_job_tasks_;
                    dispatch = std::move(pending);
                }
            }
            if (admission_error)
                update_scope_status();
        }
        if (admission_error) {
            update_ticket_states();
            continue;
        }
        if (!dispatch.has_value())
            continue;
        Dispatch pending = std::move(dispatch).value();
        std::vector<DependencyArtifact> artifacts;
        std::optional<Error> dependency_error;
        for (ResolvedDependency& dependency : pending.resolved) {
            auto decoded = dependency.fact->result();
            if (!decoded) {
                dependency_error = decoded.error();
                break;
            }
            artifacts.push_back(DependencyArtifact{dependency.ref, std::move(decoded).value(),
                                                   std::move(dependency.outputs)});
        }
        std::optional<Error> submit_error = dependency_error;
        if (!submit_error) {
            auto queued = executor_->submit(
                pending.ref, pending.operation, pending.depends, source_, std::move(artifacts),
                accounting_, completion_for(), pending.selector, producer_fingerprint_, version_id_,
                pending.finalize, cancelled_);
            if (!queued)
                submit_error = queued.error();
        }
        if (submit_error) {
            {
                std::lock_guard lock(mutex_);
                if (active_job_tasks_ != 0)
                    --active_job_tasks_;
                fail_node(pending.node, &*submit_error, ErrorCode::terminal, {});
                terminal_error_ = *submit_error;
                scheduler_.fail_pending(*submit_error);
                update_scope_status();
            }
            update_ticket_states();
        }
    }
}

std::size_t Session::admission_capacity() const noexcept {
    if (executor_ == nullptr)
        return 0;
    if (mode_ == Mode::batch)
        return executor_->worker_count();
    if (mode_ == Mode::interactive && loading_)
        return executor_->worker_count();
    return std::min<std::size_t>(2, executor_->worker_count());
}

void Session::complete_job(const JobRef& job, Result<PreparedArtifact> result) {
    std::unique_lock lock(mutex_);
    const NodeId node = scheduler_.graph().at(job);
    PreparedArtifact completed;
    if (result)
        completed.job = job;
    if (active_job_tasks_ != 0)
        --active_job_tasks_;
    if (retired_) {
        fail_node(node, nullptr, ErrorCode::cancelled,
                  "production result belongs to a retired session");
        lock.unlock();
        update_ticket_states();
        return;
    }
    if (!result) {
        fail_node(node, &result.error(), ErrorCode::terminal, {});
    } else {
        auto artifact = std::move(result).value();
        auto basis = store_.working_owner();
        const bool basis_frozen = store_.state_frozen();
        // Preparation (including the frozen-basis index clone) runs
        // with mutex_ dropped, so status() and other verbs stay
        // responsive; publish re-validates the basis under the lock.
        lock.unlock();
        auto prepared = store_.prepare_commit(std::move(artifact), basis, basis_frozen);
        lock.lock();
        if (retired_) {
            fail_node(node, nullptr, ErrorCode::cancelled,
                      "production result belongs to a retired session");
            lock.unlock();
            update_ticket_states();
            return;
        }
        if (!prepared) {
            fail_node(node, &prepared.error(), ErrorCode::terminal, {});
        } else if (!store_.publish_commit(std::move(prepared).value())) {
            fail_node(node, nullptr, ErrorCode::conflict,
                      "store changed while artifact was prepared");
            lock.unlock();
            update_ticket_states();
            return;
        } else {
            // The committed outputs replace the finalize payload.
            payloads_.erase(node);
            if (scope_tracker_ready_) {
                const auto groups = scope_root_groups_.find(node);
                if (groups != scope_root_groups_.end()) {
                    for (const std::size_t group : groups->second) {
                        if (scope_group_remaining_[group] != 0)
                            --scope_group_remaining_[group];
                    }
                }
            }
            Family* family = find_family(job.family);
            if (family != nullptr) {
                if (auto* emit_bytes = std::get_if<EmitBytes>(&family->operation);
                    emit_bytes != nullptr)
                    emit_bytes->bytes.reset();
            }
            scheduler_.committed(node);
            ++snapshot_.revision;
            snapshot_.state = SnapshotState::dirty;
        }
    }
    update_scope_status();
    lock.unlock();
    update_ticket_states();
    schedule_jobs();
}

void Session::fail_node(NodeId node, const Error* source, ErrorCode code,
                        std::string_view context) noexcept {
    scheduler_.failed(node, source != nullptr ? *source : Error{code, std::string(context)});
}

void Session::update_ticket_states() noexcept {
    struct Decision final {
        std::uint64_t id = 0;
        Observation observation;
    };
    std::vector<Decision> decisions;
    std::vector<std::uint64_t> settled;
    std::lock_guard lock(mutex_);
    for (const auto& [id, roots] : ticket_roots_) {
        const auto pending = pending_observations_.find(id);
        std::shared_ptr<Observation> record =
            pending == pending_observations_.end() ? nullptr : pending->second.lock();
        if (record == nullptr) {
            settled.push_back(id);
            continue;
        }
        if (auto observation = evaluate_roots(roots)) {
            decisions.push_back(Decision{id, std::move(*observation)});
            settled.push_back(id);
        }
    }
    for (Decision& decision : decisions) {
        const auto pending = pending_observations_.find(decision.id);
        if (pending == pending_observations_.end())
            continue;
        auto record = pending->second.lock();
        if (record == nullptr || record->state != "pending")
            continue;
        *record = std::move(decision.observation);
    }
    for (const std::uint64_t id : settled) {
        ticket_roots_.erase(id);
        pending_observations_.erase(id);
    }
}

void Session::update_scope_status() noexcept {
    if (!scope_status_.sealed || !scope_tracker_ready_)
        return;
    for (; scope_failure_cursor_ < scheduler_.failed_count(); ++scope_failure_cursor_) {
        const auto groups = scope_root_groups_.find(scheduler_.failed_at(scope_failure_cursor_));
        if (groups == scope_root_groups_.end())
            continue;
        for (const std::size_t group : groups->second)
            scope_group_failed_[group] = 1;
    }
    const bool terminal = terminal_error_.has_value();
    const auto state_of = [&](std::size_t group) {
        return (terminal || scope_group_failed_[group])
                   ? "failed"
                   : (scope_group_remaining_[group] == 0 ? "ready" : "pending");
    };
    for (std::size_t index = 0; index < scope_status_.milestones.size(); ++index)
        scope_status_.milestones[index].state = state_of(index);
    scope_status_.complete = state_of(scope_status_.milestones.size());
}

Observation Session::observe(const Ticket& ticket) const {
    // Tickets are bound to their issuing session: a foreign ticket
    // with a coincidentally equal counter never observes this
    // session's unrelated job. The observation itself rides on the
    // ticket record, so a held ticket remains observable after the
    // session has retired its pending interest at settlement.
    if (!ticket.belongs_to(barrier_owner_) || ticket.record() == nullptr)
        return Observation{"failed", Error{ErrorCode::invalid_input, "unknown ticket"}};
    std::lock_guard lock(mutex_);
    return *ticket.record();
}

Result<LookupResult> Session::lookup(const JobRef& ref) const {
    auto selector_input = decode_selector(ref.selector);
    if (!selector_input)
        return Result<LookupResult>::failure(
            Error{ErrorCode::invalid_input, "lookup references an invalid job"});
    std::shared_ptr<const storage::ArtifactFact> fact;
    {
        std::lock_guard lock(mutex_);
        if (hydration_pending_)
            return Result<LookupResult>::failure(
                Error{ErrorCode::session_not_ready, "SESSION_NOT_READY"});
        if (retired_)
            return Result<LookupResult>::failure(Error{ErrorCode::closed, "session is retired"});
        const Family* family = find_family(ref.family);
        if (family == nullptr || !validate_selector(family->operation, selector_input.value()))
            return Result<LookupResult>::failure(
                Error{ErrorCode::invalid_input, "lookup references an invalid job"});
        fact = store_.lookup_owner(ref);
    }
    if (fact == nullptr)
        return Result<LookupResult>::success(LookupResult{"absent", std::nullopt, nullptr});
    LookupResult result;
    result.state = "ready";
    result.fact = LookupFact{fact->depends, fact->paths};
    if (fact->has_metadata()) {
        // Decode after mutex_ is released; the fact owner keeps
        // the packed block alive for the decode.
        auto decoded = fact->result();
        if (!decoded)
            return Result<LookupResult>::failure(decoded.error());
        result.metadata = std::move(decoded).value();
    }
    return Result<LookupResult>::success(std::move(result));
}

bool Session::committed(const JobRef& ref) const {
    std::lock_guard lock(mutex_);
    if (hydration_pending_ || retired_)
        return false;
    return store_.lookup(ref) != nullptr;
}

std::shared_ptr<storage::StoreHandle> Session::store() const {
    std::shared_ptr<std::atomic<bool>> epoch;
    {
        std::lock_guard lock(mutex_);
        if (hydration_pending_)
            return nullptr;
        epoch = store_epoch_;
    }
    return std::shared_ptr<storage::StoreHandle>(new storage::StoreHandle(
        shared_from_this(), identity_.version_id, identity_.generation_id, std::move(epoch)));
}

Result<std::monostate> Session::seal_scopes(ScopePlan scopes) {
    const auto invalid = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
    // Milestones and their roots are canonical (sorted); the complete scope
    // is kept in the given order, which is the sweep order.
    std::set<std::string> names;
    for (ScopeRoots& milestone : scopes.milestones) {
        if (milestone.name.empty() || !names.insert(milestone.name).second)
            return invalid("scope milestone name is empty or repeated");
        std::sort(milestone.roots.begin(), milestone.roots.end());
        if (std::adjacent_find(milestone.roots.begin(), milestone.roots.end()) !=
            milestone.roots.end())
            return invalid("scope repeats a root");
    }
    std::sort(
        scopes.milestones.begin(), scopes.milestones.end(),
        [](const ScopeRoots& left, const ScopeRoots& right) { return left.name < right.name; });
    const std::vector<JobRef> sweep_refs = scopes.complete;
    std::sort(scopes.complete.begin(), scopes.complete.end());
    if (std::adjacent_find(scopes.complete.begin(), scopes.complete.end()) != scopes.complete.end())
        return invalid("complete scope repeats a root");
    std::vector<MilestoneStatus> statuses;
    statuses.reserve(scopes.milestones.size());
    for (const ScopeRoots& milestone : scopes.milestones)
        statuses.push_back(MilestoneStatus{milestone.name, "pending", std::nullopt});

    std::unique_lock lock(mutex_);
    if (auto unusable = unusable_locked())
        return Result<std::monostate>::failure(std::move(*unusable));
    if (scope_status_.sealed)
        return Result<std::monostate>::failure(
            Error{ErrorCode::conflict, "session scopes are already sealed"});
    const JobGraph& graph = scheduler_.graph();
    std::vector<std::vector<NodeId>> groups(scopes.milestones.size() + 1);
    const auto resolve = [&graph](const std::vector<JobRef>& roots, std::vector<NodeId>& nodes) {
        nodes.reserve(roots.size());
        for (const JobRef& root : roots) {
            const auto node = graph.find(root);
            if (!node)
                return false;
            nodes.push_back(*node);
        }
        return true;
    };
    bool declared = true;
    for (std::size_t index = 0; index < scopes.milestones.size(); ++index)
        declared = declared && resolve(scopes.milestones[index].roots, groups[index]);
    declared = declared && resolve(scopes.complete, groups.back());
    auto sweep_order = std::make_shared<std::vector<NodeId>>();
    declared = declared && resolve(sweep_refs, *sweep_order);
    if (!declared)
        return invalid("scope root is not declared");
    auto tracker = build_scope_tracker(
        groups, [this](NodeId node) { return scheduler_.state(node) == NodeState::committed; });
    auto family_names = std::make_shared<std::vector<std::string>>();
    family_names->reserve(families_.size());
    for (const Family& family : families_)
        family_names->push_back(family.name);
    graph_section_ = std::make_shared<const storage::SnapshotGraph>(
        [graph = scheduler_.graph_owner(), family_names, order = sweep_order] {
            return storage::encode_graph(*graph, *family_names, *order);
        });
    scopes_owner_ = std::make_shared<const ScopePlan>(std::move(scopes));
    scope_status_.sealed = true;
    scope_status_.milestones = std::move(statuses);
    scope_root_groups_ = std::move(tracker.root_groups);
    scope_group_remaining_ = std::move(tracker.remaining);
    scope_group_failed_ = std::move(tracker.failed);
    scope_tracker_ready_ = true;
    scope_failure_cursor_ = 0;
    graph_known_ = true;
    scheduler_.set_sweep_order(std::move(sweep_order));
    update_scope_status();
    ++snapshot_.revision;
    snapshot_.state = SnapshotState::dirty;
    return Result<std::monostate>::success();
}

SourceOfferResult Session::offer_source(rom::SourceOwner source) {
    if (source == nullptr || source->bytes() == nullptr)
        return SourceOfferResult{"rejected",
                                 Error{ErrorCode::invalid_input, "source offer is empty"}};
    if (source->sha1() != identity_.rom_sha1) {
        std::lock_guard lock(mutex_);
        if (retired_)
            return SourceOfferResult{"rejected", Error{ErrorCode::closed, "session is retired"}};
        source_status_ = SourceStatus{
            "failed", Error{ErrorCode::source_mismatch, "offered source identity does not match"}};
        return SourceOfferResult{"rejected", Error{ErrorCode::source_mismatch,
                                                   "offered source identity does not match"}};
    }
    {
        std::lock_guard lock(mutex_);
        if (retired_)
            return SourceOfferResult{"rejected", Error{ErrorCode::closed, "session is retired"}};
        if (scope_status_.sealed && scope_status_.complete == "ready")
            return SourceOfferResult{"unused", std::nullopt};
        if (hydration_pending_) {
            pending_offered_source_ = std::move(source);
            return SourceOfferResult{"accepted", std::nullopt};
        }
        if (source_token_)
            return SourceOfferResult{
                "rejected", Error{ErrorCode::conflict, "source acquisition is already active"}};
    }
    if (!source->bytes()->ensure_charge(accounting_, storage::ByteCategory::source)) {
        std::lock_guard lock(mutex_);
        source_status_ =
            SourceStatus{"failed", Error{ErrorCode::overflow, "source accounting overflow"}};
        return SourceOfferResult{"rejected",
                                 Error{ErrorCode::overflow, "source accounting overflow"}};
    }
    std::unique_lock lock(mutex_);
    if (retired_)
        return SourceOfferResult{"rejected", Error{ErrorCode::closed, "session is retired"}};
    source_ = std::move(source);
    source_status_ = SourceStatus{"ready", std::nullopt};
    lock.unlock();
    kick();
    return SourceOfferResult{"accepted", std::nullopt};
}

SourceStatus Session::check_boot_source() {
    std::unique_lock lock(mutex_);
    SourceStatus result;
    bool launch = false;
    {
        if (retired_)
            return SourceStatus{"retired", Error{ErrorCode::closed, "session is retired"}};
        if (source_status_.state != "unchecked") {
            result = source_status_;
        } else if (hydration_pending_) {
            source_check_requested_ = true;
            source_status_ = SourceStatus{"checking", std::nullopt};
            result = source_status_;
        } else {
            begin_source_check_locked(SourceStatus{
                "failed", Error{ErrorCode::source_required, "boot source is not bound"}});
            result = source_status_;
            launch = source_check_pending_;
        }
    }
    lock.unlock();
    if (launch)
        launch_source_check();
    else
        kick();
    return result;
}

void Session::begin_source_check_locked(SourceStatus missing_binding_status) {
    if (source_ != nullptr) {
        source_status_ = SourceStatus{"ready", std::nullopt};
        return;
    }

    if (scope_status_.sealed && scope_status_.complete == "ready") {
        source_status_ = SourceStatus{"not_needed", std::nullopt};
        return;
    }
    if (!binding_) {
        source_status_ = std::move(missing_binding_status);
        return;
    }
    source_check_pending_ = true;
    ++active_source_tasks_;
    source_status_ = SourceStatus{"checking", std::nullopt};
}

void Session::launch_source_check() noexcept {
    std::shared_ptr<const SourceBinding> binding;
    {
        std::lock_guard lock(mutex_);
        if (!source_check_pending_ || retired_)
            return;
        source_check_pending_ = false;
        binding = binding_;
    }

    SourceInput input;
    std::optional<std::string> zip_entry;
    if (const auto* external = std::get_if<ExternalPathBinding>(binding.get())) {
        input = ExternalPath{external->path};
        if (const auto* entry = std::get_if<std::string>(&external->zip_entry))
            zip_entry = *entry;
    } else {
        const auto* managed = std::get_if<ManagedArchiveBinding>(binding.get());
        assert(managed != nullptr);
        if (managed->rom_sha1 != identity_.rom_sha1) {
            SourceStatus failure{
                "failed", Error{ErrorCode::source_mismatch, "managed source identity mismatch"}};
            {
                std::lock_guard lock(mutex_);
                if (active_source_tasks_ != 0)
                    --active_source_tasks_;
                source_status_ = std::move(failure);
            }
            kick();
            return;
        }
        input = ManagedArchive{managed->relative_path};
        zip_entry = managed->zip_entry;
    }
    {
        std::lock_guard lock(mutex_);
        source_zip_entry_ = std::move(zip_entry);
    }
    auto submitted =
        submit_tracked(source_token_, ReadFully{epoch_, std::move(input), cancelled_,
                                                std::make_shared<std::atomic<std::uint64_t>>(0),
                                                accounting_, storage::ByteCategory::source});
    if (!submitted.result && submitted.current) {
        {
            std::lock_guard lock(mutex_);
            if (active_source_tasks_ != 0)
                --active_source_tasks_;
            source_status_ = SourceStatus{"failed", submitted.result.error()};
        }
        kick();
    }
}

Result<std::monostate> Session::set_loading(bool loading) {
    std::unique_lock lock(mutex_);
    bool hydrating = false;
    {
        if (retired_)
            return Result<std::monostate>::failure(Error{ErrorCode::closed, "session is retired"});
        // The policy is recorded state consumed by later admissions, so it
        // is accepted while snapshot hydration is pending (the application
        // syncs it from boot, before hydration settles on a warm reopen);
        // only the job pump waits for hydration to finish.
        hydrating = hydration_pending_;
        loading_ = loading;
    }
    lock.unlock();
    if (!hydrating)
        kick();
    return Result<std::monostate>::success();
}

Result<std::monostate> Session::record_first_play(const std::string& scope_name) {
    auto prepared = std::make_shared<const std::string>(scope_name);
    std::lock_guard lock(mutex_);
    if (retired_)
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "session is retired"});
    if (!scope_status_.sealed)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "session scopes are not sealed"});
    const auto scope = std::find_if(
        scope_status_.milestones.begin(), scope_status_.milestones.end(),
        [&scope_name](const MilestoneStatus& value) { return value.name == scope_name; });
    if (scope == scope_status_.milestones.end() || scope->state != "ready")
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "first-play scope is unknown or not ready"});
    if (first_play_owner_ != nullptr && *first_play_owner_ == scope_name)
        return Result<std::monostate>::success();
    first_play_owner_ = std::move(prepared);
    ++snapshot_.revision;
    snapshot_.state = SnapshotState::dirty;
    return Result<std::monostate>::success();
}

Result<Barrier> Session::retire() {
    std::unique_lock lock(mutex_);
    std::optional<IoToken> source_token;
    std::optional<IoToken> hydration_token;
    std::optional<IoToken> write_token;
    std::optional<IoToken> rotate_token;
    rom::SourceOwner source;
    std::optional<rom::SourceOwner> pending_source;
    Barrier barrier;
    {
        if (retired_ && barrier_.has_value())
            return Result<Barrier>::success(Barrier(barrier_.value(), barrier_owner_));
        if (next_barrier_ == 0)
            return Result<Barrier>::failure(
                Error{ErrorCode::overflow, "session barrier identity exhausted"});
        barrier_ = next_barrier_++;
        barrier = Barrier(*barrier_, barrier_owner_);
        retired_ = true;
        cancelled_->store(true, std::memory_order_release);
        store_epoch_->store(false);
        if (source_check_pending_) {
            source_check_pending_ = false;
            if (active_source_tasks_ != 0)
                --active_source_tasks_;
        }
        source_token = source_token_;
        hydration_token = hydration_token_;
        write_token = write_token_;
        rotate_token = rotate_token_;
        source = std::move(source_);
        pending_source = std::move(pending_offered_source_);
        snapshot_permit_.revoke();
        // Pending records still held by ticket handles settle as
        // cancelled in place; settled records are untouched. The
        // session then drops its weak pending references entirely.
        for (auto& [_, pending] : pending_observations_) {
            if (auto record = pending.lock(); record != nullptr && record->state == "pending") {
                record->state = "cancelled";
                record->error = Error{ErrorCode::cancelled, "session is retired"};
            }
        }
        pending_observations_.clear();
        ticket_roots_.clear();
        // Planning data is dead at retirement: nothing is admitted any
        // more, and jobs still running settle through complete_job.
        payloads_.clear();
        snapshot_.state = SnapshotState::closed;
        // Already settled at retirement: release resident-store
        // ownership now instead of holding a whole generation for
        // later holders to discover.
        release_resident_store_locked();
        scheduler_.fail_pending(Error{ErrorCode::cancelled, "session is retired"});
        static_cast<void>(scheduler_.drain_settled());
    }
    lock.unlock();
    if (source_token)
        host_->cancel(*source_token);
    if (hydration_token)
        host_->cancel(*hydration_token);
    if (write_token)
        host_->cancel(*write_token);
    if (rotate_token)
        host_->cancel(*rotate_token);
    return Result<Barrier>::success(std::move(barrier));
}

Result<Barrier> Session::quiesce() {
    std::lock_guard lock(mutex_);
    // retire() is the only path that sets barrier_ (and retired_):
    // a missing barrier here means the session was never retired.
    if (!retired_ || !barrier_) {
        return Result<Barrier>::failure(
            Error{ErrorCode::invalid_input, "session must be retired before quiescence"});
    }
    return Result<Barrier>::success(Barrier(*barrier_, barrier_owner_));
}

void Session::release_resident_store_locked() noexcept {
    if (retired_ && active_source_tasks_ == 0)
        store_.release();
}

BarrierStatus Session::barrier_status(const Barrier& barrier) noexcept {
    std::lock_guard lock(mutex_);
    if (!barrier_ || *barrier_ != barrier.value() || !barrier.belongs_to(barrier_owner_)) {
        return BarrierStatus{"failed", Error{ErrorCode::invalid_input, "unknown barrier"}};
    }
    if (active_source_tasks_ != 0)
        return BarrierStatus{"pending", std::nullopt};
    // Settlement proof: no physical source user remains, so the
    // resident store is no longer needed by this session. Bodies
    // retained independently stay alive through their own owners.
    release_resident_store_locked();
    return BarrierStatus{"ready", std::nullopt};
}

SnapshotStatus Session::snapshot_status() const {
    SnapshotStatus result;
    std::lock_guard lock(mutex_);
    result.state = snapshot_.state;
    result.revision = snapshot_.revision;
    result.durable_revision = snapshot_.durable_revision;
    result.writing_revision = snapshot_.writing_revision;
    result.error = snapshot_error_;
    return result;
}

bool Session::hydrating() const noexcept {
    std::lock_guard lock(mutex_);
    return hydration_pending_;
}

SessionStatistics Session::statistics() const noexcept {
    std::lock_guard lock(mutex_);
    SessionStatistics result;
    result.source_bytes = accounting_->get(storage::ByteCategory::source);
    result.index_bytes = accounting_->get(storage::ByteCategory::index);
    result.resident_packed_bytes = accounting_->get(storage::ByteCategory::resident_packed);
    result.prepared_bytes = accounting_->get(storage::ByteCategory::prepared);
    result.active_logical_bytes = accounting_->get(storage::ByteCategory::active_logical);
    result.snapshot_extra_bytes = accounting_->get(storage::ByteCategory::snapshot_extra);
    result.committed_jobs = store_.fact_count();
    const SchedulerStatistics scheduler = scheduler_.statistics();
    result.queued_jobs = scheduler.queued;
    result.running_jobs = scheduler.running;
    result.prepared_jobs = 0;
    result.worker_count = executor_ == nullptr ? 0 : executor_->worker_count();
    return result;
}

Result<std::uint64_t> Session::flush() {
    std::unique_lock lock(mutex_);
    storage::SnapshotCut cut;
    std::shared_ptr<const ScopePlan> scopes;
    std::shared_ptr<const std::string> first_play;
    std::uint64_t target_revision = 0;
    {
        if (retired_)
            return Result<std::uint64_t>::failure(Error{ErrorCode::closed, "session is retired"});
        if (snapshot_read_failed_)
            return Result<std::uint64_t>::failure(
                Error{ErrorCode::persistence,
                      "existing snapshot could not be read; refusing to overwrite it"});
        if (hydration_pending_)
            return Result<std::uint64_t>::failure(
                Error{ErrorCode::invalid_input, "session snapshot hydration is pending"});
        if (snapshot_capture_pending_ || write_token_ || rotate_token_)
            return Result<std::uint64_t>::success(
                snapshot_.writing_revision.value_or(snapshot_.revision));
        target_revision = snapshot_.revision;
        if (snapshot_.state == SnapshotState::clean && snapshot_.durable_revision &&
            *snapshot_.durable_revision >= target_revision)
            return Result<std::uint64_t>::success(target_revision);
        cut.revision = target_revision;
        cut.store_owner = store_.freeze();
        scopes = scopes_owner_;
        cut.graph = graph_section_;
        first_play = first_play_owner_;
        snapshot_capture_pending_ = true;
        snapshot_permit_ = EpochPermit{};
        snapshot_.writing_revision = target_revision;
        snapshot_.state = SnapshotState::writing;
        snapshot_error_.reset();
    }
    cut.identity = identity_;
    lock.unlock();
    std::weak_ptr<Session> weak = weak_from_this();
    auto posted = executor_->post([weak, cut = std::move(cut), scopes = std::move(scopes),
                                   first_play = std::move(first_play)]() mutable {
        if (auto session = weak.lock())
            session->submit_snapshot_cut(std::move(cut), scopes, first_play);
    });
    if (!posted) {
        std::lock_guard guard(mutex_);
        snapshot_capture_pending_ = false;
        fail_snapshot(posted.error());
        return Result<std::uint64_t>::failure(posted.error());
    }
    return Result<std::uint64_t>::success(target_revision);
}

void Session::submit_snapshot_cut(storage::SnapshotCut cut,
                                  const std::shared_ptr<const ScopePlan>& scopes,
                                  const std::shared_ptr<const std::string>& first_play) noexcept {
    try {
        if (scopes != nullptr) {
            storage::SnapshotCut::Scopes prepared;
            prepared.complete = scopes->complete;
            for (const ScopeRoots& milestone : scopes->milestones)
                prepared.milestones.emplace_back(milestone.name, milestone.roots);
            cut.scopes = std::move(prepared);
        }
        if (first_play != nullptr)
            cut.first_play_scope = *first_play;
        auto cursor = storage::SnapshotCursor::create(std::move(cut), accounting_);
        if (!cursor) {
            std::lock_guard lock(mutex_);
            snapshot_capture_pending_ = false;
            if (!retired_)
                fail_snapshot(cursor.error());
            else
                snapshot_.writing_revision.reset();
            return;
        }
        const std::string base = identity_.version_id + "/cache.zip";
        auto stream = std::move(cursor).value();
        {
            std::lock_guard lock(mutex_);
            snapshot_capture_pending_ = false;
            if (retired_) {
                snapshot_.writing_revision.reset();
                snapshot_.state = SnapshotState::closed;
                return;
            }
        }
        auto submitted =
            submit_tracked(write_token_, WriteOwned{epoch_, base + ".new", std::move(stream),
                                                    std::chrono::milliseconds(0)});
        if (!submitted.result && submitted.current) {
            std::lock_guard lock(mutex_);
            if (!retired_)
                fail_snapshot(submitted.result.error());
        }
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (const std::exception& error) {
        std::lock_guard lock(mutex_);
        snapshot_capture_pending_ = false;
        if (!retired_)
            fail_snapshot(Error{ErrorCode::terminal, error.what()});
        else
            snapshot_.writing_revision.reset();
    } catch (...) {
        std::lock_guard lock(mutex_);
        snapshot_capture_pending_ = false;
        if (!retired_)
            fail_snapshot(Error{ErrorCode::terminal, "snapshot coordinator failed"});
        else
            snapshot_.writing_revision.reset();
    }
}

} // namespace portemon::runtime::producer
