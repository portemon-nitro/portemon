// Emission file-output bindings.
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

struct FileOutput final {
    std::string path;
};

// Content-keyed single-image output: the published path is
// directory + sha1(encoded bytes) + suffix, computed at execution.
struct Sha1FileOutput final {
    std::string directory;
    std::string suffix;
    friend bool operator==(const Sha1FileOutput&, const Sha1FileOutput&) = default;
};

// Pixel-content-keyed binding: the published path is
// directory + stem + "-" + sha1hex(width "x" height ":" pixels)
// truncated to 12 hex digits + suffix, over the decoded RGBA pixels.
struct PixelsFileOutput final {
    std::string directory;
    std::string stem;
    std::string suffix;
    friend bool operator==(const PixelsFileOutput&, const PixelsFileOutput&) = default;
};

struct SelectorIdOutput final {
    std::string directory;
    std::string suffix;
    // Added to the zero-based source index in emitted file names;
    // zero preserves the default spelling, one matches one-based
    // bindings (mirrors IdOutput.id_base).
    std::uint32_t id_base = 0;
    friend bool operator==(const SelectorIdOutput&, const SelectorIdOutput&) = default;
};

struct IdOutput final {
    std::string directory;
    std::string suffix;
    std::uint8_t min_digits;
    // Added to the zero-based source frame identity in emitted file names;
    // zero preserves the default spelling, one matches one-based bindings.
    std::uint32_t id_base = 0;
    // Literal single-frame output path; when set, the animation operation
    // must select exactly one frame and publishes it at this path.
    std::string file;
};

struct EmitBytes final {
    storage::ImmutableBuffer bytes;
    FileOutput output;
};

struct EmitLuaData final {
    LiteralValue value;
    FileOutput output;
};

struct BundleOutput final {
    std::string role;
    std::string path;
    // Selector-bound output (directory + pageId + suffix) resolved per
    // job; empty path when set. Only mon page roots use this form.
    std::optional<SelectorIdOutput> id_binding = std::nullopt;
    friend bool operator==(const BundleOutput&, const BundleOutput&) = default;
};

// Frozen output roles for the late-bound generic finalizer; record values
// arrive per job definition, never through the profile.
struct EmitBundle final {
    std::vector<BundleOutput> outputs;
    friend bool operator==(const EmitBundle&, const EmitBundle&) = default;
};

// Application-independent finalizer selector: any finite selector record
// reduces to the output stem its id-bound outputs publish under (the
// selector's scalar values in record order, joined and confined). Typed
// computational selectors keep their own variants; bundle finalizers
// never need a native case per application shape.
struct BundleSelector final {
    std::string stem;
    friend bool operator==(const BundleSelector&, const BundleSelector&) = default;
};

} // namespace portemon::runtime::producer
