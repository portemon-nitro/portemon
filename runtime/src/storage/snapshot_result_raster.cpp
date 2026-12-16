// Raster snapshot result encode/decode pairs.
#include "runtime/src/storage/snapshot_result.hpp"

#include <set>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::RasterComposeResult> decode_raster_compose(const Json& value) {
    if (!exact_fields(value, {"type", "path", "width", "height"}) ||
        !value.at("path").is_string() || value.at("path").get<std::string>().empty())
        return Result<producer::RasterComposeResult>::failure(
            malformed("snapshot raster-compose result is invalid"));
    producer::RasterComposeResult result;
    result.path = value.at("path").get<std::string>();
    if (!read_u32(value.at("width"), result.width) || result.width == 0U || result.width > 4096U ||
        !read_u32(value.at("height"), result.height) || result.height == 0U ||
        result.height > 4096U)
        return Result<producer::RasterComposeResult>::failure(
            malformed("snapshot raster-compose dimensions are invalid"));
    return Result<producer::RasterComposeResult>::success(std::move(result));
}

Result<producer::RasterPackResult> decode_raster_pack(const Json& value) {
    if (!exact_fields(value, {"type", "path", "width", "height", "frames"}) ||
        !value.at("path").is_string() || value.at("path").get<std::string>().empty() ||
        !value.at("frames").is_array() || value.at("frames").empty() ||
        value.at("frames").size() > 64U)
        return Result<producer::RasterPackResult>::failure(
            malformed("snapshot raster-pack result is invalid"));
    producer::RasterPackResult result;
    result.path = value.at("path").get<std::string>();
    if (!read_u32(value.at("width"), result.width) || result.width == 0U || result.width > 4096U ||
        !read_u32(value.at("height"), result.height) || result.height == 0U ||
        result.height > 4096U)
        return Result<producer::RasterPackResult>::failure(
            malformed("snapshot raster-pack dimensions are invalid"));
    for (const Json& item : value.at("frames")) {
        if (!item.is_object() || !exact_fields(item, {"x", "y", "width", "height"}))
            return Result<producer::RasterPackResult>::failure(
                malformed("snapshot raster-pack frame is invalid"));
        producer::RasterPackFrameResult frame;
        if (!read_u32(item.at("x"), frame.x) || frame.x >= result.width ||
            !read_u32(item.at("y"), frame.y) || frame.y >= result.height ||
            !read_u32(item.at("width"), frame.width) || frame.width == 0U || frame.width > 4096U ||
            !read_u32(item.at("height"), frame.height) || frame.height == 0U ||
            frame.height > 4096U || frame.x + frame.width > result.width ||
            frame.y + frame.height > result.height)
            return Result<producer::RasterPackResult>::failure(
                malformed("snapshot raster-pack frame bounds are invalid"));
        result.frames.push_back(frame);
    }
    return Result<producer::RasterPackResult>::success(std::move(result));
}

Result<producer::RasterMetricsResult> decode_raster_metrics(const Json& value) {
    if (!exact_fields(value, {"type", "imageSizes", "opaqueBounds", "bottomEdgeColors"}) ||
        !value.at("imageSizes").is_array() ||
        !(value.at("opaqueBounds").is_null() || value.at("opaqueBounds").is_object()) ||
        !value.at("bottomEdgeColors").is_array())
        return Result<producer::RasterMetricsResult>::failure(
            malformed("snapshot raster-metrics result is invalid"));
    producer::RasterMetricsResult result;
    for (const Json& item : value.at("imageSizes")) {
        if (!exact_fields(item, {"width", "height"}))
            return Result<producer::RasterMetricsResult>::failure(
                malformed("snapshot raster-metrics size is invalid"));
        producer::RasterImageSize size;
        if (!read_u32(item.at("width"), size.width) || size.width == 0U || size.width > 4096U ||
            !read_u32(item.at("height"), size.height) || size.height == 0U || size.height > 4096U)
            return Result<producer::RasterMetricsResult>::failure(
                malformed("snapshot raster-metrics size is invalid"));
        result.image_sizes.push_back(size);
    }
    if (result.image_sizes.empty() || result.image_sizes.size() > 64U)
        return Result<producer::RasterMetricsResult>::failure(
            malformed("snapshot raster-metrics sizes are invalid"));
    if (value.at("opaqueBounds").is_object()) {
        const Json& rect = value.at("opaqueBounds");
        if (!exact_fields(rect, {"x", "y", "width", "height"}))
            return Result<producer::RasterMetricsResult>::failure(
                malformed("snapshot raster-metrics bounds are invalid"));
        producer::raster::Rect parsed;
        if (!read_u32(rect.at("x"), parsed.x) || !read_u32(rect.at("y"), parsed.y) ||
            !read_u32(rect.at("width"), parsed.width) || parsed.width == 0U ||
            !read_u32(rect.at("height"), parsed.height) || parsed.height == 0U)
            return Result<producer::RasterMetricsResult>::failure(
                malformed("snapshot raster-metrics bounds are invalid"));
        result.opaque_bounds = parsed;
    }
    for (const Json& item : value.at("bottomEdgeColors")) {
        if (!exact_fields(item, {"r", "g", "b"}))
            return Result<producer::RasterMetricsResult>::failure(
                malformed("snapshot raster-metrics color is invalid"));
        std::uint64_t red = 0;
        std::uint64_t green = 0;
        std::uint64_t blue = 0;
        if (!exact_unsigned(item.at("r"), 255U, red) ||
            !exact_unsigned(item.at("g"), 255U, green) || !exact_unsigned(item.at("b"), 255U, blue))
            return Result<producer::RasterMetricsResult>::failure(
                malformed("snapshot raster-metrics color is invalid"));
        result.bottom_edge_colors.push_back(producer::raster::Color{
            static_cast<std::uint8_t>(red), static_cast<std::uint8_t>(green),
            static_cast<std::uint8_t>(blue)});
    }
    if (!result.bottom_edge_colors.empty() &&
        result.bottom_edge_colors.size() != result.image_sizes.size())
        return Result<producer::RasterMetricsResult>::failure(
            malformed("snapshot raster-metrics colors are invalid"));
    return Result<producer::RasterMetricsResult>::success(std::move(result));
}

Result<producer::RasterIndexedHighlightsResult>
decode_raster_indexed_highlights(const Json& value) {
    if (!exact_fields(value, {"type", "highlights", "hitMasks"}) ||
        !value.at("highlights").is_array() || !value.at("hitMasks").is_array() ||
        value.at("highlights").empty() || value.at("highlights").size() > 64U ||
        value.at("hitMasks").empty() || value.at("hitMasks").size() > 64U)
        return Result<producer::RasterIndexedHighlightsResult>::failure(
            malformed("snapshot indexed-highlights result is invalid"));
    producer::RasterIndexedHighlightsResult result;
    std::set<std::string> paths;
    for (const Json& item : value.at("highlights")) {
        if (!exact_fields(item, {"x", "y", "width", "height", "frames"}) ||
            !item.at("frames").is_array() || item.at("frames").empty() ||
            item.at("frames").size() > 256U)
            return Result<producer::RasterIndexedHighlightsResult>::failure(
                malformed("snapshot indexed-highlights result is invalid"));
        producer::RasterHighlightSetResult highlight;
        if (!read_u32(item.at("x"), highlight.x) || highlight.x > 4096U ||
            !read_u32(item.at("y"), highlight.y) || highlight.y > 4096U ||
            !read_u32(item.at("width"), highlight.width) || highlight.width == 0U ||
            highlight.width > 4096U || !read_u32(item.at("height"), highlight.height) ||
            highlight.height == 0U || highlight.height > 4096U)
            return Result<producer::RasterIndexedHighlightsResult>::failure(
                malformed("snapshot indexed-highlights result is invalid"));
        for (const Json& frame_item : item.at("frames")) {
            if (!exact_fields(frame_item, {"path", "position", "level", "width", "height"}) ||
                !frame_item.at("path").is_string() ||
                frame_item.at("path").get<std::string>().empty())
                return Result<producer::RasterIndexedHighlightsResult>::failure(
                    malformed("snapshot indexed-highlights frame is invalid"));
            producer::RasterHighlightFrameResult frame;
            frame.path = frame_item.at("path").get<std::string>();
            if (!paths.insert(frame.path).second ||
                !read_u32(frame_item.at("position"), frame.position) || frame.position > 65535U ||
                !read_u32(frame_item.at("level"), frame.level) || frame.level > 255U ||
                !read_u32(frame_item.at("width"), frame.width) || frame.width == 0U ||
                frame.width > 4096U || !read_u32(frame_item.at("height"), frame.height) ||
                frame.height == 0U || frame.height > 4096U)
                return Result<producer::RasterIndexedHighlightsResult>::failure(
                    malformed("snapshot indexed-highlights frame is invalid"));
            highlight.frames.push_back(std::move(frame));
        }
        result.highlights.push_back(std::move(highlight));
    }
    for (const Json& item : value.at("hitMasks")) {
        if (!exact_fields(item, {"x", "y", "width", "height", "rows"}) ||
            !item.at("rows").is_array())
            return Result<producer::RasterIndexedHighlightsResult>::failure(
                malformed("snapshot indexed-highlights mask is invalid"));
        producer::RasterHitMaskResult mask;
        if (!read_u32(item.at("x"), mask.x) || mask.x > 4096U || !read_u32(item.at("y"), mask.y) ||
            mask.y > 4096U || !read_u32(item.at("width"), mask.width) || mask.width == 0U ||
            mask.width > 4096U || !read_u32(item.at("height"), mask.height) || mask.height == 0U ||
            mask.height > 4096U || item.at("rows").size() != mask.height)
            return Result<producer::RasterIndexedHighlightsResult>::failure(
                malformed("snapshot indexed-highlights mask is invalid"));
        for (const Json& row : item.at("rows")) {
            if (!row.is_string() || row.get<std::string>().size() != mask.width ||
                row.get<std::string>().find_first_not_of("01") != std::string::npos)
                return Result<producer::RasterIndexedHighlightsResult>::failure(
                    malformed("snapshot indexed-highlights mask is invalid"));
            mask.rows.push_back(row.get<std::string>());
        }
        result.hit_masks.push_back(std::move(mask));
    }
    return Result<producer::RasterIndexedHighlightsResult>::success(std::move(result));
}

Json json_raster_compose(const producer::RasterComposeResult& compose) {
    return Json{{"type", "raster_compose"},
                {"path", compose.path},
                {"width", compose.width},
                {"height", compose.height}};
}

Json json_raster_pack(const producer::RasterPackResult& pack) {
    Json frames = Json::array();
    for (const producer::RasterPackFrameResult& frame : pack.frames)
        frames.push_back(
            Json{{"x", frame.x}, {"y", frame.y}, {"width", frame.width}, {"height", frame.height}});
    return Json{{"type", "raster_pack"},
                {"path", pack.path},
                {"width", pack.width},
                {"height", pack.height},
                {"frames", std::move(frames)}};
}

Json json_raster_metrics(const producer::RasterMetricsResult& metrics) {
    Json sizes = Json::array();
    for (const producer::RasterImageSize& size : metrics.image_sizes)
        sizes.push_back(Json{{"width", size.width}, {"height", size.height}});
    Json bounds = nullptr;
    if (metrics.opaque_bounds)
        bounds = Json{{"x", metrics.opaque_bounds->x},
                      {"y", metrics.opaque_bounds->y},
                      {"width", metrics.opaque_bounds->width},
                      {"height", metrics.opaque_bounds->height}};
    Json colors = Json::array();
    for (const producer::raster::Color& color : metrics.bottom_edge_colors)
        colors.push_back(Json{{"r", color.r}, {"g", color.g}, {"b", color.b}});
    return Json{{"type", "raster_metrics"},
                {"imageSizes", std::move(sizes)},
                {"opaqueBounds", std::move(bounds)},
                {"bottomEdgeColors", std::move(colors)}};
}

Json json_raster_indexed_highlights(const producer::RasterIndexedHighlightsResult& highlights) {
    Json highlights_json = Json::array();
    for (const producer::RasterHighlightSetResult& highlight : highlights.highlights) {
        Json frames = Json::array();
        for (const producer::RasterHighlightFrameResult& frame : highlight.frames)
            frames.push_back(Json{{"path", frame.path},
                                  {"position", frame.position},
                                  {"level", frame.level},
                                  {"width", frame.width},
                                  {"height", frame.height}});
        highlights_json.push_back(Json{{"x", highlight.x},
                                       {"y", highlight.y},
                                       {"width", highlight.width},
                                       {"height", highlight.height},
                                       {"frames", std::move(frames)}});
    }
    Json masks = Json::array();
    for (const producer::RasterHitMaskResult& mask : highlights.hit_masks) {
        Json rows = Json::array();
        for (const std::string& row : mask.rows)
            rows.push_back(row);
        masks.push_back(Json{{"x", mask.x},
                             {"y", mask.y},
                             {"width", mask.width},
                             {"height", mask.height},
                             {"rows", std::move(rows)}});
    }
    return Json{{"type", "indexed_highlights"},
                {"highlights", std::move(highlights_json)},
                {"hitMasks", std::move(masks)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
