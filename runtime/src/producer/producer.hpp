// Invocation owner for selected production sessions and host resources.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/session.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <cstdint>
#include <memory>
#include <optional>

namespace portemon::runtime::producer {

class HostIo;
struct ProducerTestAccess;

class HostIoCoordinator final {
  public:
    explicit HostIoCoordinator(std::shared_ptr<HostIo> host);
    HostIoCoordinator(const HostIoCoordinator&) = delete;
    HostIoCoordinator& operator=(const HostIoCoordinator&) = delete;
    HostIoCoordinator(HostIoCoordinator&&) = delete;
    HostIoCoordinator& operator=(HostIoCoordinator&&) = delete;
    ~HostIoCoordinator();
    [[nodiscard]] Result<std::monostate> register_session(std::uint64_t epoch,
                                                          std::weak_ptr<Session> session);
    void shutdown() noexcept;

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

class Producer final {
  public:
    explicit Producer(std::shared_ptr<HostIo> host);
    [[nodiscard]] Result<std::shared_ptr<Session>>
    select(Profile profile, std::optional<SourceBinding> binding, Mode mode, Restore restore,
           std::shared_ptr<storage::ByteAccounting> accounting = nullptr);
    [[nodiscard]] Result<std::monostate> shutdown();
    [[nodiscard]] const std::shared_ptr<storage::ByteAccounting>& accounting() const noexcept {
        return accounting_;
    }

  private:
    friend struct ProducerTestAccess;
    [[nodiscard]] Result<std::shared_ptr<Session>> select_for_test(rom::SourceOwner source);
    std::shared_ptr<HostIo> host_;
    std::shared_ptr<HostIoCoordinator> coordinator_;
    std::shared_ptr<storage::ByteAccounting> accounting_;
    std::shared_ptr<JobExecutor> executor_;
    std::shared_ptr<Session> active_;
    std::uint64_t next_session_epoch_ = 1;
    bool stopped_ = false;
};

} // namespace portemon::runtime::producer
