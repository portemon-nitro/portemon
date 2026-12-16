// Audio bank and catalog operation inputs.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct AudioBankOperation final {
    std::string sound_path;
    IdOutput bank_output;
    IdOutput sequences_output;
    SelectorIdOutput samples_output;
    SelectorIdOutput sample_metadata_output;
};

struct AudioCatalogOperation final {
    std::string sound_path;
    FileOutput output;
};
struct AudioSummaryOperation final {};
struct AudioCatalogResult final {
    std::string marker;
    friend bool operator==(const AudioCatalogResult&, const AudioCatalogResult&) = default;
};
struct AudioSummaryResult final {
    std::string marker;
    std::vector<std::uint32_t> covered_bank_ids;
    friend bool operator==(const AudioSummaryResult&, const AudioSummaryResult&) = default;
};

} // namespace portemon::runtime::producer
