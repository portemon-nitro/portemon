// The closed host port retains cancellation state across copies.
#include "runtime/src/error.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/tests/test_support.hpp"

#include <new>
#include <stdexcept>
#include <string>

namespace portemon::runtime::tests {

void host_tests() {
    producer::EpochPermit permit;
    producer::EpochPermit retained = permit;
    PORTEMON_CHECK(permit.admit());
    PORTEMON_CHECK(retained.admit());
    permit.revoke();
    PORTEMON_CHECK(!permit.admit());
    PORTEMON_CHECK(!retained.admit());

    producer::IoRequest request = producer::OpenRead{producer::SessionEpoch{19},
                                                     producer::ExternalPath{"/fixture/source.nds"}};
    PORTEMON_CHECK(std::holds_alternative<producer::OpenRead>(request));
    const auto& open = std::get<producer::OpenRead>(request);
    PORTEMON_CHECK(std::get<producer::SessionEpoch>(open.owner).value == 19);
    PORTEMON_CHECK(std::get<producer::ExternalPath>(open.source).path == "/fixture/source.nds");

    // allocate_or_error turns input-buffer allocation failures into
    // a failed Result instead of an exception.
    auto allocated = allocate_or_error([] { return std::string{"payload"}; });
    PORTEMON_CHECK(allocated && allocated.value() == "payload");
    auto bad_alloc = allocate_or_error([]() -> std::string { throw std::bad_alloc(); });
    PORTEMON_CHECK(!bad_alloc && bad_alloc.error().code == ErrorCode::allocation_failed);
    auto too_large = allocate_or_error([]() -> std::string { throw std::length_error("no"); });
    PORTEMON_CHECK(!too_large && too_large.error().code == ErrorCode::allocation_failed);

    // PORTEMON_TRY forwards the original error unchanged across
    // Result types (the merged-check error loss this replaces).
    const auto cross_type = [](Result<int> source) -> Result<std::string> {
        PORTEMON_TRY(number, source);
        return Result<std::string>::success(std::to_string(number));
    };
    auto forwarded = cross_type(Result<int>::failure(Error{ErrorCode::codec, "inner cause"}));
    PORTEMON_CHECK(!forwarded && forwarded.error().context == "inner cause");
    auto converted = cross_type(Result<int>::success(7));
    PORTEMON_CHECK(converted && converted.value() == "7");

    // error() && moves the error out of a temporary result.
    auto moved_failure = Result<int>::failure(Error{ErrorCode::io, "moved"});
    Error moved_error = std::move(moved_failure).error();
    PORTEMON_CHECK(moved_error.context == "moved");
}

} // namespace portemon::runtime::tests
