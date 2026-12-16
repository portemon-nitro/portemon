#include "runtime/src/storage/snapshot.hpp"
#include "runtime/src/storage/snapshot_result.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"

#include <json.hpp>

#include <algorithm>
#include <array>
#include <cassert>
#include <exception>
#include <limits>
#include <map>
#include <set>
#include <string_view>
#include <utility>

namespace portemon::runtime::storage {
namespace snapshot_detail {
using Json = nlohmann::json;

Error malformed(const char* context) { return Error{ErrorCode::codec, context}; }

bool exact_unsigned(const Json& value, std::uint64_t maximum, std::uint64_t& result) {
    if (value.is_number_unsigned()) {
        result = value.get<std::uint64_t>();
    } else if (value.is_number_integer()) {
        const std::int64_t signed_value = value.get<std::int64_t>();
        if (signed_value < 0)
            return false;
        result = static_cast<std::uint64_t>(signed_value);
    } else {
        return false;
    }
    return result <= maximum;
}

bool exact_fields(const Json& value, std::initializer_list<std::string_view> fields) {
    if (!value.is_object() || value.size() != fields.size())
        return false;
    for (const std::string_view field : fields) {
        if (!value.contains(field))
            return false;
    }
    return true;
}

bool allowed_fields(const Json& value, std::initializer_list<std::string_view> required,
                    std::initializer_list<std::string_view> optional) {
    if (!value.is_object() || value.size() < required.size() ||
        value.size() > required.size() + optional.size())
        return false;
    for (const std::string_view field : required) {
        if (!value.contains(field))
            return false;
    }
    for (auto iterator = value.begin(); iterator != value.end(); ++iterator) {
        const std::string_view key = iterator.key();
        if (std::find(required.begin(), required.end(), key) == required.end() &&
            std::find(optional.begin(), optional.end(), key) == optional.end())
            return false;
    }
    return true;
}

bool read_u32(const Json& value, std::uint32_t& result) {
    std::uint64_t parsed = 0;
    if (!exact_unsigned(value, std::numeric_limits<std::uint32_t>::max(), parsed))
        return false;
    result = static_cast<std::uint32_t>(parsed);
    return true;
}

bool read_i32(const Json& value, std::int32_t& result) {
    if (!value.is_number_integer())
        return false;
    const std::int64_t parsed = value.get<std::int64_t>();
    if (parsed < std::numeric_limits<std::int32_t>::min() ||
        parsed > std::numeric_limits<std::int32_t>::max())
        return false;
    result = static_cast<std::int32_t>(parsed);
    return true;
}

bool read_i64(const Json& value, std::int64_t& result) {
    if (!value.is_number_integer())
        return false;
    result = value.get<std::int64_t>();
    return true;
}

bool read_finite(const Json& value, double& result) {
    if (!value.is_number())
        return false;
    result = value.get<double>();
    return std::isfinite(result);
}

// Tagged literal codec for the dynamic-model descriptor projection: the
// descriptor is a manifest value produced by the shared model compiler,
// encoded with exact key/number fidelity and bounded shape.
bool valid_utf8(std::string_view text) {
    std::size_t index = 0;
    while (index < text.size()) {
        const auto first = static_cast<unsigned char>(text[index]);
        if (first < 0x80U) {
            ++index;
            continue;
        }
        std::size_t length = 0;
        std::uint32_t codepoint = 0;
        if ((first & 0xE0U) == 0xC0U) {
            length = 2;
            codepoint = first & 0x1FU;
        } else if ((first & 0xF0U) == 0xE0U) {
            length = 3;
            codepoint = first & 0x0FU;
        } else if ((first & 0xF8U) == 0xF0U) {
            length = 4;
            codepoint = first & 0x07U;
        } else {
            return false;
        }
        if (index + length > text.size())
            return false;
        for (std::size_t offset = 1; offset < length; ++offset) {
            const auto next = static_cast<unsigned char>(text[index + offset]);
            if ((next & 0xC0U) != 0x80U)
                return false;
            codepoint = (codepoint << 6U) | (next & 0x3FU);
        }
        if ((length == 2 && codepoint < 0x80U) || (length == 3 && codepoint < 0x800U) ||
            (length == 4 && codepoint < 0x10000U) || codepoint > 0x10FFFFU ||
            (codepoint >= 0xD800U && codepoint <= 0xDFFFU))
            return false;
        index += length;
    }
    return true;
}

// Literal strings carry exact retail bytes; those that are not valid
// UTF-8 encode as a byte array so the JSON manifest dump never rejects
// them and decoding restores the identical bytes.
Json json_text_value(const std::string& text) {
    if (valid_utf8(text))
        return Json{{"t", "str"}, {"v", text}};
    Json bytes = Json::array();
    for (const char character : text)
        bytes.push_back(static_cast<unsigned char>(character));
    return Json{{"t", "bytes"}, {"v", std::move(bytes)}};
}

Json json_literal_value(const producer::LiteralValue& value, std::uint32_t depth) {
    if (depth > 64U)
        return Json{{"t", "invalid"}};
    if (std::holds_alternative<std::monostate>(value.value))
        return Json{{"t", "null"}};
    if (const auto* boolean = std::get_if<bool>(&value.value))
        return Json{{"t", "bool"}, {"v", *boolean}};
    if (const auto* number = std::get_if<double>(&value.value))
        return Json{{"t", "num"}, {"v", *number}};
    if (const auto* text = std::get_if<std::string>(&value.value))
        return json_text_value(*text);
    const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
    Json entries = Json::array();
    if (table != nullptr && *table) {
        for (const producer::LiteralEntry& entry : (*table)->entries) {
            Json key = std::holds_alternative<std::string>(entry.key.value)
                           ? json_text_value(std::get<std::string>(entry.key.value))
                           : Json{{"t", "int"}, {"v", std::get<std::int64_t>(entry.key.value)}};
            entries.push_back(
                Json::array({std::move(key), json_literal_value(entry.value, depth + 1U)}));
        }
    }
    return Json{{"t", "table"}, {"entries", std::move(entries)}};
}

bool decode_literal_value(const Json& value, producer::LiteralValue& output, std::uint32_t depth,
                          std::size_t& budget) {
    if (depth > 64U || budget == 0U || !value.is_object() || !value.contains("t") ||
        !value.at("t").is_string())
        return false;
    --budget;
    const std::string tag = value.at("t").get<std::string>();
    if (tag == "null") {
        if (!exact_fields(value, {"t"}))
            return false;
        output = producer::LiteralValue{std::monostate{}};
        return true;
    }
    if (tag == "bool") {
        if (!exact_fields(value, {"t", "v"}) || !value.at("v").is_boolean())
            return false;
        output = producer::LiteralValue{value.at("v").get<bool>()};
        return true;
    }
    if (tag == "num") {
        if (!exact_fields(value, {"t", "v"}) || !value.at("v").is_number())
            return false;
        const double number = value.at("v").get<double>();
        if (!std::isfinite(number))
            return false;
        output = producer::LiteralValue{number};
        return true;
    }
    if (tag == "str") {
        if (!exact_fields(value, {"t", "v"}) || !value.at("v").is_string())
            return false;
        output = producer::LiteralValue{value.at("v").get<std::string>()};
        return true;
    }
    if (tag == "bytes") {
        if (!exact_fields(value, {"t", "v"}) || !value.at("v").is_array() ||
            value.at("v").size() > budget)
            return false;
        std::string bytes;
        bytes.reserve(value.at("v").size());
        for (const Json& byte : value.at("v")) {
            if (!byte.is_number_unsigned() && !byte.is_number_integer())
                return false;
            const auto number = byte.get<std::int64_t>();
            if (number < 0 || number > 255)
                return false;
            bytes.push_back(static_cast<char>(number));
        }
        budget -= value.at("v").size();
        output = producer::LiteralValue{std::move(bytes)};
        return true;
    }
    if (tag != "table" || !exact_fields(value, {"t", "entries"}) ||
        !value.at("entries").is_array() || value.at("entries").size() > 262144U)
        return false;
    auto table = std::make_shared<producer::LiteralValue::Table>();
    std::set<std::pair<std::string, std::int64_t>> seen_keys;
    std::set<std::string> seen_text_keys;
    for (const Json& entry : value.at("entries")) {
        if (!entry.is_array() || entry.size() != 2U || !entry.at(0).is_object() ||
            !entry.at(0).contains("t") || !entry.at(0).at("t").is_string())
            return false;
        producer::LiteralKey key;
        const Json& key_json = entry.at(0);
        const std::string key_tag = key_json.at("t").get<std::string>();
        if (key_tag == "str" || key_tag == "bytes") {
            std::string text;
            if (key_tag == "str") {
                if (!exact_fields(key_json, {"t", "v"}) || !key_json.at("v").is_string())
                    return false;
                text = key_json.at("v").get<std::string>();
            } else {
                if (!exact_fields(key_json, {"t", "v"}) || !key_json.at("v").is_array() ||
                    key_json.at("v").size() > budget)
                    return false;
                for (const Json& byte : key_json.at("v")) {
                    if (!byte.is_number_unsigned() && !byte.is_number_integer())
                        return false;
                    const auto number = byte.get<std::int64_t>();
                    if (number < 0 || number > 255)
                        return false;
                    text.push_back(static_cast<char>(number));
                }
                budget -= key_json.at("v").size();
            }
            key.value = std::move(text);
            if (!seen_text_keys.insert(std::get<std::string>(key.value)).second)
                return false;
        } else if (key_tag == "int") {
            if (!exact_fields(key_json, {"t", "v"}) || !key_json.at("v").is_number_integer())
                return false;
            key.value = key_json.at("v").get<std::int64_t>();
            if (!seen_keys.insert({"", std::get<std::int64_t>(key.value)}).second)
                return false;
        } else {
            return false;
        }
        producer::LiteralValue entry_value;
        if (!decode_literal_value(entry.at(1), entry_value, depth + 1U, budget))
            return false;
        table->entries.push_back({std::move(key), std::move(entry_value)});
    }
    output = producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(table))};
    return true;
}

} // namespace snapshot_detail

namespace {
using namespace snapshot_detail;
using codec::ZipMember;
using Json = nlohmann::json;

const char* as_chars(const std::byte* bytes) noexcept {
    return static_cast<const char*>(static_cast<const void*>(bytes));
}

std::string json_string(std::string_view value) {
    std::string result{"\""};
    for (const char raw_character : value) {
        const auto character = static_cast<unsigned char>(raw_character);
        if (character == '"' || character == '\\') {
            result.push_back('\\');
            result.push_back(static_cast<char>(character));
        } else if (character < 0x20U) {
            constexpr char digits[] = "0123456789abcdef";
            result.append("\\u00");
            result.push_back(digits[character >> 4U]);
            result.push_back(digits[character & 0x0fU]);
        } else {
            result.push_back(static_cast<char>(character));
        }
    }
    result.push_back('"');
    return result;
}

std::uint32_t checksum(std::string_view value) noexcept {
    return codec::crc32(std::as_bytes(std::span(value.data(), value.size())));
}

std::uint32_t checksum(std::span<const std::byte> value) noexcept { return codec::crc32(value); }

Result<ImmutableBuffer> immutable(std::span<const std::byte> bytes,
                                  const std::shared_ptr<ByteAccounting>& accounting) {
    auto created = BufferBuilder::create(bytes.size(), accounting, ByteCategory::snapshot_extra);
    if (!created)
        return Result<ImmutableBuffer>::failure(created.error());
    BufferBuilder builder = std::move(created).value();
    auto appended = builder.append(bytes);
    if (!appended)
        return Result<ImmutableBuffer>::failure(appended.error());
    return std::move(builder).seal();
}

std::string json_job_ref(const producer::JobRef& ref) {
    return "{\"family\":" + json_string(ref.family) + ",\"selector\":" + json_string(ref.selector) +
           "}";
}

std::string json_job_refs(const std::vector<producer::JobRef>& refs) {
    std::string result = "[";
    for (std::size_t index = 0; index < refs.size(); ++index) {
        if (index != 0)
            result.push_back(',');
        result += json_job_ref(refs[index]);
    }
    result.push_back(']');
    return result;
}

Result<producer::OperationResult> decode_operation_result(const Json& value) {
    if (value.is_null())
        return Result<producer::OperationResult>::success(std::monostate{});
    if (value.is_object() && value.value("type", "") == "bundle_definition") {
        if (!exact_fields(value, {"type", "definitionDigest"}) ||
            !value.at("definitionDigest").is_string())
            return Result<producer::OperationResult>::failure(
                malformed("snapshot bundle-definition result is invalid"));
        const std::string& digest = value.at("definitionDigest").get<std::string>();
        const bool digest_valid =
            digest.size() == 64U &&
            std::all_of(digest.begin(), digest.end(), [](unsigned char character) {
                return (character >= '0' && character <= '9') ||
                       (character >= 'a' && character <= 'f');
            });
        if (!digest_valid)
            return Result<producer::OperationResult>::failure(
                malformed("snapshot bundle-definition digest is invalid"));
        return Result<producer::OperationResult>::success(producer::BundleDefinitionResult{digest});
    }
    if (value.is_object() && value.value("type", "") == "raster_compose") {
        auto decoded = decode_raster_compose(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "raster_pack") {
        auto decoded = decode_raster_pack(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "raster_metrics") {
        auto decoded = decode_raster_metrics(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_cell") {
        auto decoded = decode_g2d_cell(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_cell_bank") {
        auto decoded = decode_g2d_cell_bank(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_archive_scan") {
        auto decoded = decode_g2d_archive_scan(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_tiles") {
        auto decoded = decode_g2d_tiles(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_animation") {
        auto decoded = decode_g2d_animation(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_animation_bank") {
        auto decoded = decode_g2d_animation_bank(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "picture_tracks") {
        auto decoded = decode_picture_tracks(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "phonebook_records") {
        auto decoded = decode_phonebook(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "resdat_validate") {
        auto decoded = decode_resdat_validate(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "indexed_highlights") {
        auto decoded = decode_raster_indexed_highlights(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_palette") {
        auto decoded = decode_g2d_palette(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "message_entries") {
        auto decoded = decode_message_entries(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "source_facts") {
        auto decoded = decode_source_facts(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_animation_metadata") {
        auto decoded = decode_g2d_animation_metadata(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_resdat_frames") {
        auto decoded = decode_g2d_resdat_frames(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g3d_model") {
        auto decoded = decode_g3d_model(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "pattern_model") {
        auto decoded = decode_pattern_model(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "building_model") {
        auto decoded = decode_building_model(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "spl_particles") {
        if (!exact_fields(value,
                          {"type", "emitters", "textures", "texturePaths", "textureSha1s"}) ||
            !value.at("texturePaths").is_array() || value.at("texturePaths").empty() ||
            value.at("texturePaths").size() > 4096U || !value.at("textureSha1s").is_array() ||
            value.at("textureSha1s").size() != value.at("texturePaths").size())
            return Result<producer::OperationResult>::failure(
                malformed("snapshot spl-particles result is invalid"));
        producer::SplParticlesResult result;
        std::size_t budget = 1048576U;
        if (!decode_literal_value(value.at("emitters"), result.emitters, 0U, budget) ||
            !decode_literal_value(value.at("textures"), result.textures, 0U, budget))
            return Result<producer::OperationResult>::failure(
                malformed("snapshot spl-particles result is invalid"));
        std::set<std::string> seen;
        for (const Json& item : value.at("texturePaths")) {
            if (!item.is_string() || item.get<std::string>().empty() ||
                !seen.insert(item.get<std::string>()).second)
                return Result<producer::OperationResult>::failure(
                    malformed("snapshot spl-particles result is invalid"));
            result.texture_paths.push_back(item.get<std::string>());
        }
        for (const Json& item : value.at("textureSha1s")) {
            if (!item.is_string() || item.get<std::string>().size() != 40U)
                return Result<producer::OperationResult>::failure(
                    malformed("snapshot spl-particles result is invalid"));
            result.texture_sha1s.push_back(item.get<std::string>());
        }
        return Result<producer::OperationResult>::success(std::move(result));
    }
    if (value.is_object() && value.value("type", "") == "overlay_words") {
        auto decoded = decode_overlay_words(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "field_font") {
        auto decoded = decode_field_font(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "pokedex") {
        auto decoded = decode_pokedex(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "pokemon_care_catalog") {
        auto decoded = decode_pokemon_care_catalog(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "battle_effect") {
        auto decoded = decode_battle_effect(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "battle_scene") {
        auto decoded = decode_battle_scene(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_catalog_resource") {
        auto decoded = decode_g2d_catalog_resource(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_catalog_resources") {
        auto decoded = decode_g2d_catalog_resources(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "follower_interactions_catalog") {
        auto decoded = decode_follower_interactions_catalog(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "field_actor_visuals") {
        auto decoded = decode_field_actor_visuals(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "field_actor_loader_visuals") {
        auto decoded = decode_field_actor_loader_visuals(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_screen_renders") {
        auto decoded = decode_g2d_screen_renders(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "g2d_screen") {
        auto decoded = decode_g2d_screen(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "audio_catalog") {
        auto decoded = decode_audio_catalog(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "mon_catalog") {
        auto decoded = decode_mon_catalog(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "mon_layout") {
        auto decoded = decode_mon_layout(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "mon_icon_visual") {
        auto decoded = decode_mon_icon_visual(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "mon_indexed_portrait") {
        auto decoded = decode_mon_indexed_portrait(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "mon_footprint_atlas") {
        auto decoded = decode_mon_footprint_atlas(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "mon_portrait_visual") {
        auto decoded = decode_mon_portrait_visual(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "mon_page_pack") {
        auto decoded = decode_mon_page_pack(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "audio_summary") {
        auto decoded = decode_audio_summary(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "script_member") {
        auto decoded = decode_script_member(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "script_summary") {
        auto decoded = decode_script_summary(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "field_cell") {
        auto decoded = decode_field_cell(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    if (value.is_object() && value.value("type", "") == "source_inventory") {
        auto decoded = decode_source_inventory(value);
        if (!decoded)
            return Result<producer::OperationResult>::failure(decoded.error());
        return Result<producer::OperationResult>::success(std::move(decoded).value());
    }
    return Result<producer::OperationResult>::failure(malformed("snapshot result is invalid"));
}

std::size_t snapshot_fact_count(const SnapshotCut& cut) noexcept {
    return cut.fact_owners.empty() ? cut.facts.size() : cut.fact_owners.size();
}

bool add_capacity(std::size_t& total, std::size_t count, std::size_t element_size) noexcept {
    if (count != 0 && element_size > std::numeric_limits<std::size_t>::max() / count)
        return false;
    const std::size_t bytes = count * element_size;
    if (bytes > std::numeric_limits<std::size_t>::max() - total)
        return false;
    total += bytes;
    return true;
}

bool add_string_capacity(std::size_t& total, const std::string& value) noexcept {
    return add_capacity(total, value.capacity(), sizeof(char));
}

bool add_job_capacity(std::size_t& total, const producer::JobRef& job) noexcept {
    return add_string_capacity(total, job.family) && add_string_capacity(total, job.selector);
}

bool retained_snapshot_capacity(const SnapshotCut& cut, std::size_t& total) noexcept {
    if (!add_string_capacity(total, cut.identity.version_id) ||
        !add_string_capacity(total, cut.identity.rom_sha1) ||
        !add_string_capacity(total, cut.identity.asset_revision) ||
        !add_string_capacity(total, cut.identity.script_api) ||
        !add_string_capacity(total, cut.identity.producer_id) ||
        !add_string_capacity(total, cut.identity.generation_id) ||
        !add_capacity(total, cut.entries.capacity(), sizeof(StoreEntry)) ||
        !add_capacity(total, cut.facts.capacity(), sizeof(ArtifactFact)) ||
        !add_capacity(total, cut.fact_owners.capacity(),
                      sizeof(std::shared_ptr<const ArtifactFact>)))
        return false;
    for (const StoreEntry& entry : cut.entries) {
        if (!add_string_capacity(total, entry.path))
            return false;
    }
    for (const ArtifactFact& fact : cut.facts) {
        if (!add_job_capacity(total, fact.job) ||
            !add_capacity(total, fact.depends.capacity(), sizeof(producer::JobRef)) ||
            !add_capacity(total, fact.paths.capacity(), sizeof(std::string)))
            return false;
        for (const producer::JobRef& dependency : fact.depends) {
            if (!add_job_capacity(total, dependency))
                return false;
        }
        for (const std::string& path : fact.paths) {
            if (!add_string_capacity(total, path))
                return false;
        }
    }
    if (cut.scopes) {
        if (!add_capacity(total, cut.scopes->milestones.capacity(),
                          sizeof(decltype(cut.scopes->milestones)::value_type)) ||
            !add_capacity(total, cut.scopes->complete.capacity(), sizeof(producer::JobRef)))
            return false;
        for (const auto& [name, roots] : cut.scopes->milestones) {
            if (!add_string_capacity(total, name) ||
                !add_capacity(total, roots.capacity(), sizeof(producer::JobRef)))
                return false;
            for (const producer::JobRef& root : roots) {
                if (!add_job_capacity(total, root))
                    return false;
            }
        }
        for (const producer::JobRef& root : cut.scopes->complete) {
            if (!add_job_capacity(total, root))
                return false;
        }
    }
    return !cut.first_play_scope || add_string_capacity(total, *cut.first_play_scope);
}

const ArtifactFact& snapshot_fact(const SnapshotCut& cut, std::size_t index) noexcept {
    return cut.fact_owners.empty() ? cut.facts[index] : *cut.fact_owners[index];
}

std::string snapshot_manifest(const SnapshotCut& cut,
                              const std::vector<std::uint64_t>& local_offsets) {
    std::string manifest = "{\"schema\":\"portemon-cache-zip-v3\",\"identity\":{";
    manifest += "\"schema\":" + std::to_string(cut.identity.schema) +
                ",\"versionId\":" + json_string(cut.identity.version_id) +
                ",\"romSha1\":" + json_string(cut.identity.rom_sha1) +
                ",\"assetRevision\":" + json_string(cut.identity.asset_revision) +
                ",\"scriptApi\":" + json_string(cut.identity.script_api) +
                ",\"producerId\":" + json_string(cut.identity.producer_id) +
                ",\"generationId\":" + json_string(cut.identity.generation_id) +
                "},\"revision\":" + std::to_string(cut.revision) + ",\"entries\":[";
    for (std::size_t index = 0; index < cut.entries.size(); ++index) {
        const StoreEntry& entry = cut.entries[index];
        if (index != 0)
            manifest.push_back(',');
        manifest +=
            "{\"path\":" + json_string(entry.path) +
            ",\"size\":" + std::to_string(entry.blob.logical_size) +
            ",\"method\":" + std::to_string(entry.blob.method) +
            ",\"packedSize\":" + std::to_string(entry.blob.buffer->size()) +
            ",\"unsignedCrc32\":" + std::to_string(entry.blob.crc32) +
            ",\"localHeaderOffset\":" + std::to_string(local_offsets[index]) +
            ",\"compressedSha256\":" + json_string(codec::sha256_hex(entry.blob.buffer->bytes())) +
            "}";
    }
    manifest += "],\"artifacts\":[";
    for (std::size_t index = 0; index < snapshot_fact_count(cut); ++index) {
        const ArtifactFact& fact = snapshot_fact(cut, index);
        if (index != 0)
            manifest.push_back(',');
        manifest += "{\"job\":{" + std::string("\"family\":") + json_string(fact.job.family) +
                    ",\"selector\":" + json_string(fact.job.selector) + "},\"dependencies\":[";
        for (std::size_t dependency = 0; dependency < fact.depends.size(); ++dependency) {
            if (dependency != 0)
                manifest.push_back(',');
            manifest += "{\"family\":" + json_string(fact.depends[dependency].family) +
                        ",\"selector\":" + json_string(fact.depends[dependency].selector) + "}";
        }
        manifest += "],\"files\":[";
        for (std::size_t file = 0; file < fact.paths.size(); ++file) {
            const auto entry = std::find_if(cut.entries.begin(), cut.entries.end(),
                                            [&fact, file](const StoreEntry& candidate) {
                                                return candidate.path == fact.paths[file];
                                            });
            assert(entry != cut.entries.end());
            if (file != 0)
                manifest.push_back(',');
            manifest += std::to_string(static_cast<std::size_t>(entry - cut.entries.begin()));
        }
        manifest += "],\"result\":";
        if (const auto* inventory = std::get_if<producer::SourceInventory>(&fact.result))
            manifest += json_source_inventory(*inventory).dump();
        else if (const auto* cell = std::get_if<producer::FieldCellResult>(&fact.result))
            manifest += json_field_cell(*cell).dump();
        else if (const auto* catalog = std::get_if<producer::AudioCatalogResult>(&fact.result))
            manifest += json_audio_catalog(*catalog).dump();
        else if (const auto* mon_catalog = std::get_if<producer::MonCatalogResult>(&fact.result)) {
            manifest += json_mon_catalog(*mon_catalog).dump();
        } else if (const auto* layout = std::get_if<producer::MonLayoutResult>(&fact.result)) {
            manifest += json_mon_layout(*layout).dump();
        } else if (const auto* visual = std::get_if<producer::MonIconVisualResult>(&fact.result)) {
            manifest += json_mon_icon_visual(*visual).dump();
        } else if (const auto* indexed =
                       std::get_if<producer::MonIndexedPortraitResult>(&fact.result)) {
            manifest += json_mon_indexed_portrait(*indexed).dump();
        } else if (const auto* atlas =
                       std::get_if<producer::MonFootprintAtlasResult>(&fact.result)) {
            manifest += json_mon_footprint_atlas(*atlas).dump();
        } else if (const auto* portrait_visual =
                       std::get_if<producer::MonPortraitVisualResult>(&fact.result)) {
            manifest += json_mon_portrait_visual(*portrait_visual).dump();
        } else if (const auto* page_pack = std::get_if<producer::MonPagePackResult>(&fact.result)) {
            manifest += json_mon_page_pack(*page_pack).dump();
        } else if (const auto* summary = std::get_if<producer::AudioSummaryResult>(&fact.result)) {
            manifest += json_audio_summary(*summary).dump();
        } else if (const auto* member = std::get_if<producer::ScriptMemberResult>(&fact.result)) {
            manifest += json_script_member(*member).dump();
        } else if (const auto* script_summary =
                       std::get_if<producer::ScriptSummaryResult>(&fact.result)) {
            manifest += json_script_summary(*script_summary).dump();
        } else if (const auto* bundle =
                       std::get_if<producer::BundleDefinitionResult>(&fact.result)) {
            manifest +=
                Json{{"type", "bundle_definition"}, {"definitionDigest", bundle->definition_digest}}
                    .dump();
        } else if (const auto* compose = std::get_if<producer::RasterComposeResult>(&fact.result)) {
            manifest += json_raster_compose(*compose).dump();
        } else if (const auto* pack = std::get_if<producer::RasterPackResult>(&fact.result)) {
            manifest += json_raster_pack(*pack).dump();
        } else if (const auto* metrics = std::get_if<producer::RasterMetricsResult>(&fact.result)) {
            manifest += json_raster_metrics(*metrics).dump();
        } else if (const auto* cell_image = std::get_if<producer::G2dCellResult>(&fact.result)) {
            manifest += json_g2d_cell(*cell_image).dump();
        } else if (const auto* cell_bank = std::get_if<producer::G2dCellBankResult>(&fact.result)) {
            manifest += json_g2d_cell_bank(*cell_bank).dump();
        } else if (const auto* scan_result =
                       std::get_if<producer::G2dArchiveScanResult>(&fact.result)) {
            manifest += json_g2d_archive_scan(*scan_result).dump();
        } else if (const auto* tiles = std::get_if<producer::G2dTilesResult>(&fact.result)) {
            manifest += json_g2d_tiles(*tiles).dump();
        } else if (const auto* animation_image =
                       std::get_if<producer::G2dAnimationResult>(&fact.result)) {
            manifest += json_g2d_animation(*animation_image).dump();
        } else if (const auto* bank = std::get_if<producer::G2dAnimationBankResult>(&fact.result)) {
            manifest += json_g2d_animation_bank(*bank).dump();
        } else if (const auto* tracks = std::get_if<producer::PictureTracksResult>(&fact.result)) {
            manifest += json_picture_tracks(*tracks).dump();
        } else if (const auto* pokedex = std::get_if<producer::PokedexResult>(&fact.result)) {
            manifest += json_pokedex(*pokedex).dump();
        } else if (const auto* phonebook = std::get_if<producer::PhonebookResult>(&fact.result)) {
            manifest += json_phonebook(*phonebook).dump();
        } else if (const auto* resdat_validation =
                       std::get_if<producer::ResdatValidateResult>(&fact.result)) {
            manifest += json_resdat_validate(*resdat_validation).dump();
        } else if (const auto* palette = std::get_if<producer::G2dPaletteResult>(&fact.result)) {
            manifest += json_g2d_palette(*palette).dump();
        } else if (const auto* messages =
                       std::get_if<producer::MessageEntriesResult>(&fact.result)) {
            manifest += json_message_entries(*messages).dump();
        } else if (const auto* animation_metadata =
                       std::get_if<producer::G2dAnimationMetadataResult>(&fact.result)) {
            manifest += json_g2d_animation_metadata(*animation_metadata).dump();
        } else if (const auto* resdat = std::get_if<producer::ResdatFramesResult>(&fact.result)) {
            manifest += json_g2d_resdat_frames(*resdat).dump();
        } else if (const auto* model = std::get_if<producer::G3dModelResult>(&fact.result)) {
            manifest += json_g3d_model(*model).dump();
        } else if (const auto* pattern = std::get_if<producer::PatternModelResult>(&fact.result)) {
            manifest += json_pattern_model(*pattern).dump();
        } else if (const auto* building =
                       std::get_if<producer::BuildingModelResult>(&fact.result)) {
            manifest += json_building_model(*building).dump();
        } else if (const auto* highlights =
                       std::get_if<producer::RasterIndexedHighlightsResult>(&fact.result)) {
            manifest += json_raster_indexed_highlights(*highlights).dump();
        } else if (const auto* source_facts =
                       std::get_if<producer::SourceFactsResult>(&fact.result)) {
            manifest += json_source_facts(*source_facts).dump();
        } else if (const auto* spl = std::get_if<producer::SplParticlesResult>(&fact.result)) {
            Json texture_paths = Json::array();
            for (const std::string& path : spl->texture_paths)
                texture_paths.push_back(path);
            Json texture_sha1s = Json::array();
            for (const std::string& digest : spl->texture_sha1s)
                texture_sha1s.push_back(digest);
            manifest += Json{{"type", "spl_particles"},
                             {"emitters", json_literal_value(spl->emitters, 0U)},
                             {"textures", json_literal_value(spl->textures, 0U)},
                             {"texturePaths", std::move(texture_paths)},
                             {"textureSha1s", std::move(texture_sha1s)}}
                            .dump();
        } else if (const auto* overlay = std::get_if<producer::OverlayWordsResult>(&fact.result)) {
            manifest += json_overlay_words(*overlay).dump();
        } else if (const auto* field_font = std::get_if<producer::FieldFontResult>(&fact.result)) {
            manifest += json_field_font(*field_font).dump();
        } else if (const auto* care =
                       std::get_if<producer::PokemonCareCatalogResult>(&fact.result)) {
            manifest += json_pokemon_care_catalog(*care).dump();
        } else if (const auto* battle_effect =
                       std::get_if<producer::BattleEffectResult>(&fact.result)) {
            manifest += json_battle_effect(*battle_effect).dump();
        } else if (const auto* battle_scene =
                       std::get_if<producer::BattleSceneResult>(&fact.result)) {
            manifest += json_battle_scene(*battle_scene).dump();
        } else if (const auto* catalog_resources =
                       std::get_if<producer::G2dCatalogResourcesResult>(&fact.result)) {
            manifest += json_g2d_catalog_resources(*catalog_resources).dump();
        } else if (const auto* catalog_resource =
                       std::get_if<producer::G2dCatalogResourceResult>(&fact.result)) {
            manifest += json_g2d_catalog_resource(*catalog_resource).dump();
        } else if (const auto* follower =
                       std::get_if<producer::FollowerInteractionsCatalogResult>(&fact.result)) {
            manifest += json_follower_interactions_catalog(*follower).dump();
        } else if (const auto* actors =
                       std::get_if<producer::FieldActorVisualsResult>(&fact.result)) {
            manifest += json_field_actor_visuals(*actors).dump();
        } else if (const auto* loader =
                       std::get_if<producer::FieldActorLoaderVisualsResult>(&fact.result)) {
            manifest += json_field_actor_loader_visuals(*loader).dump();
        } else if (const auto* renders =
                       std::get_if<producer::G2dScreenRendersResult>(&fact.result)) {
            manifest += json_g2d_screen_renders(*renders).dump();
        } else if (const auto* screen = std::get_if<producer::G2dScreenResult>(&fact.result)) {
            manifest += json_g2d_screen(*screen).dump();
        } else
            manifest += "null";
        manifest.push_back('}');
    }
    manifest += "],\"scopes\":";
    if (!cut.scopes) {
        manifest += "null";
    } else {
        manifest += "{\"milestones\":[";
        for (std::size_t index = 0; index < cut.scopes->milestones.size(); ++index) {
            if (index != 0)
                manifest.push_back(',');
            const auto& [name, roots] = cut.scopes->milestones[index];
            manifest +=
                "{\"name\":" + json_string(name) + ",\"roots\":" + json_job_refs(roots) + "}";
        }
        manifest += "],\"complete\":" + json_job_refs(cut.scopes->complete) + "}";
    }
    manifest += ",\"recordedFirstPlayScope\":";
    manifest += cut.first_play_scope ? json_string(*cut.first_play_scope) : "null";
    manifest.push_back('}');
    return manifest;
}

std::vector<std::uint64_t> snapshot_local_offsets(const SnapshotCut& cut,
                                                  std::size_t manifest_size) {
    std::vector<std::uint64_t> offsets(cut.entries.size());
    std::uint64_t offset = 30U + std::string_view("cache-index.json").size() + manifest_size;
    for (std::size_t index = 0; index < cut.entries.size(); ++index) {
        offsets[index] = offset;
        offset += 30U + cut.entries[index].path.size() + cut.entries[index].blob.buffer->size();
    }
    return offsets;
}

} // namespace

SnapshotCursor::SnapshotCursor(SnapshotCut cut, std::shared_ptr<ByteAccounting> accounting)
    : cut_(std::move(cut)), accounting_(std::move(accounting)) {
    if (cut_.store_owner != nullptr) {
        cut_.revision = cut_.store_owner->revision;
        cut_.entries.reserve(cut_.store_owner->entries.size());
        cut_.fact_owners.reserve(cut_.store_owner->facts.size());
        for (const auto& [_, entry] : cut_.store_owner->entries)
            cut_.entries.push_back(entry);
        for (const auto& [_, fact] : cut_.store_owner->facts)
            cut_.fact_owners.push_back(fact);
    }
    std::sort(
        cut_.entries.begin(), cut_.entries.end(),
        [](const StoreEntry& left, const StoreEntry& right) { return left.path < right.path; });
    std::sort(
        cut_.facts.begin(), cut_.facts.end(),
        [](const ArtifactFact& left, const ArtifactFact& right) { return left.job < right.job; });
    std::sort(cut_.fact_owners.begin(), cut_.fact_owners.end(),
              [](const auto& left, const auto& right) { return left->job < right->job; });
    if (!retained_snapshot_capacity(cut_, retained_capacity_))
        throw std::bad_alloc();
    std::vector<std::uint64_t> offsets(cut_.entries.size());
    for (std::size_t attempt = 0; attempt < 8; ++attempt) {
        manifest_ = snapshot_manifest(cut_, offsets);
        const auto updated = snapshot_local_offsets(cut_, manifest_.size());
        if (updated == offsets)
            break;
        offsets = updated;
    }
    if (snapshot_local_offsets(cut_, manifest_.size()) != offsets)
        manifest_ = snapshot_manifest(cut_, offsets);
    if (snapshot_local_offsets(cut_, manifest_.size()) != offsets || !charge_stream_capacity())
        throw std::bad_alloc();
}

SnapshotCursor::~SnapshotCursor() {
    if (accounting_ != nullptr && extra_capacity_ != 0)
        accounting_->release(ByteCategory::snapshot_extra, extra_capacity_);
}

bool SnapshotCursor::charge_extra(std::size_t capacity) noexcept {
    if (capacity < extra_capacity_ || capacity > std::numeric_limits<std::uint64_t>::max())
        return false;
    const auto requested = static_cast<std::uint64_t>(capacity);
    if (accounting_ != nullptr &&
        !accounting_->acquire(ByteCategory::snapshot_extra, requested - extra_capacity_))
        return false;
    extra_capacity_ = requested;
    return true;
}

bool SnapshotCursor::charge_stream_capacity() noexcept {
    std::size_t capacity = retained_capacity_;
    return add_capacity(capacity, manifest_.capacity(), sizeof(char)) &&
           add_capacity(capacity, central_directory_.capacity(), sizeof(std::byte)) &&
           add_capacity(capacity, local_offsets_.capacity(), sizeof(std::uint32_t)) &&
           charge_extra(capacity);
}

Result<producer::StreamChunk> SnapshotCursor::owned_chunk(std::vector<std::byte> bytes,
                                                          std::size_t maximum_bytes) {
    if (pending_ == nullptr) {
        auto created = immutable(bytes, accounting_);
        if (!created)
            return Result<producer::StreamChunk>::failure(created.error());
        pending_ = std::move(created).value();
        pending_offset_ = 0;
    }
    const auto all = pending_->bytes();
    const std::size_t length = std::min(maximum_bytes, all.size() - pending_offset_);
    const auto span = all.subspan(pending_offset_, length);
    const ImmutableBuffer owner = pending_;
    pending_offset_ += length;
    archive_offset_ += length;
    if (pending_offset_ == all.size()) {
        pending_.reset();
        pending_offset_ = 0;
    }
    return Result<producer::StreamChunk>::success(producer::StreamChunk{owner, span, false});
}

Result<producer::StreamChunk> SnapshotCursor::next(std::size_t maximum_bytes) {
    if (maximum_bytes == 0) {
        return Result<producer::StreamChunk>::failure(
            Error{ErrorCode::invalid_input, "snapshot chunk size must be positive"});
    }
    if (pending_ != nullptr)
        return owned_chunk({}, maximum_bytes);
    const std::size_t members = cut_.entries.size() + 1;
    if (members > 65534 || manifest_.size() > std::numeric_limits<std::uint32_t>::max()) {
        return Result<producer::StreamChunk>::failure(
            Error{ErrorCode::overflow, "snapshot exceeds ZIP32 member limits"});
    }
    while (true) {
        if (stage_ == Stage::manifest_header || stage_ == Stage::entry_header) {
            if (stage_ == Stage::manifest_header) {
                if (archive_offset_ > std::numeric_limits<std::uint32_t>::max()) {
                    return Result<producer::StreamChunk>::failure(
                        Error{ErrorCode::overflow, "snapshot offset exceeds ZIP32"});
                }
                local_offsets_.push_back(static_cast<std::uint32_t>(archive_offset_));
                if (!charge_stream_capacity())
                    return Result<producer::StreamChunk>::failure(
                        Error{ErrorCode::overflow, "snapshot accounting overflow"});
                const ZipMember member{
                    "cache-index.json", static_cast<std::uint32_t>(manifest_.size()),
                    static_cast<std::uint32_t>(manifest_.size()), 0, checksum(manifest_)};
                std::vector<std::byte> header;
                codec::append_zip_local_header(header, member);
                stage_ = Stage::manifest_body;
                return owned_chunk(std::move(header), maximum_bytes);
            }
            const StoreEntry& entry = cut_.entries[member_index_];
            if (entry.blob.buffer == nullptr || entry.blob.buffer->size() > UINT32_MAX ||
                entry.blob.logical_size > UINT32_MAX || entry.path.size() > UINT16_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot asset exceeds ZIP32 limits"});
            }
            if (archive_offset_ > UINT32_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot offset exceeds ZIP32"});
            }
            local_offsets_.push_back(static_cast<std::uint32_t>(archive_offset_));
            if (!charge_stream_capacity())
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot accounting overflow"});
            const ZipMember member{entry.path, static_cast<std::uint32_t>(entry.blob.logical_size),
                                   static_cast<std::uint32_t>(entry.blob.buffer->size()),
                                   static_cast<std::uint16_t>(entry.blob.method), entry.blob.crc32};
            std::vector<std::byte> header;
            codec::append_zip_local_header(header, member);
            stage_ = Stage::entry_body;
            body_offset_ = 0;
            return owned_chunk(std::move(header), maximum_bytes);
        }
        if (stage_ == Stage::manifest_body) {
            const auto bytes = std::as_bytes(std::span(manifest_.data(), manifest_.size()));
            auto created = immutable(bytes, accounting_);
            if (!created)
                return Result<producer::StreamChunk>::failure(created.error());
            pending_ = std::move(created).value();
            stage_ = cut_.entries.empty() ? Stage::central_directory : Stage::entry_header;
            return owned_chunk({}, maximum_bytes);
        }
        if (stage_ == Stage::entry_body) {
            const StoreEntry& entry = cut_.entries[member_index_];
            const auto bytes = entry.blob.buffer->bytes();
            const std::size_t length = std::min(maximum_bytes, bytes.size() - body_offset_);
            const auto span = bytes.subspan(body_offset_, length);
            const ImmutableBuffer owner = entry.blob.buffer;
            body_offset_ += length;
            archive_offset_ += length;
            if (body_offset_ == bytes.size()) {
                ++member_index_;
                stage_ = member_index_ == cut_.entries.size() ? Stage::central_directory
                                                              : Stage::entry_header;
            }
            return Result<producer::StreamChunk>::success(
                producer::StreamChunk{owner, span, false});
        }
        if (stage_ == Stage::central_directory) {
            if (archive_offset_ > UINT32_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot central directory exceeds ZIP32"});
            }
            central_offset_ = static_cast<std::size_t>(archive_offset_);
            const ZipMember index{"cache-index.json", static_cast<std::uint32_t>(manifest_.size()),
                                  static_cast<std::uint32_t>(manifest_.size()), 0,
                                  checksum(manifest_)};
            codec::append_zip_central_header(central_directory_, index, local_offsets_[0]);
            for (std::size_t index_number = 0; index_number < cut_.entries.size(); ++index_number) {
                const StoreEntry& entry = cut_.entries[index_number];
                const ZipMember member{
                    entry.path, static_cast<std::uint32_t>(entry.blob.logical_size),
                    static_cast<std::uint32_t>(entry.blob.buffer->size()),
                    static_cast<std::uint16_t>(entry.blob.method), entry.blob.crc32};
                codec::append_zip_central_header(central_directory_, member,
                                                 local_offsets_[index_number + 1]);
            }
            stage_ = Stage::end_record;
            if (!charge_stream_capacity())
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot accounting overflow"});
            auto created = immutable(central_directory_, accounting_);
            if (!created)
                return Result<producer::StreamChunk>::failure(created.error());
            pending_ = std::move(created).value();
            return owned_chunk({}, maximum_bytes);
        }
        if (stage_ == Stage::end_record) {
            const std::size_t central_size = central_directory_.size();
            if (central_size > UINT32_MAX || central_offset_ > UINT32_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot central directory exceeds ZIP32"});
            }
            std::vector<std::byte> record;
            codec::append_zip_end_record(record, static_cast<std::uint16_t>(members),
                                         static_cast<std::uint32_t>(central_size),
                                         static_cast<std::uint32_t>(central_offset_));
            stage_ = Stage::done;
            return owned_chunk(std::move(record), maximum_bytes);
        }
        return Result<producer::StreamChunk>::success(producer::StreamChunk{nullptr, {}, true});
    }
}

// NOLINTNEXTLINE(performance-unnecessary-value-param): this operation consumes the archive owner.
Result<HydratedCandidate> hydrate_candidate(ImmutableBuffer archive,
                                            const producer::GenerationIdentity& expected_identity,
                                            const std::shared_ptr<ByteAccounting>& accounting) {
    if (archive == nullptr || archive->size() < 22) {
        return Result<HydratedCandidate>::failure(malformed("snapshot archive is truncated"));
    }
    try {
        const std::span<const std::byte> bytes = archive->bytes();
        const std::size_t search_start = bytes.size() > 65557 ? bytes.size() - 65557 : 0;
        std::optional<std::size_t> end_offset;
        for (std::size_t offset = bytes.size() - 22;; --offset) {
            if (codec::read_zip_u32(bytes, offset) == 0x06054b50U) {
                end_offset = offset;
                break;
            }
            if (offset == search_start)
                break;
        }
        if (!end_offset)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot ZIP end record is missing"));
        const std::size_t end = *end_offset;
        if (codec::read_zip_u16(bytes, end + 4) != 0 || codec::read_zip_u16(bytes, end + 6) != 0 ||
            codec::read_zip_u16(bytes, end + 8) != codec::read_zip_u16(bytes, end + 10) ||
            codec::read_zip_u16(bytes, end + 20) != 0 || end + 22 != bytes.size()) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot ZIP end record is unsupported"));
        }
        const std::size_t member_count = codec::read_zip_u16(bytes, end + 10);
        const std::size_t directory_size = codec::read_zip_u32(bytes, end + 12);
        const std::size_t directory_offset = codec::read_zip_u32(bytes, end + 16);
        if (directory_offset > end || directory_size > end - directory_offset ||
            directory_offset + directory_size != end) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot central directory range is invalid"));
        }
        struct Member final {
            std::uint32_t crc;
            std::uint32_t packed_size;
            std::uint32_t logical_size;
            std::uint16_t method;
            std::size_t local_header_offset;
            std::size_t body_offset;
        };
        std::map<std::string, Member> members;
        std::size_t cursor = directory_offset;
        for (std::size_t member_index = 0; member_index < member_count; ++member_index) {
            if (cursor > end || end - cursor < 46 ||
                codec::read_zip_u32(bytes, cursor) != 0x02014b50U) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot central directory entry is invalid"));
            }
            const std::uint16_t method = codec::read_zip_u16(bytes, cursor + 10);
            const std::uint32_t crc = codec::read_zip_u32(bytes, cursor + 16);
            const std::uint32_t packed_size = codec::read_zip_u32(bytes, cursor + 20);
            const std::uint32_t logical_size = codec::read_zip_u32(bytes, cursor + 24);
            const std::size_t name_size = codec::read_zip_u16(bytes, cursor + 28);
            const std::size_t extra_size = codec::read_zip_u16(bytes, cursor + 30);
            const std::size_t comment_size = codec::read_zip_u16(bytes, cursor + 32);
            const std::uint16_t disk_start = codec::read_zip_u16(bytes, cursor + 34);
            const std::size_t local_offset = codec::read_zip_u32(bytes, cursor + 42);
            const std::size_t record_size = 46 + name_size + extra_size + comment_size;
            const std::uint16_t flags = codec::read_zip_u16(bytes, cursor + 8);
            if (record_size > end - cursor || (method != 0 && method != 8) || flags != 0 ||
                disk_start != 0) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot member metadata is invalid"));
            }
            const auto* name_data = as_chars(bytes.data() + cursor + 46);
            std::string name(name_data, name_size);
            if (local_offset > directory_offset || directory_offset - local_offset < 30 ||
                codec::read_zip_u32(bytes, local_offset) != 0x04034b50U ||
                codec::read_zip_u16(bytes, local_offset + 6) != flags ||
                (codec::read_zip_u16(bytes, local_offset + 6) & (1U | 8U)) != 0 ||
                codec::read_zip_u16(bytes, local_offset + 8) != method ||
                codec::read_zip_u32(bytes, local_offset + 14) != crc ||
                codec::read_zip_u32(bytes, local_offset + 18) != packed_size ||
                codec::read_zip_u32(bytes, local_offset + 22) != logical_size) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot local member header is invalid"));
            }
            const std::size_t local_name_size = codec::read_zip_u16(bytes, local_offset + 26);
            const std::size_t local_extra_size = codec::read_zip_u16(bytes, local_offset + 28);
            if (local_name_size != name_size ||
                local_name_size + local_extra_size > directory_offset - local_offset - 30 ||
                packed_size >
                    directory_offset - local_offset - 30 - local_name_size - local_extra_size ||
                std::string(as_chars(bytes.data() + local_offset + 30), name_size) != name) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot member bounds are invalid"));
            }
            const std::size_t body_offset = local_offset + 30 + local_name_size + local_extra_size;
            if (!members
                     .emplace(std::move(name), Member{crc, packed_size, logical_size, method,
                                                      local_offset, body_offset})
                     .second) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot contains duplicate members"));
            }
            cursor += record_size;
        }
        if (cursor != end || members.size() != member_count) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot central directory size is inconsistent"));
        }
        const auto manifest_member = members.find("cache-index.json");
        if (manifest_member == members.end() || manifest_member->second.method != 0) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest is missing or compressed"));
        }
        const Member& manifest_info = manifest_member->second;
        const auto manifest_bytes =
            bytes.subspan(manifest_info.body_offset, manifest_info.packed_size);
        if (checksum(manifest_bytes) != manifest_info.crc) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest checksum is invalid"));
        }
        const std::string manifest(as_chars(manifest_bytes.data()), manifest_bytes.size());
        bool duplicate_key = false;
        bool depth_exceeded = false;
        std::vector<std::set<std::string>> object_keys;
        const auto callback = [&duplicate_key, &depth_exceeded,
                               &object_keys](int depth, Json::parse_event_t event, Json& parsed) {
            if (depth > 64) {
                depth_exceeded = true;
                return false;
            }
            if (event == Json::parse_event_t::object_start) {
                object_keys.emplace_back();
            } else if (event == Json::parse_event_t::key) {
                if (object_keys.empty() ||
                    !object_keys.back().insert(parsed.get<std::string>()).second)
                    duplicate_key = true;
            } else if (event == Json::parse_event_t::object_end && !object_keys.empty()) {
                object_keys.pop_back();
            }
            return true;
        };
        const Json document = Json::parse(manifest, callback);
        if (depth_exceeded)
            return Result<HydratedCandidate>::failure(malformed("snapshot manifest is too deep"));
        if (duplicate_key)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest contains a duplicate key"));
        if (!exact_fields(document, {"schema", "identity", "revision", "entries", "artifacts",
                                     "scopes", "recordedFirstPlayScope"}) ||
            document.at("schema") != "portemon-cache-zip-v3") {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest schema is invalid"));
        }
        const Json& identity = document.at("identity");
        std::uint64_t identity_schema = 0;
        if (!exact_fields(identity, {"schema", "versionId", "romSha1", "assetRevision", "scriptApi",
                                     "producerId", "generationId"}) ||
            !exact_unsigned(identity.at("schema"), 3, identity_schema) || identity_schema != 3 ||
            !identity.at("versionId").is_string() || !identity.at("romSha1").is_string() ||
            !identity.at("assetRevision").is_string() || !identity.at("scriptApi").is_string() ||
            !identity.at("producerId").is_string() || !identity.at("generationId").is_string() ||
            identity.at("schema") != expected_identity.schema ||
            identity.at("versionId") != expected_identity.version_id ||
            identity.at("romSha1") != expected_identity.rom_sha1 ||
            identity.at("assetRevision") != expected_identity.asset_revision ||
            identity.at("scriptApi") != expected_identity.script_api ||
            identity.at("producerId") != expected_identity.producer_id ||
            identity.at("generationId") != expected_identity.generation_id) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot identity does not match"));
        }
        std::uint64_t revision = 0;
        constexpr std::uint64_t maximum_exact_integer = (std::uint64_t{1} << 53U) - 1U;
        if (!exact_unsigned(document.at("revision"), maximum_exact_integer, revision))
            return Result<HydratedCandidate>::failure(
                malformed("snapshot revision is not an exact nonnegative integer"));
        const Json& entry_records = document.at("entries");
        const Json& artifact_records = document.at("artifacts");
        if (!entry_records.is_array() || !artifact_records.is_array()) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest arrays are invalid"));
        }
        std::map<std::string, StoreEntry> entries;
        std::vector<std::string> entry_paths;
        entry_paths.reserve(entry_records.size());
        for (const Json& record : entry_records) {
            if (!exact_fields(record, {"path", "size", "method", "packedSize", "unsignedCrc32",
                                       "localHeaderOffset", "compressedSha256"}) ||
                !record.at("path").is_string() || !record.at("compressedSha256").is_string()) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry record is invalid"));
            }
            const std::string path = record.at("path").get<std::string>();
            const auto member = members.find(path);
            std::uint64_t logical_size = 0;
            std::uint64_t method_number = 0;
            std::uint64_t packed_size = 0;
            std::uint64_t crc_number = 0;
            std::uint64_t local_header_offset = 0;
            constexpr std::uint64_t zip32_max = UINT32_MAX;
            if (!exact_unsigned(record.at("size"), zip32_max, logical_size) ||
                !exact_unsigned(record.at("method"), zip32_max, method_number) ||
                !exact_unsigned(record.at("packedSize"), zip32_max, packed_size) ||
                !exact_unsigned(record.at("unsignedCrc32"), zip32_max, crc_number) ||
                !exact_unsigned(record.at("localHeaderOffset"), zip32_max, local_header_offset) ||
                (method_number != 0 && method_number != 8))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry integer fields are invalid"));
            const auto method = static_cast<std::uint32_t>(method_number);
            const auto crc = static_cast<std::uint32_t>(crc_number);
            const std::string compressed_sha256 = record.at("compressedSha256").get<std::string>();
            if (member == members.end() || member->second.method != method ||
                member->second.logical_size != logical_size ||
                member->second.packed_size != packed_size || member->second.crc != crc ||
                member->second.local_header_offset != local_header_offset || method > 8 ||
                entries.contains(path)) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry metadata does not match ZIP"));
            }
            auto body_builder = BufferBuilder::create(static_cast<std::size_t>(packed_size),
                                                      accounting, ByteCategory::prepared);
            if (!body_builder)
                return Result<HydratedCandidate>::failure(body_builder.error());
            BufferBuilder body = std::move(body_builder).value();
            auto appended = body.append(
                bytes.subspan(member->second.body_offset, static_cast<std::size_t>(packed_size)));
            if (!appended)
                return Result<HydratedCandidate>::failure(appended.error());
            auto sealed = std::move(body).seal();
            if (!sealed)
                return Result<HydratedCandidate>::failure(sealed.error());
            if (codec::sha256_hex(sealed.value()->bytes()) != compressed_sha256)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot compressed body digest is invalid"));
            StoredBlob blob{std::move(sealed).value(), logical_size, method, crc};
            auto materialized = blob.materialize();
            if (!materialized)
                return Result<HydratedCandidate>::failure(materialized.error());
            entry_paths.push_back(path);
            entries.emplace(path, StoreEntry{path, std::move(blob)});
        }
        if (!std::is_sorted(entry_paths.begin(), entry_paths.end()) ||
            std::adjacent_find(entry_paths.begin(), entry_paths.end()) != entry_paths.end())
            return Result<HydratedCandidate>::failure(
                malformed("snapshot entries are not sorted and unique"));
        if (members.size() != entries.size() + 1) {
            return Result<HydratedCandidate>::failure(malformed("snapshot has unlisted members"));
        }

        GenerationStore store;
        std::set<std::string> referenced_paths;
        std::set<producer::JobRef> known_jobs;
        std::vector<producer::PreparedArtifact> prepared_artifacts;
        prepared_artifacts.reserve(artifact_records.size());
        std::optional<producer::JobRef> previous_job;
        for (const Json& record : artifact_records) {
            if (!record.is_object() || record.size() != 4) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifact record is invalid"));
            }
            auto operation_result = decode_operation_result(record.at("result"));
            if (!operation_result)
                return Result<HydratedCandidate>::failure(operation_result.error());
            const Json& job_record = record.at("job");
            if (!job_record.is_object() || job_record.size() != 2) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot job reference is invalid"));
            }
            producer::JobRef job{job_record.at("family").get<std::string>(),
                                 job_record.at("selector").get<std::string>()};
            if (previous_job && !(*previous_job < job))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifacts are not canonically ordered"));
            previous_job = job;
            if (!known_jobs.insert(job).second)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifact identity is repeated"));
            std::vector<producer::JobRef> dependencies;
            for (const Json& dependency : record.at("dependencies")) {
                if (!dependency.is_object() || dependency.size() != 2) {
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot dependency is invalid"));
                }
                producer::JobRef ref{dependency.at("family").get<std::string>(),
                                     dependency.at("selector").get<std::string>()};
                dependencies.push_back(std::move(ref));
            }
            if (!std::is_sorted(dependencies.begin(), dependencies.end()) ||
                std::adjacent_find(dependencies.begin(), dependencies.end()) != dependencies.end())
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot dependencies are not sorted and unique"));
            std::vector<producer::PreparedOutput> outputs;
            for (const Json& file : record.at("files")) {
                std::uint64_t file_index = 0;
                if (!exact_unsigned(file, entry_paths.empty() ? 0 : entry_paths.size() - 1U,
                                    file_index))
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact file index is invalid"));
                if (file_index >= entry_paths.size())
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact file index is out of range"));
                const std::string& path = entry_paths[static_cast<std::size_t>(file_index)];
                const auto entry = entries.find(path);
                if (entry == entries.end()) {
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact file is missing"));
                }
                referenced_paths.insert(path);
                outputs.push_back(producer::PreparedOutput{path, entry->second.blob});
            }
            std::vector<std::string> output_paths;
            output_paths.reserve(outputs.size());
            for (const producer::PreparedOutput& output : outputs)
                output_paths.push_back(output.path);
            auto valid_paths =
                producer::validate_operation_result_paths(operation_result.value(), output_paths);
            if (!valid_paths)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot operation result references missing files"));
            prepared_artifacts.push_back(producer::PreparedArtifact{
                std::move(job), std::move(dependencies), std::move(outputs),
                std::move(operation_result).value()});
        }
        std::vector<bool> committed(prepared_artifacts.size(), false);
        std::size_t committed_count = 0;
        while (committed_count < prepared_artifacts.size()) {
            bool advanced = false;
            for (std::size_t index = 0; index < prepared_artifacts.size(); ++index) {
                if (committed[index])
                    continue;
                auto& artifact = prepared_artifacts[index];
                if (!std::all_of(artifact.depends.begin(), artifact.depends.end(),
                                 [&store, &known_jobs](const producer::JobRef& dependency) {
                                     return known_jobs.contains(dependency) &&
                                            store.lookup(dependency) != nullptr;
                                 }))
                    continue;
                auto installed = store.commit(std::move(artifact));
                if (!installed)
                    return Result<HydratedCandidate>::failure(installed.error());
                committed[index] = true;
                ++committed_count;
                advanced = true;
            }
            if (!advanced)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifact dependencies are cyclic or missing"));
        }
        if (referenced_paths.size() != entries.size()) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot contains an unreferenced body"));
        }
        std::optional<SnapshotCut::Scopes> scopes;
        const Json& scope_record = document.at("scopes");
        if (!scope_record.is_null()) {
            if (!scope_record.is_object() || scope_record.size() != 2 ||
                !scope_record.at("milestones").is_array() ||
                !scope_record.at("complete").is_array())
                return Result<HydratedCandidate>::failure(malformed("snapshot scopes are invalid"));
            scopes.emplace();
            std::set<std::string> names;
            for (const Json& milestone : scope_record.at("milestones")) {
                if (!milestone.is_object() || milestone.size() != 2 ||
                    !milestone.at("roots").is_array())
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot milestone is invalid"));
                std::string name = milestone.at("name").get<std::string>();
                if (name.empty() || !names.insert(name).second)
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot milestone name is empty or repeated"));
                std::vector<producer::JobRef> roots;
                for (const Json& root : milestone.at("roots")) {
                    if (!root.is_object() || root.size() != 2)
                        return Result<HydratedCandidate>::failure(
                            malformed("snapshot milestone root is invalid"));
                    roots.push_back(producer::JobRef{root.at("family").get<std::string>(),
                                                     root.at("selector").get<std::string>()});
                }
                if (!std::is_sorted(roots.begin(), roots.end()) ||
                    std::adjacent_find(roots.begin(), roots.end()) != roots.end())
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot milestone roots are not canonical"));
                scopes->milestones.emplace_back(std::move(name), std::move(roots));
            }
            for (const Json& root : scope_record.at("complete")) {
                if (!root.is_object() || root.size() != 2)
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot complete root is invalid"));
                scopes->complete.push_back(producer::JobRef{
                    root.at("family").get<std::string>(), root.at("selector").get<std::string>()});
            }
            if (!std::is_sorted(scopes->complete.begin(), scopes->complete.end()) ||
                std::adjacent_find(scopes->complete.begin(), scopes->complete.end()) !=
                    scopes->complete.end() ||
                !std::is_sorted(
                    scopes->milestones.begin(), scopes->milestones.end(),
                    [](const auto& left, const auto& right) { return left.first < right.first; }))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot scopes are not canonical"));
        }
        std::optional<std::string> first_play_scope;
        const Json& first_play_record = document.at("recordedFirstPlayScope");
        if (!first_play_record.is_null()) {
            if (!first_play_record.is_string() || !scopes)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot first-play scope is invalid"));
            first_play_scope = first_play_record.get<std::string>();
            const auto milestone = std::find_if(
                scopes->milestones.begin(), scopes->milestones.end(),
                [&first_play_scope](const auto& item) { return item.first == *first_play_scope; });
            if (milestone == scopes->milestones.end() ||
                !std::all_of(milestone->second.begin(), milestone->second.end(),
                             [&known_jobs](const producer::JobRef& root) {
                                 return known_jobs.contains(root);
                             }))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot first-play scope is not ready"));
        }
        return Result<HydratedCandidate>::success(HydratedCandidate{
            std::move(store), revision, std::move(scopes), std::move(first_play_scope)});
    } catch (const std::bad_alloc&) {
        return Result<HydratedCandidate>::failure(
            Error{ErrorCode::allocation_failed, "could not hydrate snapshot candidate"});
    } catch (const nlohmann::json::exception&) {
        return Result<HydratedCandidate>::failure(malformed("snapshot manifest is malformed"));
    }
}

} // namespace portemon::runtime::storage
