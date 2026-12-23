// Mon snapshot result encode/decode pairs.
#include "runtime/src/storage/snapshot_result.hpp"

#include <algorithm>
#include <limits>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::MonCatalogResult> decode_mon_catalog(const Json& value) {
    if (!exact_fields(value, {"type", "versionId", "language", "catalogDigest", "species"}) ||
        !value.at("versionId").is_string() || !value.at("language").is_string() ||
        !value.at("catalogDigest").is_string() || !value.at("species").is_array())
        return Result<producer::MonCatalogResult>::failure(
            malformed("snapshot mon-catalog result is invalid"));
    producer::MonCatalogResult result{value.at("versionId").get<std::string>(),
                                      value.at("language").get<std::string>(),
                                      value.at("catalogDigest").get<std::string>(),
                                      {}};
    for (const Json& item : value.at("species")) {
        if (!exact_fields(item, {"key", "nativeId", "genderRatio", "formIds"}) ||
            !item.at("key").is_string() || !item.at("formIds").is_array())
            return Result<producer::MonCatalogResult>::failure(
                malformed("snapshot mon-catalog species row is invalid"));
        std::uint64_t native_id = 0;
        std::uint64_t gender_ratio = 0;
        if (!exact_unsigned(item.at("nativeId"), std::numeric_limits<std::uint32_t>::max(),
                            native_id) ||
            !exact_unsigned(item.at("genderRatio"), std::numeric_limits<std::uint8_t>::max(),
                            gender_ratio))
            return Result<producer::MonCatalogResult>::failure(
                malformed("snapshot mon-catalog species identity is invalid"));
        producer::MonCatalogSpecies species{item.at("key").get<std::string>(),
                                            static_cast<std::uint32_t>(native_id),
                                            static_cast<std::uint8_t>(gender_ratio),
                                            {}};
        for (const Json& form : item.at("formIds")) {
            std::uint64_t form_id = 0;
            if (!exact_unsigned(form, std::numeric_limits<std::uint32_t>::max(), form_id))
                return Result<producer::MonCatalogResult>::failure(
                    malformed("snapshot mon-catalog form ID is invalid"));
            species.form_ids.push_back(static_cast<std::uint32_t>(form_id));
        }
        result.species.push_back(std::move(species));
    }
    if (result.species.empty() || result.catalog_digest.size() != 40U ||
        !std::all_of(result.catalog_digest.begin(), result.catalog_digest.end(),
                     [](unsigned char character) {
                         return (character >= '0' && character <= '9') ||
                                (character >= 'a' && character <= 'f');
                     }))
        return Result<producer::MonCatalogResult>::failure(
            malformed("snapshot mon-catalog projection is malformed"));
    std::uint32_t previous_id = 0;
    bool first = true;
    for (const auto& species : result.species) {
        if (species.key.empty() || (!first && species.native_id <= previous_id) ||
            species.form_ids.empty() ||
            !std::is_sorted(species.form_ids.begin(), species.form_ids.end()) ||
            std::adjacent_find(species.form_ids.begin(), species.form_ids.end()) !=
                species.form_ids.end())
            return Result<producer::MonCatalogResult>::failure(
                malformed("snapshot mon-catalog species ordering is invalid"));
        previous_id = species.native_id;
        first = false;
    }
    return Result<producer::MonCatalogResult>::success(std::move(result));
}

Result<producer::MonLayoutResult> decode_mon_layout(const Json& value) {
    if (!exact_fields(value, {"type", "versionId", "marker", "iconManifestDigest",
                              "portraitManifestDigest", "iconPageIds", "portraitPageIds",
                              "pagePlans", "iconPageMarkers", "portraitPageMarkers"}) ||
        !value.at("versionId").is_string() || !value.at("marker").is_string() ||
        !value.at("iconManifestDigest").is_string() ||
        !value.at("portraitManifestDigest").is_string() || !value.at("iconPageIds").is_array() ||
        !value.at("portraitPageIds").is_array() || !value.at("pagePlans").is_array() ||
        !value.at("iconPageMarkers").is_array() || !value.at("portraitPageMarkers").is_array())
        return Result<producer::MonLayoutResult>::failure(
            malformed("snapshot mon-layout result is invalid"));
    producer::MonLayoutResult result;
    result.version_id = value.at("versionId").get<std::string>();
    result.marker = value.at("marker").get<std::string>();
    result.icon_manifest_digest = value.at("iconManifestDigest").get<std::string>();
    result.portrait_manifest_digest = value.at("portraitManifestDigest").get<std::string>();
    const auto read_ids = [](const Json& values, std::vector<std::uint32_t>& output) {
        for (const Json& item : values) {
            std::uint64_t id = 0;
            if (!exact_unsigned(item, std::numeric_limits<std::uint32_t>::max(), id))
                return false;
            output.push_back(static_cast<std::uint32_t>(id));
        }
        return true;
    };
    const auto read_markers = [](const Json& values, std::vector<std::string>& output) {
        for (const Json& item : values) {
            if (!item.is_string())
                return false;
            output.push_back(item.get<std::string>());
        }
        return true;
    };
    if (!read_ids(value.at("iconPageIds"), result.icon_page_ids) ||
        !read_ids(value.at("portraitPageIds"), result.portrait_page_ids) ||
        !read_markers(value.at("iconPageMarkers"), result.icon_page_markers) ||
        !read_markers(value.at("portraitPageMarkers"), result.portrait_page_markers))
        return Result<producer::MonLayoutResult>::failure(
            malformed("snapshot mon-layout page identity is invalid"));
    for (const Json& item : value.at("pagePlans")) {
        if (!exact_fields(item, {"pageId", "width", "height", "cell", "portraits", "combos",
                                 "representatives"}) ||
            !item.at("portraits").is_boolean() || !item.at("combos").is_array() ||
            !item.at("representatives").is_array())
            return Result<producer::MonLayoutResult>::failure(
                malformed("snapshot mon-layout page plan is invalid"));
        const auto read_u32 = [](const Json& record, std::string_view key, std::uint32_t& output) {
            std::uint64_t parsed = 0;
            if (!exact_unsigned(record.at(std::string(key)),
                                std::numeric_limits<std::uint32_t>::max(), parsed))
                return false;
            output = static_cast<std::uint32_t>(parsed);
            return true;
        };
        producer::MonLayoutPagePlan plan{};
        plan.portraits = item.at("portraits").get<bool>();
        if (!read_u32(item, "pageId", plan.page_id) || !read_u32(item, "width", plan.width) ||
            !read_u32(item, "height", plan.height) || !read_u32(item, "cell", plan.cell))
            return Result<producer::MonLayoutResult>::failure(
                malformed("snapshot mon-layout page dimensions are invalid"));
        for (const Json& combo_value : item.at("combos")) {
            if (!exact_fields(combo_value, {"naix", "palette", "other", "characterMemberId",
                                            "paletteMemberId", "selectors"}) ||
                !combo_value.at("other").is_boolean() || !combo_value.at("selectors").is_array())
                return Result<producer::MonLayoutResult>::failure(
                    malformed("snapshot mon-layout combo is invalid"));
            producer::MonLayoutPagePlan::Combo combo{};
            combo.other = combo_value.at("other").get<bool>();
            if (!read_u32(combo_value, "naix", combo.naix) ||
                !read_u32(combo_value, "palette", combo.palette) ||
                !read_u32(combo_value, "characterMemberId", combo.character_member_id) ||
                !read_u32(combo_value, "paletteMemberId", combo.palette_member_id) ||
                !read_markers(combo_value.at("selectors"), combo.selectors))
                return Result<producer::MonLayoutResult>::failure(
                    malformed("snapshot mon-layout combo source is invalid"));
            plan.combos.push_back(std::move(combo));
        }
        for (const Json& rep_value : item.at("representatives")) {
            if (!exact_fields(rep_value, {"selector", "x", "y", "width", "height"}) ||
                !rep_value.at("selector").is_string())
                return Result<producer::MonLayoutResult>::failure(
                    malformed("snapshot mon-layout representative is invalid"));
            producer::MonLayoutPagePlan::Representative representative{};
            representative.selector = rep_value.at("selector").get<std::string>();
            if (!read_u32(rep_value, "x", representative.x) ||
                !read_u32(rep_value, "y", representative.y) ||
                !read_u32(rep_value, "width", representative.width) ||
                !read_u32(rep_value, "height", representative.height))
                return Result<producer::MonLayoutResult>::failure(
                    malformed("snapshot mon-layout representative bounds are invalid"));
            plan.representatives.push_back(std::move(representative));
        }
        result.page_plans.push_back(std::move(plan));
    }
    if (result.version_id.empty() || result.marker.empty() ||
        result.icon_manifest_digest.size() != 40U ||
        result.portrait_manifest_digest.size() != 40U || result.icon_page_ids.empty() ||
        result.portrait_page_ids.empty() ||
        result.page_plans.size() != result.icon_page_ids.size() + result.portrait_page_ids.size() ||
        result.icon_page_markers.size() != result.icon_page_ids.size() ||
        result.portrait_page_markers.size() != result.portrait_page_ids.size())
        return Result<producer::MonLayoutResult>::failure(
            malformed("snapshot mon-layout projection is malformed"));
    return Result<producer::MonLayoutResult>::success(std::move(result));
}

Result<producer::MonIconVisualResult> decode_mon_icon_visual(const Json& value) {
    if (!allowed_fields(value, {"type", "naix", "palette"}, {"framePixels"}))
        return Result<producer::MonIconVisualResult>::failure(
            malformed("snapshot mon icon-visual result is invalid"));
    producer::MonIconVisualResult result;
    if (!read_u32(value.at("naix"), result.naix) ||
        !read_u32(value.at("palette"), result.palette) || result.palette > 15U)
        return Result<producer::MonIconVisualResult>::failure(
            malformed("snapshot mon icon-visual identity is invalid"));
    if (value.contains("framePixels")) {
        if (!value.at("framePixels").is_array() || value.at("framePixels").size() != 2U)
            return Result<producer::MonIconVisualResult>::failure(
                malformed("snapshot mon icon-visual identity is invalid"));
        for (const Json& frame : value.at("framePixels")) {
            if (!frame.is_string() || frame.get<std::string>().size() != 32U * 32U * 4U * 2U)
                return Result<producer::MonIconVisualResult>::failure(
                    malformed("snapshot mon icon-visual identity is invalid"));
            const std::string& hex = frame.get_ref<const std::string&>();
            const auto nibble = [](char character) -> int {
                if (character >= '0' && character <= '9')
                    return character - '0';
                if (character >= 'a' && character <= 'f')
                    return character - 'a' + 10;
                return -1;
            };
            std::string decoded;
            decoded.reserve(hex.size() / 2U);
            for (std::size_t index = 0; index < hex.size(); index += 2U) {
                const int high = nibble(hex[index]);
                const int low = nibble(hex[index + 1U]);
                if (high < 0 || low < 0)
                    return Result<producer::MonIconVisualResult>::failure(
                        malformed("snapshot mon icon-visual identity is invalid"));
                decoded.push_back(static_cast<char>(high * 16 + low));
            }
            result.frame_pixels.push_back(std::move(decoded));
        }
    }
    return Result<producer::MonIconVisualResult>::success(result);
}

Result<producer::MonIndexedPortraitResult> decode_mon_indexed_portrait(const Json& value) {
    if (!exact_fields(value, {"type", "archiveId", "characterMemberId", "paletteMemberId", "frames",
                              "palette"}) ||
        !value.at("frames").is_array() || value.at("frames").size() != 2U ||
        !value.at("palette").is_array() || value.at("palette").size() != 16U)
        return Result<producer::MonIndexedPortraitResult>::failure(
            malformed("snapshot mon indexed-portrait result is invalid"));
    producer::MonIndexedPortraitResult result;
    if (!read_u32(value.at("archiveId"), result.archive_id) ||
        !read_u32(value.at("characterMemberId"), result.character_member_id) ||
        !read_u32(value.at("paletteMemberId"), result.palette_member_id) || result.archive_id > 1U)
        return Result<producer::MonIndexedPortraitResult>::failure(
            malformed("snapshot mon indexed-portrait identity is invalid"));
    for (const Json& frame : value.at("frames")) {
        if (!frame.is_string() || frame.get<std::string>().size() != 6400U)
            return Result<producer::MonIndexedPortraitResult>::failure(
                malformed("snapshot mon indexed-portrait frame is invalid"));
        result.frames.push_back(frame.get<std::string>());
    }
    for (const Json& item : value.at("palette")) {
        if (!exact_fields(item, {"r", "g", "b", "a"}))
            return Result<producer::MonIndexedPortraitResult>::failure(
                malformed("snapshot mon indexed-portrait palette is invalid"));
        producer::MonIndexedPortraitColorResult color;
        const auto read_byte = [&item](const char* name, std::uint8_t& output) {
            std::uint32_t decoded = 0;
            if (!read_u32(item.at(name), decoded) || decoded > 255U)
                return false;
            output = static_cast<std::uint8_t>(decoded);
            return true;
        };
        if (!read_byte("r", color.r) || !read_byte("g", color.g) || !read_byte("b", color.b) ||
            !read_byte("a", color.a))
            return Result<producer::MonIndexedPortraitResult>::failure(
                malformed("snapshot mon indexed-portrait palette is invalid"));
        result.palette.push_back(color);
    }
    return Result<producer::MonIndexedPortraitResult>::success(std::move(result));
}

Result<producer::MonPortraitVisualResult> decode_mon_portrait_visual(const Json& value) {
    if (!exact_fields(value, {"type", "archiveId", "characterMemberId", "paletteMemberId"}))
        return Result<producer::MonPortraitVisualResult>::failure(
            malformed("snapshot mon portrait-visual result is invalid"));
    producer::MonPortraitVisualResult result;
    if (!read_u32(value.at("archiveId"), result.archive_id) ||
        !read_u32(value.at("characterMemberId"), result.character_member_id) ||
        !read_u32(value.at("paletteMemberId"), result.palette_member_id) || result.archive_id > 1U)
        return Result<producer::MonPortraitVisualResult>::failure(
            malformed("snapshot mon portrait-visual identity is invalid"));
    return Result<producer::MonPortraitVisualResult>::success(result);
}

Result<producer::MonPagePackResult> decode_mon_page_pack(const Json& value) {
    if (!exact_fields(value, {"type", "pageId", "width", "height", "portraits", "paletteCount"}) ||
        !value.at("portraits").is_boolean())
        return Result<producer::MonPagePackResult>::failure(
            malformed("snapshot mon page-pack result is invalid"));
    producer::MonPagePackResult result;
    result.portraits = value.at("portraits").get<bool>();
    if (!read_u32(value.at("pageId"), result.page_id) ||
        !read_u32(value.at("width"), result.width) ||
        !read_u32(value.at("height"), result.height) ||
        !read_u32(value.at("paletteCount"), result.palette_count))
        return Result<producer::MonPagePackResult>::failure(
            malformed("snapshot mon page-pack identity is invalid"));
    if (result.width != (result.portraits ? 640U : 256U) ||
        result.height != (result.portraits ? 320U : 128U) ||
        (result.portraits && (result.palette_count == 0U || result.palette_count > 16U)) ||
        (!result.portraits && result.palette_count != 0U))
        return Result<producer::MonPagePackResult>::failure(
            malformed("snapshot mon page-pack projection is malformed"));
    return Result<producer::MonPagePackResult>::success(result);
}

Json json_mon_catalog(const producer::MonCatalogResult& mon_catalog) {
    Json species = Json::array();
    for (const auto& row : mon_catalog.species)
        species.push_back(Json{{"key", row.key},
                               {"nativeId", row.native_id},
                               {"genderRatio", row.gender_ratio},
                               {"formIds", row.form_ids}});
    return Json{{"type", "mon_catalog"},
                {"versionId", mon_catalog.version_id},
                {"language", mon_catalog.language},
                {"catalogDigest", mon_catalog.catalog_digest},
                {"species", std::move(species)}};
}

Json json_mon_layout(const producer::MonLayoutResult& layout) {
    Json plans = Json::array();
    for (const auto& plan : layout.page_plans) {
        Json combos = Json::array();
        for (const auto& combo : plan.combos)
            combos.push_back(Json{{"naix", combo.naix},
                                  {"palette", combo.palette},
                                  {"other", combo.other},
                                  {"characterMemberId", combo.character_member_id},
                                  {"paletteMemberId", combo.palette_member_id},
                                  {"selectors", combo.selectors}});
        Json representatives = Json::array();
        for (const auto& representative : plan.representatives)
            representatives.push_back(Json{{"selector", representative.selector},
                                           {"x", representative.x},
                                           {"y", representative.y},
                                           {"width", representative.width},
                                           {"height", representative.height}});
        plans.push_back(Json{{"pageId", plan.page_id},
                             {"width", plan.width},
                             {"height", plan.height},
                             {"cell", plan.cell},
                             {"portraits", plan.portraits},
                             {"combos", std::move(combos)},
                             {"representatives", std::move(representatives)}});
    }
    return Json{{"type", "mon_layout"},
                {"versionId", layout.version_id},
                {"marker", layout.marker},
                {"iconManifestDigest", layout.icon_manifest_digest},
                {"portraitManifestDigest", layout.portrait_manifest_digest},
                {"iconPageIds", layout.icon_page_ids},
                {"portraitPageIds", layout.portrait_page_ids},
                {"pagePlans", std::move(plans)},
                {"iconPageMarkers", layout.icon_page_markers},
                {"portraitPageMarkers", layout.portrait_page_markers}};
}

Json json_mon_icon_visual(const producer::MonIconVisualResult& visual) {
    Json record{{"type", "mon_icon_visual"}, {"naix", visual.naix}, {"palette", visual.palette}};
    if (!visual.frame_pixels.empty()) {
        // Frame pixels are arbitrary RGBA bytes; hex keeps the JSON
        // snapshot strictly valid UTF-8 (nlohmann dump is strict).
        constexpr std::string_view digits = "0123456789abcdef";
        Json pixels = Json::array();
        for (const std::string& frame : visual.frame_pixels) {
            std::string hex;
            hex.reserve(frame.size() * 2U);
            for (const char raw : frame) {
                const unsigned char byte = static_cast<unsigned char>(raw);
                hex.push_back(digits[byte >> 4U]);
                hex.push_back(digits[byte & 0x0fU]);
            }
            pixels.push_back(std::move(hex));
        }
        record["framePixels"] = std::move(pixels);
    }
    return record;
}

Json json_mon_indexed_portrait(const producer::MonIndexedPortraitResult& indexed) {
    Json indexed_frames = Json::array();
    for (const std::string& frame : indexed.frames)
        indexed_frames.push_back(frame);
    Json indexed_palette = Json::array();
    for (const producer::MonIndexedPortraitColorResult& color : indexed.palette) {
        indexed_palette.push_back(
            Json{{"r", color.r}, {"g", color.g}, {"b", color.b}, {"a", color.a}});
    }
    return Json{{"type", "mon_indexed_portrait"},
                {"archiveId", indexed.archive_id},
                {"characterMemberId", indexed.character_member_id},
                {"paletteMemberId", indexed.palette_member_id},
                {"frames", std::move(indexed_frames)},
                {"palette", std::move(indexed_palette)}};
}

Json json_mon_portrait_visual(const producer::MonPortraitVisualResult& portrait_visual) {
    return Json{{"type", "mon_portrait_visual"},
                {"archiveId", portrait_visual.archive_id},
                {"characterMemberId", portrait_visual.character_member_id},
                {"paletteMemberId", portrait_visual.palette_member_id}};
}

Json json_mon_page_pack(const producer::MonPagePackResult& page_pack) {
    return Json{{"type", "mon_page_pack"},          {"pageId", page_pack.page_id},
                {"width", page_pack.width},         {"height", page_pack.height},
                {"portraits", page_pack.portraits}, {"paletteCount", page_pack.palette_count}};
}

} // namespace portemon::runtime::storage::snapshot_detail
