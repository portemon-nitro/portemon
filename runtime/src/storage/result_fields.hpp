// One field list per live snapshot result type: structured binding and
// visitor calls are generated from the same entries, in encoding order.
// Each entry is (field, Lua name); binary visitors ignore the name,
// the bridge LuaPusher uses it. Types not reached from OperationResult
// are absent: only committed results are encoded. Adding a field to a
// struct without listing it here fails to compile (binding mismatch),
// and listing it here visits it in both directions.
#pragma once

#include "runtime/src/storage/snapshot_result.hpp"

#include <cstddef>

namespace portemon::runtime::storage::snapshot_detail {

template <class T, class U>
concept Is = std::same_as<std::remove_const_t<T>, U>;

inline void fields(auto&, Is<std::monostate> auto&) {}

// clang-format off: the variadic FOR_EACH macros must stay on one logical
// line each (clang-format drops continuation backslashes in their bodies),
// and the generated field lists below are kept one entry per line.
#define PORTEMON_FE_COMMA_1(F, x) F(x)
#define PORTEMON_FE_COMMA_2(F, x, ...) F(x), PORTEMON_FE_COMMA_1(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_3(F, x, ...) F(x), PORTEMON_FE_COMMA_2(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_4(F, x, ...) F(x), PORTEMON_FE_COMMA_3(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_5(F, x, ...) F(x), PORTEMON_FE_COMMA_4(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_6(F, x, ...) F(x), PORTEMON_FE_COMMA_5(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_7(F, x, ...) F(x), PORTEMON_FE_COMMA_6(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_8(F, x, ...) F(x), PORTEMON_FE_COMMA_7(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_9(F, x, ...) F(x), PORTEMON_FE_COMMA_8(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_10(F, x, ...) F(x), PORTEMON_FE_COMMA_9(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_11(F, x, ...) F(x), PORTEMON_FE_COMMA_10(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_12(F, x, ...) F(x), PORTEMON_FE_COMMA_11(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_13(F, x, ...) F(x), PORTEMON_FE_COMMA_12(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_14(F, x, ...) F(x), PORTEMON_FE_COMMA_13(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_15(F, x, ...) F(x), PORTEMON_FE_COMMA_14(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_16(F, x, ...) F(x), PORTEMON_FE_COMMA_15(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_17(F, x, ...) F(x), PORTEMON_FE_COMMA_16(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_18(F, x, ...) F(x), PORTEMON_FE_COMMA_17(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_19(F, x, ...) F(x), PORTEMON_FE_COMMA_18(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_20(F, x, ...) F(x), PORTEMON_FE_COMMA_19(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_21(F, x, ...) F(x), PORTEMON_FE_COMMA_20(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_22(F, x, ...) F(x), PORTEMON_FE_COMMA_21(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_23(F, x, ...) F(x), PORTEMON_FE_COMMA_22(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_24(F, x, ...) F(x), PORTEMON_FE_COMMA_23(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_25(F, x, ...) F(x), PORTEMON_FE_COMMA_24(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_26(F, x, ...) F(x), PORTEMON_FE_COMMA_25(F, __VA_ARGS__)
#define PORTEMON_FE_COMMA_GET_MACRO(_1, _2, _3, _4, _5, _6, _7, _8, _9, _10, _11, _12, _13, _14, _15, _16, _17, _18, _19, _20, _21, _22, _23, _24, _25, _26, NAME, ...) NAME
#define PORTEMON_FE_LIST_COMMA(F, ...) PORTEMON_FE_COMMA_GET_MACRO(__VA_ARGS__, PORTEMON_FE_COMMA_26, PORTEMON_FE_COMMA_25, PORTEMON_FE_COMMA_24, PORTEMON_FE_COMMA_23, PORTEMON_FE_COMMA_22, PORTEMON_FE_COMMA_21, PORTEMON_FE_COMMA_20, PORTEMON_FE_COMMA_19, PORTEMON_FE_COMMA_18, PORTEMON_FE_COMMA_17, PORTEMON_FE_COMMA_16, PORTEMON_FE_COMMA_15, PORTEMON_FE_COMMA_14, PORTEMON_FE_COMMA_13, PORTEMON_FE_COMMA_12, PORTEMON_FE_COMMA_11, PORTEMON_FE_COMMA_10, PORTEMON_FE_COMMA_9, PORTEMON_FE_COMMA_8, PORTEMON_FE_COMMA_7, PORTEMON_FE_COMMA_6, PORTEMON_FE_COMMA_5, PORTEMON_FE_COMMA_4, PORTEMON_FE_COMMA_3, PORTEMON_FE_COMMA_2, PORTEMON_FE_COMMA_1)(F, __VA_ARGS__)

#define PORTEMON_FE_SEMI_1(F, x) F(x)
#define PORTEMON_FE_SEMI_2(F, x, ...) F(x); PORTEMON_FE_SEMI_1(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_3(F, x, ...) F(x); PORTEMON_FE_SEMI_2(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_4(F, x, ...) F(x); PORTEMON_FE_SEMI_3(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_5(F, x, ...) F(x); PORTEMON_FE_SEMI_4(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_6(F, x, ...) F(x); PORTEMON_FE_SEMI_5(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_7(F, x, ...) F(x); PORTEMON_FE_SEMI_6(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_8(F, x, ...) F(x); PORTEMON_FE_SEMI_7(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_9(F, x, ...) F(x); PORTEMON_FE_SEMI_8(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_10(F, x, ...) F(x); PORTEMON_FE_SEMI_9(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_11(F, x, ...) F(x); PORTEMON_FE_SEMI_10(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_12(F, x, ...) F(x); PORTEMON_FE_SEMI_11(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_13(F, x, ...) F(x); PORTEMON_FE_SEMI_12(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_14(F, x, ...) F(x); PORTEMON_FE_SEMI_13(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_15(F, x, ...) F(x); PORTEMON_FE_SEMI_14(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_16(F, x, ...) F(x); PORTEMON_FE_SEMI_15(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_17(F, x, ...) F(x); PORTEMON_FE_SEMI_16(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_18(F, x, ...) F(x); PORTEMON_FE_SEMI_17(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_19(F, x, ...) F(x); PORTEMON_FE_SEMI_18(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_20(F, x, ...) F(x); PORTEMON_FE_SEMI_19(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_21(F, x, ...) F(x); PORTEMON_FE_SEMI_20(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_22(F, x, ...) F(x); PORTEMON_FE_SEMI_21(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_23(F, x, ...) F(x); PORTEMON_FE_SEMI_22(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_24(F, x, ...) F(x); PORTEMON_FE_SEMI_23(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_25(F, x, ...) F(x); PORTEMON_FE_SEMI_24(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_26(F, x, ...) F(x); PORTEMON_FE_SEMI_25(F, __VA_ARGS__)
#define PORTEMON_FE_SEMI_GET_MACRO(_1, _2, _3, _4, _5, _6, _7, _8, _9, _10, _11, _12, _13, _14, _15, _16, _17, _18, _19, _20, _21, _22, _23, _24, _25, _26, NAME, ...) NAME
#define PORTEMON_FE_LIST_SEMI(F, ...) PORTEMON_FE_SEMI_GET_MACRO(__VA_ARGS__, PORTEMON_FE_SEMI_26, PORTEMON_FE_SEMI_25, PORTEMON_FE_SEMI_24, PORTEMON_FE_SEMI_23, PORTEMON_FE_SEMI_22, PORTEMON_FE_SEMI_21, PORTEMON_FE_SEMI_20, PORTEMON_FE_SEMI_19, PORTEMON_FE_SEMI_18, PORTEMON_FE_SEMI_17, PORTEMON_FE_SEMI_16, PORTEMON_FE_SEMI_15, PORTEMON_FE_SEMI_14, PORTEMON_FE_SEMI_13, PORTEMON_FE_SEMI_12, PORTEMON_FE_SEMI_11, PORTEMON_FE_SEMI_10, PORTEMON_FE_SEMI_9, PORTEMON_FE_SEMI_8, PORTEMON_FE_SEMI_7, PORTEMON_FE_SEMI_6, PORTEMON_FE_SEMI_5, PORTEMON_FE_SEMI_4, PORTEMON_FE_SEMI_3, PORTEMON_FE_SEMI_2, PORTEMON_FE_SEMI_1)(F, __VA_ARGS__)

#define PORTEMON_RESULT_FIELD_BIND(field, lua_name) field
#define PORTEMON_RESULT_FIELD_VISIT(field, lua_name) visit(lua_name, field)
#define PORTEMON_RESULT_BIND_ENTRY(entry) PORTEMON_RESULT_FIELD_BIND entry
#define PORTEMON_RESULT_VISIT_ENTRY(entry) PORTEMON_RESULT_FIELD_VISIT entry
#define PORTEMON_RESULT_FIELDS(Type, ...) inline void fields(auto& visit, Is<Type> auto& aggregate) { auto& [PORTEMON_FE_LIST_COMMA(PORTEMON_RESULT_BIND_ENTRY, __VA_ARGS__)] = aggregate; PORTEMON_FE_LIST_SEMI(PORTEMON_RESULT_VISIT_ENTRY, __VA_ARGS__); }

PORTEMON_RESULT_FIELDS(producer::LiteralKey, (value, "value"))
PORTEMON_RESULT_FIELDS(producer::LiteralEntry, (key, "key"), (value, "value"))
PORTEMON_RESULT_FIELDS(producer::raster::Rect,
                       (x, "x"),
                       (y, "y"),
                       (width, "width"),
                       (height, "height"))
PORTEMON_RESULT_FIELDS(producer::raster::Color,
                       (r, "r"),
                       (g, "g"),
                       (b, "b"))
PORTEMON_RESULT_FIELDS(producer::AudioCatalogResult, (marker, "marker"))
PORTEMON_RESULT_FIELDS(producer::AudioSummaryResult, (marker, "marker"), (covered_bank_ids, "coveredBankIds"))
PORTEMON_RESULT_FIELDS(producer::BattleEffectResult,
                       (effect_key, "effectKey"),
                       (record, "record"),
                       (payloads, "payloads"),
                       (paths, "paths"))
PORTEMON_RESULT_FIELDS(producer::BattleSceneResult,
                       (scene_key, "sceneKey"),
                       (record, "record"),
                       (marker, "marker"),
                       (paths, "paths"))
PORTEMON_RESULT_FIELDS(producer::BuildingClipFrameCountResult, (name, "name"), (frame_count, "frameCount"))
PORTEMON_RESULT_FIELDS(producer::BuildingModelResult,
                       (selections, "selections"),
                       (texture_pack_member_id, "texturePackMemberId"),
                       (texture_pack_sha1, "texturePackSha1"),
                       (geometry_paths, "geometryPaths"),
                       (texture_paths, "texturePaths"))
PORTEMON_RESULT_FIELDS(producer::BuildingSelectionResult,
                       (model_member_id, "modelMemberId"),
                       (identity_key, "identityKey"),
                       (descriptor, "descriptor"),
                       (clip_frame_counts, "clipFrameCounts"),
                       (model_sha1, "modelSha1"),
                       (anim_list_sha1, "animListSha1"),
                       (placement_indices, "placementIndices"),
                       (source_hashes, "sourceHashes"))
PORTEMON_RESULT_FIELDS(producer::BuildingSourceHashResult, (member_id, "memberId"), (sha1, "sha1"))
PORTEMON_RESULT_FIELDS(producer::BundleDefinitionResult, (definition_digest, "definitionDigest"))
PORTEMON_RESULT_FIELDS(producer::FieldActorArchiveFact,
                       (symbol, "symbol"),
                       (alias, "alias"),
                       (narc_id, "narcId"),
                       (file_id, "fileId"),
                       (path, "path"),
                       (sha1, "sha1"))
PORTEMON_RESULT_FIELDS(producer::FieldActorFollowerFact,
                       (visual_id, "visualId"),
                       (sprite_id, "spriteId"),
                       (kind, "kind"),
                       (all_directions_idle_walk, "allDirectionsIdleWalk"),
                       (all_directions_shiny_idle, "allDirectionsShinyIdle"),
                       (distinct_idle_walk_frames, "distinctIdleWalkFrames"))
PORTEMON_RESULT_FIELDS(producer::FieldActorLoaderSubjectFact,
                       (key, "key"),
                       (path, "atlasPath"),
                       (sprite_id, "spriteId"),
                       (kind, "kind"),
                       (frame_width, "frameWidth"),
                       (frame_height, "frameHeight"),
                       (frame_count, "frameCount"),
                       (east_walk, "eastWalk"),
                       (atlas_sha1, "atlasSha1"))
PORTEMON_RESULT_FIELDS(producer::FieldActorLoaderVisualsResult,
                       (subjects, "subjects"),
                       (atlas_paths, "atlasPaths"),
                       (overlay_span_sha1, "overlaySpanSha1"),
                       (effect_flags_sha1, "effectFlagsSha1"),
                       (archive, "archive"),
                       (static_archive, "staticArchive"))
PORTEMON_RESULT_FIELDS(producer::FieldActorVisualsResult,
                       (index, "index"),
                       (provenance, "provenance"),
                       (overlay_cpu, "overlayCpu"),
                       (overlay_id, "overlayId"),
                       (ram_address, "ramAddress"),
                       (table_offset, "tableOffset"),
                       (span_bytes, "spanBytes"),
                       (overlay_span_sha1, "overlaySpanSha1"),
                       (effect_flags_sha1, "effectFlagsSha1"),
                       (archive, "archive"),
                       (static_archive, "staticArchive"),
                       (follower_params, "followerParams"),
                       (actor_sprite_ids, "actorSpriteIds"),
                       (follower_visual_ids, "followerVisualIds"),
                       (param_indexes, "paramIndexes"),
                       (follower_facts, "followerFacts"),
                       (visual_paths, "visualPaths"),
                       (atlas_paths, "atlasPaths"))
PORTEMON_RESULT_FIELDS(producer::FieldCellAlphaUsage,
                       (has_zero, "hasZero"),
                       (has_partial, "hasPartial"),
                       (has_opaque, "hasOpaque"))
PORTEMON_RESULT_FIELDS(producer::FieldCellAnimationChannel, (source, "source"))
PORTEMON_RESULT_FIELDS(producer::FieldCellAnimationChannelCurve,
                       (rate, "rate"),
                       (limit, "limit"),
                       (storage, "storage"),
                       (keys, "keys"))
PORTEMON_RESULT_FIELDS(producer::FieldCellAnimationChannels,
                       (trans_s, "transS"),
                       (trans_t, "transT"),
                       (rot, "rot"),
                       (scale_s, "scaleS"),
                       (scale_t, "scaleT"))
PORTEMON_RESULT_FIELDS(producer::FieldCellAnimationTarget,
                       (name, "name"),
                       (index, "index"),
                       (channels, "channels"))
PORTEMON_RESULT_FIELDS(producer::FieldCellAnimationTrack, (target, "target"), (target_index, "targetIndex"))
PORTEMON_RESULT_FIELDS(producer::FieldCellBatch,
                       (geometry, "geometry"),
                       (material, "material"),
                       (node, "node"),
                       (transform_mode, "transformMode"),
                       (base_transform, "baseTransform"),
                       (alpha_class, "alphaClass"),
                       (cull_mode, "cullMode"),
                       (polygon_mode, "polygonMode"),
                       (polygon_id, "polygonId"),
                       (translucent_depth_write, "translucentDepthWrite"),
                       (depth_equal, "depthEqual"),
                       (polygon_alpha, "polygonAlpha"),
                       (light_mask, "lightMask"),
                       (fog_enabled, "fogEnabled"),
                       (far_clip_enabled, "farClipEnabled"),
                       (one_dot_enabled, "oneDotEnabled"))
PORTEMON_RESULT_FIELDS(producer::FieldCellBuildingInstance,
                       (placement_index, "placementIndex"),
                       (model_key, "modelKey"),
                       (transform, "transform"),
                       (semantic_role, "semanticRole"))
PORTEMON_RESULT_FIELDS(producer::FieldCellCalibration,
                       (model_extent_tiles_x, "modelExtentTilesX"),
                       (model_extent_tiles_z, "modelExtentTilesZ"),
                       (pos_scale, "posScale"))
PORTEMON_RESULT_FIELDS(producer::FieldCellCollisionReference,
                       (width, "width"),
                       (height, "height"),
                       (file, "file"))
PORTEMON_RESULT_FIELDS(producer::FieldCellColor,
                       (r, "r"),
                       (g, "g"),
                       (b, "b"),
                       (a, "a"))
PORTEMON_RESULT_FIELDS(producer::FieldCellFlip, (x, "x"), (y, "y"))
PORTEMON_RESULT_FIELDS(producer::FieldCellGeometryReference, (file, "file"), (draw_index, "drawIndex"))
PORTEMON_RESULT_FIELDS(producer::FieldCellMaterial,
                       (id, "id"),
                       (name, "name"),
                       (texture, "texture"),
                       (wrap, "wrap"),
                       (flip, "flip"),
                       (diffuse, "diffuse"),
                       (colors, "colors"),
                       (texture_format, "textureFormat"),
                       (alpha_usage, "alphaUsage"),
                       (tex_width, "texWidth"),
                       (tex_height, "texHeight"),
                       (tex_mtx_mode, "texMtxMode"),
                       (srt, "srt"),
                       (texture_swap, "textureSwap"))
PORTEMON_RESULT_FIELDS(producer::FieldCellOrigin,
                       (x, "x"),
                       (y, "y"),
                       (z, "z"))
PORTEMON_RESULT_FIELDS(producer::FieldCellResult,
                       (schema, "schema"),
                       (matrix_member_id, "matrixMemberId"),
                       (index, "index"),
                       (x, "x"),
                       (z, "z"),
                       (map_header_id, "mapHeaderId"),
                       (headerless, "headerless"),
                       (origin, "origin"),
                       (altitude, "altitude"),
                       (land_data_member_id, "landDataMemberId"),
                       (area_data_member_id, "areaDataMemberId"),
                       (batches, "batches"),
                       (materials, "materials"),
                       (collision, "collision"),
                       (terrain, "terrain"),
                       (building_instances, "buildingInstances"),
                       (terrain_animations, "terrainAnimations"),
                       (calibration, "calibration"),
                       (model_key_of, "modelKeyOf"))
PORTEMON_RESULT_FIELDS(producer::FieldCellSrt,
                       (trans_s, "transS"),
                       (trans_t, "transT"),
                       (scale_s, "scaleS"),
                       (scale_t, "scaleT"),
                       (rot, "rot"),
                       (scale_one, "scaleOne"),
                       (trans_one, "transOne"),
                       (rot_one, "rotOne"))
PORTEMON_RESULT_FIELDS(producer::FieldCellSrtRotation, (sin, "sin"), (cos, "cos"))
PORTEMON_RESULT_FIELDS(producer::FieldCellTerrainAnimations, (texture_srt, "textureSrt"))
PORTEMON_RESULT_FIELDS(producer::FieldCellTerrainReference, (schema, "schema"), (file, "file"))
PORTEMON_RESULT_FIELDS(producer::FieldCellTextureReference,
                       (file, "file"),
                       (texture_name, "textureName"),
                       (palette_name, "paletteName"))
PORTEMON_RESULT_FIELDS(producer::FieldCellTextureSrtClip,
                       (id, "id"),
                       (name, "name"),
                       (category, "category"),
                       (kind, "kind"),
                       (frame_count, "frameCount"),
                       (tracks, "tracks"),
                       (semantic_names, "semanticNames"),
                       (targets, "targets"))
PORTEMON_RESULT_FIELDS(producer::FieldCellTextureSwap, (name, "name"), (steps, "steps"))
PORTEMON_RESULT_FIELDS(producer::FieldCellTextureSwapStep, (texture, "texture"), (duration_ticks, "durationTicks"))
PORTEMON_RESULT_FIELDS(producer::FieldCellWrap, (x, "x"), (y, "y"))
PORTEMON_RESULT_FIELDS(producer::FieldFontCharmapResult, (text, "text"), (code, "code"))
PORTEMON_RESULT_FIELDS(producer::FieldFontGlyphResult,
                       (code, "code"),
                       (x, "x"),
                       (y, "y"),
                       (width, "width"),
                       (height, "height"),
                       (advance, "advance"))
PORTEMON_RESULT_FIELDS(producer::FieldFontPaletteResult,
                       (r, "r"),
                       (g, "g"),
                       (b, "b"))
PORTEMON_RESULT_FIELDS(producer::FieldFontResult,
                       (font_id, "fontId"),
                       (member_id, "memberId"),
                       (sha1, "sha1"),
                       (focus_indicator_member_sha1, "focusIndicatorMemberSha1"),
                       (palette_member_sha1, "paletteMemberSha1"),
                       (archive_sha1, "archiveSha1"),
                       (archive_file_id, "archiveFileId"),
                       (archive_symbol, "archiveSymbol"),
                       (archive_alias, "archiveAlias"),
                       (archive_narc_id, "archiveNarcId"),
                       (archive_path, "archivePath"),
                       (line_height, "lineHeight"),
                       (glyph_count, "glyphCount"),
                       (fallback_code, "fallbackCode"),
                       (fixed_width, "fixedWidth"),
                       (fixed_height, "fixedHeight"),
                       (atlas_width, "atlasWidth"),
                       (atlas_height, "atlasHeight"),
                       (atlas_base_height, "atlasBaseHeight"),
                       (glyphs_per_row, "glyphsPerRow"),
                       (atlas_path, "atlasPath"),
                       (mask_atlas_path, "maskAtlasPath"),
                       (focus_indicators_path, "focusIndicatorsPath"),
                       (glyphs, "glyphs"),
                       (charmap, "charmap"),
                       (palette, "palette"))
PORTEMON_RESULT_FIELDS(producer::FollowerInteractionsCatalogResult, (catalog, "catalog"), (name_banks, "nameBanks"))
PORTEMON_RESULT_FIELDS(producer::FollowerModelTextureEntryResult,
                       (key, "key"),
                       (species, "species"),
                       (form, "form"),
                       (gender, "gender"),
                       (large, "large"),
                       (ow_normal, "owNormal"),
                       (ow_shiny, "owShiny"),
                       (icon_normal, "iconNormal"),
                       (icon_shiny, "iconShiny"))
PORTEMON_RESULT_FIELDS(producer::FollowerModelTextureFrameResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (origin_x, "originX"),
                       (origin_y, "originY"),
                       (duration, "duration"),
                       (empty_cell, "emptyCell"),
                       (bytes_sha1, "bytesSha1"))
PORTEMON_RESULT_FIELDS(producer::FollowerModelTextureSequenceResult,
                       (play_mode, "playMode"),
                       (loop_start_frame_idx, "loopStartFrameIdx"),
                       (frames, "frames"))
PORTEMON_RESULT_FIELDS(producer::FollowerModelTexturesResult, (entries, "entries"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationBankResult, (sequences, "sequences"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationBankSequenceResult,
                       (sequence_id, "sequenceId"),
                       (play_mode, "playMode"),
                       (loop_start_frame_idx, "loopStartFrameIdx"),
                       (frames, "frames"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationFrameResult,
                       (path, "path"),
                       (frame_id, "frameId"),
                       (width, "width"),
                       (height, "height"),
                       (origin_x, "originX"),
                       (origin_y, "originY"),
                       (duration, "duration"),
                       (empty_cell, "emptyCell"),
                       (pixels_sha1, "pixelsSha1"),
                       (bytes_sha1, "bytesSha1"),
                       (mask_path, "maskPath"),
                       (source_indices, "sourceIndices"),
                       (user_attr, "userAttr"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationMetadataFrameResult,
                       (frame_id, "frameId"),
                       (cell, "cell"),
                       (translate_x, "translateX"),
                       (translate_y, "translateY"),
                       (duration, "duration"),
                       (element, "element"),
                       (scale_x, "scaleX"),
                       (scale_y, "scaleY"),
                       (rotation, "rotation"),
                       (objects, "objects"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationMetadataObjectResult,
                       (x, "x"),
                       (y, "y"),
                       (tile, "tile"),
                       (palette, "palette"),
                       (width, "width"),
                       (height, "height"),
                       (flip_h, "flipH"),
                       (flip_v, "flipV"),
                       (affine, "affine"),
                       (disabled, "disabled"),
                       (mode, "mode"),
                       (mosaic, "mosaic"),
                       (color_256, "color256"),
                       (priority, "priority"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationMetadataResult, (sequences, "sequences"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationMetadataSequenceResult,
                       (sequence_id, "sequenceId"),
                       (play_mode, "playMode"),
                       (loop_start_frame_idx, "loopStartFrameIdx"),
                       (frames, "frames"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationResult,
                       (play_mode, "playMode"),
                       (loop_start_frame_idx, "loopStartFrameIdx"),
                       (frames, "frames"))
PORTEMON_RESULT_FIELDS(producer::G2dAnimationSourceIndexResult,
                       (first_slot, "firstSlot"),
                       (path, "path"),
                       (sha1, "sha1"))
PORTEMON_RESULT_FIELDS(producer::G2dArchiveScanMemberResult,
                       (id, "id"),
                       (kind, "kind"),
                       (compressed, "compressed"))
PORTEMON_RESULT_FIELDS(producer::G2dArchiveScanResult, (members, "members"))
PORTEMON_RESULT_FIELDS(producer::G2dCatalogResourceEntryResult,
                       (key, "key"),
                       (kind, "kind"),
                       (content_identity, "contentIdentity"),
                       (format, "format"),
                       (geometry, "geometry"),
                       (payload, "payload"))
PORTEMON_RESULT_FIELDS(producer::G2dCatalogResourcesResult, (resources, "resources"))
PORTEMON_RESULT_FIELDS(producer::G2dCellBankCellResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (origin_x, "originX"),
                       (origin_y, "originY"))
PORTEMON_RESULT_FIELDS(producer::G2dCellBankResult, (cells, "cells"))
PORTEMON_RESULT_FIELDS(producer::G2dCellResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (origin_x, "originX"),
                       (origin_y, "originY"),
                       (bytes_sha1, "bytesSha1"))
PORTEMON_RESULT_FIELDS(producer::G2dPaletteEntryResult,
                       (bank, "bank"),
                       (index, "index"),
                       (r, "r"),
                       (g, "g"),
                       (b, "b"),
                       (a, "a"))
PORTEMON_RESULT_FIELDS(producer::G2dPaletteResult, (entries, "entries"))
PORTEMON_RESULT_FIELDS(producer::G2dScreenFrameResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (origin_x, "originX"),
                       (origin_y, "originY"),
                       (source_width, "sourceWidth"),
                       (source_height, "sourceHeight"))
PORTEMON_RESULT_FIELDS(producer::G2dScreenRenderResultEntry,
                       (key, "key"),
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (source_index_path, "sourceIndexPath"),
                       (source_index_sha1, "sourceIndexSha1"),
                       (pixels_sha1, "pixelsSha1"))
PORTEMON_RESULT_FIELDS(producer::G2dScreenRendersResult, (renders, "renders"))
PORTEMON_RESULT_FIELDS(producer::G2dScreenResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (indices_path, "indicesPath"),
                       (frames, "frames"),
                       (pixels_sha1, "pixelsSha1"),
                       (bytes_sha1, "bytesSha1"),
                       (source_index_path, "sourceIndexPath"),
                       (source_index_sha1, "sourceIndexSha1"),
                       (mask_path, "maskPath"),
                       (mask_sha1, "maskSha1"))
PORTEMON_RESULT_FIELDS(producer::G2dTilesResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (source_index_path, "sourceIndexPath"),
                       (source_index_sha1, "sourceIndexSha1"),
                       (pixels_sha1, "pixelsSha1"))
PORTEMON_RESULT_FIELDS(producer::G3dModelClipHash, (member_id, "memberId"), (sha1, "sha1"))
PORTEMON_RESULT_FIELDS(producer::G3dModelDroppedClip,
                       (id, "id"),
                       (name, "name"),
                       (frame_count, "frameCount"))
PORTEMON_RESULT_FIELDS(producer::G3dModelResult,
                       (descriptor, "descriptor"),
                       (geometry_paths, "geometryPaths"),
                       (texture_paths, "texturePaths"),
                       (dropped_clips, "droppedClips"),
                       (model_sha1, "modelSha1"),
                       (model_name, "modelName"),
                       (clip_sha1s, "clipSha1s"))
PORTEMON_RESULT_FIELDS(producer::MessageEntriesResult,
                       (entries, "entries"),
                       (bank_sha1, "bankSha1"),
                       (bank_size, "bankSize"),
                       (bank_entry_count, "bankEntryCount"))
PORTEMON_RESULT_FIELDS(producer::MessageEntryResult,
                       (id, "id"),
                       (text, "text"),
                       (tokens, "tokens"),
                       (has_token_records, "hasTokenRecords"),
                       (token_records, "tokenRecords"))
PORTEMON_RESULT_FIELDS(producer::MonCatalogResult,
                       (version_id, "versionId"),
                       (language, "language"),
                       (catalog_digest, "catalogHash"),
                       (species, "species"))
PORTEMON_RESULT_FIELDS(producer::MonCatalogSpecies,
                       (key, "key"),
                       (native_id, "nativeId"),
                       (gender_ratio, "genderRatio"),
                       (form_ids, "formIds"))
PORTEMON_RESULT_FIELDS(producer::MonFootprintAtlasResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"))
PORTEMON_RESULT_FIELDS(producer::MonIconVisualResult,
                       (naix, "naix"),
                       (palette, "palette"),
                       (frame_pixels, "framePixels"))
PORTEMON_RESULT_FIELDS(producer::MonIndexedPortraitColorResult,
                       (r, "r"),
                       (g, "g"),
                       (b, "b"),
                       (a, "a"))
PORTEMON_RESULT_FIELDS(producer::MonIndexedPortraitResult,
                       (archive_id, "archiveId"),
                       (character_member_id, "characterMemberId"),
                       (palette_member_id, "paletteMemberId"),
                       (frames, "frames"),
                       (palette, "palette"))
PORTEMON_RESULT_FIELDS(producer::MonLayoutPagePlan,
                       (page_id, "pageId"),
                       (width, "width"),
                       (height, "height"),
                       (cell, "cell"),
                       (portraits, "portraits"),
                       (combos, "combos"))
PORTEMON_RESULT_FIELDS(producer::MonLayoutPagePlan::Combo,
                       (naix, "naix"),
                       (palette, "palette"),
                       (other, "archiveId"),
                       (character_member_id, "characterMemberId"),
                       (palette_member_id, "paletteMemberId"),
                       (selectors, "selectors"))
PORTEMON_RESULT_FIELDS(producer::MonLayoutResult,
                       (version_id, "versionId"),
                       (marker, "marker"),
                       (icon_manifest_digest, "iconManifestDigest"),
                       (portrait_manifest_digest, "portraitManifestDigest"),
                       (icon_page_ids, "iconPageIds"),
                       (portrait_page_ids, "portraitPageIds"),
                       (page_plans, "pagePlans"),
                       (icon_page_markers, "iconPageMarkers"),
                       (portrait_page_markers, "portraitPageMarkers"))
PORTEMON_RESULT_FIELDS(producer::MonPagePackResult,
                       (page_id, "pageId"),
                       (width, "width"),
                       (height, "height"),
                       (portraits, "portraits"),
                       (palette_count, "paletteCount"))
PORTEMON_RESULT_FIELDS(producer::MonPortraitVisualResult,
                       (archive_id, "archiveId"),
                       (character_member_id, "characterMemberId"),
                       (palette_member_id, "paletteMemberId"))
PORTEMON_RESULT_FIELDS(producer::OverlayWordsResult, (words, "words"))
PORTEMON_RESULT_FIELDS(producer::PatternModelResult,
                       (descriptor, "descriptor"),
                       (geometry_paths, "geometryPaths"),
                       (texture_paths, "texturePaths"),
                       (model_sha1, "modelSha1"),
                       (texture_pack_sha1, "texturePackSha1"),
                       (selector_pack_sha1, "selectorPackSha1"),
                       (clip_frame_count, "clipFrameCount"))
PORTEMON_RESULT_FIELDS(producer::PhonebookRecordResult,
                       (id, "id"),
                       (entry_type, "entryType"),
                       (trainer_class, "trainerClass"),
                       (trainer_id, "trainerId"),
                       (map_id, "mapId"),
                       (gift, "gift"),
                       (phone_script_if_local, "phoneScriptIfLocal"),
                       (greeting_msg_set, "greetingMsgSet"),
                       (rematch_weekday, "rematchWeekday"),
                       (rematch_time_of_day, "rematchTimeOfDay"),
                       (random_call_group, "randomCallGroup"),
                       (sort_weights, "sortWeights"))
PORTEMON_RESULT_FIELDS(producer::PhonebookResult, (records, "records"))
PORTEMON_RESULT_FIELDS(producer::PictureHeaderResult,
                       (program_id, "programId"),
                       (delay, "delay"),
                       (cry_delay, "cryDelay"),
                       (total_ticks, "totalTicks"))
PORTEMON_RESULT_FIELDS(producer::PictureProgramHashResult, (program_id, "programId"), (sha1, "sha1"))
PORTEMON_RESULT_FIELDS(producer::PictureProgramSamplesResult, (program_id, "programId"), (samples, "samples"))
PORTEMON_RESULT_FIELDS(producer::PictureScriptResult, (cry_delay, "cryDelay"), (steps, "steps"))
PORTEMON_RESULT_FIELDS(producer::PictureScriptStepResult,
                       (next, "next"),
                       (duration, "duration"),
                       (x_offset, "xOffset"),
                       (auxiliary, "auxiliary"))
PORTEMON_RESULT_FIELDS(producer::PictureTrackBlendResult,
                       (r, "r"),
                       (g, "g"),
                       (b, "b"),
                       (coefficient, "coefficient"))
PORTEMON_RESULT_FIELDS(producer::PictureTrackResultEntry,
                       (key, "key"),
                       (has_script, "hasScript"),
                       (front_script, "frontScript"),
                       (back_script, "backScript"),
                       (front_header, "frontHeader"),
                       (back_header, "backHeader"),
                       (cry_delay_ticks, "cryDelayTicks"),
                       (placement_x, "offsetX"),
                       (placement_y, "offsetY"),
                       (samples, "samples"),
                       (program_id, "programId"),
                       (terminal, "terminal"),
                       (loop_from, "loopFrom"),
                       (has_headers, "hasHeaders"),
                       (shadow_size, "shadowSize"))
PORTEMON_RESULT_FIELDS(producer::PictureTrackSampleResult,
                       (duration_ticks, "durationTicks"),
                       (frame_index, "frameIndex"),
                       (offset_x, "offsetX"),
                       (offset_y, "offsetY"),
                       (scale_x, "scaleX"),
                       (scale_y, "scaleY"),
                       (rotation_turns, "rotationTurns"),
                       (visible, "visible"),
                       (has_blend, "hasBlend"),
                       (blend, "blend"))
PORTEMON_RESULT_FIELDS(producer::PictureTracksResult,
                       (tracks, "tracks"),
                       (programs_used, "programsUsed"),
                       (metadata_sha1, "metadataSha1"),
                       (program_sha1s, "programSha1s"),
                       (header_programs, "headerPrograms"))
PORTEMON_RESULT_FIELDS(producer::PokedexBackYOffsetResult,
                       (key, "key"),
                       (form, "form"),
                       (female, "female"),
                       (offset, "offset"))
PORTEMON_RESULT_FIELDS(producer::PokedexRegionBoundsResult,
                       (region, "region"),
                       (x, "x"),
                       (y, "y"),
                       (width, "width"),
                       (height, "height"))
PORTEMON_RESULT_FIELDS(producer::PokedexResult,
                       (native_language, "nativeLanguage"),
                       (species_order, "speciesOrder"),
                       (region_bounds, "regionBounds"),
                       (back_y_offset, "backYOffset"),
                       (text_bindings, "textBindings"))
PORTEMON_RESULT_FIELDS(producer::PokemonCareCatalogResult, (catalog, "catalog"))
PORTEMON_RESULT_FIELDS(producer::RasterComposeResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"))
PORTEMON_RESULT_FIELDS(producer::RasterHighlightFrameResult,
                       (path, "path"),
                       (position, "position"),
                       (level, "level"),
                       (width, "width"),
                       (height, "height"))
PORTEMON_RESULT_FIELDS(producer::RasterHighlightSetResult,
                       (x, "x"),
                       (y, "y"),
                       (width, "width"),
                       (height, "height"),
                       (frames, "frames"))
PORTEMON_RESULT_FIELDS(producer::RasterHitMaskResult,
                       (x, "x"),
                       (y, "y"),
                       (width, "width"),
                       (height, "height"),
                       (rows, "rows"))
PORTEMON_RESULT_FIELDS(producer::RasterImageSize, (width, "width"), (height, "height"))
PORTEMON_RESULT_FIELDS(producer::RasterIndexedHighlightsResult, (highlights, "highlights"), (hit_masks, "hitMasks"))
PORTEMON_RESULT_FIELDS(producer::RasterMetricsResult,
                       (image_sizes, "imageSizes"),
                       (opaque_bounds, "opaqueBounds"),
                       (bottom_edge_colors, "bottomEdgeColors"))
PORTEMON_RESULT_FIELDS(producer::RasterPackFrameResult,
                       (x, "x"),
                       (y, "y"),
                       (width, "width"),
                       (height, "height"))
PORTEMON_RESULT_FIELDS(producer::RasterPackResult,
                       (path, "path"),
                       (width, "width"),
                       (height, "height"),
                       (frames, "frames"))
PORTEMON_RESULT_FIELDS(producer::ResdatAbsolutePaletteResult,
                       (object_id, "objectId"),
                       (narc_id, "narcId"),
                       (file_id, "fileId"),
                       (local_bank, "localBank"),
                       (decoded_sha1, "decodedSha1"))
PORTEMON_RESULT_FIELDS(producer::ResdatFrameResult,
                       (path, "path"),
                       (sequence_id, "sequenceId"),
                       (frame_id, "frameId"),
                       (cell, "cell"),
                       (duration, "duration"),
                       (element, "element"),
                       (scale_x, "scaleX"),
                       (scale_y, "scaleY"),
                       (rotation, "rotation"),
                       (translate_x, "translateX"),
                       (translate_y, "translateY"),
                       (width, "width"),
                       (height, "height"),
                       (origin_x, "originX"),
                       (origin_y, "originY"))
PORTEMON_RESULT_FIELDS(producer::ResdatFramesResult,
                       (character, "character"),
                       (palette, "palette"),
                       (cell, "cell"),
                       (animation, "animation"),
                       (sequences, "sequences"),
                       (first_frame_path, "firstFramePath"),
                       (lists, "lists"),
                       (header_sets, "headerSets"),
                       (absolute_palette, "absolutePalette"))
PORTEMON_RESULT_FIELDS(producer::ResdatHeaderSetProjection,
                       (character_id, "characterId"),
                       (palette_id, "paletteId"),
                       (cell_id, "cellId"),
                       (animation_id, "animationId"))
PORTEMON_RESULT_FIELDS(producer::ResdatRecordProjection,
                       (object_id, "objectId"),
                       (narc_id, "narcId"),
                       (file_id, "fileId"),
                       (compressed, "compressed"),
                       (vram, "vram"),
                       (bank_count, "bankCount"))
PORTEMON_RESULT_FIELDS(producer::ResdatResourceRecordResult,
                       (narc_id, "narcId"),
                       (file_id, "fileId"),
                       (compressed, "compressed"),
                       (sha1, "sha1"),
                       (object_id, "objectId"),
                       (vram, "vram"),
                       (bank_count, "bankCount"),
                       (decoded_sha1, "decodedSha1"))
PORTEMON_RESULT_FIELDS(producer::ResdatSequenceResult,
                       (sequence_id, "sequenceId"),
                       (play_mode, "playMode"),
                       (loop_start_frame_idx, "loopStartFrameIdx"),
                       (frames, "frames"))
PORTEMON_RESULT_FIELDS(producer::ResdatValidateResult, (list_record_counts, "listRecordCounts"), (header_record_count, "headerRecordCount"))
PORTEMON_RESULT_FIELDS(producer::ScriptMemberResourceFacts,
                       (script_index, "scriptIndex"),
                       (resource_id, "resourceId"),
                       (source_offset, "sourceOffset"),
                       (instruction_count, "instructionCount"),
                       (reachable_instruction_count, "reachableInstructionCount"),
                       (audio_sequences, "audioSequences"),
                       (script_targets, "scriptTargets"),
                       (asset_needs, "assetNeeds"),
                       (unsupported, "unsupported"),
                       (opcodes, "opcodes"))
PORTEMON_RESULT_FIELDS(producer::ScriptMemberResult,
                       (member_id, "memberId"),
                       (generation_key, "generationKey"),
                       (marker, "marker"),
                       (resources, "resources"),
                       (source_offsets, "sourceOffsets"),
                       (resource_facts, "resourceFacts"),
                       (audio_sequences, "audioSequences"),
                       (script_targets, "scriptTargets"),
                       (asset_needs, "assetNeeds"),
                       (instruction_count, "instructionCount"),
                       (reachable_instruction_count, "reachableInstructionCount"),
                       (unsupported, "unsupported"))
PORTEMON_RESULT_FIELDS(producer::ScriptOpcodeCoverage,
                       (opcode, "opcode"),
                       (name, "name"),
                       (occurrences, "occurrences"),
                       (unsupported_occurrences, "unsupportedOccurrences"))
PORTEMON_RESULT_FIELDS(producer::ScriptSummaryResult,
                       (generation_key, "generationKey"),
                       (marker, "marker"),
                       (member_ids, "memberIds"))
PORTEMON_RESULT_FIELDS(producer::ScriptUnsupported,
                       (opcode, "opcode"),
                       (original_name, "originalName"),
                       (source_offset, "sourceOffset"))
PORTEMON_RESULT_FIELDS(producer::SourceAudioSequence,
                       (sequence_id, "sequenceId"),
                       (symbol, "symbol"),
                       (bank_id, "bankId"))
PORTEMON_RESULT_FIELDS(producer::SourceCellDescriptor,
                       (selector, "index"),
                       (x, "x"),
                       (z, "z"),
                       (map_header_id, "mapHeaderId"),
                       (altitude, "altitude"),
                       (land_data_member_id, "landDataMemberId"),
                       (area_data_member_id, "areaDataMemberId"),
                       (headerless, "headerless"),
                       (area_type, "areaType"))
PORTEMON_RESULT_FIELDS(producer::SourceCellMatrix,
                       (matrix_member_id, "matrixMemberId"),
                       (width, "width"),
                       (height, "height"),
                       (cells, "cells"),
                       (safari_variants, "safariVariants"))
PORTEMON_RESULT_FIELDS(producer::SourceCellSelector, (matrix_member_id, "matrixMemberId"), (index, "index"))
PORTEMON_RESULT_FIELDS(producer::SourceExcludedMap, (map_id, "mapId"), (reason, "reason"))
PORTEMON_RESULT_FIELDS(producer::SourceFactResult,
                       (role, "role"),
                       (sha1, "sha1"),
                       (size, "size"),
                       (file_id, "fileId"),
                       (member_count, "memberCount"),
                       (values, "values"))
PORTEMON_RESULT_FIELDS(producer::SourceFactsResult, (facts, "facts"))
PORTEMON_RESULT_FIELDS(producer::SourceInventory,
                       (map_ids, "mapIds"),
                       (message_bank_ids, "messageBankIds"),
                       (map_data_ids, "mapDataIds"),
                       (cells, "cells"),
                       (cell_index, "cellIndex"),
                       (map_cells, "mapCells"),
                       (script_member_ids, "scriptMemberIds"),
                       (script_members, "scriptMembers"),
                       (skipped_script_member_ids, "skippedScriptMemberIds"),
                       (script_generation_key, "scriptGenerationKey"),
                       (script_marker, "scriptMarker"),
                       (script_member_schema, "scriptMemberSchema"),
                       (audio_bank_ids, "audioBankIds"),
                       (audio_sequences, "audioSequences"),
                       (excluded_maps, "excludedMaps"))
PORTEMON_RESULT_FIELDS(producer::SourceMapCells, (map_id, "mapId"), (cells, "cells"))
PORTEMON_RESULT_FIELDS(producer::SourceScriptMember, (member_id, "memberId"), (resources, "resources"))
PORTEMON_RESULT_FIELDS(producer::SourceScriptResource, (script_index, "scriptIndex"), (resource_id, "resourceId"))
PORTEMON_RESULT_FIELDS(producer::SplParticlesResult,
                       (emitters, "emitters"),
                       (textures, "textures"),
                       (texture_paths, "texturePaths"),
                       (texture_sha1s, "textureSha1s"))

// clang-format on

} // namespace portemon::runtime::storage::snapshot_detail
