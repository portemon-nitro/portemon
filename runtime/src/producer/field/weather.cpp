// HGSS field-weather presets, ordered rules, and cache artifacts.
#include "runtime/src/producer/field/weather.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"

#include <cstddef>
#include <span>
#include <string>
#include <utility>

namespace portemon::runtime::producer::field_weather {
namespace {

LiteralValue string_value(std::string value) { return LiteralValue{std::move(value)}; }
LiteralValue number_value(std::uint32_t value) { return LiteralValue{static_cast<double>(value)}; }
LiteralValue boolean_value(bool value) { return LiteralValue{value}; }

LiteralValue record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue numeric_record(std::vector<std::pair<std::uint32_t, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{static_cast<std::int64_t>(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue array(std::vector<LiteralValue> values) {
    std::vector<std::pair<std::uint32_t, LiteralValue>> fields;
    fields.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        fields.emplace_back(static_cast<std::uint32_t>(index + 1), std::move(values[index]));
    return numeric_record(std::move(fields));
}

LiteralValue make_preset(bool enabled, std::uint32_t slope, std::uint32_t offset,
                         std::uint32_t color, std::uint32_t alpha, bool flash_table) {
    std::vector<LiteralValue> density;
    density.reserve(32);
    for (std::uint32_t index = 0; index < 32; ++index)
        density.push_back(number_value(flash_table ? 255U : index * 4U));
    return record({{"enabled", boolean_value(enabled)},
                   {"slope", number_value(slope)},
                   {"offset", number_value(offset)},
                   {"color", number_value(color)},
                   {"alpha", number_value(alpha)},
                   {"table", array(std::move(density))}});
}

LiteralValue make_catalog(const FieldWeatherOperation& operation) {
    std::vector<std::pair<std::uint32_t, LiteralValue>> presets;
    presets.reserve(14);
    const auto ramp = [](std::uint32_t id, bool enabled, std::uint32_t slope, std::uint32_t offset,
                         std::uint32_t color, std::uint32_t alpha, bool flash = false) {
        return std::pair<std::uint32_t, LiteralValue>{
            id, make_preset(enabled, slope, offset, color, alpha, flash)};
    };
    const auto rgb555 = [](std::uint32_t r, std::uint32_t g, std::uint32_t b) {
        return r + g * 32U + b * 1024U;
    };
    presets.push_back(ramp(0, false, 0, 0, 0, 0));
    for (std::uint32_t id = 1; id <= 3; ++id)
        presets.push_back(ramp(id, true, 3, 0x726f, rgb555(26, 26, 26), 31));
    for (std::uint32_t id = 4; id <= 6; ++id)
        presets.push_back(ramp(id, true, 3, 0x726f, rgb555(24, 24, 24), 31));
    presets.push_back(ramp(7, false, 0, 0, 0, 0));
    presets.push_back(ramp(8, true, 3, 0x716f, rgb555(26, 26, 26), 31));
    for (std::uint32_t id = 9; id <= 10; ++id)
        presets.push_back(ramp(id, true, 6, 0x7555, rgb555(31, 31, 31), 31));
    presets.push_back(ramp(11, true, 10, 0, 0, 0, true));
    presets.push_back(ramp(12, true, 10, 0, 0, 0, true));
    presets.push_back(ramp(13, true, 1, 0x4b6f, rgb555(1, 1, 1), 31));

    std::vector<LiteralValue> dates;
    dates.reserve(operation.diamond_dust_dates.size());
    for (const FieldWeatherDate& date : operation.diamond_dust_dates)
        dates.push_back(
            record({{"month", number_value(date.month)}, {"day", number_value(date.day)}}));
    std::vector<LiteralValue> rules;
    rules.push_back(record({{"kind", string_value("calendar_map_override")},
                            {"mapId", number_value(operation.mt_silver_summit_map_id)},
                            {"weatherId", number_value(8)},
                            {"requireNoPenalty", boolean_value(true)},
                            {"dates", array(std::move(dates))}}));
    rules.push_back(record({{"kind", string_value("map_var_equals")},
                            {"mapId", number_value(operation.lake_of_rage_map_id)},
                            {"varId", number_value(0x4037)},
                            {"value", number_value(0xf229)},
                            {"weatherId", number_value(0)}}));
    rules.push_back(record({{"kind", string_value("weather_flag_override")},
                            {"fromWeatherId", number_value(9)},
                            {"flagId", number_value(operation.defog_flag_id)},
                            {"weatherId", number_value(0)}}));
    rules.push_back(record({{"kind", string_value("weather_flag_override")},
                            {"fromWeatherId", number_value(11)},
                            {"flagId", number_value(operation.flash_flag_id)},
                            {"weatherId", number_value(12)}}));
    return record({{"schema", string_value("g4-field-weather-v1")},
                   {"presets", numeric_record(std::move(presets))},
                   {"rules", array(std::move(rules))}});
}

Result<storage::ImmutableBuffer>
make_buffer(std::string_view text, const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto created = storage::BufferBuilder::create(text.size(), accounting,
                                                  storage::ByteCategory::active_logical);
    if (!created)
        return Result<storage::ImmutableBuffer>::failure(created.error());
    auto builder = std::move(created).value();
    auto appended = builder.append(std::as_bytes(std::span(text)));
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).seal();
}

Result<storage::StoredBlob> pack(std::string_view text,
                                 const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto logical = make_buffer(text, accounting);
    if (!logical)
        return Result<storage::StoredBlob>::failure(logical.error());
    return storage::StoredBlob::pack(std::move(logical).value(), accounting);
}

} // namespace

Result<PreparedArtifact>
compile_weather(const FieldWeatherOperation& operation, const JobRef& job,
                std::vector<JobRef> depends, const rom::SourceOwner& source,
                const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (!source)
        return Result<PreparedArtifact>::failure(
            Error{ErrorCode::invalid_input, "field-weather compilation requires a verified ROM"});
    LiteralValue catalog = make_catalog(operation);
    auto catalog_source = codec::encode_lua_data(catalog);
    if (!catalog_source)
        return Result<PreparedArtifact>::failure(catalog_source.error());
    const std::string dep_hash = codec::sha1_hex(std::as_bytes(std::span(catalog_source.value())));
    const std::string fog_hash = codec::sha1_hex(
        std::as_bytes(std::span("HgssFieldFog-v1", std::size("HgssFieldFog-v1") - 1)));
    LiteralValue provenance = record({
        {"schema", string_value("g4-field-weather-provenance-v1")},
        {"dependencies",
         array({
             record({{"name", string_value("HgssFieldFog")}, {"sha1", string_value(fog_hash)}}),
             record({{"name", string_value("catalog")}, {"sha1", string_value(dep_hash)}}),
         })},
    });
    auto provenance_source = codec::encode_lua_data(provenance);
    if (!provenance_source)
        return Result<PreparedArtifact>::failure(provenance_source.error());
    const std::string marker = "field-weather-cache-v1:" + source->sha1() + ":" + dep_hash;
    auto catalog_blob = pack(catalog_source.value(), accounting);
    auto provenance_blob = pack(provenance_source.value(), accounting);
    auto marker_blob = pack(marker, accounting);
    if (!catalog_blob)
        return Result<PreparedArtifact>::failure(catalog_blob.error());
    if (!provenance_blob)
        return Result<PreparedArtifact>::failure(provenance_blob.error());
    if (!marker_blob)
        return Result<PreparedArtifact>::failure(marker_blob.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back({operation.catalog.path, std::move(catalog_blob).value()});
    outputs.push_back({operation.provenance.path, std::move(provenance_blob).value()});
    outputs.push_back({operation.marker.path, std::move(marker_blob).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        job, std::move(depends), std::move(outputs), OperationResult{std::monostate{}}});
}

} // namespace portemon::runtime::producer::field_weather
