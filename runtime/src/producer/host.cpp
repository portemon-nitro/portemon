#include "runtime/src/producer/host.hpp"

#include <atomic>
#include <utility>

namespace portemon::runtime::producer {

struct EpochPermit::State final {
    std::atomic<bool> revoked{false};
};

EpochPermit::Admission::Admission(std::shared_ptr<State> state) noexcept
    : state_(std::move(state)) {}

EpochPermit::EpochPermit() : state_(std::make_shared<State>()) {}

void EpochPermit::revoke() noexcept { state_->revoked.store(true, std::memory_order_release); }

bool EpochPermit::admit() const noexcept {
    return !state_->revoked.load(std::memory_order_acquire);
}

std::optional<EpochPermit::Admission> EpochPermit::try_admit() const noexcept {
    if (!admit()) {
        return std::nullopt;
    }
    return Admission(state_);
}

} // namespace portemon::runtime::producer
