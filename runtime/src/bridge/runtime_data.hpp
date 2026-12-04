#pragma once

#include "runtime/src/storage/buffer.hpp"

#include "common/Data.h"

#include <cstddef>

struct lua_State;

namespace portemon::runtime::bridge {

class RuntimeData final : public love::Data {
  public:
    static love::Type type;

    explicit RuntimeData(storage::ImmutableBuffer buffer) noexcept;
    [[nodiscard]] RuntimeData* clone() const override;
    [[nodiscard]] void* getData() const override;
    [[nodiscard]] std::size_t getSize() const override;
    [[nodiscard]] const storage::ImmutableBuffer& buffer() const noexcept;

  private:
    storage::ImmutableBuffer buffer_;
};

void register_runtime_data(lua_State* state);

} // namespace portemon::runtime::bridge
