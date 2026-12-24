// Binary result block codec shared by snapshot framing and the store.
//
// Results are encoded once from the field lists in
// snapshot_result_binary.cpp, compressed as their own deflate block,
// and decoded on first use. A block carries the packed bytes, their
// CRC-32, the unpacked size, the compression method, and the
// OperationResult variant index.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/src/storage/store.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::storage::snapshot_detail {

[[nodiscard]] Result<std::vector<std::byte>>
encode_operation_result(const producer::OperationResult& result);
[[nodiscard]] Result<producer::OperationResult>
decode_operation_result(std::span<const std::byte> bytes);
[[nodiscard]] Result<EncodedResultBlock>
encode_result_block(const producer::OperationResult& result);
[[nodiscard]] Result<producer::OperationResult>
decode_result_block(const EncodedResultBlock& block);

} // namespace portemon::runtime::storage::snapshot_detail
