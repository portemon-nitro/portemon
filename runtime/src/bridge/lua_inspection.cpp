// Lua projection of source inspection results.
#include "runtime/src/bridge/lua_producer_detail.hpp"
#include "runtime/src/bridge/runtime_data.hpp"

#include "runtime/src/rom/source.hpp"

#include "common/runtime.h"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include <cstddef>
#include <string>
#include <utility>

namespace portemon::runtime::bridge::lua_producer_detail {

namespace {

// Pushes a fresh RuntimeData, disposing it if the push raises so
// the raw allocation cannot leak across a Lua unwind.
void push_runtime_data(lua_State* state, storage::ImmutableBuffer buffer) {
    struct Holder final {
        explicit Holder(RuntimeData* holder_value) : value(holder_value) {}
        RuntimeData* value;
        ~Holder() {
            if (value != nullptr) {
                value->release();
            }
        }
        Holder(const Holder&) = delete;
        Holder& operator=(const Holder&) = delete;
        Holder(Holder&&) = delete;
        Holder& operator=(Holder&&) = delete;
    };
    Holder holder{new RuntimeData(std::move(buffer))};
    love::luax_pushtype(state, holder.value);
    holder.value->release();
    holder.value = nullptr;
}

void push_member_summary(lua_State* state, int output, const rom::MemberInspection& result) {
    if (result.summary || result.nclr_summary || result.nscr_summary || result.ncer_summary ||
        result.nanr_summary || result.nsbtx_summary || result.nsbmd_summary ||
        result.nitro_animation_summary) {
        const int field_count = result.nscr_summary              ? 7
                                : result.nitro_animation_summary ? 4
                                : result.nsbmd_summary           ? 6
                                : result.nsbtx_summary           ? 2
                                : result.nanr_summary            ? 3
                                : result.ncer_summary            ? 2
                                : result.nclr_summary            ? 1
                                                                 : 2;
        lua_createtable(state, 0, field_count);
        if (result.summary) {
            lua_pushnumber(state, static_cast<lua_Number>(result.summary->depth));
            lua_setfield(state, -2, "depth");
            lua_pushnumber(state, static_cast<lua_Number>(result.summary->tile_count));
            lua_setfield(state, -2, "tileCount");
        } else if (result.nclr_summary) {
            lua_pushnumber(state, static_cast<lua_Number>(result.nclr_summary->color_count));
            lua_setfield(state, -2, "colorCount");
        } else if (result.nscr_summary) {
            const auto& summary = *result.nscr_summary;
            lua_pushnumber(state, static_cast<lua_Number>(summary.width));
            lua_setfield(state, -2, "width");
            lua_pushnumber(state, static_cast<lua_Number>(summary.height));
            lua_setfield(state, -2, "height");
            lua_pushnumber(state, static_cast<lua_Number>(summary.entry_count));
            lua_setfield(state, -2, "entryCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.max_referenced_tile));
            lua_setfield(state, -2, "maxReferencedTile");
            lua_pushnumber(state, static_cast<lua_Number>(summary.max_referenced_palette));
            lua_setfield(state, -2, "maxReferencedPalette");
            lua_pushnumber(state, static_cast<lua_Number>(summary.h_flip_count));
            lua_setfield(state, -2, "hFlipCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.v_flip_count));
            lua_setfield(state, -2, "vFlipCount");
        } else if (result.ncer_summary) {
            const auto& summary = *result.ncer_summary;
            lua_pushnumber(state, static_cast<lua_Number>(summary.cell_count));
            lua_setfield(state, -2, "cellCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.object_count));
            lua_setfield(state, -2, "objectCount");
        } else if (result.nanr_summary) {
            const auto& summary = *result.nanr_summary;
            lua_pushnumber(state, static_cast<lua_Number>(summary.animation_count));
            lua_setfield(state, -2, "animationCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.frame_count));
            lua_setfield(state, -2, "frameCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.total_duration));
            lua_setfield(state, -2, "totalDuration");
        } else if (result.nsbtx_summary) {
            const auto& summary = *result.nsbtx_summary;
            lua_pushnumber(state, static_cast<lua_Number>(summary.texture_count));
            lua_setfield(state, -2, "textureCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.palette_count));
            lua_setfield(state, -2, "paletteCount");
        } else if (result.nsbmd_summary) {
            const auto& summary = *result.nsbmd_summary;
            lua_pushnumber(state, static_cast<lua_Number>(summary.model_count));
            lua_setfield(state, -2, "modelCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.node_count));
            lua_setfield(state, -2, "nodeCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.material_count));
            lua_setfield(state, -2, "materialCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.shape_count));
            lua_setfield(state, -2, "shapeCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.total_vertices));
            lua_setfield(state, -2, "totalVertices");
            lua_pushnumber(state, static_cast<lua_Number>(summary.total_triangles));
            lua_setfield(state, -2, "totalTriangles");
        } else {
            const auto& summary = *result.nitro_animation_summary;
            push_string_field(state, -1, "format", summary.format);
            lua_pushnumber(state, static_cast<lua_Number>(summary.animation_count));
            lua_setfield(state, -2, "animationCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.frame_count));
            lua_setfield(state, -2, "frameCount");
            lua_pushnumber(state, static_cast<lua_Number>(summary.target_count));
            lua_setfield(state, -2, "targetCount");
        }
        lua_setfield(state, output, "summary");
    }
}

void push_ncgr_structure(lua_State* state, int output,
                         const rom::MemberDetailInspection::NcgrStructure& value) {
    lua_createtable(state, 0, 3);
    lua_pushnumber(state, static_cast<lua_Number>(value.depth));
    lua_setfield(state, -2, "depth");
    lua_pushnumber(state, static_cast<lua_Number>(value.tile_byte_count));
    lua_setfield(state, -2, "tileByteCount");
    lua_pushnumber(state, static_cast<lua_Number>(value.tile_count));
    lua_setfield(state, -2, "tileCount");
    lua_setfield(state, output, "structure");
}
void push_nclr_structure(lua_State* state, int output,
                         const rom::MemberDetailInspection::NclrStructure& value) {
    lua_createtable(state, 0, 2);
    const int structure = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(value.color_count));
    lua_setfield(state, structure, "colorCount");
    lua_createtable(state, lua_array_length(value.colors.size()), 0);
    for (std::size_t index = 0; index < value.colors.size(); ++index) {
        const auto& color = value.colors[index];
        lua_createtable(state, 0, 3);
        const int color_record = lua_gettop(state);
        lua_pushnumber(state, static_cast<lua_Number>(color[0]));
        lua_setfield(state, color_record, "r");
        lua_pushnumber(state, static_cast<lua_Number>(color[1]));
        lua_setfield(state, color_record, "g");
        lua_pushnumber(state, static_cast<lua_Number>(color[2]));
        lua_setfield(state, color_record, "b");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, structure, "colors");
    lua_setfield(state, output, "structure");
}
void push_nscr_structure(lua_State* state, int output,
                         const rom::MemberDetailInspection::NscrStructure& value) {
    lua_createtable(state, 0, 3);
    const int structure = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(value.width));
    lua_setfield(state, structure, "width");
    lua_pushnumber(state, static_cast<lua_Number>(value.height));
    lua_setfield(state, structure, "height");
    lua_createtable(state, lua_array_length(value.entries.size()), 0);
    for (std::size_t index = 0; index < value.entries.size(); ++index) {
        const auto& entry = value.entries[index];
        lua_createtable(state, 0, 4);
        const int entry_record = lua_gettop(state);
        lua_pushnumber(state, static_cast<lua_Number>(entry.tile));
        lua_setfield(state, entry_record, "tile");
        lua_pushnumber(state, static_cast<lua_Number>(entry.palette));
        lua_setfield(state, entry_record, "palette");
        lua_pushboolean(state, entry.flip_h);
        lua_setfield(state, entry_record, "flipH");
        lua_pushboolean(state, entry.flip_v);
        lua_setfield(state, entry_record, "flipV");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, structure, "entries");
    lua_setfield(state, output, "structure");
}
void push_ncer_structure(lua_State* state, int output,
                         const rom::MemberDetailInspection::NcerStructure& value) {
    lua_createtable(state, 0, 2);
    const int structure = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(value.cell_count));
    lua_setfield(state, structure, "cellCount");
    lua_createtable(state, lua_array_length(value.cells.size()), 0);
    for (std::size_t cell_index = 0; cell_index < value.cells.size(); ++cell_index) {
        const auto& cell = value.cells[cell_index];
        lua_createtable(state, 0, 2);
        const int cell_record = lua_gettop(state);
        lua_pushnumber(state, static_cast<lua_Number>(cell.objects.size()));
        lua_setfield(state, cell_record, "objectCount");
        lua_createtable(state, lua_array_length(cell.objects.size()), 0);
        for (std::size_t object_index = 0; object_index < cell.objects.size(); ++object_index) {
            const auto& object = cell.objects[object_index];
            lua_createtable(state, 0, 10);
            const int object_record = lua_gettop(state);
            lua_pushnumber(state, static_cast<lua_Number>(object.x));
            lua_setfield(state, object_record, "x");
            lua_pushnumber(state, static_cast<lua_Number>(object.y));
            lua_setfield(state, object_record, "y");
            lua_pushnumber(state, static_cast<lua_Number>(object.tile));
            lua_setfield(state, object_record, "tile");
            lua_pushnumber(state, static_cast<lua_Number>(object.palette));
            lua_setfield(state, object_record, "palette");
            lua_pushnumber(state, static_cast<lua_Number>(object.shape));
            lua_setfield(state, object_record, "shape");
            lua_pushnumber(state, static_cast<lua_Number>(object.size));
            lua_setfield(state, object_record, "size");
            lua_pushnumber(state, static_cast<lua_Number>(object.width));
            lua_setfield(state, object_record, "width");
            lua_pushnumber(state, static_cast<lua_Number>(object.height));
            lua_setfield(state, object_record, "height");
            lua_pushboolean(state, object.flip_h);
            lua_setfield(state, object_record, "flipH");
            lua_pushboolean(state, object.flip_v);
            lua_setfield(state, object_record, "flipV");
            lua_rawseti(state, -2, lua_array_index(object_index));
        }
        lua_setfield(state, cell_record, "objects");
        lua_rawseti(state, -2, lua_array_index(cell_index));
    }
    lua_setfield(state, structure, "cells");
    lua_setfield(state, output, "structure");
}
void push_nanr_structure(lua_State* state, int output,
                         const rom::MemberDetailInspection::NanrStructure& value) {
    lua_createtable(state, 0, 2);
    const int structure = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(value.animation_count));
    lua_setfield(state, structure, "animationCount");
    lua_createtable(state, lua_array_length(value.animations.size()), 0);
    for (std::size_t animation_index = 0; animation_index < value.animations.size();
         ++animation_index) {
        const auto& animation = value.animations[animation_index];
        lua_createtable(state, 0, 5);
        const int animation_record = lua_gettop(state);
        lua_pushnumber(state, static_cast<lua_Number>(animation.frames.size()));
        lua_setfield(state, animation_record, "frameCount");
        lua_createtable(state, lua_array_length(animation.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < animation.frames.size(); ++frame_index) {
            const auto& frame = animation.frames[frame_index];
            lua_createtable(state, 0, 8);
            const int frame_record = lua_gettop(state);
            lua_pushnumber(state, static_cast<lua_Number>(frame.cell));
            lua_setfield(state, frame_record, "cell");
            lua_pushnumber(state, static_cast<lua_Number>(frame.duration));
            lua_setfield(state, frame_record, "duration");
            push_string_field(state, frame_record, "element", frame.element);
            lua_pushnumber(state, static_cast<lua_Number>(frame.translate_x));
            lua_setfield(state, frame_record, "translateX");
            lua_pushnumber(state, static_cast<lua_Number>(frame.translate_y));
            lua_setfield(state, frame_record, "translateY");
            lua_pushnumber(state, static_cast<lua_Number>(frame.scale_x));
            lua_setfield(state, frame_record, "scaleX");
            lua_pushnumber(state, static_cast<lua_Number>(frame.scale_y));
            lua_setfield(state, frame_record, "scaleY");
            lua_pushnumber(state, static_cast<lua_Number>(frame.rotation));
            lua_setfield(state, frame_record, "rotation");
            lua_rawseti(state, -2, lua_array_index(frame_index));
        }
        lua_setfield(state, animation_record, "frames");
        lua_pushnumber(state, static_cast<lua_Number>(animation.loop_start_frame_index));
        lua_setfield(state, animation_record, "loopStartFrameIdx");
        push_string_field(state, animation_record, "playMode", animation.play_mode);
        lua_pushnumber(state, static_cast<lua_Number>(animation.total_duration));
        lua_setfield(state, animation_record, "totalDuration");
        lua_rawseti(state, -2, lua_array_index(animation_index));
    }
    lua_setfield(state, structure, "animations");
    lua_setfield(state, output, "structure");
}
void push_nsbtx_structure(lua_State* state, int output,
                          const rom::MemberDetailInspection::NsbtxStructure& value) {
    lua_createtable(state, 0, 4);
    const int structure = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(value.texture_count));
    lua_setfield(state, structure, "textureCount");
    lua_createtable(state, lua_array_length(value.textures.size()), 0);
    for (std::size_t index = 0; index < value.textures.size(); ++index) {
        const auto& texture = value.textures[index];
        lua_createtable(state, 0, 11);
        const int record = lua_gettop(state);
        lua_pushboolean(state, texture.color0_transparent);
        lua_setfield(state, record, "color0Transparent");
        lua_pushnumber(state, static_cast<lua_Number>(texture.coordinate_transform_mode));
        lua_setfield(state, record, "coordinateTransformMode");
        lua_pushnumber(state, static_cast<lua_Number>(texture.data_size));
        lua_setfield(state, record, "dataSize");
        lua_pushboolean(state, texture.flip_x);
        lua_setfield(state, record, "flipX");
        lua_pushboolean(state, texture.flip_y);
        lua_setfield(state, record, "flipY");
        lua_pushnumber(state, static_cast<lua_Number>(texture.format));
        lua_setfield(state, record, "format");
        lua_pushnumber(state, static_cast<lua_Number>(texture.height));
        lua_setfield(state, record, "height");
        push_string_field(state, record, "name", texture.name);
        lua_pushboolean(state, texture.repeat_x);
        lua_setfield(state, record, "repeatX");
        lua_pushboolean(state, texture.repeat_y);
        lua_setfield(state, record, "repeatY");
        lua_pushnumber(state, static_cast<lua_Number>(texture.width));
        lua_setfield(state, record, "width");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, structure, "textures");
    lua_pushnumber(state, static_cast<lua_Number>(value.palette_count));
    lua_setfield(state, structure, "paletteCount");
    lua_createtable(state, lua_array_length(value.palettes.size()), 0);
    for (std::size_t index = 0; index < value.palettes.size(); ++index) {
        lua_createtable(state, 0, 1);
        push_string_field(state, -1, "name", value.palettes[index].name);
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, structure, "palettes");
    lua_setfield(state, output, "structure");
}
void push_nsbmd_structure(lua_State* state, int output,
                          const rom::MemberDetailInspection::NsbmdStructure& value) {
    const auto push_bounds = [state](int output, std::string_view field,
                                     const rom::MemberDetailInspection::NsbmdBounds& bounds) {
        lua_createtable(state, 0, 2);
        const int record = lua_gettop(state);
        lua_createtable(state, 3, 0);
        for (std::size_t axis = 0; axis < 3; ++axis) {
            lua_pushnumber(state, static_cast<lua_Number>(bounds.min[axis]));
            lua_rawseti(state, -2, lua_array_index(axis));
        }
        lua_setfield(state, record, "min");
        lua_createtable(state, 3, 0);
        for (std::size_t axis = 0; axis < 3; ++axis) {
            lua_pushnumber(state, static_cast<lua_Number>(bounds.max[axis]));
            lua_rawseti(state, -2, lua_array_index(axis));
        }
        lua_setfield(state, record, "max");
        lua_setfield(state, output, std::string(field).c_str());
    };
    const auto push_associations = [state](const auto& associations) {
        lua_createtable(state, lua_array_length(associations.size()), 0);
        for (std::size_t index = 0; index < associations.size(); ++index) {
            const auto& association = associations[index];
            lua_createtable(state, 0, 2);
            const int record = lua_gettop(state);
            push_string_field(state, record, "name", association.name);
            lua_createtable(state, lua_array_length(association.materials.size()), 0);
            for (std::size_t material_index = 0; material_index < association.materials.size();
                 ++material_index) {
                lua_pushnumber(state,
                               static_cast<lua_Number>(association.materials[material_index]));
                lua_rawseti(state, -2, lua_array_index(material_index));
            }
            lua_setfield(state, record, "materials");
            lua_rawseti(state, -2, lua_array_index(index));
        }
    };
    lua_createtable(state, 0, 2);
    const int structure = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(value.model_count));
    lua_setfield(state, structure, "modelCount");
    lua_createtable(state, lua_array_length(value.models.size()), 0);
    for (std::size_t model_index = 0; model_index < value.models.size(); ++model_index) {
        const auto& model = value.models[model_index];
        lua_createtable(state, 0, 8);
        const int model_record = lua_gettop(state);
        if (model.bounds)
            push_bounds(model_record, "bounds", *model.bounds);
        lua_pushnumber(state, static_cast<lua_Number>(model.index));
        lua_setfield(state, model_record, "index");
        push_string_field(state, model_record, "name", model.name);
        lua_createtable(state, lua_array_length(model.node_names.size()), 0);
        for (std::size_t index = 0; index < model.node_names.size(); ++index) {
            lua_pushlstring(state, model.node_names[index].data(), model.node_names[index].size());
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, model_record, "nodeNames");
        lua_createtable(state, lua_array_length(model.materials.size()), 0);
        for (std::size_t index = 0; index < model.materials.size(); ++index) {
            const auto& material = model.materials[index];
            lua_createtable(state, 0, 3);
            const int record = lua_gettop(state);
            push_string_field(state, record, "name", material.name);
            if (material.texture_name)
                push_string_field(state, record, "textureName", *material.texture_name);
            if (material.palette_name)
                push_string_field(state, record, "paletteName", *material.palette_name);
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, model_record, "materials");
        lua_createtable(state, lua_array_length(model.shapes.size()), 0);
        for (std::size_t index = 0; index < model.shapes.size(); ++index) {
            const auto& shape = model.shapes[index];
            lua_createtable(state, 0, shape.bounds ? 5 : 4);
            const int record = lua_gettop(state);
            if (shape.bounds)
                push_bounds(record, "bounds", *shape.bounds);
            lua_pushnumber(state, static_cast<lua_Number>(shape.index));
            lua_setfield(state, record, "index");
            push_string_field(state, record, "name", shape.name);
            lua_pushnumber(state, static_cast<lua_Number>(shape.triangle_count));
            lua_setfield(state, record, "triangleCount");
            lua_pushnumber(state, static_cast<lua_Number>(shape.vertex_count));
            lua_setfield(state, record, "vertexCount");
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, model_record, "shapes");
        push_associations(model.texture_associations);
        lua_setfield(state, model_record, "textureAssociations");
        push_associations(model.palette_associations);
        lua_setfield(state, model_record, "paletteAssociations");
        lua_rawseti(state, -2, lua_array_index(model_index));
    }
    lua_setfield(state, structure, "models");
    lua_setfield(state, output, "structure");
}
void push_nitro_animation_structure(
    lua_State* state, int output,
    const rom::MemberDetailInspection::NitroAnimationStructure& value) {
    lua_createtable(state, 0, 3);
    const int structure = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(value.animation_count));
    lua_setfield(state, structure, "animationCount");
    lua_createtable(state, lua_array_length(value.animations.size()), 0);
    for (std::size_t index = 0; index < value.animations.size(); ++index) {
        const auto& animation = value.animations[index];
        lua_createtable(state, 0, 3);
        const int record = lua_gettop(state);
        lua_pushnumber(state, static_cast<lua_Number>(animation.frame_count));
        lua_setfield(state, record, "frameCount");
        push_string_field(state, record, "name", animation.name);
        lua_pushnumber(state, static_cast<lua_Number>(animation.target_count));
        lua_setfield(state, record, "targetCount");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, structure, "animations");
    push_string_field(state, structure, "format", value.format);
    lua_setfield(state, output, "structure");
}

void push_file_inspection(lua_State* state, const rom::FileInspection& result) {
    lua_createtable(state, 0, 5);
    const int output = lua_gettop(state);
    push_runtime_data(state, result.bytes);
    lua_setfield(state, output, "bytes");
    lua_pushnumber(state, static_cast<lua_Number>(result.file_id));
    lua_setfield(state, output, "fileId");
    push_string_field(state, output, "magic", result.magic);
    push_string_field(state, output, "sha1", result.sha1);
    lua_pushnumber(state, static_cast<lua_Number>(result.bytes->size()));
    lua_setfield(state, output, "size");
}

void push_narc_inspection(lua_State* state, const rom::NarcInspection& result) {
    lua_createtable(state, 0, 3);
    const int output = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(result.file_id));
    lua_setfield(state, output, "fileId");
    lua_pushnumber(state, static_cast<lua_Number>(result.members.size()));
    lua_setfield(state, output, "memberCount");
    lua_createtable(state, lua_array_length(result.members.size()), 0);
    for (std::size_t index = 0; index < result.members.size(); ++index) {
        const auto& member = result.members[index];
        lua_createtable(state, 0, 3);
        const int record = lua_gettop(state);
        lua_pushnumber(state, static_cast<lua_Number>(member.member_id));
        lua_setfield(state, record, "memberId");
        lua_pushnumber(state, static_cast<lua_Number>(member.offset));
        lua_setfield(state, record, "offset");
        lua_pushnumber(state, static_cast<lua_Number>(member.size));
        lua_setfield(state, record, "size");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, output, "members");
}

void push_member_inspection(lua_State* state, const rom::MemberInspection& result) {
    lua_createtable(state, 0, 12);
    const int output = lua_gettop(state);
    lua_pushnumber(state, static_cast<lua_Number>(result.file_id));
    lua_setfield(state, output, "fileId");
    lua_pushnumber(state, static_cast<lua_Number>(result.member_id));
    lua_setfield(state, output, "memberId");
    lua_pushnumber(state, static_cast<lua_Number>(result.raw_size));
    lua_setfield(state, output, "rawSize");
    push_string_field(state, output, "rawSha1", result.raw_sha1);
    push_string_field(state, output, "compression", result.compression);
    if (result.compression_candidate)
        push_string_field(state, output, "compressionCandidate", *result.compression_candidate);
    if (result.decoded_size) {
        lua_pushnumber(state, static_cast<lua_Number>(*result.decoded_size));
        lua_setfield(state, output, "decodedSize");
    }
    if (result.decoded_sha1)
        push_string_field(state, output, "decodedSha1", *result.decoded_sha1);
    push_string_field(state, output, "kind", result.kind);
    push_string_field(state, output, "status", result.status);
    if (result.error)
        push_string_field(state, output, "error", *result.error);
    push_member_summary(state, output, result);
}

void push_member_detail_inspection(lua_State* state, const rom::MemberDetailInspection& result) {
    lua_createtable(state, 0, 16);
    const int output = lua_gettop(state);
    push_string_field(state, output, "compression", result.compression);
    if (result.compression_candidate)
        push_string_field(state, output, "compressionCandidate", *result.compression_candidate);
    lua_pushnumber(state, static_cast<lua_Number>(result.file_id));
    lua_setfield(state, output, "fileId");
    push_string_field(state, output, "kind", result.kind);
    lua_pushnumber(state, static_cast<lua_Number>(result.member_id));
    lua_setfield(state, output, "memberId");
    push_string_field(state, output, "narcPath", result.narc_path);
    if (result.decoded_sha1)
        push_string_field(state, output, "decodedSha1", *result.decoded_sha1);
    if (result.decoded_size) {
        lua_pushnumber(state, static_cast<lua_Number>(*result.decoded_size));
        lua_setfield(state, output, "decodedSize");
    }
    push_runtime_data(state, result.payload);
    lua_setfield(state, output, "payload");
    push_string_field(state, output, "payloadBasis", result.payload_basis);
    push_string_field(state, output, "payloadSha1", result.payload_sha1);
    lua_pushnumber(state, static_cast<lua_Number>(result.payload->size()));
    lua_setfield(state, output, "payloadSize");
    push_string_field(state, output, "rawSha1", result.raw_sha1);
    lua_pushnumber(state, static_cast<lua_Number>(result.raw_size));
    lua_setfield(state, output, "rawSize");
    push_string_field(state, output, "status", result.status);
    if (result.structure)
        push_ncgr_structure(state, output, *result.structure);
    else if (result.nclr_structure)
        push_nclr_structure(state, output, *result.nclr_structure);
    else if (result.nscr_structure)
        push_nscr_structure(state, output, *result.nscr_structure);
    else if (result.ncer_structure)
        push_ncer_structure(state, output, *result.ncer_structure);
    else if (result.nanr_structure)
        push_nanr_structure(state, output, *result.nanr_structure);
    else if (result.nsbtx_structure)
        push_nsbtx_structure(state, output, *result.nsbtx_structure);
    else if (result.nsbmd_structure)
        push_nsbmd_structure(state, output, *result.nsbmd_structure);
    else if (result.nitro_animation_structure)
        push_nitro_animation_structure(state, output, *result.nitro_animation_structure);
}

void push_cartridge_inspection(lua_State* state, const rom::CartridgeInspection& result) {
    lua_createtable(state, 0, 5);
    const int output = lua_gettop(state);
    const auto& header = result.header;
    lua_createtable(state, 0, 18);
    const int header_table = lua_gettop(state);
    push_string_field(state, header_table, "title", header.title);
    push_string_field(state, header_table, "gameCode", header.game_code);
    push_string_field(state, header_table, "makerCode", header.maker_code);
    lua_pushnumber(state, static_cast<lua_Number>(header.unit_code));
    lua_setfield(state, header_table, "unitCode");
    lua_pushnumber(state, static_cast<lua_Number>(header.device_capacity));
    lua_setfield(state, header_table, "deviceCapacity");
    lua_pushnumber(state, static_cast<lua_Number>(header.rom_version));
    lua_setfield(state, header_table, "romVersion");
    lua_pushnumber(state, static_cast<lua_Number>(header.flags));
    lua_setfield(state, header_table, "flags");
    const auto push_header_image = [state](int parent, const char* name,
                                           const rom::CartridgeImage& image) {
        lua_createtable(state, 0, 4);
        lua_pushnumber(state, static_cast<lua_Number>(image.offset));
        lua_setfield(state, -2, "offset");
        lua_pushnumber(state, static_cast<lua_Number>(image.entry_address));
        lua_setfield(state, -2, "entryAddress");
        lua_pushnumber(state, static_cast<lua_Number>(image.ram_address));
        lua_setfield(state, -2, "ramAddress");
        lua_pushnumber(state, static_cast<lua_Number>(image.size));
        lua_setfield(state, -2, "size");
        lua_setfield(state, parent, name);
    };
    push_header_image(header_table, "arm9", header.arm9);
    push_header_image(header_table, "arm7", header.arm7);
    const auto push_header_region = [state](int parent, const char* name,
                                            const rom::CartridgeRegion& region) {
        lua_createtable(state, 0, 2);
        lua_pushnumber(state, static_cast<lua_Number>(region.offset));
        lua_setfield(state, -2, "offset");
        lua_pushnumber(state, static_cast<lua_Number>(region.size));
        lua_setfield(state, -2, "size");
        lua_setfield(state, parent, name);
    };
    push_header_region(header_table, "fnt", header.fnt);
    push_header_region(header_table, "fat", header.fat);
    push_header_region(header_table, "arm9Overlays", header.arm9_overlays);
    push_header_region(header_table, "arm7Overlays", header.arm7_overlays);
    lua_pushnumber(state, static_cast<lua_Number>(header.banner_offset));
    lua_setfield(state, header_table, "bannerOffset");
    lua_pushnumber(state, static_cast<lua_Number>(header.used_rom_size));
    lua_setfield(state, header_table, "usedRomSize");
    lua_pushnumber(state, static_cast<lua_Number>(header.header_size));
    lua_setfield(state, header_table, "headerSize");
    lua_setfield(state, output, "header");

    lua_createtable(state, lua_array_length(result.files.size()), 0);
    for (std::size_t index = 0; index < result.files.size(); ++index) {
        const auto& file = result.files[index];
        lua_createtable(state, 0, file.overlay_id ? 6 : 5);
        const int record = lua_gettop(state);
        lua_pushnumber(state, static_cast<lua_Number>(file.file_id));
        lua_setfield(state, record, "fileId");
        push_string_field(state, record, "path", file.path);
        lua_pushnumber(state, static_cast<lua_Number>(file.offset));
        lua_setfield(state, record, "offset");
        lua_pushnumber(state, static_cast<lua_Number>(file.size));
        lua_setfield(state, record, "size");
        push_string_field(state, record, "kind", file.kind);
        if (file.overlay_id) {
            lua_pushnumber(state, static_cast<lua_Number>(*file.overlay_id));
            lua_setfield(state, record, "overlayId");
        }
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, output, "files");

    const auto push_overlays = [state, output](const char* name,
                                               const std::vector<rom::CartridgeOverlay>& rows) {
        lua_createtable(state, lua_array_length(rows.size()), 0);
        for (std::size_t index = 0; index < rows.size(); ++index) {
            const auto& row = rows[index];
            lua_createtable(state, 0, 8);
            const int record = lua_gettop(state);
            lua_pushnumber(state, static_cast<lua_Number>(row.overlay_id));
            lua_setfield(state, record, "overlayId");
            lua_pushnumber(state, static_cast<lua_Number>(row.file_id));
            lua_setfield(state, record, "fileId");
            lua_pushnumber(state, static_cast<lua_Number>(row.ram_address));
            lua_setfield(state, record, "ramAddress");
            lua_pushnumber(state, static_cast<lua_Number>(row.ram_size));
            lua_setfield(state, record, "ramSize");
            lua_pushnumber(state, static_cast<lua_Number>(row.bss_size));
            lua_setfield(state, record, "bssSize");
            lua_pushnumber(state, static_cast<lua_Number>(row.static_init_start));
            lua_setfield(state, record, "staticInitStart");
            lua_pushnumber(state, static_cast<lua_Number>(row.static_init_end));
            lua_setfield(state, record, "staticInitEnd");
            lua_pushnumber(state, static_cast<lua_Number>(row.flags));
            lua_setfield(state, record, "flags");
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, output, name);
    };
    push_overlays("arm9Overlays", result.arm9_overlays);
    push_overlays("arm7Overlays", result.arm7_overlays);
    const auto& version = result.version_info;
    lua_createtable(state, 0, 6);
    push_string_field(state, -1, "id", version.id);
    push_string_field(state, -1, "label", version.label);
    push_string_field(state, -1, "displayName", version.display_name);
    push_string_field(state, -1, "sha1", version.sha1);
    push_string_field(state, -1, "gameCode", version.game_code);
    lua_pushnumber(state, static_cast<lua_Number>(version.expected_size));
    lua_setfield(state, -2, "expectedSize");
    lua_setfield(state, output, "versionInfo");
}

void push_overlay_inspection(lua_State* state, const rom::OverlayInspection& result) {
    lua_createtable(state, 0, 10);
    const int output = lua_gettop(state);
    push_runtime_data(state, result.bytes);
    lua_setfield(state, output, "bytes");
    push_string_field(state, output, "decodedSha1", result.decoded_sha1);
    lua_pushnumber(state, static_cast<lua_Number>(result.decoded_size));
    lua_setfield(state, output, "decodedSize");
    push_string_field(state, output, "id",
                      result.cpu + "-overlay:" + std::to_string(result.overlay_id));
    push_string_field(state, output, "kind", result.cpu + "-overlay");
    push_string_field(state, output, "normalization", result.normalization);
    lua_pushnumber(state, static_cast<lua_Number>(result.ram_address));
    lua_setfield(state, output, "ramAddress");
    push_string_field(state, output, "rawSha1", result.raw_sha1);
    lua_pushnumber(state, static_cast<lua_Number>(result.raw_size));
    lua_setfield(state, output, "rawSize");
    lua_createtable(state, 0, 12);
    lua_pushnumber(state, static_cast<lua_Number>(result.record.bss_size));
    lua_setfield(state, -2, "bssSize");
    lua_pushboolean(state, result.record.compressed ? 1 : 0);
    lua_setfield(state, -2, "isCompressed");
    lua_pushnumber(state, static_cast<lua_Number>(result.record.compressed_size));
    lua_setfield(state, -2, "compressedSize");
    push_string_field(state, -1, "cpu", result.cpu);
    lua_pushnumber(state, static_cast<lua_Number>(result.record.file_id));
    lua_setfield(state, -2, "fileId");
    lua_pushnumber(state, static_cast<lua_Number>(result.record.flags));
    lua_setfield(state, -2, "flags");
    lua_pushnumber(state, static_cast<lua_Number>(result.overlay_id));
    lua_setfield(state, -2, "overlayId");
    lua_pushnumber(state, static_cast<lua_Number>(result.record.ram_address));
    lua_setfield(state, -2, "ramAddress");
    lua_pushnumber(state, static_cast<lua_Number>(result.record.ram_size));
    lua_setfield(state, -2, "ramSize");
    lua_pushnumber(state, static_cast<lua_Number>(result.record.static_init_end));
    lua_setfield(state, -2, "staticInitEnd");
    lua_pushnumber(state, static_cast<lua_Number>(result.record.static_init_start));
    lua_setfield(state, -2, "staticInitStart");
    lua_setfield(state, output, "source");
}

void push_arm9_inspection(lua_State* state, const rom::Arm9Inspection& result) {
    lua_createtable(state, 0, 10);
    const int output = lua_gettop(state);
    push_runtime_data(state, result.bytes);
    lua_setfield(state, output, "bytes");
    push_string_field(state, output, "decodedSha1", result.decoded_sha1);
    lua_pushnumber(state, static_cast<lua_Number>(result.decoded_size));
    lua_setfield(state, output, "decodedSize");
    push_string_field(state, output, "id", "arm9-main");
    push_string_field(state, output, "kind", "arm9-main");
    push_string_field(state, output, "normalization", result.normalization);
    lua_pushnumber(state, static_cast<lua_Number>(result.ram_address));
    lua_setfield(state, output, "ramAddress");
    push_string_field(state, output, "rawSha1", result.raw_sha1);
    lua_pushnumber(state, static_cast<lua_Number>(result.raw_size));
    lua_setfield(state, output, "rawSize");
    lua_createtable(state, 0, 2);
    lua_pushnumber(state, static_cast<lua_Number>(result.entry_address));
    lua_setfield(state, -2, "entryAddress");
    lua_pushnumber(state, static_cast<lua_Number>(result.source_offset));
    lua_setfield(state, -2, "offset");
    lua_setfield(state, output, "source");
}

} // namespace

int inspection_take_emit(lua_State* state, void* data) {
    const auto& inspection = *static_cast<const rom::SourceInspectionResult*>(data);
    std::visit(
        [state](const auto& result) {
            using T = std::decay_t<decltype(result)>;
            if constexpr (std::is_same_v<T, rom::FileInspection>) {
                push_file_inspection(state, result);
            } else if constexpr (std::is_same_v<T, rom::NarcInspection>) {
                push_narc_inspection(state, result);
            } else if constexpr (std::is_same_v<T, rom::MemberInspection>) {
                push_member_inspection(state, result);
            } else if constexpr (std::is_same_v<T, rom::MemberDetailInspection>) {
                push_member_detail_inspection(state, result);
            } else if constexpr (std::is_same_v<T, rom::CartridgeInspection>) {
                push_cartridge_inspection(state, result);
            } else if constexpr (std::is_same_v<T, rom::OverlayInspection>) {
                push_overlay_inspection(state, result);
            } else if constexpr (std::is_same_v<T, rom::Arm9Inspection>) {
                push_arm9_inspection(state, result);
            }
        },
        inspection.value);
    return 1;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
