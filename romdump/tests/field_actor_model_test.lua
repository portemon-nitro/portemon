-- Freezes what the shared field-actor model member must supply: one billboard
-- quad, bottom-centered in tiles, UVs over the whole actor texture, and the
-- effective polygon state the runtime draws it with. Every byte comes from the
-- synthetic NSBMD fixture; no ROM model is committed.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local NsbmdFixture = require("tests.support.NsbmdFixture")
local FieldActorModel = require("romdump.src.digest.actor.FieldActorModel")

local T = {}

local PLACEMENT = {
  sourceSize = { width = 32, height = 32 },
  pivot = { x = 0.5, y = 1.0 },
  modelOffset = { x = 0, y = 0, z = 6 },
}

local function compile(bytes, opts)
  opts = opts or {}
  opts.placement = opts.placement or PLACEMENT
  -- Format 3 (palette16) with colour-zero transparency, as the actor textures are.
  opts.textureFormat = opts.textureFormat or 3
  opts.alphaUsage = opts.alphaUsage or { hasZero = true, hasOpaque = true, hasPartial = false }
  return FieldActorModel.compile(bytes, opts)
end

local function throwsCode(code, fn)
  local err = Assert.throws(fn)
  Assert.isTrue(Errors.is(err), "expected a structured error, got " .. tostring(err))
  Assert.equal(err.code, code, "expected " .. code .. ", got " .. Errors.format(err))
  return err
end

function T.compiles_the_bottom_centered_billboard_quad()
  local result = compile(NsbmdFixture.buildBillboardQuad())
  Assert.equal(#result.vertices, 4)
  Assert.equal(#result.indices, 6)
  Assert.near(result.bounds.width, 2, 1e-6, "32 model units is two tiles wide")
  Assert.near(result.bounds.height, 2, 1e-6)
  Assert.near(result.bounds.depth, 0, 1e-6, "the actor quad is flat")

  local minY = math.huge
  for _, vertex in ipairs(result.vertices) do
    minY = math.min(minY, vertex.y)
  end
  Assert.near(minY, 0, 1e-6, "the quad rests on its own origin, which is the actor's feet")
end

function T.normalizes_uvs_and_keeps_the_source_normal_and_colour_source()
  local result = compile(NsbmdFixture.buildBillboardQuad())
  local minU, maxU = math.huge, -math.huge
  for _, vertex in ipairs(result.vertices) do
    minU, maxU = math.min(minU, vertex.u), math.max(maxU, vertex.u)
    Assert.near(vertex.nz, 1, 0.01, "the quad faces its own +Z")
    Assert.equal(vertex.colorSource, 1, "the display list issues NORMAL, so the vertex is lit")
  end
  Assert.near(minU, 0, 1e-6)
  Assert.near(maxU, 1, 1e-6, "texel UVs are normalized to one atlas frame")
end

function T.reports_the_billboard_base_transform()
  local result = compile(NsbmdFixture.buildBillboardQuad())
  Assert.equal(#result.baseTransform, 16, "a billboard draw carries its captured position matrix")
  Assert.equal(result.modelName, "m0")
end

function T.resolves_the_polygon_draw_state()
  local result = compile(NsbmdFixture.buildBillboardQuad())
  Assert.equal(result.alphaClass, "cutout", "colour-zero texels make the actor a cutout draw")
  Assert.equal(result.polygon.polygonAlpha, 31)
  Assert.equal(result.polygon.polygonMode, "modulation")
  Assert.equal(result.polygon.lightMask, 1)
  Assert.equal(result.polygon.cullMode, "back", "the actor material renders one surface")
  Assert.isTrue(result.polygon.fogEnabled)
  Assert.equal(result.polygon.polygonId, 0)
end

function T.an_opaque_texture_stays_opaque()
  local result = compile(
    NsbmdFixture.buildBillboardQuad(),
    { alphaUsage = { hasZero = false, hasOpaque = true, hasPartial = false } }
  )
  Assert.equal(result.alphaClass, "opaque")
end

function T.a3i5_with_mixed_alpha_classifies_as_cutout()
  -- Format 1 is A3I5 (raw NSBTX format). With the final-alpha-aware
  -- classifier (v4, same rules as v2), the classification depends on the texture's actual alpha
  -- distribution, not the format alone. A3I5 with binary alpha (hasZero only)
  -- is cutout, not translucent: alpha-31 texels keep the opaque fragment
  -- path so they establish depth/ID ownership.
  local result =
    compile(NsbmdFixture.buildBillboardQuad(), { textureFormat = 1, alphaUsage = { hasZero = true, hasOpaque = true } })
  Assert.equal(result.alphaClass, "cutout")
end

function T.rejects_a_non_billboard_draw()
  throwsCode("FIELD_ACTOR_MODEL_NOT_BILLBOARD", function()
    -- One static draw of the triangle shape: a model that never enters BB.
    compile(NsbmdFixture.buildTransformed())
  end)
end

function T.rejects_a_quad_that_is_not_the_expected_plane()
  throwsCode("FIELD_ACTOR_MODEL_PLACEMENT_UNEXPECTED", function()
    compile(NsbmdFixture.buildBillboardQuad({ size = 16 }))
  end)
end

function T.rejects_uvs_that_do_not_cover_the_texture()
  throwsCode("FIELD_ACTOR_MODEL_UV_UNEXPECTED", function()
    compile(NsbmdFixture.buildBillboardQuad({ uvSize = 16 }))
  end)
end

function T.rejects_a_model_that_draws_more_than_one_shape()
  throwsCode("FIELD_ACTOR_MODEL_SHAPE_UNEXPECTED", function()
    -- NsbmdFixture.build draws its shape twice, which the shared actor model never does.
    compile(NsbmdFixture.build())
  end)
end

-- The reflection member: the actor quad flipped below its origin and tilted
-- toward the camera, its texel UVs covering the authored 32x32 texture. In
-- fixture units two units are one tile.
local function mirrorQuad(opts)
  opts = opts or {}
  local uv = opts.uvSize or 32
  return NsbmdFixture.buildBillboardQuad({
    origWidth = 32,
    origHeight = 32,
    quad = opts.quad or {
      verts = { { 2, 0, 0 }, { -2, 0, 0 }, { -2, -3, 2.5 }, { 2, -3, 2.5 } },
      uvs = { { uv, uv }, { 0, uv }, { 0, 0 }, { uv, 0 } },
    },
  })
end

function T.decodes_the_reflection_member_hanging_below_its_origin()
  local reflection = FieldActorModel.decodeReflection(mirrorQuad())
  Assert.equal(#reflection.vertices, 4)
  Assert.near(reflection.bounds.width, 2, 1e-6)
  Assert.near(reflection.bounds.height, 1.5, 1e-6, "the quad hangs 1.5 tiles below the feet")
  Assert.near(reflection.bounds.depth, 1.25, 1e-6, "the quad tilts toward the camera")
  Assert.near(reflection.center[2], -0.75, 1e-6, "the model-space center sits below the origin")
  Assert.near(reflection.center[3], 0.625, 1e-6)
  for _, vertex in ipairs(reflection.vertices) do
    Assert.isTrue(vertex.u >= 0 and vertex.u <= 1 and vertex.v >= 0 and vertex.v <= 1, "UVs normalize by texture size")
    if vertex.y == 0 then
      Assert.near(vertex.v, 1, 1e-6, "the top edge samples the frame's bottom row: the image is flipped")
    end
  end
  Assert.equal(#reflection.baseTransform, 16)

  local render = FieldActorModel.reflectionRender(
    reflection,
    { textureFormat = 3, alphaUsage = { hasZero = true, hasOpaque = true, hasPartial = false } }
  )
  Assert.equal(render.alphaClass, "cutout", "the reflection classifies against the object's own texture")
  Assert.equal(render.polygon.polygonAlpha, 31)
  Assert.deepEqual(render.geometry.center, reflection.center)
  -- Every visual compiles from the one decoded member, so the render must
  -- own copies: mutating one visual's geometry must not rewrite the shared
  -- member every other reflecting sprite draws from.
  render.geometry.vertices[1].x = 999
  render.geometry.indices[1] = 999
  render.geometry.baseTransform[1] = 999
  render.geometry.bounds.width = 999
  render.geometry.center[1] = 999
  Assert.isTrue(reflection.vertices[1].x ~= 999, "reflection vertices are copied per visual")
  Assert.isTrue(reflection.indices[1] ~= 999, "reflection indices are copied per visual")
  Assert.isTrue(reflection.baseTransform[1] ~= 999, "reflection base transform is copied per visual")
  Assert.isTrue(reflection.bounds.width ~= 999, "reflection bounds are copied per visual")
  Assert.isTrue(reflection.center[1] ~= 999, "reflection center is copied per visual")
end

function T.rejects_a_reflection_whose_texture_classifies_outside_the_billboard_classes()
  local reflection = FieldActorModel.decodeReflection(mirrorQuad())
  throwsCode("FIELD_ACTOR_REFLECTION_ALPHA_UNEXPECTED", function()
    FieldActorModel.reflectionRender(
      reflection,
      { textureFormat = 3, alphaUsage = { hasZero = true, hasOpaque = true, hasPartial = true } }
    )
  end)
end

function T.rejects_a_reflection_that_does_not_hang_below_its_origin()
  throwsCode("FIELD_ACTOR_REFLECTION_SHAPE_UNEXPECTED", function()
    FieldActorModel.decodeReflection(NsbmdFixture.buildBillboardQuad({ origWidth = 32, origHeight = 32 }))
  end)
end

function T.rejects_reflection_uvs_that_do_not_cover_the_authored_texture()
  throwsCode("FIELD_ACTOR_REFLECTION_TEXTURE_UNEXPECTED", function()
    FieldActorModel.decodeReflection(mirrorQuad({ uvSize = 16 }))
  end)
end

return { tests = T }
