// Invocation owner for selected production sessions and host resources.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/session.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {

class HostIo;
class HostIoCoordinator;
struct ProducerTestAccess;

struct SourceTicketStatus final {
    std::string state;
    std::string stage;
    std::string source_name;
    double progress;
    bool can_cancel;
    std::optional<Error> error;
    std::optional<std::string> version_id;
    std::optional<rom::SourceDescriptor> descriptor;
    bool icon_available;
    std::optional<Error> diagnostic;
};

struct SourceIcon final {
    std::optional<storage::ImmutableBuffer> png;
    std::optional<Error> diagnostic;
};

struct ManagedStagePaths final {
    std::string canonical;
    std::string stage;
    std::string backup;
    std::string member;
    std::optional<std::string> icon;
    std::optional<std::string> icon_stage;
    std::optional<std::string> icon_backup;
};

struct ImportPermitRevision final {
    std::atomic<std::uint64_t> value{1};
};

class ImportPermit final {
  public:
    ImportPermit() = default;
    ImportPermit(const ImportPermit&) = delete;
    ImportPermit& operator=(const ImportPermit&) = delete;
    ImportPermit(ImportPermit&&) noexcept = default;
    ImportPermit& operator=(ImportPermit&&) noexcept = default;
    ~ImportPermit() = default;

  private:
    friend class Producer;
    friend class SourceTicket;
    ImportPermit(std::shared_ptr<rom::SourceAdmissionState> state, std::uint64_t ticket,
                 std::uint64_t revision, std::shared_ptr<ImportPermitRevision> authority,
                 EpochPermit host_permit)
        : state_(std::move(state)), ticket_(ticket), revision_(revision),
          authority_(std::move(authority)), host_permit_(std::move(host_permit)) {}
    std::shared_ptr<rom::SourceAdmissionState> state_;
    std::uint64_t ticket_ = 0;
    std::uint64_t revision_ = 0;
    std::shared_ptr<ImportPermitRevision> authority_;
    EpochPermit host_permit_;
    bool consumed_ = false;
};

class SourceTicket final {
  public:
    SourceTicket() = default;
    SourceTicket(std::shared_ptr<rom::SourceAdmissionState> state, std::shared_ptr<HostIo> host,
                 std::shared_ptr<HostIoCoordinator> coordinator,
                 std::shared_ptr<storage::ByteAccounting> accounting, std::uint64_t ticket,
                 std::shared_ptr<ImportPermitRevision> permit_revision,
                 std::function<void()> cancel = {}, std::shared_ptr<JobExecutor> executor = nullptr,
                 std::shared_ptr<std::atomic<bool>> admission_latch = {})
        : state_(std::move(state)), host_(std::move(host)), coordinator_(std::move(coordinator)),
          accounting_(std::move(accounting)), ticket_(ticket),
          permit_revision_(std::move(permit_revision)), cancel_(std::move(cancel)),
          executor_(std::move(executor)), admission_latch_(std::move(admission_latch)) {}
    [[nodiscard]] SourceTicketStatus status() const;
    [[nodiscard]] Result<std::monostate> cancel();
    [[nodiscard]] Result<SourceIcon> take_icon();
    [[nodiscard]] Result<rom::VerifiedCartridge> take_source();
    [[nodiscard]] Result<std::monostate> stage_managed(ManagedStagePaths paths);
    [[nodiscard]] Result<std::monostate> commit(ImportPermit permit);

  private:
    friend class Producer;
    friend struct ProducerTestAccess;
    std::shared_ptr<rom::SourceAdmissionState> state_;
    std::shared_ptr<HostIo> host_;
    std::shared_ptr<HostIoCoordinator> coordinator_;
    std::shared_ptr<storage::ByteAccounting> accounting_;
    std::uint64_t ticket_ = 0;
    std::shared_ptr<ImportPermitRevision> permit_revision_;
    std::function<void()> cancel_;
    std::shared_ptr<JobExecutor> executor_;
    std::function<Result<std::monostate>()> managed_cancel_;
    std::optional<ManagedStagePaths> stage_paths_;
    std::optional<storage::ImmutableBuffer> managed_icon_png_;
    // Shared with the owning Producer: a managed-stage cancellation
    // sets it when physical cleanup settles, and observing the
    // cancelled state through this ticket clears it, releasing the
    // single live-admission slot.
    std::shared_ptr<std::atomic<bool>> admission_latch_;
};

struct InspectionTicketStatus final {
    std::string state;
    std::optional<Error> error;
};

class InspectionTicket final {
  public:
    InspectionTicket() = default;
    InspectionTicket(std::shared_ptr<rom::SourceInspectionState> state,
                     std::function<bool()> cancel)
        : state_(std::move(state)), cancel_(std::move(cancel)) {}
    [[nodiscard]] InspectionTicketStatus status() const;
    [[nodiscard]] bool cancel();
    [[nodiscard]] Result<rom::SourceInspectionResult> take();

  private:
    std::shared_ptr<rom::SourceInspectionState> state_;
    std::function<bool()> cancel_;
};

class HostIoCoordinator final {
  public:
    using IntakeCompletion = std::function<void(IoCompletion)>;
    explicit HostIoCoordinator(std::shared_ptr<HostIo> host);
    HostIoCoordinator(const HostIoCoordinator&) = delete;
    HostIoCoordinator& operator=(const HostIoCoordinator&) = delete;
    HostIoCoordinator(HostIoCoordinator&&) = delete;
    HostIoCoordinator& operator=(HostIoCoordinator&&) = delete;
    ~HostIoCoordinator();
    [[nodiscard]] Result<std::monostate> register_session(std::uint64_t epoch,
                                                          std::weak_ptr<Session> session);
    [[nodiscard]] Result<std::monostate> register_intake(std::uint64_t ticket,
                                                         IntakeCompletion completion);
    void unregister_intake(std::uint64_t ticket) noexcept;
    void shutdown() noexcept;

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

class Producer final {
  public:
    explicit Producer(std::shared_ptr<HostIo> host);
    Producer(const Producer&) = delete;
    Producer& operator=(const Producer&) = delete;
    Producer(Producer&&) = delete;
    Producer& operator=(Producer&&) = delete;
    ~Producer();
    [[nodiscard]] Result<std::shared_ptr<Session>>
    select(Profile profile, std::optional<SourceBinding> binding, Mode mode, Restore restore,
           std::shared_ptr<storage::ByteAccounting> accounting = nullptr);
    [[nodiscard]] Result<SourceTicket> begin_source(storage::ImmutableBuffer bytes,
                                                    std::vector<rom::CartridgeVersion> catalog,
                                                    std::optional<std::string> expected_version_id,
                                                    std::string display_name, std::string format,
                                                    std::optional<std::string> zip_entry);
    [[nodiscard]] Result<SourceTicket> begin_source(SourceInput input,
                                                    std::vector<rom::CartridgeVersion> catalog,
                                                    std::optional<std::string> expected_version_id,
                                                    std::string display_name, std::string format,
                                                    std::optional<std::string> zip_entry);
    [[nodiscard]] Result<ImportPermit> source_permit(const SourceTicket& ticket,
                                                     const Barrier* barrier);
    [[nodiscard]] Result<InspectionTicket> inspect_source(rom::SourceOwner source,
                                                          rom::SourceInspectionQuery query);
    [[nodiscard]] Result<std::monostate> shutdown();
    [[nodiscard]] const std::shared_ptr<storage::ByteAccounting>& accounting() const noexcept {
        return accounting_;
    }

  private:
    friend struct ProducerTestAccess;
    std::shared_ptr<HostIo> host_;
    std::shared_ptr<HostIoCoordinator> coordinator_;
    std::shared_ptr<storage::ByteAccounting> accounting_;
    std::shared_ptr<JobExecutor> executor_;
    std::shared_ptr<Session> active_;
    std::weak_ptr<rom::SourceAdmissionState> live_source_admission_;
    // Set by a managed-stage cancellation once its physical cleanup
    // has settled; cleared when the cancelling ticket observes its
    // cancelled state (or the admission state expires). While set,
    // the live admission slot stays busy.
    std::shared_ptr<std::atomic<bool>> managed_cancel_unreaped_ =
        std::make_shared<std::atomic<bool>>(false);
    std::vector<std::weak_ptr<Session>> sessions_;
    // Strong while settlement is pending: dropping every public
    // Session handle cannot abandon an outstanding physical source
    // lease, because this owner keeps the shell alive until its
    // barrier is observed ready (no source task remains). Sessions
    // already settled at retirement are never retained.
    struct RetiredSession final {
        std::shared_ptr<Session> session;
        Barrier barrier;
    };
    std::vector<RetiredSession> retired_sessions_;
    std::vector<EpochPermit> import_permits_;
    std::shared_ptr<ImportPermitRevision> permit_revision_ =
        std::make_shared<ImportPermitRevision>();
    std::uint64_t next_session_epoch_ = 1;
    std::uint64_t next_intake_ticket_ = 1;
    bool stopped_ = false;

    void invalidate_import_permits() noexcept;
    // Whether the single live source admission still owns the slot:
    // a non-terminal admission, or a settled managed-stage
    // cancellation no ticket observation has reaped yet.
    [[nodiscard]] bool live_admission_is_busy() const;
    // Retain a retired session only while its physical settlement is
    // still pending; an already-ready barrier needs no owner.
    [[nodiscard]] Result<std::monostate> retain_retired_session(std::shared_ptr<Session> session,
                                                                const Barrier& barrier);
    // Release retired sessions whose barriers have settled,
    // independently of any later import-permit request: once the
    // barrier reports ready no owner needs the generation store.
    void reap_settled_retired_sessions();
};

} // namespace portemon::runtime::producer
