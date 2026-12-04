// The closed host port retains cancellation state across copies.
#include "runtime/src/producer/host.hpp"
#include "runtime/tests/test_support.hpp"

namespace portemon::runtime::tests {

void host_tests() {
    producer::EpochPermit permit;
    producer::EpochPermit retained = permit;
    PORTEMON_CHECK(permit.admit());
    PORTEMON_CHECK(retained.admit());
    auto admitted = permit.try_admit();
    PORTEMON_CHECK(admitted.has_value());
    permit.revoke();
    PORTEMON_CHECK(!permit.admit());
    PORTEMON_CHECK(!retained.admit());
    PORTEMON_CHECK(admitted.has_value());
    PORTEMON_CHECK(!retained.try_admit().has_value());

    producer::IoRequest request = producer::OpenRead{producer::SessionEpoch{19},
                                                     producer::ExternalPath{"/fixture/source.nds"}};
    PORTEMON_CHECK(std::holds_alternative<producer::OpenRead>(request));
    const auto& open = std::get<producer::OpenRead>(request);
    PORTEMON_CHECK(std::get<producer::SessionEpoch>(open.owner).value == 19);
    PORTEMON_CHECK(std::get<producer::ExternalPath>(open.source).path == "/fixture/source.nds");
}

} // namespace portemon::runtime::tests
