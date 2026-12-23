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

// How stored G2D source bytes that may be LZ10-wrapped are treated at
// resolution: raw as stored, strictly LZ10-decoded, or auto-detected
// by the 0x10 lead byte (the retail loader/oracle unwrap rule).

// Canonical record order: the eight singles (title, textSpeed, battleScene,
// battleStyle, soundMode, textFrame, confirm, quit), the eight offered
// values (textSpeed mid/fast, battleScene on/off, battleStyle shift/set,
// soundMode stereo/mono), the frame values, then the previews carry in the
// separate previews vector. The order mirrors OptionsSources.messages keys
// and the generated options section layout.

// The Start Menu icon atlas: one packed row of every sprite-row visual
// (normal plus selection-bank selected, with the Bag female pair), the
// Running Shoes button/indicator off and on frames, and the two
// registered-item tab frames. Rows carry their packed rects and
// compositor offsets; the shake tracks carry uniform per-frame icon
// shifts; the shoe/tab visuals are single-frame records.

// The Start Menu incoming-call ringing atlas: the Pokegear icon char
// rendered through every frame of the shared ringing animation, packed
// left to right in source order with the animation playback record.

// The Start Menu caller bubble: the SUB char set cut through the frame
// palette bank with background-slot keying, packed into the 40x32 atlas
// with the left/right/top/bottom rects plus the plate and name colors.
struct BundleDefinitionResult final {
    std::string definition_digest;
    friend bool operator==(const BundleDefinitionResult&, const BundleDefinitionResult&) = default;
};

} // namespace portemon::runtime::producer
