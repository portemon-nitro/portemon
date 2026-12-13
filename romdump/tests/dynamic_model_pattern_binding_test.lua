-- PAT0 target names bind to model material names; unmatched targets are inert.
-- Clips binding zero elements of their model are omitted from the descriptor.

local Assert = require("tests.support.Assert")
local DynamicModelCompiler = require("romdump.src.digest.model.DynamicModelCompiler")
local Nsbmd = require("libs.nds.src.nitro.g3d.Nsbmd")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local NsbmdFixture = require("tests.support.NsbmdFixture")
local Tex0Fixture = require("tests.support.Tex0Fixture")

local T = {}

local function compileClips(clips)
  local decoded = assert(Nsbmd.decode(NsbmdFixture.build({
    untextured = true,
    embeddedTex0 = Tex0Fixture.block({ textures = { "base" } }),
  })))
  local meshes, textures = {}, {}
  local descriptor, unresolved = DynamicModelCompiler.compile(
    decoded.models[1],
    decoded,
    decoded.embeddedTextures,
    { clips = clips },
    { role = "test", modelArchive = "fixture", modelMemberId = 1 },
    1,
    textures,
    meshes
  )
  ModelAsset.validate(descriptor)
  return descriptor, unresolved
end

local function compilePattern(targetName, textureName)
  local clip = {
    id = "fixture:pattern",
    name = "pattern",
    category = "material",
    kind = "pattern",
    frameCount = 1,
    tracks = { { target = targetName, targetIndex = 0 } },
    semanticNames = {},
    compiled = {
      textureNames = { textureName },
      paletteNames = {},
      targets = {
        {
          index = 0,
          name = targetName,
          rate = 0x1000,
          keys = { { frame = 0, texIdx = 0, plttIdx = 0xFF } },
        },
      },
    },
  }
  return compileClips({ clip })
end

-- A compiled NSBMA payload: every register as an explicit constant, one
-- compiled target per named track target.
local function colorClip(id, targetNames)
  local tracks, targets = {}, {}
  for i, targetName in ipairs(targetNames) do
    tracks[i] = { target = targetName, targetIndex = i - 1 }
    targets[i] = {
      index = i - 1,
      name = targetName,
      channels = {
        diffuse = { source = "constant", value = 0x7FFF },
        ambient = { source = "constant", value = 0x4210 },
        specular = { source = "constant", value = 0 },
        emission = { source = "constant", value = 0x001F },
        alpha = { source = "constant", value = 31 },
      },
    }
  end
  return {
    id = id,
    name = "color",
    category = "material",
    kind = "color",
    frameCount = 4,
    tracks = tracks,
    semanticNames = {},
    compiled = { targets = targets },
  }
end

-- A compiled NSBCA payload whose rotation curve spans all eight frames and
-- references pivot entry 0, one compiled target per node-index track.
local function trsClip(id, nodeIndices)
  local tracks, targets = {}, {}
  for i, nodeIndex in ipairs(nodeIndices) do
    tracks[i] = { target = nodeIndex, targetIndex = i - 1 }
    targets[i] = {
      nodeIndex = nodeIndex,
      channels = {
        trans = {
          x = { source = "model" },
          y = { source = "model" },
          z = { source = "model" },
        },
        rot = {
          source = "curve",
          rate = 1,
          limit = 8,
          storage = "fx16",
          keys = { 0x8000, 0x8000, 0x8000, 0x8000, 0x8000, 0x8000, 0x8000, 0x8000 },
        },
        scale = {
          x = { source = "model" },
          y = { source = "model" },
          z = { source = "model" },
        },
      },
    }
  end
  return {
    id = id,
    name = "trs",
    category = "joint",
    kind = "trs",
    frameCount = 8,
    tracks = tracks,
    semanticNames = {},
    compiled = {
      anmFlags = 0,
      rotData = { { control = 0x0024, a = 4096, b = 0 } },
      pivotData = { { 4096, 0, 0, 0, 0 } },
      targets = targets,
    },
  }
end

function T.unmatched_pattern_target_is_retained_but_does_not_resolve_resources()
  local descriptor, unresolved = compilePattern("not-a-model-material", "missing-texture")
  Assert.equal(#descriptor.animations[1].compiled.targets, 1, "the source PAT0 track is retained")
  Assert.equal(#unresolved, 0, "NNS maps only target names present in the model")
  Assert.isNil(descriptor.materials[1].variants, "the inert target creates no material variants")
end

function T.mapped_pattern_target_keeps_missing_texture_failure_strict()
  local descriptor, unresolved = compilePattern("mat0", "missing-texture")
  Assert.equal(#unresolved, 1)
  Assert.equal(unresolved[1].kind, "texture")
  Assert.equal(unresolved[1].name, "missing-texture")
  Assert.equal(#descriptor.materials[1].variants, 1)
end

function T.zero_binding_material_clip_is_omitted_from_the_descriptor()
  local descriptor = compileClips({ colorClip("fixture:unbound-color", { "not-a-model-material" }) })
  Assert.equal(#descriptor.animations, 0, "a material clip naming no model material is unplayable and omitted")
end

function T.partially_binding_material_clip_keeps_all_tracks()
  local clip = colorClip("fixture:partial-color", { "mat0", "not-a-model-material" })
  local descriptor = compileClips({ clip })
  Assert.equal(#descriptor.animations, 1, "one bound track keeps the clip")
  Assert.equal(descriptor.animations[1], clip, "the retained clip is emitted verbatim")
  Assert.equal(#descriptor.animations[1].tracks, 2, "the unbound track rides along for per-target runtime omission")
  Assert.equal(descriptor.animations[1].tracks[2].target, "not-a-model-material")
end

function T.zero_binding_joint_clip_is_omitted_and_a_valid_joint_clip_is_retained()
  local descriptor = compileClips({
    trsClip("fixture:unbound-joint", { 7 }),
    trsClip("fixture:bound-joint", { 0 }),
  })
  Assert.equal(#descriptor.animations, 1, "the fixture model has one node (index 0)")
  Assert.equal(descriptor.animations[1].id, "fixture:bound-joint")
end

-- A zero-binding clip carrying a semantic role or a time band is
-- addressed by role at runtime and is never silently dropped: it
-- stays in the descriptor to fail loudly at play as the malformed
-- association it is.
function T.zero_binding_roled_clips_are_retained_for_loud_failure()
  local semantic = colorClip("fixture:unbound-semantic", { "not-a-model-material" })
  semantic.semanticNames = { "prop.fixture" }
  local banded = colorClip("fixture:unbound-banded", { "not-a-model-material" })
  banded.timeBand = "night"
  local descriptor = compileClips({ semantic, banded })
  Assert.equal(#descriptor.animations, 2, "roled zero-binding clips are retained, not omitted")
  Assert.equal(descriptor.animations[1], semantic, "the semantic-roled clip is emitted verbatim")
  Assert.equal(descriptor.animations[2], banded, "the time-banded clip is emitted verbatim")
end

return { tests = T }
