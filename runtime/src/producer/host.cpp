#include "runtime/src/producer/host.hpp"

#include <atomic>
#include <utility>

namespace portemon::runtime::producer {

struct EpochPermit::State final {
    std::atomic<bool> revoked{false};
};

EpochPermit::EpochPermit() : state_(std::make_shared<State>()) {}

void EpochPermit::revoke() noexcept { state_->revoked.store(true, std::memory_order_release); }

bool EpochPermit::admit() const noexcept {
    return !state_->revoked.load(std::memory_order_acquire);
}

} // namespace portemon::runtime::producer
