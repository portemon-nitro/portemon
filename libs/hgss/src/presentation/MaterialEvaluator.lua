-- MaterialEvaluator: the per-frame composition of a model's effective
-- material state from its base material records and its playing material
-- attachments. Never mutates the definition; the result
-- lands in the instance's own materialState so two instances of one model
-- can animate at different frames.
--
-- Evaluation order per material:
--
--   base material
--     -> NSBMA modifications   (animated colors + polygon alpha)
--     -> NSBTA texture transform (animated texture-SRT state)
--     -> NSBTP texture selection (variant texture/palette, current dims)
--     -> effective material state
--     -> render classification
--
-- Texture-SRT: a "texsrt" attachment targeting the material replaces the
-- static SRT (the model's material texture-SRT extension) for that material
-- -- exactly how the Nitro BTA send replaces the material's matrix. The
-- matrix cells come from the model's texture-matrix convention
-- (texMtxMode), built against the CURRENT texture dimensions (the field
-- SetTexParamaters_ keeps updated when NSBTP switches textures), composed
-- into a normalized-UV 3x3 for the shader:
--
--   uv' = M . (u, v, 1),  M = D(cur)^-1 . C(varDims) . D(base)
--
-- where D(x) reconstructs texel coordinates from the compile-time UV
-- normalization against the base texture size, and C is the convention's
-- six cells: the linear terms are 1.3.12 fixed point, the translation
-- terms are 1.11.4 TEXCOORD fixed point (an extra /16 over the linear
-- cells, matching the decoder and the conventions' <<4 factors).
--
-- Pattern selection: a "pattern" attachment's active key selects the
-- texture/palette variant by name (the variant list the compiler resolved
-- from the model's texture set). The effective alpha class is recomputed
-- from the selected texture's format/alpha usage and the effective polygon
-- alpha before the render queue is built.
--
-- There is no per-kind arbitration: attach rejects a second attachment of
-- the same kind, so at most one clip of each kind (pattern/texsrt/color)
-- plays on a model, and an attachment drives exactly its bound materials
-- (Nitro carries at most one animation per kind per object, so real assets
-- never stack these). Pure domain module.
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FixedPoint = require("libs.math.src.FixedPoint")
local AlphaClassifier = require("libs.nds.src.gx.AlphaClassifier")
local AnimationClip = require("libs.assets.src.model.AnimationClip")
local TextureSrtEvaluator = require("libs.hgss.src.presentation.TextureSrtEvaluator")
local CompiledNsbtaSampler = require("libs.nds.src.nitro.g3d.CompiledNsbtaSampler")
local CompiledNsbtpSampler = require("libs.nds.src.nitro.g3d.CompiledNsbtpSampler")
local CompiledNsbmaSampler = require("libs.nds.src.nitro.g3d.CompiledNsbmaSampler")

local MaterialEvaluator = {}

---@class MaterialEvaluator.Material
---@field name string?
---@field baseColor { r: integer, g: integer, b: integer, a: integer }
---@field colors table<string, { r: integer, g: integer, b: integer }>
---@field polygonAlpha number
---@field polygonMode string
---@field texture string?
---@field texWidth integer
---@field texHeight integer
---@field textureFormat string?
---@field alphaUsage string?
---@field variants table[]?

---@class MaterialEvaluator.Definition
---@field materials MaterialEvaluator.Material[]

---@class MaterialEvaluator.Attachment
---@field clip table<string, unknown>
---@field binding table<string, unknown>
---@field player { frameFx: number }

-- BGR555 (low 5 bits -> blue) — the NSBMA packed order, the OPPOSITE of
-- FixedPoint.rgb555 (low 5 bits -> red); keep this unpacking exactly.
local function rgb555To8(value)
  local r = math.floor(value / 1024) % 32
  local g = math.floor(value / 32) % 32
  local b = value % 32
  return {
    r = FixedPoint.rgb5ToByte(r),
    g = FixedPoint.rgb5ToByte(g),
    b = FixedPoint.rgb5ToByte(b),
  }
end

-- The track of `attachment` whose precomputed binding maps onto
-- `materialIndex`, or nil: the binding carries the material-index ->
-- track-index mapping resolved at definition assembly, so evaluation never
-- loops every track looking names up.
---@param attachment MaterialEvaluator.Attachment
---@param materialIndex integer
---@return table<string, unknown>?
local function trackForMaterial(attachment, materialIndex)
  local trackIndex = attachment.binding.trackByMaterial[materialIndex]
  if trackIndex == nil then
    return nil
  end
  return attachment.clip.tracks[trackIndex + 1]
end

-- The single playing attachment of `kind`, or nil: attach rejects a second
-- same-kind attachment, so at most one exists; a second one here is a
-- programming fault (the state was mutated outside attach).
---@param attachments MaterialEvaluator.Attachment[]
---@param kind string
---@return MaterialEvaluator.Attachment?
local function attachmentOfKind(attachments, kind)
  local found ---@type MaterialEvaluator.Attachment?
  for _, attachment in ipairs(attachments) do
    if attachment.clip.kind == kind then
      assert(found == nil, "state holds more than one " .. tostring(kind) .. " attachment")
      found = attachment
    end
  end
  return found
end

-- The per-component base colors of a material record: the optional `colors`
-- block (the dynamic compiler's four DS registers) when present, else the
-- baseColor reconstruction -- baseColor for every channel, since the shader
-- multiplies the field profile's registers by these values and a static
-- field material owns none of them (the HGSS field policy clears the four
-- color ownership bits). ModelInstance's initial material state calls the
-- same helper, so the reconstruction cannot drift between the evaluator and
-- the instance.

---@class MaterialColorComponents
---@field diffuse MaterialRGB
---@field ambient MaterialRGB
---@field specular MaterialRGB
---@field emission MaterialRGB
---@param material MaterialEvaluator.Material
---@return MaterialColorComponents
function MaterialEvaluator.baseColors(material)
  local baseColor = material.baseColor
  ---@param name string
  ---@return MaterialRGB
  local function component(name)
    local c = material.colors and material.colors[name]
    if c then
      local color = { r = c.r, g = c.g, b = c.b } ---@type MaterialRGB
      return color
    end
    local color = { r = baseColor.r, g = baseColor.g, b = baseColor.b } ---@type MaterialRGB
    return color
  end
  return {
    diffuse = component("diffuse"),
    ambient = component("ambient"),
    specular = component("specular"),
    emission = component("emission"),
  }
end

-- The material record of `definition` with the base material state the
-- evaluator mutates per frame. The base colors come from baseColors (the
-- per-DS-register reconstruction above); the descriptor gate guarantees the
-- baseColor and polygonAlpha fields on every dynamic material record.
---@param definition MaterialEvaluator.Definition
---@param materialIndex integer
---@return table<string, unknown>
local function baseMaterialState(definition, materialIndex)
  local material =
    assert(definition.materials[materialIndex + 1], "material index " .. tostring(materialIndex) .. " out of range")
  local baseColor = material.baseColor
  return {
    record = material,
    colors = MaterialEvaluator.baseColors(material),
    alpha = baseColor.a,
    polygonAlpha = material.polygonAlpha,
  }
end

-- The static texture-SRT composition lives in TextureSrtEvaluator, the
-- single implementation shared with the terrain animator. The evaluator
-- passes the current texture dimensions (variant-selected by an NSBTP
-- pattern) so the matrix tracks the drawing texture.

-- The texture variant a pattern key selects, or nil when the material has
-- no variants (no pattern animation compiled).
---@param compiled table<string, unknown>
---@param key table<string, unknown>
---@param material MaterialEvaluator.Material
---@return table<string, unknown>
local function variantFor(compiled, key, material)
  local texName = compiled.textureNames[key.texIdx + 1]
  if texName == nil then
    Errors.raise(
      FieldErrors.ANIM_MATERIAL_VARIANT_MISSING,
      "material "
        .. tostring(material.name)
        .. " pattern key references texture index "
        .. tostring(key.texIdx)
        .. " outside the compiled texture list",
      { material = material.name, texIdx = key.texIdx }
    )
  end
  local name = texName
  if key.plttIdx ~= 0xFF then
    local plttName = compiled.paletteNames[key.plttIdx + 1]
    if plttName == nil then
      Errors.raise(
        FieldErrors.ANIM_MATERIAL_VARIANT_MISSING,
        "material "
          .. tostring(material.name)
          .. " pattern key references palette index "
          .. tostring(key.plttIdx)
          .. " outside the compiled palette list",
        { material = material.name, plttIdx = key.plttIdx }
      )
    end
    name = texName .. "+" .. plttName
  end
  for _, variant in ipairs(material.variants or {}) do
    if variant.name == name then
      return variant
    end
  end
  Errors.raise(
    FieldErrors.ANIM_MATERIAL_VARIANT_MISSING,
    "material "
      .. tostring(material.name)
      .. " has no compiled variant named "
      .. name
      .. " (referenced by pattern animation)",
    { material = material.name, variant = name }
  )
  error("unreachable after missing material variant")
end

-- The texture metadata a material currently draws with: its base texture or
-- the variant a pattern attachment selected. Returns { texture, width,
-- height, format, alphaUsage } with nil texture for untextured materials.
---@param material MaterialEvaluator.Material
---@param patternAttachment MaterialEvaluator.Attachment?
---@param patternTrack table<string, unknown>?
---@return table<string, unknown>
local function currentTexture(material, patternAttachment, patternTrack)
  local selected ---@type table?
  if patternAttachment and patternTrack then
    local clip = patternAttachment.clip
    local key = CompiledNsbtpSampler.keyAt(clip, patternTrack.targetIndex, patternAttachment.player.frameFx)
    selected = variantFor(clip.compiled, key, material)
  end
  local record = selected or material
  return {
    texture = record.texture,
    width = record.texWidth or record.width,
    height = record.texHeight or record.height,
    format = record.textureFormat,
    alphaUsage = record.alphaUsage,
  }
end

-- Evaluate every material of `definition` under the material attachments
-- into `materialState` (per material index). Entries and their color/UV
-- arrays are updated in place; a material whose entry already reflects the
-- current inputs is left untouched. `dirty` optionally restricts the
-- refresh to a set of material indices (`{[index] = true}`); nil refreshes
-- every material, which is a valid full refresh of all inputs.
---@param definition MaterialEvaluator.Definition
---@param attachments MaterialEvaluator.Attachment[]
---@param materialState table<integer, table<string, unknown>>
---@param dirty table<integer, boolean>? set of material indices to refresh
---@return table<integer, table<string, unknown>>
function MaterialEvaluator.evaluate(definition, attachments, materialState, dirty)
  assert(type(definition) == "table" and definition.materials ~= nil, "MaterialEvaluator requires a model definition")
  assert(
    type(attachments) == "table" and type(materialState) == "table",
    "MaterialEvaluator requires the attachment list and the material state"
  )

  local pattern = attachmentOfKind(attachments, AnimationClip.KINDS.PATTERN)
  local texsrt = attachmentOfKind(attachments, AnimationClip.KINDS.TEXSRT)
  local color = attachmentOfKind(attachments, AnimationClip.KINDS.COLOR)

  for materialIndex = 0, #definition.materials - 1 do
    if dirty ~= nil and not dirty[materialIndex] then
      -- This material's inputs are unchanged: its retained state stays.
    else
      local baseState = baseMaterialState(definition, materialIndex)
      local material = baseState.record

      local patternTrack = pattern and trackForMaterial(pattern, materialIndex)
      local tex = currentTexture(material, pattern, patternTrack)

      -- NSBMA: the playing color attachment overrides the sampled channels;
      -- channels it does not animate keep the base material colors. A playing
      -- clip drives the whole register set (compiled clips always carry all
      -- four color channels), so `colorAnimated` marks the material for the
      -- renderer: its colors replace the field profile at the register.
      -- The evaluated colors always start from the base reconstruction, never
      -- from previously animated values; the retained entry tables are reused.
      local entry = materialState[materialIndex]
      if entry == nil then
        entry = {}
        materialState[materialIndex] = entry
      end
      local colors = entry.colors
      if colors == nil then
        colors = {
          diffuse = {},
          ambient = {},
          specular = {},
          emission = {},
        }
        entry.colors = colors
      end
      local baseColors = baseState.colors
      for _, name in ipairs({ "diffuse", "ambient", "specular", "emission" }) do
        local source = baseColors[name]
        local target = colors[name]
        target.r, target.g, target.b = source.r, source.g, source.b
      end
      local colorAnimated = false
      if color then
        local track = trackForMaterial(color, materialIndex)
        if track then
          local clip = color.clip
          ---@cast clip CompiledNsbmaClip
          local sampled = CompiledNsbmaSampler.sample(clip, track.targetIndex, color.player.frameFx)
          colorAnimated = true
          for _, name in ipairs({ "diffuse", "ambient", "specular", "emission" }) do
            local value = sampled[name]
            if value ~= nil then
              local rgb = rgb555To8(value)
              local target = colors[name]
              target.r, target.g, target.b = rgb.r, rgb.g, rgb.b
            end
          end
          if sampled.alpha ~= nil then
            baseState.polygonAlpha = sampled.alpha
          end
        end
      end

      -- NSBTA: the playing texture-SRT attachment drives the matrix for its
      -- target materials; others keep the static SRT (a nil sample). The
      -- matrix is built against the current texture dimensions.
      local srt
      if texsrt then
        local track = trackForMaterial(texsrt, materialIndex)
        if track then
          srt = CompiledNsbtaSampler.sample(texsrt.clip, track.targetIndex, texsrt.player.frameFx)
        end
      end
      local texMatrix = TextureSrtEvaluator.matrix(material, srt, tex.width, tex.height)
      local retainedMatrix = entry.texMatrix
      if retainedMatrix == nil then
        entry.texMatrix = texMatrix
      else
        for i = 1, 9 do
          retainedMatrix[i] = texMatrix[i]
        end
      end

      local curW = tex.width
      local curH = tex.height
      if material.texWidth == 0 or material.texHeight == 0 or curW == 0 or curH == 0 then
        -- Untextured materials carry no texture matrix; their class follows
        -- the model contract's alphaMode unless the record carries texture
        -- metadata (then the classifier rules apply with the material's own
        -- format, not a fabricated zero). Optional fields reset explicitly so
        -- a previously textured state leaves no stale values behind.
        local alphaClass
        if material.textureFormat ~= nil then
          alphaClass = AlphaClassifier.classify(
            baseState.polygonAlpha,
            material.polygonMode,
            material.textureFormat,
            material.alphaUsage
          )
        end
        entry.texture = nil
        entry.texWidth = nil
        entry.texHeight = nil
        entry.colorAnimated = colorAnimated
        entry.polygonAlpha = baseState.polygonAlpha
        entry.alphaClass = alphaClass
      else
        entry.texture = tex.texture
        entry.texWidth = curW
        entry.texHeight = curH
        entry.colorAnimated = colorAnimated
        entry.polygonAlpha = baseState.polygonAlpha
        entry.alphaClass =
          AlphaClassifier.classify(baseState.polygonAlpha, material.polygonMode, tex.format, tex.alphaUsage)
      end
    end
  end
  return materialState
end

return MaterialEvaluator
