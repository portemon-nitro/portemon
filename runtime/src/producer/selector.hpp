// The one job-selector encoding: legacy persisted prefixes and the
// generic framed form, encoded and decoded here so the two directions
// cannot drift. Legacy prefixes are snapshot identity and must not be
// renamed or reshaped.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/input_value.hpp"

#include <string>
#include <string_view>

namespace portemon::runtime::producer {

// Canonical selector key for a job reference: the legacy family
// encodings where one exists, otherwise the generic framed form.
// An empty selector table encodes to an empty key.
[[nodiscard]] Result<std::string> encode_selector(const std::string& family,
                                                  const InputValue& selector);

// Inverse of encode_selector: reconstructs the selector InputValue
// tree (same field order and values the encoder consumed).
[[nodiscard]] Result<InputValue> decode_selector(std::string_view canonical);

} // namespace portemon::runtime::producer
