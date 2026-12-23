// UI data snapshot result encode/decode pairs.
#include "runtime/src/storage/snapshot_result.hpp"

#include <algorithm>
#include <set>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::PhonebookResult> decode_phonebook(const Json& value) {
    if (!exact_fields(value, {"type", "records"}) || !value.at("records").is_array() ||
        value.at("records").size() > 65536U)
        return Result<producer::PhonebookResult>::failure(
            malformed("snapshot phonebook result is invalid"));
    producer::PhonebookResult result;
    for (const Json& item : value.at("records")) {
        if (!exact_fields(item, {"id", "entryType", "trainerClass", "trainerId", "mapId", "gift",
                                 "phoneScriptIfLocal", "greetingMsgSet", "rematchWeekday",
                                 "rematchTimeOfDay", "randomCallGroup", "sortWeights"}) ||
            !item.at("sortWeights").is_array() || item.at("sortWeights").size() != 4U)
            return Result<producer::PhonebookResult>::failure(
                malformed("snapshot phonebook record is invalid"));
        producer::PhonebookRecordResult record;
        if (!read_u32(item.at("id"), record.id) || record.id > 255U ||
            !read_u32(item.at("entryType"), record.entry_type) || record.entry_type > 255U ||
            !read_u32(item.at("trainerClass"), record.trainer_class) ||
            record.trainer_class > 255U || !read_u32(item.at("trainerId"), record.trainer_id) ||
            record.trainer_id > 65535U || !read_u32(item.at("mapId"), record.map_id) ||
            record.map_id > 65535U || !read_u32(item.at("gift"), record.gift) ||
            record.gift > 65535U ||
            !read_u32(item.at("phoneScriptIfLocal"), record.phone_script_if_local) ||
            record.phone_script_if_local > 65535U ||
            !read_u32(item.at("greetingMsgSet"), record.greeting_msg_set) ||
            record.greeting_msg_set > 255U ||
            !read_u32(item.at("rematchWeekday"), record.rematch_weekday) ||
            record.rematch_weekday > 255U ||
            !read_u32(item.at("rematchTimeOfDay"), record.rematch_time_of_day) ||
            record.rematch_time_of_day > 255U ||
            !read_u32(item.at("randomCallGroup"), record.random_call_group) ||
            record.random_call_group > 255U)
            return Result<producer::PhonebookResult>::failure(
                malformed("snapshot phonebook record is invalid"));
        for (std::size_t weight = 0; weight < record.sort_weights.size(); ++weight) {
            if (!read_u32(item.at("sortWeights").at(weight), record.sort_weights[weight]) ||
                record.sort_weights[weight] > 255U)
                return Result<producer::PhonebookResult>::failure(
                    malformed("snapshot phonebook record is invalid"));
        }
        result.records.push_back(record);
    }
    return Result<producer::PhonebookResult>::success(std::move(result));
}
Result<producer::MessageEntriesResult> decode_message_entries(const Json& value) {
    if (!exact_fields(value, {"type", "entries", "bankSha1", "bankSize", "bankEntryCount"}) ||
        !value.at("entries").is_array() || !value.at("bankSha1").is_string() ||
        value.at("entries").empty() || value.at("entries").size() > 4096U)
        return Result<producer::MessageEntriesResult>::failure(
            malformed("snapshot message-entries result is invalid"));
    producer::MessageEntriesResult result;
    result.bank_sha1 = value.at("bankSha1").get<std::string>();
    if (!read_u32(value.at("bankSize"), result.bank_size) ||
        !read_u32(value.at("bankEntryCount"), result.bank_entry_count))
        return Result<producer::MessageEntriesResult>::failure(
            malformed("snapshot message-entries bank facts are invalid"));
    std::set<std::uint32_t> ids;
    for (const Json& item : value.at("entries")) {
        if (!allowed_fields(item, {"id", "text", "tokens"}, {"tokenRecords"}) ||
            !item.at("text").is_string() || !item.at("tokens").is_array() ||
            item.at("tokens").empty() || item.at("tokens").size() > 16384U)
            return Result<producer::MessageEntriesResult>::failure(
                malformed("snapshot message-entries entry is invalid"));
        producer::MessageEntryResult entry;
        if (!read_u32(item.at("id"), entry.id) || !ids.insert(entry.id).second)
            return Result<producer::MessageEntriesResult>::failure(
                malformed("snapshot message-entries entry is invalid"));
        entry.text = item.at("text").get<std::string>();
        for (const Json& token : item.at("tokens")) {
            std::uint64_t word = 0;
            if (!exact_unsigned(token, 65535U, word))
                return Result<producer::MessageEntriesResult>::failure(
                    malformed("snapshot message-entries token is invalid"));
            entry.tokens.push_back(static_cast<std::uint16_t>(word));
        }
        if (item.contains("tokenRecords")) {
            std::size_t budget = 4194304U;
            if (!decode_literal_value(item.at("tokenRecords"), entry.token_records, 0U, budget))
                return Result<producer::MessageEntriesResult>::failure(
                    malformed("snapshot message-entries token records are invalid"));
            entry.has_token_records = true;
        }
        result.entries.push_back(std::move(entry));
    }
    return Result<producer::MessageEntriesResult>::success(std::move(result));
}
Result<producer::SourceFactsResult> decode_source_facts(const Json& value) {
    if (!exact_fields(value, {"type", "facts"}) || !value.at("facts").is_array() ||
        value.at("facts").empty() || value.at("facts").size() > 128U)
        return Result<producer::SourceFactsResult>::failure(
            malformed("snapshot source-facts result is invalid"));
    producer::SourceFactsResult result;
    std::set<std::string> roles;
    for (const Json& item : value.at("facts")) {
        if (!exact_fields(item, {"role", "sha1", "size", "fileId", "memberCount", "values"}) ||
            !item.at("role").is_string() || item.at("role").get<std::string>().empty() ||
            !roles.insert(item.at("role").get<std::string>()).second ||
            !item.at("sha1").is_string())
            return Result<producer::SourceFactsResult>::failure(
                malformed("snapshot source-facts entry is invalid"));
        producer::SourceFactResult fact;
        fact.role = item.at("role").get<std::string>();
        fact.sha1 = item.at("sha1").get<std::string>();
        const bool sha1_valid =
            fact.sha1.size() == 40U &&
            std::all_of(fact.sha1.begin(), fact.sha1.end(), [](unsigned char character) {
                return (character >= '0' && character <= '9') ||
                       (character >= 'a' && character <= 'f');
            });
        if (!sha1_valid || !read_u32(item.at("size"), fact.size))
            return Result<producer::SourceFactsResult>::failure(
                malformed("snapshot source-facts entry is invalid"));
        if (!item.at("fileId").is_null()) {
            std::uint32_t file_id = 0;
            if (!read_u32(item.at("fileId"), file_id))
                return Result<producer::SourceFactsResult>::failure(
                    malformed("snapshot source-facts entry is invalid"));
            fact.file_id = file_id;
        }
        if (!item.at("memberCount").is_null()) {
            std::uint32_t member_count = 0;
            if (!read_u32(item.at("memberCount"), member_count))
                return Result<producer::SourceFactsResult>::failure(
                    malformed("snapshot source-facts entry is invalid"));
            fact.member_count = member_count;
        }
        if (!item.at("values").is_null()) {
            if (!item.at("values").is_array() || item.at("values").size() != fact.size ||
                item.at("values").size() > 65536U)
                return Result<producer::SourceFactsResult>::failure(
                    malformed("snapshot source-facts entry is invalid"));
            std::vector<std::uint8_t> values;
            for (const Json& entry : item.at("values")) {
                std::uint32_t byte = 0;
                if (!read_u32(entry, byte) || byte > 255U)
                    return Result<producer::SourceFactsResult>::failure(
                        malformed("snapshot source-facts entry is invalid"));
                values.push_back(static_cast<std::uint8_t>(byte));
            }
            fact.values = std::move(values);
        }
        result.facts.push_back(std::move(fact));
    }
    if (result.facts.empty())
        return Result<producer::SourceFactsResult>::failure(
            malformed("snapshot source-facts result is invalid"));
    return Result<producer::SourceFactsResult>::success(std::move(result));
}
Result<producer::OverlayWordsResult> decode_overlay_words(const Json& value) {
    if (!exact_fields(value, {"type", "words"}) || !value.at("words").is_array() ||
        value.at("words").empty() || value.at("words").size() > 4096U)
        return Result<producer::OverlayWordsResult>::failure(
            malformed("snapshot overlay-words result is invalid"));
    producer::OverlayWordsResult result;
    for (const Json& item : value.at("words")) {
        std::uint32_t word = 0;
        if (!read_u32(item, word) || word > 0xFFFFU)
            return Result<producer::OverlayWordsResult>::failure(
                malformed("snapshot overlay-words result is invalid"));
        result.words.push_back(word);
    }
    return Result<producer::OverlayWordsResult>::success(std::move(result));
}
Result<producer::FieldFontResult> decode_field_font(const Json& value) {
    const auto malformed_font = []() {
        return Result<producer::FieldFontResult>::failure(
            malformed("snapshot field-font result is invalid"));
    };
    if (!exact_fields(value, {"type",
                              "fontId",
                              "memberId",
                              "sha1",
                              "focusIndicatorMemberSha1",
                              "paletteMemberSha1",
                              "archiveSha1",
                              "archiveFileId",
                              "archiveSymbol",
                              "archiveAlias",
                              "archiveNarcId",
                              "archivePath",
                              "lineHeight",
                              "glyphCount",
                              "fallbackCode",
                              "fixedWidth",
                              "fixedHeight",
                              "atlasWidth",
                              "atlasHeight",
                              "atlasBaseHeight",
                              "glyphsPerRow",
                              "atlasPath",
                              "maskAtlasPath",
                              "focusIndicatorsPath",
                              "glyphs",
                              "charmap",
                              "palette"}))
        return malformed_font();
    producer::FieldFontResult result;
    const auto sha1_valid = [](const Json& item) {
        if (!item.is_string())
            return false;
        const std::string text = item.get<std::string>();
        return text.size() == 40U &&
               std::all_of(text.begin(), text.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    const auto string_field = [&value](const char* name, std::string& output) {
        const Json& item = value.at(name);
        if (!item.is_string() || item.get<std::string>().empty())
            return false;
        output = item.get<std::string>();
        return true;
    };
    if (!read_u32(value.at("fontId"), result.font_id) ||
        !read_u32(value.at("memberId"), result.member_id) || !sha1_valid(value.at("sha1")) ||
        !sha1_valid(value.at("focusIndicatorMemberSha1")) ||
        !sha1_valid(value.at("paletteMemberSha1")) || !sha1_valid(value.at("archiveSha1")) ||
        !read_u32(value.at("archiveFileId"), result.archive_file_id) ||
        !string_field("archiveSymbol", result.archive_symbol) ||
        !string_field("archiveAlias", result.archive_alias) ||
        !read_u32(value.at("archiveNarcId"), result.archive_narc_id) ||
        !string_field("archivePath", result.archive_path) ||
        !read_u32(value.at("lineHeight"), result.line_height) ||
        !read_u32(value.at("glyphCount"), result.glyph_count) || result.glyph_count == 0U ||
        !read_u32(value.at("fallbackCode"), result.fallback_code) ||
        !read_u32(value.at("fixedWidth"), result.fixed_width) ||
        !read_u32(value.at("fixedHeight"), result.fixed_height) ||
        !read_u32(value.at("atlasWidth"), result.atlas_width) || result.atlas_width == 0U ||
        !read_u32(value.at("atlasHeight"), result.atlas_height) || result.atlas_height == 0U ||
        !read_u32(value.at("atlasBaseHeight"), result.atlas_base_height) ||
        result.atlas_base_height == 0U ||
        !read_u32(value.at("glyphsPerRow"), result.glyphs_per_row) || result.glyphs_per_row == 0U ||
        !string_field("atlasPath", result.atlas_path) ||
        !string_field("maskAtlasPath", result.mask_atlas_path) ||
        !string_field("focusIndicatorsPath", result.focus_indicators_path) ||
        !value.at("glyphs").is_array() || value.at("glyphs").empty() ||
        value.at("glyphs").size() > 8192U || !value.at("charmap").is_array() ||
        value.at("charmap").size() > 8192U || !value.at("palette").is_array() ||
        value.at("palette").size() < 16U || value.at("palette").size() > 4096U)
        return malformed_font();
    result.sha1 = value.at("sha1").get<std::string>();
    result.focus_indicator_member_sha1 = value.at("focusIndicatorMemberSha1").get<std::string>();
    result.palette_member_sha1 = value.at("paletteMemberSha1").get<std::string>();
    result.archive_sha1 = value.at("archiveSha1").get<std::string>();
    std::set<std::uint32_t> codes;
    for (const Json& item : value.at("glyphs")) {
        if (!exact_fields(item, {"code", "x", "y", "width", "height", "advance"}))
            return malformed_font();
        producer::FieldFontGlyphResult glyph;
        if (!read_u32(item.at("code"), glyph.code) || glyph.code > 65535U ||
            !codes.insert(glyph.code).second || !read_u32(item.at("x"), glyph.x) ||
            !read_u32(item.at("y"), glyph.y) || !read_u32(item.at("width"), glyph.width) ||
            !read_u32(item.at("height"), glyph.height))
            return malformed_font();
        if (!item.at("advance").is_null()) {
            std::uint64_t advance = 0;
            if (!exact_unsigned(item.at("advance"), 255U, advance))
                return malformed_font();
            glyph.advance = static_cast<std::uint32_t>(advance);
        }
        result.glyphs.push_back(glyph);
    }
    std::set<std::string> texts;
    for (const Json& item : value.at("charmap")) {
        if (!exact_fields(item, {"text", "code"}) || !item.at("text").is_string() ||
            item.at("text").get<std::string>().empty() ||
            !texts.insert(item.at("text").get<std::string>()).second)
            return malformed_font();
        producer::FieldFontCharmapResult entry;
        entry.text = item.at("text").get<std::string>();
        if (!read_u32(item.at("code"), entry.code) || entry.code > 65535U)
            return malformed_font();
        result.charmap.push_back(std::move(entry));
    }
    for (const Json& item : value.at("palette")) {
        if (!exact_fields(item, {"r", "g", "b"}))
            return malformed_font();
        std::uint64_t red = 0;
        std::uint64_t green = 0;
        std::uint64_t blue = 0;
        if (!exact_unsigned(item.at("r"), 255U, red) ||
            !exact_unsigned(item.at("g"), 255U, green) || !exact_unsigned(item.at("b"), 255U, blue))
            return malformed_font();
        result.palette.push_back(producer::FieldFontPaletteResult{static_cast<std::uint8_t>(red),
                                                                  static_cast<std::uint8_t>(green),
                                                                  static_cast<std::uint8_t>(blue)});
    }
    if (result.glyphs.size() != result.glyph_count + 1U)
        return malformed_font();
    return Result<producer::FieldFontResult>::success(std::move(result));
}
Result<producer::PokedexResult> decode_pokedex(const Json& value) {
    const auto malformed_pokedex = []() { return malformed("snapshot pokedex result is invalid"); };
    if (!exact_fields(value, {"type", "nativeLanguage", "speciesOrder", "regionBounds",
                              "backYOffset", "textBindings"}) ||
        !value.at("nativeLanguage").is_string() ||
        value.at("nativeLanguage").get<std::string>().empty() ||
        !value.at("speciesOrder").is_array() || value.at("speciesOrder").empty() ||
        value.at("speciesOrder").size() > 4096U || !value.at("regionBounds").is_array() ||
        value.at("regionBounds").size() != 2U || !value.at("backYOffset").is_array() ||
        value.at("backYOffset").size() > 16384U)
        return Result<producer::PokedexResult>::failure(malformed_pokedex());
    producer::PokedexResult result;
    result.native_language = value.at("nativeLanguage").get<std::string>();
    std::set<std::string> species_seen;
    for (const Json& item : value.at("speciesOrder")) {
        if (!item.is_string() || item.get<std::string>().empty() ||
            !species_seen.insert(item.get<std::string>()).second)
            return Result<producer::PokedexResult>::failure(malformed_pokedex());
        result.species_order.push_back(item.get<std::string>());
    }
    std::set<std::string> regions_seen;
    for (const Json& item : value.at("regionBounds")) {
        if (!exact_fields(item, {"region", "x", "y", "width", "height"}) ||
            !item.at("region").is_string())
            return Result<producer::PokedexResult>::failure(malformed_pokedex());
        producer::PokedexRegionBoundsResult entry;
        entry.region = item.at("region").get<std::string>();
        if ((entry.region != "johto" && entry.region != "kanto") ||
            !regions_seen.insert(entry.region).second || !read_u32(item.at("x"), entry.x) ||
            !read_u32(item.at("y"), entry.y) || !read_u32(item.at("width"), entry.width) ||
            !read_u32(item.at("height"), entry.height))
            return Result<producer::PokedexResult>::failure(malformed_pokedex());
        result.region_bounds.push_back(std::move(entry));
    }
    for (const Json& item : value.at("backYOffset")) {
        if (!exact_fields(item, {"key", "form", "female", "offset"}) ||
            !item.at("key").is_string() || item.at("key").get<std::string>().empty() ||
            !item.at("female").is_boolean())
            return Result<producer::PokedexResult>::failure(malformed_pokedex());
        producer::PokedexBackYOffsetResult row;
        row.key = item.at("key").get<std::string>();
        row.female = item.at("female").get<bool>();
        if (!read_u32(item.at("form"), row.form) || !read_u32(item.at("offset"), row.offset) ||
            row.offset > 255U)
            return Result<producer::PokedexResult>::failure(malformed_pokedex());
        result.back_y_offset.push_back(std::move(row));
    }
    std::size_t budget = 1048576U;
    if (!decode_literal_value(value.at("textBindings"), result.text_bindings, 0U, budget))
        return Result<producer::PokedexResult>::failure(malformed_pokedex());
    return Result<producer::PokedexResult>::success(std::move(result));
}
Result<producer::MonFootprintAtlasResult> decode_mon_footprint_atlas(const Json& value) {
    if (!exact_fields(value, {"type", "path", "width", "height"}) ||
        !value.at("path").is_string() || value.at("path").get<std::string>().empty())
        return Result<producer::MonFootprintAtlasResult>::failure(
            malformed("snapshot mon footprint-atlas result is invalid"));
    producer::MonFootprintAtlasResult result;
    result.path = value.at("path").get<std::string>();
    if (!read_u32(value.at("width"), result.width) || result.width == 0U || result.width > 65536U ||
        !read_u32(value.at("height"), result.height) || result.height == 0U ||
        result.height > 65536U)
        return Result<producer::MonFootprintAtlasResult>::failure(
            malformed("snapshot mon footprint-atlas dimensions are invalid"));
    return Result<producer::MonFootprintAtlasResult>::success(std::move(result));
}
Json json_phonebook(const producer::PhonebookResult& phonebook) {
    Json records = Json::array();
    for (const producer::PhonebookRecordResult& record : phonebook.records) {
        Json weights = Json::array();
        for (const std::uint32_t weight : record.sort_weights)
            weights.push_back(weight);
        records.push_back(Json{{"id", record.id},
                               {"entryType", record.entry_type},
                               {"trainerClass", record.trainer_class},
                               {"trainerId", record.trainer_id},
                               {"mapId", record.map_id},
                               {"gift", record.gift},
                               {"phoneScriptIfLocal", record.phone_script_if_local},
                               {"greetingMsgSet", record.greeting_msg_set},
                               {"rematchWeekday", record.rematch_weekday},
                               {"rematchTimeOfDay", record.rematch_time_of_day},
                               {"randomCallGroup", record.random_call_group},
                               {"sortWeights", std::move(weights)}});
    }
    return Json{{"type", "phonebook_records"}, {"records", std::move(records)}};
}
Json json_message_entries(const producer::MessageEntriesResult& messages) {
    Json entries = Json::array();
    for (const producer::MessageEntryResult& entry : messages.entries) {
        Json tokens = Json::array();
        for (const std::uint16_t token : entry.tokens)
            tokens.push_back(token);
        Json item{{"id", entry.id}, {"text", entry.text}, {"tokens", std::move(tokens)}};
        if (entry.has_token_records)
            item["tokenRecords"] = json_literal_value(entry.token_records, 0U);
        entries.push_back(std::move(item));
    }
    return Json{{"type", "message_entries"},
                {"entries", std::move(entries)},
                {"bankSha1", messages.bank_sha1},
                {"bankSize", messages.bank_size},
                {"bankEntryCount", messages.bank_entry_count}};
}
Json json_source_facts(const producer::SourceFactsResult& source_facts) {
    Json facts = Json::array();
    for (const producer::SourceFactResult& source_fact : source_facts.facts) {
        Json values = Json(nullptr);
        if (source_fact.values) {
            values = Json::array();
            for (const std::uint8_t byte : *source_fact.values)
                values.push_back(byte);
        }
        facts.push_back(
            Json{{"role", source_fact.role},
                 {"sha1", source_fact.sha1},
                 {"size", source_fact.size},
                 {"fileId", source_fact.file_id ? Json(*source_fact.file_id) : Json(nullptr)},
                 {"memberCount",
                  source_fact.member_count ? Json(*source_fact.member_count) : Json(nullptr)},
                 {"values", std::move(values)}});
    }
    return Json{{"type", "source_facts"}, {"facts", std::move(facts)}};
}
Json json_overlay_words(const producer::OverlayWordsResult& overlay) {
    Json words = Json::array();
    for (const std::uint32_t word : overlay.words)
        words.push_back(word);
    return Json{{"type", "overlay_words"}, {"words", std::move(words)}};
}
Json json_field_font(const producer::FieldFontResult& field_font) {
    Json glyphs = Json::array();
    for (const producer::FieldFontGlyphResult& glyph : field_font.glyphs) {
        Json advance = glyph.advance ? Json(*glyph.advance) : Json(nullptr);
        glyphs.push_back(Json{{"code", glyph.code},
                              {"x", glyph.x},
                              {"y", glyph.y},
                              {"width", glyph.width},
                              {"height", glyph.height},
                              {"advance", std::move(advance)}});
    }
    Json charmap = Json::array();
    for (const producer::FieldFontCharmapResult& entry : field_font.charmap)
        charmap.push_back(Json{{"text", entry.text}, {"code", entry.code}});
    Json font_palette = Json::array();
    for (const producer::FieldFontPaletteResult& color : field_font.palette)
        font_palette.push_back(Json{{"r", color.r}, {"g", color.g}, {"b", color.b}});
    return Json{{"type", "field_font"},
                {"fontId", field_font.font_id},
                {"memberId", field_font.member_id},
                {"sha1", field_font.sha1},
                {"focusIndicatorMemberSha1", field_font.focus_indicator_member_sha1},
                {"paletteMemberSha1", field_font.palette_member_sha1},
                {"archiveSha1", field_font.archive_sha1},
                {"archiveFileId", field_font.archive_file_id},
                {"archiveSymbol", field_font.archive_symbol},
                {"archiveAlias", field_font.archive_alias},
                {"archiveNarcId", field_font.archive_narc_id},
                {"archivePath", field_font.archive_path},
                {"lineHeight", field_font.line_height},
                {"glyphCount", field_font.glyph_count},
                {"fallbackCode", field_font.fallback_code},
                {"fixedWidth", field_font.fixed_width},
                {"fixedHeight", field_font.fixed_height},
                {"atlasWidth", field_font.atlas_width},
                {"atlasHeight", field_font.atlas_height},
                {"atlasBaseHeight", field_font.atlas_base_height},
                {"glyphsPerRow", field_font.glyphs_per_row},
                {"atlasPath", field_font.atlas_path},
                {"maskAtlasPath", field_font.mask_atlas_path},
                {"focusIndicatorsPath", field_font.focus_indicators_path},
                {"glyphs", std::move(glyphs)},
                {"charmap", std::move(charmap)},
                {"palette", std::move(font_palette)}};
}
Json json_pokedex(const producer::PokedexResult& pokedex) {
    Json order = Json::array();
    for (const std::string& key : pokedex.species_order)
        order.push_back(key);
    Json bounds = Json::array();
    for (const producer::PokedexRegionBoundsResult& entry : pokedex.region_bounds) {
        bounds.push_back(Json{{"region", entry.region},
                              {"x", entry.x},
                              {"y", entry.y},
                              {"width", entry.width},
                              {"height", entry.height}});
    }
    Json offsets = Json::array();
    for (const producer::PokedexBackYOffsetResult& row : pokedex.back_y_offset) {
        offsets.push_back(Json{
            {"key", row.key}, {"form", row.form}, {"female", row.female}, {"offset", row.offset}});
    }
    return Json{{"type", "pokedex"},
                {"nativeLanguage", pokedex.native_language},
                {"speciesOrder", std::move(order)},
                {"regionBounds", std::move(bounds)},
                {"backYOffset", std::move(offsets)},
                {"textBindings", json_literal_value(pokedex.text_bindings, 0U)}};
}
Json json_mon_footprint_atlas(const producer::MonFootprintAtlasResult& atlas) {
    return Json{{"type", "mon_footprint_atlas"},
                {"path", atlas.path},
                {"width", atlas.width},
                {"height", atlas.height}};
}

} // namespace portemon::runtime::storage::snapshot_detail
