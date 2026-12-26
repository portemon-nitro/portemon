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

#if defined(__linux__) && defined(__GLIBC__)
#include <malloc.h>
#endif

namespace portemon::runtime::producer {
namespace {

constexpr std::size_t source_read_chunk_size = 256U * 1024U;

// Staged incremental scope accounting, built before the scopes are
// installed under the session lock: group indices follow the
// milestone order with the complete group last, and remaining counts
// exclude roots already committed at seal time.
struct ScopeTrackerBuild final {
    std::map<JobRef, std::vector<std::size_t>> root_groups;
    std::vector<std::size_t> remaining;
    std::vector<char> failed;
};

template <typename HasFact>
ScopeTrackerBuild
build_scope_tracker(const std::vector<std::pair<std::string, std::vector<JobRef>>>& milestones,
                    const std::vector<JobRef>& complete, HasFact has_fact) {
    ScopeTrackerBuild build;
    build.remaining.reserve(milestones.size() + 1);
    build.failed.assign(milestones.size() + 1, 0);
    const auto account = [&build, &has_fact](const std::vector<JobRef>& roots, std::size_t group) {
        std::size_t remaining = 0;
        for (const JobRef& root : roots) {
            build.root_groups[root].push_back(group);
            if (!has_fact(root))
                ++remaining;
        }
        build.remaining.push_back(remaining);
    };
    for (std::size_t index = 0; index < milestones.size(); ++index)
        account(milestones[index].second, index);
    account(complete, milestones.size());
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
                                                const std::vector<Family>& families) {
    for (const auto& [ref, fact] : state.facts) {
        static_cast<void>(fact);
        const auto family =
            std::find_if(families.begin(), families.end(),
                         [&ref](const Family& item) { return item.name == ref.family; });
        if (family == families.end())
            return Result<std::monostate>::failure(
                Error{ErrorCode::codec, "snapshot job family is absent from selected profile"});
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

Result<std::monostate> validate_bundle_finalize(const EmitBundle& bundle,
                                                const JobDefinition& definition,
                                                const storage::GenerationStore& store) {
    const auto invalid = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
    std::set<std::string> roles;
    for (const BundleOutput& output : bundle.outputs)
        roles.insert(output.role);
    std::set<std::string> record_roles;
    for (const BundleRecord& record : definition.finalize->records) {
        if (!record_roles.insert(record.role).second)
            return invalid("finalize records contain a duplicate role");
        if (record.bytes_kind) {
            if (record.bytes == nullptr || record.bytes->size() > 4096U ||
                !std::all_of(record.bytes->bytes().begin(), record.bytes->bytes().end(),
                             [](std::byte value) {
                                 const auto character = static_cast<unsigned char>(value);
                                 return character >= 0x20U && character <= 0x7eU;
                             }))
                return invalid("finalize bytes record is outside the marker bounds");
        }
    }
    if (record_roles != roles)
        return invalid("finalize records do not cover the frozen output roles");
    if (!std::is_sorted(definition.finalize->references.begin(),
                        definition.finalize->references.end()) ||
        std::adjacent_find(definition.finalize->references.begin(),
                           definition.finalize->references.end()) !=
            definition.finalize->references.end())
        return invalid("finalize references must be sorted and unique");
    for (const JobRef& dependency : definition.depends) {
        if (store.lookup(dependency) == nullptr)
            return invalid("finalize dependencies must be committed before admission");
    }
    std::set<std::string> resolvable;
    for (const BundleOutput& output : bundle.outputs) {
        if (output.id_binding) {
            // Admission resolves id-bound paths through the same
            // authority execution uses (bundle_id_stem over the
            // validated selector), never a second parse of canonical
            // selector text.
            auto selector_input = decode_selector(definition.ref.selector);
            if (!selector_input)
                return invalid("finalize id output requires a valid selector");
            auto selected = validate_selector(Operation{bundle}, selector_input.value());
            if (!selected)
                return invalid("finalize id output requires a valid selector");
            auto stem = bundle_id_stem(selected.value());
            if (!stem)
                return Result<std::monostate>::failure(stem.error());
            resolvable.insert(output.id_binding->directory + std::move(stem).value() +
                              output.id_binding->suffix);
        } else {
            resolvable.insert(output.path);
        }
    }
    std::set<JobRef> visited;
    std::vector<JobRef> pending(definition.depends.begin(), definition.depends.end());
    while (!pending.empty()) {
        const JobRef ref = pending.back();
        pending.pop_back();
        if (!visited.insert(ref).second)
            continue;
        const auto* fact = store.lookup(ref);
        if (fact == nullptr)
            return invalid("finalize dependencies must be committed before admission");
        resolvable.insert(fact->paths.begin(), fact->paths.end());
        pending.insert(pending.end(), fact->depends.begin(), fact->depends.end());
    }
    for (const std::string& reference : definition.finalize->references) {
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
      binding_(binding ? std::make_shared<const SourceBinding>(std::move(*binding)) : nullptr),
      restore_(std::move(restore)), epoch_{epoch}, identity_(std::move(identity)),
      producer_fingerprint_(std::make_shared<const std::string>(identity_.producer_id)),
      version_id_(std::make_shared<const std::string>(identity_.version_id)) {}

Session::~Session() = default;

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
    if (std::holds_alternative<OpenReadCompletion>(completion) ||
        std::holds_alternative<ReadRangeCompletion>(completion) ||
        std::holds_alternative<CloseReadCompletion>(completion)) {
        if (auto* opened = std::get_if<OpenReadCompletion>(&completion))
            process_open_read(std::move(*opened));
        else if (auto* range = std::get_if<ReadRangeCompletion>(&completion))
            process_read_range(std::move(*range));
        else if (auto* closed = std::get_if<CloseReadCompletion>(&completion))
            process_close_read(*closed);
        launch_source_check();
        return;
    }
    if (auto* read = std::get_if<ReadOwnedCompletion>(&completion)) {
        {
            std::lock_guard lock(mutex_);
            if (!hydration_token_ || read->token != *hydration_token_)
                return;
        }
        // Hydrate and validate with no lock held, so status() and
        // the other verbs stay responsive for the whole restore.
        std::optional<storage::HydratedCandidate> candidate;
        std::optional<Error> failure;
        bool omitted_facts = false;
        if (read->result) {
            auto archive = read->result.value();
            if (!archive->ensure_charge(accounting_, storage::ByteCategory::snapshot_extra)) {
                failure = Error{ErrorCode::overflow, "snapshot accounting overflow"};
            } else {
                auto hydrated =
                    storage::hydrate_candidate(std::move(archive), identity_, accounting_);
                if (!hydrated) {
                    failure = hydrated.error();
                } else {
                    auto& store = hydrated.value().store;
                    const auto restored_state = store.state_owner();
                    auto selectors = check_restored_selectors(*restored_state, families_);
                    if (!selectors) {
                        failure = selectors.error();
                    } else {
                        auto restored_omit = store.omit(restore_.omit);
                        if (!restored_omit) {
                            failure = restored_omit.error();
                        } else {
                            omitted_facts = restored_omit.value();
                            candidate = std::move(hydrated).value();
                        }
                    }
                }
            }
        } else {
            failure = read->result.error();
        }
        std::vector<ScopeRoots> prepared_milestones;
        std::vector<MilestoneStatus> prepared_statuses;
        std::shared_ptr<const ScopePlan> prepared_scopes;
        std::shared_ptr<const std::string> prepared_first_play;
        std::optional<ScopeTrackerBuild> prepared_tracker;
        if (candidate && candidate->scopes) {
            ScopePlan scopes;
            prepared_milestones.reserve(candidate->scopes->milestones.size());
            prepared_statuses.reserve(candidate->scopes->milestones.size());
            for (auto& [name, roots] : candidate->scopes->milestones) {
                prepared_milestones.push_back(ScopeRoots{name, roots});
                prepared_statuses.push_back(MilestoneStatus{name, "pending", std::nullopt});
            }
            prepared_tracker =
                build_scope_tracker(candidate->scopes->milestones, candidate->scopes->complete,
                                    [&candidate](const JobRef& ref) {
                                        return candidate->store.lookup(ref) != nullptr;
                                    });
            scopes.milestones = std::move(prepared_milestones);
            scopes.complete = std::move(candidate->scopes->complete);
            prepared_scopes = std::make_shared<const ScopePlan>(std::move(scopes));
            if (candidate->first_play_scope)
                prepared_first_play =
                    std::make_shared<const std::string>(*candidate->first_play_scope);
        }
        rom::SourceOwner pending_source;
        {
            std::lock_guard lock(mutex_);
            if (pending_offered_source_)
                pending_source = *pending_offered_source_;
        }
        const bool pending_source_charged =
            pending_source == nullptr ||
            pending_source->bytes()->ensure_charge(accounting_, storage::ByteCategory::source);
        SourceStatus pending_not_needed{"not_needed", std::nullopt};
        SourceStatus pending_failed{"failed",
                                    Error{ErrorCode::overflow, "source accounting overflow"}};
        SourceStatus pending_ready{"ready", std::nullopt};
        SourceStatus missing_binding{"failed",
                                     Error{ErrorCode::source_required, "boot source is not bound"}};
        const bool has_hydration_failure = failure.has_value();
        const bool snapshot_missing =
            has_hydration_failure && failure->code == ErrorCode::not_found;
        {
            std::unique_lock lock(mutex_);
            if (!hydration_token_ || read->token != *hydration_token_)
                return;
            hydration_token_.reset();
            hydration_pending_ = false;
            if (retired_) {
                snapshot_.state = SnapshotState::closed;
                return;
            }
            if (candidate) {
                store_ = std::move(candidate->store);
                snapshot_.revision = candidate->revision;
                snapshot_.durable_revision =
                    omitted_facts ? std::nullopt
                                  : std::optional<std::uint64_t>(candidate->revision);
                snapshot_.state = SnapshotState::clean;
                snapshot_error_.reset();
                if (candidate->scopes) {
                    scope_status_.sealed = true;
                    scopes_owner_ = std::move(prepared_scopes);
                    scope_status_.milestones = std::move(prepared_statuses);
                    first_play_owner_ = std::move(prepared_first_play);
                    if (prepared_tracker) {
                        scope_root_groups_ = std::move(prepared_tracker->root_groups);
                        scope_group_remaining_ = std::move(prepared_tracker->remaining);
                        scope_group_failed_ = std::move(prepared_tracker->failed);
                        scope_tracker_ready_ = true;
                        scope_definition_dirty_ = true;
                        scope_scan_failures_ = 0;
                    }
                    update_scope_status();
                    if (first_play_owner_ != nullptr) {
                        const auto recorded = std::find_if(
                            scope_status_.milestones.begin(), scope_status_.milestones.end(),
                            [this](const MilestoneStatus& milestone) {
                                return milestone.name == *first_play_owner_;
                            });
                        if (recorded == scope_status_.milestones.end() ||
                            recorded->state != "ready")
                            first_play_owner_.reset();
                    }
                }
            } else if (has_hydration_failure && !snapshot_missing) {
                // An unreadable existing snapshot is not "no
                // snapshot": latch the failure (visible through
                // snapshot_status). Only an io read failure refuses
                // later flushes, so a transient disk or permission
                // error cannot destroy a good cache; identity and
                // parse failures mean the file on disk is not a
                // usable snapshot for this profile and rebuilding
                // (overwriting it) is the recovery path.
                if (failure->code == ErrorCode::io)
                    snapshot_read_failed_ = true;
                fail_snapshot(std::move(failure).value());
            }
            if (omitted_facts)
                snapshot_.durable_revision.reset();
            if (pending_offered_source_) {
                if (scope_status_.sealed && scope_status_.complete == "ready") {
                    pending_offered_source_.reset();
                    if (source_check_requested_)
                        source_status_ = std::move(pending_not_needed);
                } else if (!pending_source_charged) {
                    pending_offered_source_.reset();
                    source_status_ = std::move(pending_failed);
                } else {
                    source_ = std::move(*pending_offered_source_);
                    pending_offered_source_.reset();
                    source_status_ = std::move(pending_ready);
                }
            }
            if (source_check_requested_) {
                source_check_requested_ = false;
                source_status_ = SourceStatus{};
                begin_source_check_locked(std::move(missing_binding));
            }
            update_scope_status();
            lock.unlock();
            update_ticket_states();
        }
        launch_source_check();
        return;
    }
    if (auto* written = std::get_if<WriteOwnedCompletion>(&completion)) {
        const std::string base = identity_.version_id + "/cache.zip";
        const std::string stage_path = base + ".new";
        bool retired = false;
        bool failed = false;
        Error write_failure{ErrorCode::persistence, "snapshot write failed"};
        EpochPermit permit;
        {
            std::lock_guard lock(mutex_);
            if (!write_token_ || written->token != *write_token_)
                return;
            write_token_.reset();
            retired = retired_;
            if (!written->result) {
                failed = true;
                write_failure = written->result.error();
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
        auto rotation =
            submit_tracked(rotate_token_, RotateOwned{written->owner, base, stage_path,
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
        return;
    }
    if (auto* rotated = std::get_if<RotateOwnedCompletion>(&completion)) {
        const std::string stage_path = identity_.version_id + "/cache.zip.new";
        bool remove_stage = false;
        bool published_idle = false;
        {
            std::lock_guard lock(mutex_);
            if (!rotate_token_ || rotated->token != *rotate_token_)
                return;
            rotate_token_.reset();
            if (!rotated->result || !rotated->result.value().published) {
                if (retired_) {
                    snapshot_.state = SnapshotState::closed;
                    snapshot_.writing_revision.reset();
                } else {
                    fail_snapshot(rotated->result
                                      ? Error{ErrorCode::persistence, "snapshot rotation failed"}
                                      : rotated->result.error());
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
        launch_source_check();
        return;
    }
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

void Session::process_open_read(OpenReadCompletion completion) noexcept {
    const auto fail_source = [this](Error error) {
        std::lock_guard lock(mutex_);
        source_status_ = SourceStatus{"failed", std::move(error)};
    };
    ReadLease lease;
    OperationOwner owner;
    bool retired = false;
    {
        std::lock_guard lock(mutex_);
        if (!source_token_ || completion.token != *source_token_)
            return;
        source_token_.reset();
        if (!completion.result) {
            if (active_source_tasks_ != 0)
                --active_source_tasks_;
            source_status_ = SourceStatus{"failed", completion.result.error()};
            release_resident_store_locked();
            return;
        }
        lease = completion.result.value();
        owner = completion.owner;
        source_lease_ = lease;
        source_owner_ = owner;
        retired = retired_;
    }
    if (retired) {
        close_source();
        return;
    }
    if (lease.size > std::numeric_limits<std::size_t>::max()) {
        fail_source(Error{ErrorCode::overflow, "source size exceeds address space"});
        close_source();
        return;
    }
    auto created = storage::BufferBuilder::create(static_cast<std::size_t>(lease.size), accounting_,
                                                  storage::ByteCategory::source);
    if (!created) {
        fail_source(std::move(created.error()));
        close_source();
        return;
    }
    auto builder = std::move(created).value();
    if (auto resized = builder.resize(static_cast<std::size_t>(lease.size)); !resized) {
        fail_source(resized.error());
        close_source();
        return;
    }
    if (lease.size == 0) {
        if (auto sealed = std::move(builder).seal(); sealed) {
            finish_source_bytes(std::move(sealed).value());
        } else {
            fail_source(std::move(sealed.error()));
        }
        close_source();
        return;
    }
    const std::size_t length =
        static_cast<std::size_t>(std::min<std::uint64_t>(lease.size, source_read_chunk_size));
    {
        std::lock_guard lock(mutex_);
        source_builder_ = std::move(builder);
        source_read_offset_ = 0;
        source_read_length_ = length;
    }
    auto submitted = submit_tracked(source_token_, ReadRange{owner, lease.id, 0, length});
    if (!submitted.result) {
        if (submitted.current) {
            std::lock_guard lock(mutex_);
            source_builder_.reset();
            source_status_ = SourceStatus{"failed", submitted.result.error()};
        }
        close_source();
    }
}

void Session::process_read_range(ReadRangeCompletion completion) noexcept {
    std::optional<storage::BufferBuilder> builder;
    ReadLease lease;
    OperationOwner owner;
    std::size_t offset = 0;
    std::size_t length = 0;
    bool retired = false;
    {
        std::lock_guard lock(mutex_);
        if (!source_token_ || completion.token != *source_token_)
            return;
        source_token_.reset();
        if (source_lease_ && source_owner_) {
            lease = *source_lease_;
            owner = *source_owner_;
        }
        builder = std::move(source_builder_);
        source_builder_.reset();
        offset = source_read_offset_;
        length = source_read_length_;
        retired = retired_;
    }
    const auto fail_source = [this](Error error) {
        std::lock_guard lock(mutex_);
        source_status_ = SourceStatus{"failed", std::move(error)};
    };
    if (!completion.result || retired || !builder || completion.result.value()->size() != length) {
        if (!completion.result)
            fail_source(std::move(completion.result.error()));
        else if (!retired)
            fail_source(Error{ErrorCode::io, "source range completion has wrong size"});
        close_source();
        return;
    }
    auto destination = builder->writable_range(offset, length);
    if (!destination) {
        fail_source(std::move(destination.error()));
        close_source();
        return;
    }
    std::copy(completion.result.value()->bytes().begin(), completion.result.value()->bytes().end(),
              destination.value().begin());
    const std::size_t next_offset = offset + length;
    if (next_offset < lease.size) {
        const std::size_t next_length = static_cast<std::size_t>(
            std::min<std::uint64_t>(lease.size - next_offset, source_read_chunk_size));
        {
            std::lock_guard lock(mutex_);
            source_builder_ = std::move(builder);
            source_read_offset_ = next_offset;
            source_read_length_ = next_length;
        }
        auto submitted = submit_tracked(
            source_token_,
            ReadRange{owner, lease.id, static_cast<std::uint64_t>(next_offset), next_length});
        if (!submitted.result) {
            if (submitted.current) {
                std::lock_guard lock(mutex_);
                source_builder_.reset();
                source_status_ = SourceStatus{"failed", submitted.result.error()};
            }
            close_source();
        }
        return;
    }
    auto sealed = std::move(*builder).seal();
    if (!sealed) {
        fail_source(std::move(sealed.error()));
        close_source();
        return;
    }
    finish_source_bytes(std::move(sealed).value());
    close_source();
}

void Session::process_close_read(const CloseReadCompletion& completion) noexcept {
    std::lock_guard lock(mutex_);
    if (!close_token_ || completion.token != *close_token_)
        return;
    close_token_.reset();
    source_lease_.reset();
    source_owner_.reset();
    if (active_source_tasks_ != 0)
        --active_source_tasks_;
    if (!completion.result) {
        source_status_ = SourceStatus{"failed", completion.result.error()};
        pending_verified_source_.reset();
    } else if (retired_) {
        pending_verified_source_.reset();
    } else if (pending_verified_source_) {
        source_ = std::move(*pending_verified_source_);
        pending_verified_source_.reset();
        source_status_ = SourceStatus{"ready", std::nullopt};
    }
    // The drain this close completed may have been the last physical
    // source task: a retired shell drops its resident store now
    // instead of waiting for the next barrier poll to notice.
    release_resident_store_locked();
}

void Session::close_source() noexcept {
    ReadLease lease;
    OperationOwner owner;
    {
        std::lock_guard lock(mutex_);
        if (!source_lease_ || !source_owner_ || close_token_)
            return;
        lease = *source_lease_;
        owner = *source_owner_;
        source_builder_.reset();
    }
    auto submitted = submit_tracked(close_token_, CloseRead{owner, lease.id});
    if (!submitted.result && submitted.current) {
        std::lock_guard lock(mutex_);
        source_lease_.reset();
        source_owner_.reset();
        pending_verified_source_.reset();
        if (active_source_tasks_ != 0)
            --active_source_tasks_;
        source_status_ = SourceStatus{"failed", submitted.result.error()};
    }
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

Result<Ticket> Session::request(RequestPlan plan, Urgency urgency) {
    // The whole admission (validation + publish) runs under mutex_:
    // it reads definitions_/store_/scheduler_ throughout, and
    // completions must not interleave with a half-published request.
    std::unique_lock lock(mutex_);
    {
        if (retired_)
            return Result<Ticket>::failure(Error{ErrorCode::closed, "session is retired"});
        if (hydration_pending_)
            return Result<Ticket>::failure(
                Error{ErrorCode::session_not_ready, "SESSION_NOT_READY"});
        if (executor_ == nullptr)
            return Result<Ticket>::failure(
                Error{ErrorCode::terminal, "session has no job executor"});
    }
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

    {
        std::map<JobRef, JobDefinition> request_definitions;
        for (const JobDefinition& definition : plan.jobs) {
            const auto [found, inserted] = request_definitions.emplace(definition.ref, definition);
            if (!inserted && found->second.depends != definition.depends)
                return Result<Ticket>::failure(
                    Error{ErrorCode::conflict, "request definitions conflict"});
            const auto existing = definitions_.find(definition.ref);
            const auto* fact = store_.lookup(definition.ref);
            if ((existing != definitions_.end() &&
                 existing->second.depends != definition.depends) ||
                (fact != nullptr && fact->depends != definition.depends))
                return Result<Ticket>::failure(
                    Error{ErrorCode::conflict, "request definition conflicts with existing job"});
            if (definition.finalize.has_value()) {
                const std::string digest =
                    bundle_definition_digest(definition.depends, *definition.finalize);
                const auto bundle_conflict = [&digest](const JobDefinition& other) {
                    return other.finalize.has_value() &&
                           bundle_definition_digest(other.depends, *other.finalize) != digest;
                };
                if ((!inserted && bundle_conflict(found->second)) ||
                    (existing != definitions_.end() && bundle_conflict(existing->second)))
                    return Result<Ticket>::failure(
                        Error{ErrorCode::conflict, "request finalize definition conflicts"});
                if (fact != nullptr) {
                    auto decoded_fact = fact->result();
                    if (!decoded_fact)
                        return Result<Ticket>::failure(decoded_fact.error());
                    const auto* restored =
                        std::get_if<BundleDefinitionResult>(decoded_fact.value().get());
                    if (restored == nullptr || restored->definition_digest != digest)
                        return Result<Ticket>::failure(
                            Error{ErrorCode::conflict, "request finalize definition conflicts"});
                }
            } else if (!inserted && found->second.finalize.has_value()) {
                return Result<Ticket>::failure(
                    Error{ErrorCode::conflict, "request finalize definition conflicts"});
            }
        }
        for (const JobRef& root : plan.roots) {
            if (!request_definitions.contains(root) && !definitions_.contains(root) &&
                store_.lookup(root) == nullptr)
                return Result<Ticket>::failure(
                    Error{ErrorCode::invalid_input, "request root has no definition"});
        }
        for (const auto& [_, definition] : request_definitions) {
            for (const JobRef& dependency : definition.depends) {
                if (!request_definitions.contains(dependency) &&
                    !definitions_.contains(dependency) && store_.lookup(dependency) == nullptr)
                    return Result<Ticket>::failure(
                        Error{ErrorCode::invalid_input, "request dependency has no definition"});
            }
            const std::string family_name = definition.ref.family;
            const auto family = std::find_if(
                families_.begin(), families_.end(),
                [&family_name](const Family& value) { return value.name == family_name; });
            if (family == families_.end())
                return Result<Ticket>::failure(
                    Error{ErrorCode::invalid_input, "request references an unknown family"});
            auto selector_input = decode_selector(definition.ref.selector);
            if (!selector_input)
                return Result<Ticket>::failure(selector_input.error());
            auto selector = validate_selector(family->operation, selector_input.value());
            if (!selector)
                return Result<Ticket>::failure(selector.error());
            const bool is_bundle = std::holds_alternative<EmitBundle>(family->operation);
            if (definition.finalize.has_value() != is_bundle)
                return Result<Ticket>::failure(
                    Error{ErrorCode::invalid_input, "finalize is required only for emit.bundle"});
            if (is_bundle) {
                auto bundle_valid = validate_bundle_finalize(
                    std::get<EmitBundle>(family->operation), definition, store_);
                if (!bundle_valid)
                    return Result<Ticket>::failure(bundle_valid.error());
            }
            std::vector<AssetRef> asset_refs;
            collect_asset_refs(family->operation, asset_refs);
            auto asset_refs_valid = validate_asset_refs(asset_refs, definition.depends);
            if (!asset_refs_valid)
                return Result<Ticket>::failure(asset_refs_valid.error());
        }

        // Kahn resolution with an in-request reverse index: each
        // definition is visited once per dependency edge instead of
        // once per repeated scan-and-find pass over the whole plan.
        std::map<JobRef, std::size_t> unresolved_deps;
        std::map<JobRef, std::vector<JobRef>> request_dependents;
        std::vector<JobRef> resolved;
        resolved.reserve(request_definitions.size());
        for (const auto& [ref, definition] : request_definitions) {
            std::size_t pending = 0;
            for (const JobRef& dependency : definition.depends) {
                if (request_definitions.contains(dependency) &&
                    store_.lookup(dependency) == nullptr && !definitions_.contains(dependency)) {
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
        if (resolved.size() < request_definitions.size())
            return Result<Ticket>::failure(
                Error{ErrorCode::invalid_input, "request dependency graph contains a cycle"});

        std::vector<ScheduledJob> scheduled;
        scheduled.reserve(request_definitions.size());
        std::vector<JobRef> scheduled_refs;
        for (const auto& [ref, definition] : request_definitions) {
            if (store_.lookup(ref) != nullptr || definitions_.contains(ref))
                continue;
            JobDefinition scheduler_definition = definition;
            // The scheduler only orders jobs and never drops finished
            // ones, so it must not share ownership of the payload.
            scheduler_definition.finalize.reset();
            scheduler_definition.depends.erase(std::remove_if(scheduler_definition.depends.begin(),
                                                              scheduler_definition.depends.end(),
                                                              [this](const JobRef& dependency) {
                                                                  return store_.lookup(
                                                                             dependency) != nullptr;
                                                              }),
                                               scheduler_definition.depends.end());
            const auto family =
                std::find_if(families_.begin(), families_.end(),
                             [&ref](const Family& value) { return value.name == ref.family; });
            assert(family != families_.end());
            scheduled_refs.push_back(ref);
            scheduled.push_back(
                ScheduledJob{std::move(scheduler_definition), urgency, family->size});
        }
        std::sort(plan.roots.begin(), plan.roots.end());
        plan.roots.erase(std::unique(plan.roots.begin(), plan.roots.end()), plan.roots.end());
        const auto find_definition = [&](const JobRef& ref) -> const JobDefinition* {
            if (const auto found = request_definitions.find(ref);
                found != request_definitions.end())
                return &found->second;
            if (const auto found = definitions_.find(ref); found != definitions_.end())
                return &found->second;
            return nullptr;
        };
        std::vector<JobRef> promotion;
        std::set<JobRef> promoted_seen;
        std::vector<JobRef> pending_roots = plan.roots;
        while (!pending_roots.empty()) {
            JobRef ref = std::move(pending_roots.back());
            pending_roots.pop_back();
            if (store_.lookup(ref) != nullptr || !promoted_seen.insert(ref).second)
                continue;
            promotion.push_back(ref);
            if (const auto* definition = find_definition(ref); definition != nullptr)
                pending_roots.insert(pending_roots.end(), definition->depends.begin(),
                                     definition->depends.end());
        }
        const std::uint64_t id = next_ticket_;

        std::map<JobRef, const Error*> closure_memo;
        const auto closure_error = [&](const auto& self, const JobRef& root) -> const Error* {
            if (store_.lookup(root) != nullptr)
                return nullptr;
            if (const auto cached = closure_memo.find(root); cached != closure_memo.end())
                return cached->second;
            closure_memo.emplace(root, nullptr);
            const auto failure = job_failures_.find(root);
            if (failure != job_failures_.end()) {
                closure_memo[root] = &failure->second;
                return &failure->second;
            }
            const auto* definition = find_definition(root);
            if (definition == nullptr)
                return nullptr;
            for (const JobRef& dependency : definition->depends) {
                if (const Error* error = self(self, dependency); error != nullptr) {
                    closure_memo[root] = error;
                    return error;
                }
            }
            return nullptr;
        };
        Observation new_observation{"pending", std::nullopt, nullptr};
        const std::vector<JobRef>& new_roots = plan.roots;
        for (const JobRef& root : new_roots) {
            if (const Error* error = closure_error(closure_error, root); error != nullptr) {
                new_observation = Observation{"failed", *error, nullptr};
                break;
            }
        }
        if (new_observation.state == "pending" && terminal_error_)
            new_observation = Observation{"failed", terminal_error_, nullptr};
        if (new_observation.state == "pending" &&
            std::all_of(new_roots.begin(), new_roots.end(),
                        [this](const JobRef& root) { return store_.lookup(root) != nullptr; })) {
            new_observation.state = "ready";
            if (new_roots.size() == 1) {
                auto fact = store_.lookup_owner(new_roots.front());
                if (fact != nullptr && fact->has_metadata()) {
                    auto decoded = fact->result();
                    if (!decoded) {
                        new_observation.state = "failed";
                        new_observation.error = decoded.error();
                        new_observation.metadata = nullptr;
                    } else {
                        new_observation.metadata = std::move(decoded).value();
                    }
                }
            }
        }

        {
            if (retired_)
                return Result<Ticket>::failure(Error{ErrorCode::closed, "session is retired"});
            if (hydration_pending_)
                return Result<Ticket>::failure(
                    Error{ErrorCode::session_not_ready, "SESSION_NOT_READY"});
            if (next_ticket_ != id)
                return Result<Ticket>::failure(
                    Error{ErrorCode::conflict, "request authority changed during preparation"});
        }
        // Publish by live mutation with a rollback log: the scheduler
        // admits atomically on its own, then the touched map entries
        // insert under mutex_; any allocation failure retracts the
        // scheduled jobs and erases the inserted entries, preserving
        // the copy-and-swap atomicity contract without cloning the
        // whole definitions/ticket/observation state per request.
        // The rollback log holds indices into scheduled_refs, which
        // outlives publication: recording an index in a reserved
        // vector cannot allocate, so a definition inserted under
        // mutex_ is always retractable even if recording its JobRef
        // copy would have thrown after insertion.
        std::vector<std::size_t> inserted_definitions;
        // Prior urgencies of existing jobs this request promotes,
        // captured after enqueue and before promote: if any later
        // publication step fails, the catch restores them so a
        // rejected request never changes another job's priority.
        std::vector<std::pair<JobRef, Urgency>> prior_promotions;
        // The observation record is created before any admission
        // mutation; the issued ticket will own it outright and the
        // session keeps only a weak pending reference.
        std::shared_ptr<Observation> ticket_record;
        {
            ticket_record = std::make_shared<Observation>(new_observation);
            inserted_definitions.reserve(scheduled_refs.size());
            auto admitted = scheduler_.enqueue(std::move(scheduled));
            if (!admitted)
                return Result<Ticket>::failure(admitted.error());
            prior_promotions.reserve(promotion.size());
            for (const JobRef& ref : promotion) {
                if (const auto prior = scheduler_.queued_urgency(ref);
                    prior.has_value() && urgency > *prior)
                    prior_promotions.emplace_back(ref, *prior);
            }
            auto promoted = scheduler_.promote(promotion, urgency);
            if (!promoted) {
                scheduler_.restore_urgencies(prior_promotions);
                scheduler_.retract(scheduled_refs);
                return Result<Ticket>::failure(promoted.error());
            }
            const bool terminal = new_observation.state != "pending";
            for (std::size_t index = 0; index < scheduled_refs.size(); ++index) {
                const JobRef& ref = scheduled_refs[index];
                if (definitions_.emplace(ref, request_definitions.at(ref)).second)
                    inserted_definitions.push_back(index);
            }
            if (!terminal) {
                ticket_roots_.emplace(id, plan.roots);
                pending_observations_.emplace(id, ticket_record);
            }
            if (!inserted_definitions.empty())
                scope_definition_dirty_ = true;
            ++next_ticket_;
        }
        {
            // Publishing definitions can link a sealed root to a
            // failure recorded before the root was defined; refresh
            // scope status under the same publication so the native
            // ticket and scope agree immediately.
            update_scope_status();
        }
        lock.unlock();
        schedule_jobs();
        return Result<Ticket>::success(Ticket{id, barrier_owner_, std::move(ticket_record)});
    }
}

void Session::schedule_jobs() {
    const auto completion_for = [this](const JobRef& ref) {
        std::weak_ptr<Session> weak = weak_from_this();
        static_cast<void>(ref);
        return [weak](JobRef completed_ref, Result<PreparedArtifact> result) mutable {
            if (auto session = weak.lock())
                session->complete_job(std::move(completed_ref), std::move(result));
        };
    };
    for (;;) {
        struct Dispatch final {
            JobRef ref;
            std::shared_ptr<const Operation> operation;
            std::vector<JobRef> depends;
            OperationSelector selector;
            std::optional<BundleFinalize> finalize;
            std::vector<ResolvedDependency> resolved;
        };
        std::optional<Dispatch> dispatch;
        std::optional<Error> admission_error;
        bool at_capacity = false;
        {
            std::lock_guard lock(mutex_);
            const std::size_t capacity = admission_capacity();
            if (active_job_tasks_ >= capacity) {
                at_capacity = true;
            } else if (auto started = scheduler_.admit(capacity); !started) {
                at_capacity = true;
            } else {
                const JobRef ref = started->ref;
                const auto definition = definitions_.find(ref);
                const auto family =
                    std::find_if(families_.begin(), families_.end(),
                                 [&ref](const Family& item) { return item.name == ref.family; });
                const auto fail_admitted = [this, ref, &admission_error](const Error& error) {
                    fail_job(ref, &error, ErrorCode::terminal, {});
                    terminal_error_ = error;
                    admission_error = error;
                };
                if (definition == definitions_.end() || family == families_.end()) {
                    fail_admitted(
                        Error{ErrorCode::terminal, "admitted job has no production definition"});
                } else {
                    auto operation = std::make_shared<const Operation>(family->operation);
                    auto selector_input = decode_selector(ref.selector);
                    if (!selector_input) {
                        fail_admitted(selector_input.error());
                    } else if (auto selected =
                                   validate_selector(*operation, selector_input.value());
                               !selected) {
                        fail_admitted(selected.error());
                    } else {
                        Dispatch pending;
                        pending.ref = ref;
                        pending.operation = std::move(operation);
                        pending.depends = definition->second.depends;
                        pending.selector = std::move(selected).value();
                        pending.finalize = definition->second.finalize;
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
                }
            }
        }
        if (at_capacity)
            return;
        if (admission_error) {
            update_ticket_states();
            continue;
        }
        Dispatch pending = std::move(*dispatch);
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
        if (dependency_error) {
            {
                std::lock_guard lock(mutex_);
                if (active_job_tasks_ != 0)
                    --active_job_tasks_;
                fail_job(pending.ref, &*dependency_error, ErrorCode::terminal, {});
                terminal_error_ = *dependency_error;
            }
            update_ticket_states();
            continue;
        }
        auto queued = executor_->submit(
            pending.ref, pending.operation, pending.depends, source_, std::move(artifacts),
            accounting_, completion_for(pending.ref), pending.selector, producer_fingerprint_,
            version_id_, pending.finalize, cancelled_);
        if (!queued) {
            const Error error = queued.error();
            {
                std::lock_guard lock(mutex_);
                if (active_job_tasks_ != 0)
                    --active_job_tasks_;
                fail_job(pending.ref, &error, ErrorCode::terminal, {});
                terminal_error_ = error;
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

void Session::complete_job(JobRef job, Result<PreparedArtifact> result) {
    std::unique_lock lock(mutex_);
    PreparedArtifact completed;
    if (result)
        completed.job = job;
    if (active_job_tasks_ != 0)
        --active_job_tasks_;
    if (retired_) {
        fail_job(job, nullptr, ErrorCode::cancelled,
                 "production result belongs to a retired session");
        lock.unlock();
        update_ticket_states();
        return;
    }
    if (!result) {
        fail_job(job, &result.error(), ErrorCode::terminal, {});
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
            fail_job(job, nullptr, ErrorCode::cancelled,
                     "production result belongs to a retired session");
            lock.unlock();
            update_ticket_states();
            return;
        }
        if (!prepared) {
            fail_job(job, &prepared.error(), ErrorCode::terminal, {});
        } else if (!store_.publish_commit(std::move(prepared).value())) {
            fail_job(job, nullptr, ErrorCode::conflict,
                     "store changed while artifact was prepared");
            lock.unlock();
            update_ticket_states();
            return;
        } else {
            // The committed fact holds the definition digest, which is all
            // a repeated request is compared with.
            if (const auto definition = definitions_.find(job); definition != definitions_.end())
                definition->second.finalize.reset();
            if (scope_tracker_ready_) {
                const auto groups = scope_root_groups_.find(job);
                if (groups != scope_root_groups_.end()) {
                    for (const std::size_t group : groups->second) {
                        if (scope_group_remaining_[group] != 0)
                            --scope_group_remaining_[group];
                    }
                }
            }
            const auto family =
                std::find_if(families_.begin(), families_.end(),
                             [&](const Family& item) { return item.name == job.family; });
            if (family != families_.end()) {
                if (auto* emit_bytes = std::get_if<EmitBytes>(&family->operation);
                    emit_bytes != nullptr)
                    emit_bytes->bytes.reset();
            }
            static_cast<void>(
                scheduler_.finish(job, Result<PreparedArtifact>::success(std::move(completed))));
            ++snapshot_.revision;
            snapshot_.state = SnapshotState::dirty;
        }
    }
    update_scope_status();
    lock.unlock();
    update_ticket_states();
    schedule_jobs();
}

void Session::fail_job(const JobRef& job, const Error* source, ErrorCode code,
                       std::string_view context) noexcept {
    Error error = source != nullptr ? *source : Error{code, std::string(context)};
    job_failures_.insert_or_assign(job, error);
    static_cast<void>(scheduler_.finish(
        job, Result<PreparedArtifact>::failure(Error{error.code, error.context})));
}

void Session::update_ticket_states() noexcept {
    struct Decision final {
        std::uint64_t id = 0;
        std::string state;
        std::optional<Error> error;
        std::shared_ptr<const storage::ArtifactFact> fact;
        std::shared_ptr<const OperationResult> metadata;
    };
    std::vector<Decision> decisions;
    std::vector<std::uint64_t> settled;
    std::unique_lock lock(mutex_);
    {
        // With no recorded job failure the closure walk can only
        // answer "no failure"; skip it entirely on the commit path.
        std::map<JobRef, const Error*> closure_memo;
        for (const auto& [id, roots] : ticket_roots_) {
            const auto pending = pending_observations_.find(id);
            std::shared_ptr<Observation> record =
                pending == pending_observations_.end() ? nullptr : pending->second.lock();
            if (record == nullptr) {
                settled.push_back(id);
                continue;
            }
            const Error* closure_error = nullptr;
            if (!job_failures_.empty()) {
                for (const JobRef& root : roots) {
                    closure_error = closure_failure(root, closure_memo);
                    if (closure_error != nullptr)
                        break;
                }
            }
            if (closure_error != nullptr) {
                decisions.push_back(Decision{id, "failed", *closure_error, nullptr, nullptr});
                settled.push_back(id);
                continue;
            }
            if (terminal_error_) {
                decisions.push_back(Decision{id, "failed", terminal_error_, nullptr, nullptr});
                settled.push_back(id);
                continue;
            }
            const bool ready = std::all_of(roots.begin(), roots.end(), [this](const JobRef& root) {
                return store_.lookup(root) != nullptr;
            });
            if (ready) {
                Decision decision;
                decision.id = id;
                decision.state = "ready";
                if (roots.size() == 1) {
                    auto fact = store_.lookup_owner(roots.front());
                    if (fact != nullptr && fact->has_metadata())
                        decision.fact = std::move(fact);
                }
                decisions.push_back(std::move(decision));
                settled.push_back(id);
            }
        }
    }
    lock.unlock();
    // Decode single-root metadata outside the lock, then apply.
    for (Decision& decision : decisions) {
        if (decision.fact == nullptr)
            continue;
        try {
            auto decoded = decision.fact->result();
            if (!decoded) {
                decision.state = "failed";
                decision.error = decoded.error();
                decision.fact = nullptr;
            } else {
                decision.metadata = std::move(decoded).value();
            }
        } catch (const std::bad_alloc&) {
            allocation_fatal();
        } catch (...) {
            decision.state = "failed";
            decision.error = Error{ErrorCode::terminal, "ticket metadata decode failed"};
            decision.fact = nullptr;
        }
    }
    lock.lock();
    for (Decision& decision : decisions) {
        const auto pending = pending_observations_.find(decision.id);
        if (pending == pending_observations_.end())
            continue;
        auto record = pending->second.lock();
        if (record == nullptr || record->state != "pending")
            continue;
        record->state = std::move(decision.state);
        record->error = std::move(decision.error);
        record->metadata = std::move(decision.metadata);
    }
    for (const std::uint64_t id : settled) {
        ticket_roots_.erase(id);
        pending_observations_.erase(id);
    }
}

const Error* Session::closure_failure(const JobRef& root,
                                      std::map<JobRef, const Error*>& memo) const {
    if (store_.lookup(root) != nullptr)
        return nullptr;
    const auto cached = memo.find(root);
    if (cached != memo.end())
        return cached->second;
    const auto failure = job_failures_.find(root);
    if (failure != job_failures_.end()) {
        memo.emplace(root, &failure->second);
        return &failure->second;
    }
    const auto definition = definitions_.find(root);
    if (definition == definitions_.end()) {
        memo.emplace(root, nullptr);
        return nullptr;
    }
    // Placeholder first: admitted definitions are acyclic, but a
    // malformed cycle must terminate instead of recursing forever.
    memo.emplace(root, nullptr);
    for (const JobRef& dependency : definition->second.depends) {
        if (const Error* error = closure_failure(dependency, memo); error != nullptr) {
            memo[root] = error;
            return error;
        }
    }
    return nullptr;
}

void Session::update_scope_status() noexcept {
    if (!scope_status_.sealed || !scope_tracker_ready_)
        return;
    assert(scopes_owner_ != nullptr);
    const auto scopes = scopes_owner_;
    const bool terminal = terminal_error_.has_value();
    const auto apply_states = [this, terminal] {
        for (std::size_t index = 0; index < scope_status_.milestones.size(); ++index) {
            scope_status_.milestones[index].state =
                (terminal || scope_group_failed_[index])
                    ? "failed"
                    : (scope_group_remaining_[index] == 0 ? "ready" : "pending");
        }
        const std::size_t complete_group = scope_status_.milestones.size();
        scope_status_.complete =
            (terminal || scope_group_failed_[complete_group])
                ? "failed"
                : (scope_group_remaining_[complete_group] == 0 ? "ready" : "pending");
    };
    // Failure flags rescan only when the failure set changed or
    // definitions published since the last scan: a late definition
    // can link a sealed root to a failure recorded before the root
    // had any definition, and no other event changes closure
    // failure. The commit hot path only derives states from the
    // maintained remaining/failed counts.
    const bool needs_scan =
        !job_failures_.empty() &&
        (scope_definition_dirty_ || job_failures_.size() != scope_scan_failures_);
    if (!needs_scan) {
        apply_states();
        return;
    }
    std::map<JobRef, const Error*> closure_memo;
    std::vector<char> failed = scope_group_failed_;
    const auto scan_group = [this, &closure_memo, &failed](const std::vector<JobRef>& roots,
                                                           std::size_t group) {
        for (const JobRef& root : roots) {
            if (closure_failure(root, closure_memo) != nullptr) {
                failed[group] = 1;
                return;
            }
        }
    };
    for (std::size_t index = 0; index < scopes->milestones.size(); ++index)
        scan_group(scopes->milestones[index].roots, index);
    scan_group(scopes->complete, scopes->milestones.size());
    scope_group_failed_.swap(failed);
    scope_scan_failures_ = job_failures_.size();
    scope_definition_dirty_ = false;
    apply_states();
}

Observation Session::observe(const Ticket& ticket) const {
    // Tickets are bound to their issuing session: a foreign ticket
    // with a coincidentally equal counter never observes this
    // session's unrelated job. The observation itself rides on the
    // ticket record, so a held ticket remains observable after the
    // session has retired its pending interest at settlement.
    if (!ticket.belongs_to(barrier_owner_) || ticket.record() == nullptr)
        return Observation{"failed", Error{ErrorCode::invalid_input, "unknown ticket"}, nullptr};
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
        const auto family =
            std::find_if(families_.begin(), families_.end(),
                         [&ref](const Family& value) { return value.name == ref.family; });
        if (family == families_.end() ||
            !validate_selector(family->operation, selector_input.value()))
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
    {
        std::lock_guard lock(mutex_);
        if (retired_)
            return Result<std::monostate>::failure(Error{ErrorCode::closed, "session is retired"});
        if (hydration_pending_)
            return Result<std::monostate>::failure(
                Error{ErrorCode::session_not_ready, "SESSION_NOT_READY"});
        if (scope_status_.sealed)
            return Result<std::monostate>::failure(
                Error{ErrorCode::conflict, "session scopes are already sealed"});
    }
    std::shared_ptr<const ScopePlan> prepared_scopes;
    ScopeTrackerBuild prepared_tracker;
    std::vector<MilestoneStatus> statuses;
    {
        std::set<std::string> names;
        for (ScopeRoots& milestone : scopes.milestones) {
            if (milestone.name.empty() || !names.insert(milestone.name).second)
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input, "scope milestone name is empty or repeated"});
            std::sort(milestone.roots.begin(), milestone.roots.end());
            if (std::adjacent_find(milestone.roots.begin(), milestone.roots.end()) !=
                milestone.roots.end())
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input, "scope repeats a root"});
        }
        std::sort(
            scopes.milestones.begin(), scopes.milestones.end(),
            [](const ScopeRoots& left, const ScopeRoots& right) { return left.name < right.name; });
        std::sort(scopes.complete.begin(), scopes.complete.end());
        if (std::adjacent_find(scopes.complete.begin(), scopes.complete.end()) !=
            scopes.complete.end())
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "complete scope repeats a root"});
        statuses.reserve(scopes.milestones.size());
        for (const ScopeRoots& milestone : scopes.milestones)
            statuses.push_back(MilestoneStatus{milestone.name, "pending", std::nullopt});
        std::vector<std::pair<std::string, std::vector<JobRef>>> milestone_roots;
        milestone_roots.reserve(scopes.milestones.size());
        for (const ScopeRoots& milestone : scopes.milestones)
            milestone_roots.emplace_back(milestone.name, milestone.roots);
        std::shared_ptr<const storage::GenerationStore::State> basis;
        {
            std::lock_guard lock(mutex_);
            basis = store_.working_owner();
        }
        prepared_tracker =
            build_scope_tracker(milestone_roots, scopes.complete,
                                [&basis](const JobRef& ref) { return basis->facts.contains(ref); });
        prepared_scopes = std::make_shared<const ScopePlan>(std::move(scopes));
    }
    std::unique_lock lock(mutex_);
    if (retired_)
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "session is retired"});
    if (hydration_pending_)
        return Result<std::monostate>::failure(
            Error{ErrorCode::session_not_ready, "SESSION_NOT_READY"});
    if (scope_status_.sealed)
        return Result<std::monostate>::failure(
            Error{ErrorCode::conflict, "session scopes are already sealed"});
    scopes_owner_ = std::move(prepared_scopes);
    scope_status_.sealed = true;
    scope_status_.milestones = std::move(statuses);
    scope_root_groups_ = std::move(prepared_tracker.root_groups);
    scope_group_remaining_ = std::move(prepared_tracker.remaining);
    scope_group_failed_ = std::move(prepared_tracker.failed);
    scope_tracker_ready_ = true;
    scope_definition_dirty_ = true;
    scope_scan_failures_ = 0;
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
        if (source_token_ || source_lease_)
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
    std::lock_guard lock(mutex_);
    if (retired_)
        return SourceOfferResult{"rejected", Error{ErrorCode::closed, "session is retired"}};
    source_ = std::move(source);
    source_status_ = SourceStatus{"ready", std::nullopt};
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
            std::lock_guard lock(mutex_);
            if (active_source_tasks_ != 0)
                --active_source_tasks_;
            source_status_ = std::move(failure);
            return;
        }
        input = ManagedArchive{managed->relative_path};
        zip_entry = managed->zip_entry;
    }
    {
        std::lock_guard lock(mutex_);
        source_zip_entry_ = std::move(zip_entry);
    }
    auto submitted = submit_tracked(source_token_, OpenRead{epoch_, std::move(input)});
    if (!submitted.result && submitted.current) {
        std::lock_guard lock(mutex_);
        if (active_source_tasks_ != 0)
            --active_source_tasks_;
        source_status_ = SourceStatus{"failed", submitted.result.error()};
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
        schedule_jobs();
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
        if (retired_)
            return Result<Barrier>::success(Barrier(*barrier_, barrier_owner_));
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
                record->metadata = nullptr;
            }
        }
        pending_observations_.clear();
        ticket_roots_.clear();
        // Planning data is dead at retirement: the scheduler owns its
        // copies and no new admission can publish definitions here.
        // Clearing it leaves only settlement state in the shell that
        // the producer retains until physical drain completes.
        definitions_.clear();
        snapshot_.state = SnapshotState::closed;
        // Already settled at retirement: release resident-store
        // ownership now instead of holding a whole generation for
        // later holders to discover.
        release_resident_store_locked();
        scheduler_.cancel_epoch(epoch_.value);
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
