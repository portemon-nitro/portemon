// One verified, independently owned source allocation.
#pragma once

#include "runtime/src/storage/buffer.hpp"

#include <memory>
#include <optional>
#include <string>

namespace portemon::runtime::producer {
class Session;
}

namespace portemon::runtime::rom {

class VerifiedSource final {
  public:
    explicit VerifiedSource(storage::ImmutableBuffer bytes);
    [[nodiscard]] const storage::ImmutableBuffer& bytes() const noexcept;
    [[nodiscard]] const std::string& sha1() const noexcept;

  private:
    friend class ::portemon::runtime::producer::Session;
    VerifiedSource(storage::ImmutableBuffer bytes, std::string sha1);
    storage::ImmutableBuffer bytes_;
    std::string sha1_;
};

using SourceOwner = std::shared_ptr<const VerifiedSource>;

[[nodiscard]] Result<storage::ImmutableBuffer>
verify_source(storage::ImmutableBuffer archive, const std::string& expected_sha1,
              std::optional<std::string> zip_entry,
              std::shared_ptr<storage::ByteAccounting> accounting = nullptr);

} // namespace portemon::runtime::rom
