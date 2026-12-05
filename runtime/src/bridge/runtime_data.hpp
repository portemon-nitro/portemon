#pragma once

#include "runtime/src/storage/blob.hpp"

#include "common/Data.h"

#include <cstddef>
#include <optional>

struct lua_State;

namespace portemon::runtime::bridge {

// One immutable allocation owner, optionally carrying the stored membership
// metadata that describes its packed bytes. Raw data has no stored metadata;
// stored data keeps method/logical size/CRC by value beside the same buffer
// so clones and Channel transfers retain the body owner's description.
class RuntimeData final : public love::Data {
  public:
    static love::Type type;

    explicit RuntimeData(storage::ImmutableBuffer buffer) noexcept;
    explicit RuntimeData(storage::StoredBlob stored) noexcept;
    [[nodiscard]] RuntimeData* clone() const override;
    [[nodiscard]] void* getData() const override;
    [[nodiscard]] std::size_t getSize() const override;
    [[nodiscard]] const storage::ImmutableBuffer& buffer() const noexcept;
    [[nodiscard]] const std::optional<storage::StoredBlob>& stored_blob() const noexcept;

  private:
    storage::ImmutableBuffer buffer_;
    std::optional<storage::StoredBlob> stored_;
};

void register_runtime_data(lua_State* state);

} // namespace portemon::runtime::bridge
