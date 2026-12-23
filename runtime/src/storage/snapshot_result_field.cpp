// Field-cell snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <limits>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Json json_field_cell_texture(const producer::FieldCellTexture& texture) {
    if (const auto* path = std::get_if<std::string>(&texture))
        return *path;
    const auto& ref = std::get<producer::FieldCellTextureReference>(texture);
    Json result{{"file", ref.file}, {"textureName", ref.texture_name}};
    if (ref.palette_name)
        result["paletteName"] = *ref.palette_name;
    return result;
}

Json json_field_cell_channel(const producer::FieldCellAnimationChannel& channel) {
    if (const auto* constant = std::get_if<std::int64_t>(&channel.source))
        return Json{{"source", "constant"}, {"value", *constant}};
    const auto& curve = std::get<producer::FieldCellAnimationChannelCurve>(channel.source);
    return Json{{"source", "curve"},
                {"rate", curve.rate},
                {"limit", curve.limit},
                {"storage", curve.storage},
                {"keys", curve.keys}};
}

Json json_field_cell_clip(const producer::FieldCellTextureSrtClip& clip) {
    Json tracks = Json::array();
    for (const auto& track : clip.tracks)
        tracks.push_back(Json{{"target", track.target}, {"targetIndex", track.target_index}});
    Json targets = Json::array();
    for (const auto& target : clip.targets) {
        targets.push_back(
            Json{{"name", target.name},
                 {"index", target.index},
                 {"channels", Json{{"transS", json_field_cell_channel(target.channels.trans_s)},
                                   {"transT", json_field_cell_channel(target.channels.trans_t)},
                                   {"rot", json_field_cell_channel(target.channels.rot)},
                                   {"scaleS", json_field_cell_channel(target.channels.scale_s)},
                                   {"scaleT", json_field_cell_channel(target.channels.scale_t)}}}});
    }
    return Json{{"id", clip.id},
                {"name", clip.name},
                {"category", clip.category},
                {"kind", clip.kind},
                {"frameCount", clip.frame_count},
                {"tracks", std::move(tracks)},
                {"semanticNames", clip.semantic_names},
                {"targets", std::move(targets)}};
}

Json json_field_cell(const producer::FieldCellResult& cell) {
    Json batches = Json::array();
    for (const auto& batch : cell.batches) {
        Json record{{"geometry",
                     Json{{"file", batch.geometry.file}, {"drawIndex", batch.geometry.draw_index}}},
                    {"material", batch.material},
                    {"node", batch.node},
                    {"alphaClass", batch.alpha_class},
                    {"cullMode", batch.cull_mode},
                    {"polygonMode", batch.polygon_mode},
                    {"polygonId", batch.polygon_id},
                    {"translucentDepthWrite", batch.translucent_depth_write},
                    {"depthEqual", batch.depth_equal},
                    {"polygonAlpha", batch.polygon_alpha},
                    {"lightMask", batch.light_mask},
                    {"fogEnabled", batch.fog_enabled},
                    {"farClipEnabled", batch.far_clip_enabled},
                    {"oneDotEnabled", batch.one_dot_enabled}};
        if (batch.transform_mode)
            record["transformMode"] = *batch.transform_mode;
        if (batch.base_transform)
            record["baseTransform"] = *batch.base_transform;
        batches.push_back(std::move(record));
    }
    Json materials = Json::array();
    for (const auto& material : cell.materials) {
        Json record{{"id", material.id},
                    {"name", material.name},
                    {"wrap", Json{{"x", material.wrap.x}, {"y", material.wrap.y}}},
                    {"flip", Json{{"x", material.flip.x}, {"y", material.flip.y}}},
                    {"diffuse", Json{{"r", material.diffuse.r},
                                     {"g", material.diffuse.g},
                                     {"b", material.diffuse.b},
                                     {"a", material.diffuse.a}}},
                    {"texWidth", material.tex_width},
                    {"texHeight", material.tex_height},
                    {"texMtxMode", material.tex_mtx_mode}};
        if (material.texture)
            record["texture"] = json_field_cell_texture(*material.texture);
        if (material.texture_format)
            record["textureFormat"] = *material.texture_format;
        if (material.alpha_usage)
            record["alphaUsage"] = Json{{"hasZero", material.alpha_usage->has_zero},
                                        {"hasPartial", material.alpha_usage->has_partial},
                                        {"hasOpaque", material.alpha_usage->has_opaque}};
        if (material.srt) {
            Json srt{{"transS", material.srt->trans_s},     {"transT", material.srt->trans_t},
                     {"scaleS", material.srt->scale_s},     {"scaleT", material.srt->scale_t},
                     {"scaleOne", material.srt->scale_one}, {"transOne", material.srt->trans_one},
                     {"rotOne", material.srt->rot_one}};
            if (material.srt->rot)
                srt["rot"] = Json{{"sin", material.srt->rot->sin}, {"cos", material.srt->rot->cos}};
            record["srt"] = std::move(srt);
        }
        if (material.texture_swap) {
            Json steps = Json::array();
            for (const auto& step : material.texture_swap->steps)
                steps.push_back(Json{{"texture", json_field_cell_texture(step.texture)},
                                     {"durationTicks", step.duration_ticks}});
            record["textureSwap"] =
                Json{{"name", material.texture_swap->name}, {"steps", std::move(steps)}};
        }
        materials.push_back(std::move(record));
    }
    Json buildings = Json::array();
    for (const auto& building : cell.building_instances) {
        Json record{{"placementIndex", building.placement_index},
                    {"modelKey", building.model_key},
                    {"transform", building.transform}};
        if (building.semantic_role)
            record["semanticRole"] = *building.semantic_role;
        buildings.push_back(std::move(record));
    }
    Json model_keys = Json::array();
    for (const auto& [member_id, model_key] : cell.model_key_of)
        model_keys.push_back(Json{{"memberId", member_id}, {"modelKey", model_key}});
    Json texture_srt = false;
    if (const auto* clip =
            std::get_if<producer::FieldCellTextureSrtClip>(&cell.terrain_animations.texture_srt))
        texture_srt = json_field_cell_clip(*clip);
    Json record{{"type", "field_cell"},
                {"schema", cell.schema},
                {"matrixMemberId", cell.matrix_member_id},
                {"index", cell.index},
                {"x", cell.x},
                {"z", cell.z},
                {"mapHeaderId", cell.map_header_id},
                {"origin", Json{{"x", cell.origin.x}, {"y", cell.origin.y}, {"z", cell.origin.z}}},
                {"altitude", cell.altitude},
                {"landDataMemberId", cell.land_data_member_id},
                {"areaDataMemberId", cell.area_data_member_id},
                {"batches", std::move(batches)},
                {"materials", std::move(materials)},
                {"collision", Json{{"width", cell.collision.width},
                                   {"height", cell.collision.height},
                                   {"file", cell.collision.file}}},
                {"terrain", Json{{"schema", cell.terrain.schema}, {"file", cell.terrain.file}}},
                {"buildingInstances", std::move(buildings)},
                {"terrainAnimations", Json{{"textureSrt", std::move(texture_srt)}}},
                {"calibration", Json{{"modelExtentTilesX", cell.calibration.model_extent_tiles_x},
                                     {"modelExtentTilesZ", cell.calibration.model_extent_tiles_z},
                                     {"posScale", cell.calibration.pos_scale}}},
                {"modelKeyOf", std::move(model_keys)}};
    if (cell.headerless)
        record["headerless"] = true;
    return record;
}

bool read_field_cell_texture(const Json& value, producer::FieldCellTexture& result) {
    if (value.is_string()) {
        result = value.get<std::string>();
        return true;
    }
    if (!value.is_object() || (value.size() != 2 && value.size() != 3) || !value.contains("file") ||
        !value.at("file").is_string() || !value.contains("textureName") ||
        !value.at("textureName").is_string() ||
        (value.size() == 3 &&
         (!value.contains("paletteName") || !value.at("paletteName").is_string())))
        return false;
    producer::FieldCellTextureReference reference{
        value.at("file").get<std::string>(), value.at("textureName").get<std::string>(),
        value.size() == 3 ? std::optional(value.at("paletteName").get<std::string>())
                          : std::nullopt};
    result = std::move(reference);
    return true;
}

bool read_field_cell_channel(const Json& value, producer::FieldCellAnimationChannel& result) {
    if (!value.is_object() || !value.contains("source") || !value.at("source").is_string())
        return false;
    const std::string source = value.at("source").get<std::string>();
    if (source == "constant") {
        std::int64_t constant = 0;
        if (!exact_fields(value, {"source", "value"}) || !read_i64(value.at("value"), constant))
            return false;
        result.source = constant;
        return true;
    }
    if (source != "curve" || !exact_fields(value, {"source", "rate", "limit", "storage", "keys"}) ||
        !value.at("storage").is_string() || !value.at("keys").is_array())
        return false;
    std::uint32_t rate = 0;
    std::uint32_t limit = 0;
    if (!read_u32(value.at("rate"), rate) || rate > std::numeric_limits<std::uint8_t>::max() ||
        !read_u32(value.at("limit"), limit))
        return false;
    producer::FieldCellAnimationChannelCurve curve{
        static_cast<std::uint8_t>(rate), limit, value.at("storage").get<std::string>(), {}};
    for (const Json& key : value.at("keys")) {
        std::int64_t parsed = 0;
        if (!read_i64(key, parsed))
            return false;
        curve.keys.push_back(parsed);
    }
    result.source = std::move(curve);
    return true;
}

bool read_field_cell_clip(const Json& value, producer::FieldCellTextureSrtClip& clip) {
    if (!exact_fields(value, {"id", "name", "category", "kind", "frameCount", "tracks",
                              "semanticNames", "targets"}) ||
        !value.at("id").is_string() || !value.at("name").is_string() ||
        !value.at("category").is_string() || !value.at("kind").is_string() ||
        !value.at("tracks").is_array() || !value.at("semanticNames").is_array() ||
        !value.at("targets").is_array() || !read_u32(value.at("frameCount"), clip.frame_count))
        return false;
    clip.id = value.at("id").get<std::string>();
    clip.name = value.at("name").get<std::string>();
    clip.category = value.at("category").get<std::string>();
    clip.kind = value.at("kind").get<std::string>();
    for (const Json& track : value.at("tracks")) {
        producer::FieldCellAnimationTrack parsed;
        if (!exact_fields(track, {"target", "targetIndex"}) || !track.at("target").is_string() ||
            !read_u32(track.at("targetIndex"), parsed.target_index))
            return false;
        parsed.target = track.at("target").get<std::string>();
        clip.tracks.push_back(std::move(parsed));
    }
    for (const Json& name : value.at("semanticNames")) {
        if (!name.is_string())
            return false;
        clip.semantic_names.push_back(name.get<std::string>());
    }
    for (const Json& target : value.at("targets")) {
        producer::FieldCellAnimationTarget parsed;
        if (!exact_fields(target, {"name", "index", "channels"}) ||
            !target.at("name").is_string() ||
            !exact_fields(target.at("channels"), {"transS", "transT", "rot", "scaleS", "scaleT"}) ||
            !read_u32(target.at("index"), parsed.index) ||
            !read_field_cell_channel(target.at("channels").at("transS"), parsed.channels.trans_s) ||
            !read_field_cell_channel(target.at("channels").at("transT"), parsed.channels.trans_t) ||
            !read_field_cell_channel(target.at("channels").at("rot"), parsed.channels.rot) ||
            !read_field_cell_channel(target.at("channels").at("scaleS"), parsed.channels.scale_s) ||
            !read_field_cell_channel(target.at("channels").at("scaleT"), parsed.channels.scale_t))
            return false;
        parsed.name = target.at("name").get<std::string>();
        clip.targets.push_back(std::move(parsed));
    }
    return true;
}

Result<producer::FieldCellResult> decode_field_cell(const Json& value) {
    if (!allowed_fields(value,
                        {"type", "schema", "matrixMemberId", "index", "x", "z", "mapHeaderId",
                         "origin", "altitude", "landDataMemberId", "areaDataMemberId", "batches",
                         "materials", "collision", "terrain", "buildingInstances",
                         "terrainAnimations", "calibration", "modelKeyOf"},
                        {"headerless"}) ||
        (value.contains("headerless") &&
         (!value.at("headerless").is_boolean() || !value.at("headerless").get<bool>())) ||
        value.at("type") != "field_cell" || !value.at("schema").is_string() ||
        !value.at("batches").is_array() || !value.at("materials").is_array() ||
        !value.at("buildingInstances").is_array() || !value.at("modelKeyOf").is_array())
        return Result<producer::FieldCellResult>::failure(
            malformed("snapshot field-cell result is invalid"));
    producer::FieldCellResult cell{};
    cell.headerless = value.value("headerless", false);
    cell.schema = value.at("schema").get<std::string>();
    if (!read_u32(value.at("matrixMemberId"), cell.matrix_member_id) ||
        !read_u32(value.at("index"), cell.index) || !read_u32(value.at("x"), cell.x) ||
        !read_u32(value.at("z"), cell.z) ||
        !read_u32(value.at("mapHeaderId"), cell.map_header_id) ||
        !exact_fields(value.at("origin"), {"x", "y", "z"}) ||
        !read_u32(value.at("origin").at("x"), cell.origin.x) ||
        !read_finite(value.at("origin").at("y"), cell.origin.y) ||
        !read_u32(value.at("origin").at("z"), cell.origin.z) ||
        !read_u32(value.at("altitude"), cell.altitude) ||
        !read_u32(value.at("landDataMemberId"), cell.land_data_member_id) ||
        !read_u32(value.at("areaDataMemberId"), cell.area_data_member_id))
        return Result<producer::FieldCellResult>::failure(
            malformed("snapshot field-cell identity is invalid"));
    if (!exact_fields(value.at("collision"), {"width", "height", "file"}) ||
        !read_u32(value.at("collision").at("width"), cell.collision.width) ||
        !read_u32(value.at("collision").at("height"), cell.collision.height) ||
        !value.at("collision").at("file").is_string() ||
        !exact_fields(value.at("terrain"), {"schema", "file"}) ||
        !value.at("terrain").at("schema").is_string() ||
        !value.at("terrain").at("file").is_string() ||
        !exact_fields(value.at("terrainAnimations"), {"textureSrt"}) ||
        !exact_fields(value.at("calibration"),
                      {"modelExtentTilesX", "modelExtentTilesZ", "posScale"}) ||
        !read_finite(value.at("calibration").at("modelExtentTilesX"),
                     cell.calibration.model_extent_tiles_x) ||
        !read_finite(value.at("calibration").at("modelExtentTilesZ"),
                     cell.calibration.model_extent_tiles_z) ||
        !read_finite(value.at("calibration").at("posScale"), cell.calibration.pos_scale))
        return Result<producer::FieldCellResult>::failure(
            malformed("snapshot field-cell references are invalid"));
    cell.collision.file = value.at("collision").at("file").get<std::string>();
    cell.terrain = {value.at("terrain").at("schema").get<std::string>(),
                    value.at("terrain").at("file").get<std::string>()};
    const Json& texture_srt = value.at("terrainAnimations").at("textureSrt");
    if (texture_srt.is_boolean()) {
        cell.terrain_animations.texture_srt = texture_srt.get<bool>();
    } else {
        producer::FieldCellTextureSrtClip clip;
        if (!read_field_cell_clip(texture_srt, clip))
            return Result<producer::FieldCellResult>::failure(
                malformed("snapshot field-cell SRT clip is invalid"));
        cell.terrain_animations.texture_srt = std::move(clip);
    }
    for (const Json& item : value.at("batches")) {
        producer::FieldCellBatch batch{};
        std::uint32_t polygon_id = 0;
        std::uint32_t polygon_alpha = 0;
        std::uint32_t light_mask = 0;
        if (!allowed_fields(item,
                            {"geometry", "material", "node", "alphaClass", "cullMode",
                             "polygonMode", "polygonId", "translucentDepthWrite", "depthEqual",
                             "polygonAlpha", "lightMask", "fogEnabled", "farClipEnabled",
                             "oneDotEnabled"},
                            {"transformMode", "baseTransform"}) ||
            !item.contains("geometry") ||
            !exact_fields(item.at("geometry"), {"file", "drawIndex"}) ||
            !item.at("geometry").at("file").is_string() ||
            !read_u32(item.at("geometry").at("drawIndex"), batch.geometry.draw_index) ||
            !read_u32(item.at("material"), batch.material) ||
            !read_u32(item.at("node"), batch.node) || !item.at("alphaClass").is_string() ||
            !item.at("cullMode").is_string() || !item.at("polygonMode").is_string() ||
            !read_u32(item.at("polygonId"), polygon_id) ||
            !item.at("translucentDepthWrite").is_boolean() || !item.at("depthEqual").is_boolean() ||
            !read_u32(item.at("polygonAlpha"), polygon_alpha) ||
            !read_u32(item.at("lightMask"), light_mask) || !item.at("fogEnabled").is_boolean() ||
            !item.at("farClipEnabled").is_boolean() || !item.at("oneDotEnabled").is_boolean() ||
            (item.contains("transformMode") && !item.at("transformMode").is_string()) ||
            (item.contains("baseTransform") && !item.at("baseTransform").is_array()) ||
            polygon_id > 255 || polygon_alpha > 255 || light_mask > 255)
            return Result<producer::FieldCellResult>::failure(
                malformed("snapshot field-cell batch is invalid"));
        batch.geometry.file = item.at("geometry").at("file").get<std::string>();
        batch.alpha_class = item.at("alphaClass").get<std::string>();
        batch.cull_mode = item.at("cullMode").get<std::string>();
        batch.polygon_mode = item.at("polygonMode").get<std::string>();
        batch.polygon_id = static_cast<std::uint8_t>(polygon_id);
        batch.polygon_alpha = static_cast<std::uint8_t>(polygon_alpha);
        batch.light_mask = static_cast<std::uint8_t>(light_mask);
        batch.translucent_depth_write = item.at("translucentDepthWrite").get<bool>();
        batch.depth_equal = item.at("depthEqual").get<bool>();
        batch.fog_enabled = item.at("fogEnabled").get<bool>();
        batch.far_clip_enabled = item.at("farClipEnabled").get<bool>();
        batch.one_dot_enabled = item.at("oneDotEnabled").get<bool>();
        if (item.contains("transformMode"))
            batch.transform_mode = item.at("transformMode").get<std::string>();
        if (item.contains("baseTransform")) {
            std::vector<double> transform;
            for (const Json& component : item.at("baseTransform")) {
                double parsed = 0;
                if (!read_finite(component, parsed))
                    return Result<producer::FieldCellResult>::failure(
                        malformed("snapshot field-cell transform is invalid"));
                transform.push_back(parsed);
            }
            batch.base_transform = std::move(transform);
        }
        cell.batches.push_back(std::move(batch));
    }
    for (const Json& item : value.at("materials")) {
        producer::FieldCellMaterial material{};
        std::uint32_t diffuse_r = 0;
        std::uint32_t diffuse_g = 0;
        std::uint32_t diffuse_b = 0;
        std::uint32_t diffuse_a = 0;
        if (!allowed_fields(
                item,
                {"id", "name", "wrap", "flip", "diffuse", "texWidth", "texHeight", "texMtxMode"},
                {"texture", "textureFormat", "alphaUsage", "srt", "textureSwap"}) ||
            !item.at("name").is_string() || !exact_fields(item.at("wrap"), {"x", "y"}) ||
            !item.at("wrap").at("x").is_string() || !item.at("wrap").at("y").is_string() ||
            !exact_fields(item.at("flip"), {"x", "y"}) || !item.at("flip").at("x").is_boolean() ||
            !item.at("flip").at("y").is_boolean() ||
            !exact_fields(item.at("diffuse"), {"r", "g", "b", "a"}) ||
            !read_u32(item.at("id"), material.id) ||
            !read_u32(item.at("diffuse").at("r"), diffuse_r) || diffuse_r > 255 ||
            !read_u32(item.at("diffuse").at("g"), diffuse_g) || diffuse_g > 255 ||
            !read_u32(item.at("diffuse").at("b"), diffuse_b) || diffuse_b > 255 ||
            !read_u32(item.at("diffuse").at("a"), diffuse_a) || diffuse_a > 255 ||
            !read_u32(item.at("texWidth"), material.tex_width) ||
            !read_u32(item.at("texHeight"), material.tex_height) ||
            !read_u32(item.at("texMtxMode"), material.tex_mtx_mode))
            return Result<producer::FieldCellResult>::failure(
                malformed("snapshot field-cell material is invalid"));
        material.name = item.at("name").get<std::string>();
        material.wrap = {item.at("wrap").at("x").get<std::string>(),
                         item.at("wrap").at("y").get<std::string>()};
        material.flip = {item.at("flip").at("x").get<bool>(), item.at("flip").at("y").get<bool>()};
        material.diffuse = {
            static_cast<std::uint8_t>(diffuse_r), static_cast<std::uint8_t>(diffuse_g),
            static_cast<std::uint8_t>(diffuse_b), static_cast<std::uint8_t>(diffuse_a)};
        if (item.contains("texture")) {
            producer::FieldCellTexture texture;
            if (!read_field_cell_texture(item.at("texture"), texture))
                return Result<producer::FieldCellResult>::failure(
                    malformed("snapshot field-cell texture is invalid"));
            material.texture = std::move(texture);
        }
        if (item.contains("textureFormat")) {
            std::uint32_t format = 0;
            if (!read_u32(item.at("textureFormat"), format))
                return Result<producer::FieldCellResult>::failure(
                    malformed("snapshot field-cell texture format is invalid"));
            material.texture_format = format;
        }
        if (item.contains("alphaUsage")) {
            const Json& alpha = item.at("alphaUsage");
            if (!exact_fields(alpha, {"hasZero", "hasPartial", "hasOpaque"}) ||
                !alpha.at("hasZero").is_boolean() || !alpha.at("hasPartial").is_boolean() ||
                !alpha.at("hasOpaque").is_boolean())
                return Result<producer::FieldCellResult>::failure(
                    malformed("snapshot field-cell alpha usage is invalid"));
            material.alpha_usage = producer::FieldCellAlphaUsage{alpha.at("hasZero").get<bool>(),
                                                                 alpha.at("hasPartial").get<bool>(),
                                                                 alpha.at("hasOpaque").get<bool>()};
        }
        if (item.contains("srt")) {
            const Json& srt = item.at("srt");
            producer::FieldCellSrt parsed{};
            if (!allowed_fields(
                    srt, {"transS", "transT", "scaleS", "scaleT", "scaleOne", "transOne", "rotOne"},
                    {"rot"}) ||
                !read_i32(srt.at("transS"), parsed.trans_s) ||
                !read_i32(srt.at("transT"), parsed.trans_t) ||
                !read_i32(srt.at("scaleS"), parsed.scale_s) ||
                !read_i32(srt.at("scaleT"), parsed.scale_t) || !srt.at("scaleOne").is_boolean() ||
                !srt.at("transOne").is_boolean() || !srt.at("rotOne").is_boolean())
                return Result<producer::FieldCellResult>::failure(
                    malformed("snapshot field-cell SRT is invalid"));
            parsed.scale_one = srt.at("scaleOne").get<bool>();
            parsed.trans_one = srt.at("transOne").get<bool>();
            parsed.rot_one = srt.at("rotOne").get<bool>();
            if (srt.contains("rot")) {
                const Json& rot = srt.at("rot");
                producer::FieldCellSrtRotation rotation{};
                if (!exact_fields(rot, {"sin", "cos"}) || !read_i32(rot.at("sin"), rotation.sin) ||
                    !read_i32(rot.at("cos"), rotation.cos))
                    return Result<producer::FieldCellResult>::failure(
                        malformed("snapshot field-cell SRT rotation is invalid"));
                parsed.rot = rotation;
            }
            material.srt = parsed;
        }
        if (item.contains("textureSwap")) {
            const Json& swap = item.at("textureSwap");
            if (!exact_fields(swap, {"name", "steps"}) || !swap.at("name").is_string() ||
                !swap.at("steps").is_array())
                return Result<producer::FieldCellResult>::failure(
                    malformed("snapshot field-cell texture swap is invalid"));
            producer::FieldCellTextureSwap parsed{swap.at("name").get<std::string>(), {}};
            for (const Json& step : swap.at("steps")) {
                producer::FieldCellTexture texture;
                std::uint32_t duration = 0;
                if (!exact_fields(step, {"texture", "durationTicks"}) ||
                    !read_field_cell_texture(step.at("texture"), texture) ||
                    !read_u32(step.at("durationTicks"), duration))
                    return Result<producer::FieldCellResult>::failure(
                        malformed("snapshot field-cell texture step is invalid"));
                parsed.steps.push_back({std::move(texture), duration});
            }
            material.texture_swap = std::move(parsed);
        }
        cell.materials.push_back(std::move(material));
    }
    for (const Json& item : value.at("buildingInstances")) {
        producer::FieldCellBuildingInstance building;
        if (!allowed_fields(item, {"placementIndex", "modelKey", "transform"}, {"semanticRole"}) ||
            !item.at("modelKey").is_string() || !item.at("transform").is_array() ||
            (item.contains("semanticRole") && !item.at("semanticRole").is_string()) ||
            !read_u32(item.at("placementIndex"), building.placement_index))
            return Result<producer::FieldCellResult>::failure(
                malformed("snapshot field-cell building is invalid"));
        building.model_key = item.at("modelKey").get<std::string>();
        if (item.contains("semanticRole"))
            building.semantic_role = item.at("semanticRole").get<std::string>();
        for (const Json& component : item.at("transform")) {
            double parsed = 0;
            if (!read_finite(component, parsed))
                return Result<producer::FieldCellResult>::failure(
                    malformed("snapshot field-cell building transform is invalid"));
            building.transform.push_back(parsed);
        }
        cell.building_instances.push_back(std::move(building));
    }
    for (const Json& item : value.at("modelKeyOf")) {
        std::uint32_t member_id = 0;
        if (!exact_fields(item, {"memberId", "modelKey"}) || !item.at("modelKey").is_string() ||
            !read_u32(item.at("memberId"), member_id) ||
            !cell.model_key_of.emplace(member_id, item.at("modelKey").get<std::string>()).second)
            return Result<producer::FieldCellResult>::failure(
                malformed("snapshot field-cell model key is invalid"));
    }
    auto valid = producer::validate_field_cell_result(cell);
    if (!valid)
        return Result<producer::FieldCellResult>::failure(
            malformed("snapshot field-cell result is malformed"));
    return Result<producer::FieldCellResult>::success(std::move(cell));
}

} // namespace portemon::runtime::storage::snapshot_detail
