// Shared operation decode helpers used across producer operation arms.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/operation.hpp"
#include <atomic>

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <type_traits>
#include <vector>

namespace portemon::runtime::codec {
class Sha256;
} // namespace portemon::runtime::codec

namespace portemon::runtime::producer::raster {
struct Color;
} // namespace portemon::runtime::producer::raster

namespace portemon::runtime::producer::operation_detail {

struct DecodedG2dSource final {
    storage::ImmutableBuffer bytes;
    std::optional<G2dSourceReference> rom_source;
};

struct OperationExecutionContext final {
    const Operation& operation;
    const JobRef& job;
    std::vector<JobRef> depends;
    rom::SourceOwner source_owner;
    std::vector<DependencyArtifact> dependency_artifacts;
    std::shared_ptr<storage::ByteAccounting> accounting;
    OperationSelector selector;
    std::string_view producer_fingerprint;
    std::string_view version_id;
    const BundleFinalize* finalize;
    // Set by the owning session when retired/cancelled; long
    // executors poll it between members and fail cancelled.
    std::shared_ptr<const std::atomic<bool>> cancelled;
};

Error invalid(const char* context);
std::uint16_t u16(std::span<const std::byte> bytes, std::size_t offset);
std::uint32_t u32(std::span<const std::byte> bytes, std::size_t offset);
// One confined relative-path walk: no leading/trailing separator, no
// backslash, and no empty, `.` or `..` segment. Callers add their root
// rule (generated roots for outputs, none for ROM files) on top.
bool valid_relative_path(std::string_view path) noexcept;
bool valid_rom_file_path(std::string_view path) noexcept;
bool valid_generated_file_path(std::string_view path) noexcept;
bool valid_output_path(std::string_view path) noexcept;
bool valid_raster_source(const RasterSourceInput& input) noexcept;
bool valid_palette_copies(const std::vector<PaletteBankCopy>& copies, bool alternate) noexcept;
bool valid_palette_dim(const std::optional<PaletteDim>& dim) noexcept;
bool valid_screen_edits(const std::vector<G2dScreenEdit>& edits) noexcept;
bool valid_raster_layer(const RasterLayer& layer) noexcept;
bool valid_raster_layers(const std::vector<RasterLayer>& layers) noexcept;
Result<storage::ImmutableBuffer> make_buffer(std::string_view text,
                                             std::shared_ptr<storage::ByteAccounting> accounting);
std::string zero_padded(std::uint32_t value, std::size_t width);
Result<storage::ImmutableBuffer>
resolve_raster_source(const RasterSourceInput& input, const rom::SourceOwner& source_owner,
                      const std::shared_ptr<storage::ByteAccounting>& accounting);
const InputValue* field(const InputValue::Table& table, std::string_view name);
bool exact_fields(const InputValue& value, std::initializer_list<std::string_view> names);
bool empty_record(const InputValue& value);
bool optional_fields(const InputValue& value, std::initializer_list<std::string_view> allowed,
                     std::initializer_list<std::string_view> required);
Result<FileOutput> decode_output(const InputValue& outputs, std::string_view role);
Result<FileOutput> decode_named_file_output(const InputValue& outputs, std::string_view role);
Result<storage::ImmutableBuffer> byte_source(const InputValue& value);
Result<DecodedG2dSource> decode_g2d_source(const InputValue& value);
Result<RasterSourceInput> decode_raster_source(const InputValue& value);
Result<RasterCrop> decode_raster_crop(const InputValue& value);
bool decode_screen_edits(const InputValue& value, std::vector<G2dScreenEdit>& edits);
bool decode_palette_copies(const InputValue& value, std::vector<PaletteBankCopy>& copies);
bool decode_palette_dim(const InputValue& value, PaletteDim& dim);
bool decode_palette_recolor(const InputValue& value, PaletteBandRecolor& recolor);
bool decode_raster_rgb(const InputValue& value, raster::Color& color);
bool decode_ink_rows(const InputValue& value, std::vector<std::string>& rows);
bool decode_raster_key_color(const InputValue& value, RasterKeyColor& out);
bool decode_raster_key(const InputValue& value, RasterKey& out);
bool decode_raster_stamp(const InputValue& value, RasterStamp& out);
bool decode_raster_flatten(const InputValue& value, RasterFlatten& out);
Result<RasterLayer> decode_raster_layer(const InputValue& value, bool placement_allowed);
bool input_u32(const InputValue* value, std::uint32_t& output);
bool input_boolean(const InputValue* value, bool& output);
bool input_string(const InputValue* value, std::string& output);
bool input_array(const InputValue* value, std::vector<const InputValue*>& output);
bool input_i32(const InputValue* value, std::int32_t& output);
bool input_u32_array(const InputValue* value, std::vector<std::uint32_t>& output);
bool input_string_array(const InputValue* value, std::vector<std::string>& output);
// True when every character is a lowercase hex digit. The sized
// overload additionally requires exactly `length` characters.
bool is_lower_hex(std::string_view value) noexcept;
bool is_lower_hex(std::string_view value, std::size_t length) noexcept;

// Field-naming reader for one input table: shape checks and typed
// field reads record the first failing field so decode errors name
// the field instead of a generic context. Field names passed in
// must outlive the reader (string literals at every call site).
class TableReader final {
  public:
    TableReader(const InputValue& value, std::string_view context);

    [[nodiscard]] bool shape(std::initializer_list<std::string_view> names);
    [[nodiscard]] bool optional_shape(std::initializer_list<std::string_view> allowed,
                                      std::initializer_list<std::string_view> required);
    [[nodiscard]] const InputValue* field(std::string_view name) const;
    [[nodiscard]] bool u32(std::string_view name, std::uint32_t& output);
    [[nodiscard]] bool i32(std::string_view name, std::int32_t& output);
    [[nodiscard]] bool boolean(std::string_view name, bool& output);
    [[nodiscard]] bool string(std::string_view name, std::string& output);
    [[nodiscard]] bool array(std::string_view name, std::vector<const InputValue*>& output);
    // Record a range/bounds failure on an already-read field.
    void mark_invalid_field(std::string_view name);
    [[nodiscard]] bool failed() const noexcept { return has_failed_field_ || !shape_ok_; }
    [[nodiscard]] std::string_view failed_field() const noexcept { return failed_field_; }
    [[nodiscard]] Result<std::monostate> result() const;

  private:
    void fail_field(std::string_view name) noexcept;

    const InputValue& value_;
    std::string_view context_;
    bool shape_ok_ = true;
    std::string_view failed_field_{};
    bool has_failed_field_ = false;
};

// The unique source-plan dependency result in an execution context.
// The inventory is validated when the source-plan job is produced
// and again when a snapshot restores it; dependents must not pay a
// full revalidation per job (OPS-3), so this only resolves the one
// dependency. The returned pointer borrows the context artifact.
[[nodiscard]] Result<const SourceInventory*>
require_source_inventory(const OperationExecutionContext& context);

bool input_source_path(const InputValue* value, std::string& output);
bool input_archive_source(const InputValue* value, ItemsArchiveSource& output);
const MonCatalogKey* mon_key(const std::vector<MonCatalogKey>& keys, std::uint32_t native_id);
// Canonical hash of one decoded input tree (framework-01): type tag,
// entry count, sorted keys, then values; byte owners by content. This
// replaces the per-operation hand-written hash_* field lists.
void hash_input_value(codec::Sha256& context, const InputValue& value);
[[nodiscard]] std::string operation_input_digest(std::string_view name, const InputValue& sources,
                                                 const InputValue& parameters,
                                                 const InputValue& outputs);
// Zero-copy view of one NARC member over the pinned cartridge bytes,
// located through the cached rom::inspect_narc directory. The caller
// must keep the SourceOwner alive while the span is in use.
[[nodiscard]] Result<std::span<const std::byte>>
narc_member_view(const rom::SourceOwner& source, const std::string& path, std::uint32_t member_id);
// Zero-copy member views over one NARC archive buffer; the caller
// keeps `bytes` alive. parse_narc_members below is the owning
// wrapper retained for existing call sites.
[[nodiscard]] Result<std::vector<std::span<const std::byte>>>
parse_narc_member_spans(std::span<const std::byte> bytes);
Result<std::vector<std::vector<std::byte>>> parse_narc_members(std::span<const std::byte> bytes);
Result<std::monostate> validate_sdat_file_closure(std::span<const std::byte> bytes);
LiteralValue literal_string(std::string value);
LiteralValue literal_number(std::uint32_t value);
LiteralValue literal_number(std::int64_t value);
template <typename T>
    requires std::is_integral_v<T>
LiteralValue literal_number(T value) {
    return LiteralValue{static_cast<double>(value)};
}

LiteralValue literal_number(double value);
LiteralValue literal_boolean(bool value);
LiteralValue literal_array(std::vector<LiteralValue> values);
LiteralValue literal_numeric_map(std::vector<std::pair<std::uint32_t, LiteralValue>> values);
LiteralValue literal_record(std::vector<std::pair<std::string, LiteralValue>> fields);
LiteralValue literal_numeric_record(std::vector<std::pair<std::int64_t, LiteralValue>> fields);
LiteralValue literal_numeric_record(std::vector<std::pair<std::uint32_t, LiteralValue>> fields);
template <std::size_t Size>
bool exact_fields(const InputValue& value, const std::array<std::string_view, Size>& names) {
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    if (table.keys.size() != names.size())
        return false;
    std::set<std::string_view> seen;
    for (const auto& key_value : table.keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || !seen.insert(*key).second ||
            std::find(names.begin(), names.end(), *key) == names.end())
            return false;
    }
    return true;
}

[[nodiscard]] const LiteralValue* literal_field_value(const LiteralValue& value,
                                                      std::string_view name);
[[nodiscard]] LiteralValue literal_replace_field(const LiteralValue& value, std::string name,
                                                 LiteralValue replacement);

[[nodiscard]] Result<std::monostate> apply_pattern_selector_variants(
    LiteralValue& descriptor, std::map<std::string, std::string>& texture_banks,
    const nitro::g3d::TexturePack& selector_pack, const nitro::g3d::PatternAnimation& animation,
    const std::string& texture_directory, const std::string& texture_suffix);

} // namespace portemon::runtime::producer::operation_detail
