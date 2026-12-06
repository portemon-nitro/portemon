-- MaterialEvaluator tests: the per-frame effective material state -- NSBTA
-- UV transforms, NSBTP texture/palette switching, NSBMA colors and alpha,
-- the recomputed render classification -- over hand-built compiled clips.
-- Pure domain; no rendering, no love.

local Assert = require("tests.support.Assert")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local TextureSrtEvaluator = require("libs.hgss.src.presentation.TextureSrtEvaluator")

local T = {}

---@class MaterialEvaluatorTest.Definition : ModelDefinition
---@field skins table

---@class MaterialEvaluatorTest.EffectiveMaterial
---@field matDiffuse number[]
---@field matAmbient number[]
---@field matSpecular number[]
---@field matEmission number[]
---@field colorsAnimated boolean
---@field alphaClass string

---@class MaterialEvaluatorTest.Instance : ModelInstance
---@field updateFixed fun(self: MaterialEvaluatorTest.Instance)
---@field evaluateMaterials fun(self: MaterialEvaluatorTest.Instance)
---@field play fun(self: MaterialEvaluatorTest.Instance, nameOrSemantic: string): MaterialEvaluator.Attachment
---@field stop fun(self: MaterialEvaluatorTest.Instance, nameOrHandle: string): integer
---@field effectiveMaterial fun(self: MaterialEvaluatorTest.Instance, materialIndex: integer): MaterialEvaluatorTest.EffectiveMaterial

local function throwsCode(code, fn)
  local ok, result = pcall(fn)
  if ok then
    error("expected a structured " .. code .. " error, got a result")
  end
  ---@cast result Errors.Error
  Assert.equal(result.code, code)
end

-- ---- fixture helpers ----

-- A texsrt clip: translation-S curve (the Maya convention's scroll
-- channel -- the real `wind` clip animates transS), identity scale and
-- rotation (spelled as the explicit constants the compiler emits).
local function scrollClip(frames, transKeys)
  return {
    id = "fixture:scroll",
    name = "scroll",
    category = "material",
    kind = "texsrt",
    frameCount = frames,
    tracks = { { target = "wall", targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBTA" },
    compiled = {
      targets = {
        {
          index = 0,
          name = "wall",
          channels = {
            scaleS = { source = "constant", value = 0x1000 },
            scaleT = { source = "constant", value = 0x1000 },
            rot = { source = "constant", value = 0x10000000 },
            transS = { source = "curve", rate = 1, limit = frames, storage = "fx32", keys = transKeys },
            transT = { source = "constant", value = 0 },
          },
        },
      },
    },
  }
end

-- A pattern clip: 4-frame keys selecting among two texture variants and
-- alternating palettes.
local function patternClip()
  return {
    id = "fixture:pattern",
    name = "pattern",
    category = "material",
    kind = "pattern",
    frameCount = 8,
    tracks = { { target = "wall", targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBTP" },
    compiled = {
      textureNames = { "sign.a", "sign.b" },
      paletteNames = { "sign.a_pl", "sign.b_pl" },
      targets = {
        {
          index = 0,
          name = "wall",
          rate = 0x800,
          keys = {
            { frame = 0, texIdx = 0, plttIdx = 0xFF },
            { frame = 2, texIdx = 1, plttIdx = 0xFF },
            { frame = 4, texIdx = 0, plttIdx = 1 },
            { frame = 6, texIdx = 1, plttIdx = 1 },
          },
        },
      },
    },
  }
end

-- A color clip: constant colors, alpha fading 31 -> 0 over the frames.
local function fadeClip(frames)
  local alphaKeys = {}
  for f = 0, frames - 1 do
    alphaKeys[f + 1] = math.max(0, 31 - f)
  end
  return {
    id = "fixture:fade",
    name = "fade",
    category = "material",
    kind = "color",
    frameCount = frames,
    tracks = { { target = "wall", targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBMA" },
    compiled = {
      targets = {
        {
          index = 0,
          name = "wall",
          channels = {
            diffuse = { source = "constant", value = 0x7FFF }, -- white
            ambient = { source = "constant", value = 0x4210 },
            specular = { source = "constant", value = 0x0000 },
            emission = { source = "constant", value = 0x001F }, -- blue
            alpha = { source = "curve", rate = 1, limit = frames - 1, isAlpha = true, keys = alphaKeys },
          },
        },
      },
    },
  }
end

-- A one-material textured model with a base texture and two pattern
-- variants. The base texture is 64x64 with binary alpha (cutout); variant
-- "sign.b" is 32x32 with no alpha (opaque).
local function texturedDefinition(opts)
  opts = opts or {}
  return ModelDefinition.new({
    key = "fixture:sign",
    nodes = {
      {
        index = 0,
        name = "root",
        translation = { x = 0, y = 0, z = 0 },
        rotation = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
        scale = { x = 1, y = 1, z = 1 },
      },
    },
    meshes = { { id = "sign", nodeIndex = 0, materialIndex = 0, geometry = "fixtures/sign.g4mesh" } },
    materials = {
      {
        id = 0,
        name = "wall",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        polygonMode = "modulation",
        doubleSided = false,
        texture = "base.png",
        texWidth = 64,
        texHeight = 64,
        textureFormat = 3,
        alphaUsage = { hasZero = true },
        polygonAlpha = 31,
        texMtxMode = opts.texMtxMode or 0,
        variants = {
          {
            name = "sign.a",
            texture = "sign-a.png",
            width = 64,
            height = 64,
            textureFormat = 3,
            alphaUsage = { hasZero = true },
          },
          {
            name = "sign.b",
            texture = "sign-b.png",
            width = 32,
            height = 32,
            textureFormat = 7,
            alphaUsage = nil,
          },
          {
            name = "sign.a+sign.a_pl",
            texture = "sign-a-pl.png",
            width = 64,
            height = 64,
            textureFormat = 3,
            alphaUsage = { hasZero = true },
          },
          {
            name = "sign.b+sign.b_pl",
            texture = "sign-b-pl.png",
            width = 32,
            height = 32,
            textureFormat = 7,
            alphaUsage = nil,
          },
          {
            name = "sign.a+sign.b_pl",
            texture = "sign-a-b-pl.png",
            width = 64,
            height = 64,
            textureFormat = 3,
            alphaUsage = { hasZero = true },
          },
          {
            name = "sign.b+sign.a_pl",
            texture = "sign-b-a-pl.png",
            width = 32,
            height = 32,
            textureFormat = 7,
            alphaUsage = nil,
          },
        },
      },
    },
    skins = {},
    animations = {},
  }) --[[@as MaterialEvaluatorTest.Definition]]
end

-- A definition whose animations list carries the given clips (play resolves
-- clips through the definition).
local function definitionWith(def, clips)
  return ModelDefinition.new({
    key = def.key,
    nodes = def.nodes,
    meshes = def.meshes,
    materials = def.materials,
    skins = def.skins,
    animations = clips,
    backend = def.backend,
  })
end

---@param definition ModelDefinition
---@return MaterialEvaluatorTest.Instance
local function newInstance(definition)
  local instance = ModelInstance.new(definition)
  ---@cast instance MaterialEvaluatorTest.Instance
  return instance
end

local function instanceWith(def, clips)
  local instance = newInstance(definitionWith(def, clips))
  for _, clip in ipairs(clips or {}) do
    instance:play(clip.name)
  end
  instance:evaluateMaterials()
  return instance
end

-- ---- NSBTA: scrolling UV ----
--
-- The matrix translation lives in the DS TEXCOORD domain: TEXCOORD
-- coordinates are 1.11.4 fixed point, the display-list decoder divides
-- them by 16 to get texels, and the Maya translation formula carries the
-- matching <<4 factors (NitroTexMatrix). The translation cells therefore
-- divide by an extra 16 over the linear cells:
--
--   m02 = cells[5] / (4096 * 16 * curW)   m12 = cells[6] / (4096 * 16 * curH)
--
-- so a transS of one fx32 unit (0x1000) moves the UV by exactly one
-- normalized texture width, and on a 64x64 texture one texel is transS =
-- 0x40 (m02 = -1/64).

-- A transS of 0x1000 (one whole texture width in fx32) is exactly one
-- texture repeat of translation, not sixteen.
function T.scrolling_uv_advances_one_texture_width_per_0x1000()
  local def = texturedDefinition()
  local clip = scrollClip(4, { 0x0, 0x1000, 0x2000, 0x3000 })
  local instance = instanceWith(def, { clip })
  Assert.near(instance.materialState[0].texMatrix[7], 0, 1e-9)
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.near(instance.materialState[0].texMatrix[7], -1, 1e-9)
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.near(instance.materialState[0].texMatrix[7], -2, 1e-9)
  -- The texture does not change: same texture key and dimensions.
  Assert.equal(instance.materialState[0].texture, "base.png")
  Assert.equal(instance.materialState[0].texWidth, 64)
end

-- On a 64x64 texture one texel is 1/64 of the normalized width: transS =
-- 0x40 translates exactly one texel (m02 == -1/64).
function T.scrolling_0x40_translates_exactly_one_texel_on_a_64px_texture()
  local def = texturedDefinition()
  local clip = scrollClip(2, { 0x0, 0x40 })
  local instance = instanceWith(def, { clip })
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.near(instance.materialState[0].texMatrix[7], -1 / 64, 1e-9)
end

-- transS = 0x100 is a sixteenth of the texture width: four texels on a
-- 64px texture (m02 == -1/16).
function T.scrolling_0x100_translates_a_sixteenth_of_the_texture_width()
  local def = texturedDefinition()
  local clip = scrollClip(2, { 0x0, 0x100 })
  local instance = instanceWith(def, { clip })
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.near(instance.materialState[0].texMatrix[7], -1 / 16, 1e-9)
end

-- ---- NSBTA: rotating UV ----

function T.rotating_uv_swaps_the_axis_cells()
  local def = texturedDefinition()
  -- A 4-frame 90-degree rotation: sin/cos keys (0,1) -> (1,0).
  local clip = {
    id = "fixture:spin",
    name = "spin",
    category = "material",
    kind = "texsrt",
    frameCount = 4,
    tracks = { { target = "wall", targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBTA" },
    compiled = {
      targets = {
        {
          index = 0,
          name = "wall",
          channels = {
            transS = { source = "constant", value = 0 },
            transT = { source = "constant", value = 0 },
            rot = {
              source = "curve",
              rate = 1,
              limit = 3,
              storage = "fx32",
              keys = {
                0x10000000, -- frame 0: identity
                0x1000, -- frame 1: sin = 1, cos = 0 (90 degrees)
                0x10000000,
                0x10000000,
              },
            },
            scaleS = { source = "constant", value = 0x1000 },
            scaleT = { source = "constant", value = 0x1000 },
          },
        },
      },
    },
  }
  -- sin=0x1000, cos=0 at frame 1: c00 = cos = 0, c11 = 0, c01/c10
  -- = ± sin * aspect. The matrix must map u to v and v to -u.
  local instance = instanceWith(def, { clip })
  instance:updateFixed()
  instance:evaluateMaterials()
  local m = instance.materialState[0].texMatrix
  Assert.near(m[1], 0, 1e-9) -- m00 = c00/4096 = 0
  Assert.near(m[5], 0, 1e-9) -- m11 = c11/4096 = 0
  -- c01 = asr(-sin * fxDiv(h, w), 12) = -0x1000; m10 = c01/(4096) = -1.
  Assert.near(m[2], -1, 1e-9)
  Assert.near(m[4], 1, 1e-9)
end

-- The Maya rotation variant (transOne + scaleOne, flagTS_) folds a
-- center-compensation translation into c20/c21. That translation is in the
-- same 1.11.4 TEXCOORD domain, so it divides by the same extra 16:
-- m02 = c20 / (4096 * 16 * w), m12 = c21 / (4096 * 16 * h). With
-- sin = 0x800 and cos = 0xDD7 on a 64x64 texture:
--   c20 = (w * (0x1000 - sin - cos)) << 3 = -765440
--   c21 = (h * (0x1000 + sin - cos)) << 3 = 1331712
-- giving m02 = -1495/8192 and m12 = 2601/8192.
function T.rotating_uv_center_compensation_translates_in_texcoord_fixed_point()
  local def = texturedDefinition()
  local clip = {
    id = "fixture:spin45",
    name = "spin45",
    category = "material",
    kind = "texsrt",
    frameCount = 4,
    tracks = { { target = "wall", targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBTA" },
    compiled = {
      targets = {
        {
          index = 0,
          name = "wall",
          channels = {
            transS = { source = "constant", value = 0 },
            transT = { source = "constant", value = 0 },
            rot = {
              source = "curve",
              rate = 1,
              limit = 3,
              storage = "fx32",
              keys = { 0x0DD70800, 0x0DD70800, 0x0DD70800, 0x0DD70800 },
            },
            scaleS = { source = "constant", value = 0x1000 },
            scaleT = { source = "constant", value = 0x1000 },
          },
        },
      },
    },
  }
  local instance = instanceWith(def, { clip })
  instance:updateFixed()
  instance:evaluateMaterials()
  local m = instance.materialState[0].texMatrix
  Assert.near(m[7], -1495 / 8192, 1e-9)
  Assert.near(m[8], 2601 / 8192, 1e-9)
end

-- The Maya scale variant (transOne + rotOne, flagTR_) carries the
-- (0x2000 - 2 * scaleT) anchor in c21 -- also a TEXCOORD translation, so
-- m12 = c21 / (4096 * 16 * h). At scaleT = 0x1800 on a 64px texture:
-- c21 = (h * (0x2000 - 2 * scaleT)) << 3 = -2097152 -> m12 = -1/2. The
-- linear cells keep their 1.3.12 scale: m00 = 0x2000/4096 = 2,
-- m11 = 0x1800/4096 = 3/2.
function T.scaling_uv_anchor_translates_in_texcoord_fixed_point()
  local def = texturedDefinition()
  local clip = {
    id = "fixture:stretch",
    name = "stretch",
    category = "material",
    kind = "texsrt",
    frameCount = 4,
    tracks = { { target = "wall", targetIndex = 0 } },
    semanticNames = {},
    source = { type = "nitro", format = "NSBTA" },
    compiled = {
      targets = {
        {
          index = 0,
          name = "wall",
          channels = {
            transS = { source = "constant", value = 0 },
            transT = { source = "constant", value = 0 },
            rot = { source = "constant", value = 0x10000000 },
            scaleS = { source = "constant", value = 0x2000 },
            scaleT = { source = "constant", value = 0x1800 },
          },
        },
      },
    },
  }
  local instance = instanceWith(def, { clip })
  local m = instance.materialState[0].texMatrix
  Assert.near(m[1], 2, 1e-9)
  Assert.near(m[5], 1.5, 1e-9)
  Assert.near(m[7], 0, 1e-9)
  Assert.near(m[8], -0.5, 1e-9)
end

-- ---- NSBTP: texture and palette switching ----

function T.pattern_switches_texture_and_palette_variants()
  local def = texturedDefinition()
  local instance = instanceWith(def, { patternClip() })
  local state = instance.materialState[0]
  Assert.equal(state.texture, "sign-a.png")
  Assert.equal(state.texWidth, 64)
  -- Frame 3: the active key (frame 2) selects the second texture at 32x32.
  instance:updateFixed()
  instance:updateFixed()
  instance:updateFixed()
  instance:evaluateMaterials()
  state = instance.materialState[0]
  Assert.equal(state.texture, "sign-b.png")
  Assert.equal(state.texWidth, 32)
  -- The matrix is composed against the CURRENT variant dimensions: the
  -- identity cells scale by baseW/curW, so UVs normalized for the 64x64
  -- base cover half of the 32x32 variant (m00 == m11 == 2) --
  -- TextureSrtEvaluator's optional current-dims path, which the
  -- static/SRT parity tests do not cover.
  Assert.near(state.texMatrix[1], 2, 1e-9)
  Assert.near(state.texMatrix[5], 2, 1e-9)
  Assert.near(state.texMatrix[7], 0, 1e-9)
  -- Frame 5: the active key (frame 4) keeps texture a with palette b.
  instance:updateFixed()
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.equal(instance.materialState[0].texture, "sign-a-b-pl.png")
  -- Frame 7: texture b with palette b.
  instance:updateFixed()
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.equal(instance.materialState[0].texture, "sign-b-pl.png")
end

-- ---- NSBMA: color and alpha ----

-- The evaluated state marks a material whose colors an NSBMA color clip
-- drives: the renderer composes the effective DS material register as
-- "the clip's sampled colors when a color clip plays, else the field
-- profile", so it must know whether a clip plays. Compiled NSBMA clips
-- always carry all four color channels (the compiler has no absent state),
-- so one boolean covers the whole register set.
function T.color_clip_marks_the_material_as_color_animated()
  local def = texturedDefinition()
  local plain = instanceWith(def, {})
  Assert.equal(plain.materialState[0].colorAnimated, false)
  Assert.equal(plain:effectiveMaterial(0).colorsAnimated, false)

  local animated = instanceWith(def, { fadeClip(4) })
  Assert.equal(animated.materialState[0].colorAnimated, true)
  Assert.equal(animated:effectiveMaterial(0).colorsAnimated, true)
end

-- A material without the colors block (the static field path) must keep the
-- identity emission multiplier: the shader multiplies the profile's emission
-- register by u_matEmission, so a static item whose material never declares
-- colors would otherwise lose its entire emission contribution -- the
-- profile's emission is a large part of HGSS brightness on dim surfaces
-- (building sides, sprites).
function T.no_colors_block_keeps_identity_emission_multiplier()
  local def = texturedDefinition()
  local instance = newInstance(def)
  instance:evaluateMaterials()
  local m = instance:effectiveMaterial(0)
  Assert.deepEqual(m.matDiffuse, { 1, 1, 1 })
  Assert.deepEqual(m.matAmbient, { 1, 1, 1 })
  Assert.deepEqual(m.matSpecular, { 1, 1, 1 })
  Assert.deepEqual(m.matEmission, { 1, 1, 1 })
end

-- A record carrying the optional colors block (the four DS base-material
-- registers the dynamic compiler emits) seeds the evaluated state per
-- component; records without the block keep the baseColor reconstruction.
-- The evaluated colors are what NSBMA channel overrides mutate, so the base
-- channels must be the material's own, not a uniform baseColor.
function T.base_material_state_reads_per_component_colors()
  local def = texturedDefinition()
  def.materials[1].colors = {
    diffuse = { r = 255, g = 0, b = 0 },
    ambient = { r = 0, g = 255, b = 0 },
    specular = { r = 0, g = 0, b = 255 },
    emission = { r = 123, g = 123, b = 123 },
  }
  local instance = newInstance(def)
  instance:evaluateMaterials()
  local state = instance.materialState[0]
  Assert.equal(state.colors.diffuse.r, 255)
  Assert.equal(state.colors.diffuse.g, 0)
  Assert.equal(state.colors.ambient.g, 255)
  Assert.equal(state.colors.specular.b, 255)
  Assert.equal(state.colors.emission.r, 123)
  Assert.equal(state.colors.emission.g, 123)
  Assert.equal(state.colors.emission.b, 123)
  -- The effective render material carries the same per-component colors.
  local m = instance:effectiveMaterial(0)
  Assert.deepEqual(m.matDiffuse, { 1, 0, 0 })
  Assert.deepEqual(m.matAmbient, { 0, 1, 0 })
  Assert.deepEqual(m.matSpecular, { 0, 0, 1 })
  Assert.near(m.matEmission[1], 123 / 255, 1e-9)
end

function T.color_clip_animates_diffuse_and_alpha()
  local def = texturedDefinition()
  local instance = instanceWith(def, { fadeClip(4) })
  local state = instance.materialState[0]
  -- White diffuse, blue emission, alpha 31.
  Assert.equal(state.colors.diffuse.r, 255)
  Assert.equal(state.colors.diffuse.g, 255)
  Assert.equal(state.colors.diffuse.b, 255)
  Assert.equal(state.colors.emission.b, 255)
  Assert.equal(state.polygonAlpha, 31)
  Assert.equal(state.alphaClass, "cutout") -- binary-alpha base texture
  instance:updateFixed()
  instance:updateFixed()
  instance:evaluateMaterials()
  state = instance.materialState[0]
  Assert.equal(state.polygonAlpha, 29)
  Assert.equal(state.alphaClass, "translucent", "polygon alpha below 31 migrates")
end

-- ---- render classification migration ----

function T.class_migrates_with_the_selected_texture()
  local def = texturedDefinition()
  -- No animation: the base texture's binary alpha classifies as cutout.
  local instance = instanceWith(def, {})
  Assert.equal(instance.materialState[0].alphaClass, "cutout")
  -- Frame 3 of the pattern: variant "sign.b" has no alpha (format 7):
  -- the class migrates to opaque while the polygon alpha stays 31.
  local animated = instanceWith(def, { patternClip() })
  animated:updateFixed()
  animated:updateFixed()
  animated:updateFixed()
  animated:evaluateMaterials()
  Assert.equal(animated.materialState[0].texture, "sign-b.png")
  Assert.equal(animated.materialState[0].alphaClass, "opaque")
end

-- ---- composition and policy ----

-- A record carrying a static non-identity srt composes the Maya matrix with
-- no attachment playing: transOne = false with scale/rot one selects the
-- translation variant, so on a 64px texture a transS of 0x100 is a
-- sixteenth of the texture width (m02 == -1/16) -- the same texcoord
-- fixed-point domain the sampled NSBTA tests above pin. This is the base
-- composition the TerrainMaterialAnimator starts every terrain material
-- from, so the evaluator must preserve it exactly.
function T.static_srt_composes_the_maya_matrix_without_an_attachment()
  local def = texturedDefinition()
  def.materials[1].srt = {
    scaleS = 0x1000,
    scaleT = 0x1000,
    transS = 0x100,
    transT = 0,
    scaleOne = true,
    rotOne = true,
    transOne = false,
  }
  local instance = newInstance(def)
  instance:evaluateMaterials()
  local m = instance.materialState[0].texMatrix
  Assert.near(m[1], 1, 1e-9)
  Assert.near(m[5], 1, 1e-9)
  Assert.near(m[7], -1 / 16, 1e-9)
  Assert.near(m[8], 0, 1e-9)
end

function T.no_attachments_restores_the_base_state()
  local def = texturedDefinition()
  local instance = instanceWith(def, { scrollClip(4, { 0, 0x100, 0x200, 0x300 }) })
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.near(instance.materialState[0].texMatrix[7], -0x100 / 4096, 1e-9)
  instance:stop("scroll")
  instance:evaluateMaterials()
  local state = instance.materialState[0]
  local identity = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
  Assert.equal(state.texture, "base.png")
  for i = 1, 9 do
    Assert.near(state.texMatrix[i], identity[i], 1e-9)
  end
  Assert.equal(state.alphaClass, "cutout")
end

-- The evaluator consumes the attachment's PRECOMPUTED material binding:
-- the attachment carries the material-index -> track-index
-- mapping resolved at definition assembly, so evaluation never loops every
-- track looking up names.
function T.attachments_carry_the_precomputed_material_binding()
  local def = texturedDefinition()
  local instance = instanceWith(def, { scrollClip(4, { 0, 0x100, 0x200, 0x300 }) })
  local attachment = instance.animationState:attachments("material")[1]
  Assert.equal(type(attachment), "table")
  Assert.notNil(attachment.binding)
  Assert.deepEqual(attachment.binding.map, { wall = 0 })
  Assert.deepEqual(attachment.binding.trackByMaterial, { [0] = 0 })
end

function T.missing_variant_raises()
  local def = texturedDefinition()
  local clip = patternClip()
  clip.compiled.textureNames = { "nope.a", "sign.b" }
  local instance = newInstance(definitionWith(def, { clip }))
  instance:play("pattern")
  throwsCode("ANIM_MATERIAL_VARIANT_MISSING", function()
    instance:evaluateMaterials()
  end)
end

-- Only the Maya convention (mode 0) is compiled; every other mode -- Si3D
-- (1), 3ds Max (2), XSI (3) -- has no transcription and raises rather than
-- silently falling back (no real HGSS field asset uses them).
function T.unsupported_texture_matrix_mode_raises()
  for _, mode in ipairs({ 1, 2 }) do
    local def = texturedDefinition({ texMtxMode = mode })
    local instance = newInstance(def)
    throwsCode(TextureSrtEvaluator.ERROR_UNSUPPORTED_TEXMTX_MODE, function()
      instance:evaluateMaterials()
    end)
  end
end

-- A material without a texture carries no UV transform and classifies on
-- its polygon state alone.
function T.untextured_material_has_no_matrix()
  local def = ModelDefinition.new({
    key = "fixture:plain",
    nodes = {
      {
        index = 0,
        name = "root",
        translation = { x = 0, y = 0, z = 0 },
        rotation = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
        scale = { x = 1, y = 1, z = 1 },
      },
    },
    meshes = { { id = "m", nodeIndex = 0, materialIndex = 0, geometry = "fixtures/m.g4mesh" } },
    materials = {
      {
        id = 0,
        name = "plain",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        doubleSided = false,
        polygonAlpha = 31,
        texMtxMode = 0,
        texWidth = 0,
        texHeight = 0,
      },
    },
    skins = {},
    animations = {},
  })
  local instance = newInstance(def)
  instance:evaluateMaterials()
  Assert.equal(instance.materialState[0].texture, nil)
  Assert.equal(instance:effectiveMaterial(0).alphaClass, "opaque")
end

-- ---- multi-material matrix independence (F01) ----

-- A two-material definition: "wall" scrolls under the scroll clip, "trim"
-- keeps a static non-identity SRT (transS = 0x100, a sixteenth of a 64px
-- texture). Both materials evaluate dirty on the first pass, so a shared
-- matrix store would let the second write clobber the first.
local function twoMaterialDefinition()
  local def = texturedDefinition()
  def.materials[2] = {
    id = 1,
    name = "trim",
    baseColor = { r = 255, g = 255, b = 255, a = 255 },
    alphaMode = "opaque",
    polygonMode = "modulation",
    doubleSided = false,
    texture = "trim.png",
    texWidth = 64,
    texHeight = 64,
    textureFormat = 3,
    alphaUsage = { hasZero = true },
    polygonAlpha = 31,
    texMtxMode = 0,
    srt = {
      scaleS = 0x1000,
      scaleT = 0x1000,
      transS = 0x100,
      transT = 0,
      scaleOne = true,
      rotOne = true,
      transOne = false,
    },
  }
  def.meshes[2] = { id = "trim", nodeIndex = 0, materialIndex = 1, geometry = "fixtures/trim.g4mesh" }
  return def
end

-- Two distinct textured materials evaluated dirty in one pass keep
-- independent matrices: the scrolled wall carries its own translation
-- while the static trim keeps its own, in both the evaluated state and
-- the GPU-facing effective records. The two stores must be distinct
-- tables, not two views of one shared array.
function T.two_materials_keep_independent_texture_matrices()
  local def = twoMaterialDefinition()
  local instance = instanceWith(def, { scrollClip(2, { 0x0, 0x40 }) })
  Assert.near(instance.materialState[0].texMatrix[7], 0, 1e-9)
  Assert.near(instance.materialState[1].texMatrix[7], -1 / 16, 1e-9)
  Assert.isFalse(
    instance.materialState[0].texMatrix == instance.materialState[1].texMatrix,
    "each material state owns its matrix storage"
  )
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.near(instance.materialState[0].texMatrix[7], -1 / 64, 1e-9)
  Assert.near(instance.materialState[1].texMatrix[7], -1 / 16, 1e-9)
  Assert.near(instance:effectiveMaterial(0).texMatrix[7], -1 / 64, 1e-9)
  Assert.near(instance:effectiveMaterial(1).texMatrix[7], -1 / 16, 1e-9)
end

-- Definition-local material samples restore into the hitting instance's
-- own storage: a second instance evaluating the same clip at an already
-- sampled frame must neither inherit the first instance's live phase nor
-- disturb it, and both instances stay independent after advancing,
-- wrapping, and returning to the base state.
function T.material_samples_restore_into_independent_instance_storage()
  local clip = scrollClip(4, { 0x0, 0x40, 0x80, 0xC0 })
  local first = newInstance(definitionWith(twoMaterialDefinition(), { clip }))
  first:play("scroll")
  first:evaluateMaterials()
  first:updateFixed()
  first:evaluateMaterials()
  Assert.near(first.materialState[0].texMatrix[7], -1 / 64, 1e-9)
  -- A second instance of the same definition at frame 0 hits the stored
  -- sample instead of evaluating live.
  local second = newInstance(first.definition)
  second:play("scroll")
  second:evaluateMaterials()
  Assert.near(second.materialState[0].texMatrix[7], 0, 1e-9)
  Assert.near(second.materialState[1].texMatrix[7], -1 / 16, 1e-9)
  Assert.isFalse(
    first.materialState[0].texMatrix == second.materialState[0].texMatrix,
    "a sample hit copies values, never the store"
  )
  -- The hit leaves the first instance's phase untouched.
  Assert.near(first.materialState[0].texMatrix[7], -1 / 64, 1e-9)
  Assert.near(first.materialState[1].texMatrix[7], -1 / 16, 1e-9)
  -- Both instances advance independently through the same cached phase.
  second:updateFixed()
  second:evaluateMaterials()
  Assert.near(second.materialState[0].texMatrix[7], -1 / 64, 1e-9)
  Assert.isFalse(
    first.materialState[0].texMatrix == second.materialState[0].texMatrix,
    "converged phases share values, never storage"
  )
  -- A full loop wraps the scroller back to its bind translation while
  -- the static material never moves.
  for _ = 1, 3 do
    first:updateFixed()
  end
  first:evaluateMaterials()
  Assert.near(first.materialState[0].texMatrix[7], 0, 1e-9)
  Assert.near(first.materialState[1].texMatrix[7], -1 / 16, 1e-9)
  -- Stopping the clip returns the wall to the base identity; the trim
  -- keeps its static matrix.
  first:stop("scroll")
  first:evaluateMaterials()
  local identity = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
  for i = 1, 9 do
    Assert.near(first.materialState[0].texMatrix[i], identity[i], 1e-9)
  end
  Assert.near(first.materialState[1].texMatrix[7], -1 / 16, 1e-9)
end

-- Combined channels on different materials stay local: a texture-SRT
-- clip scrolling the wall and a color clip fading the trim evaluate
-- together, and neither channel leaks into the other's material.
function T.combined_texture_and_color_channels_stay_material_local()
  local def = twoMaterialDefinition()
  local scroll = scrollClip(2, { 0x0, 0x40 })
  local fade = fadeClip(4)
  fade.tracks = { { target = "trim", targetIndex = 0 } }
  local instance = instanceWith(def, { scroll, fade })
  Assert.near(instance.materialState[0].texMatrix[7], 0, 1e-9)
  Assert.near(instance.materialState[1].texMatrix[7], -1 / 16, 1e-9)
  Assert.isFalse(instance.materialState[0].colorAnimated, "the unscrolled wall owns no color animation")
  Assert.isTrue(instance.materialState[1].colorAnimated, "the faded trim marks its color animation")
  instance:updateFixed()
  instance:evaluateMaterials()
  Assert.near(instance.materialState[0].texMatrix[7], -1 / 64, 1e-9)
  Assert.near(instance.materialState[1].texMatrix[7], -1 / 16, 1e-9)
  Assert.isFalse(instance.materialState[0].colorAnimated)
  Assert.isTrue(instance.materialState[1].colorAnimated)
end

return { tests = T }
