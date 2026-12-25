-- Validation and reference traversal for the derived model descriptors
-- (the cache form MapAssetCompiler writes, keyed by content-addressed model
-- key under data/generated/models/). The descriptor contract is explicit:
-- every descriptor carries a schema and a kind, and each kind has its own
-- strict shape, so a malformed generated artifact is diagnosed instead of
-- being defaulted or distinguished by implicit field presence.
--
--   static:        { schema, key, memberId, kind = "static",
--                    batches = { { geometry, material, ... } }, materials }
--   nitro-dynamic: { schema, key, memberId, kind = "nitro-dynamic",
--                    dynamic = { nodes, transformProgram, batches }, materials,
--                    animations }
--
-- ModelAsset.validate is the authoritative artifact gate: it covers the full
-- serialized contract -- the shared polygon draw state on every batch, the
-- per-kind material records (scene-form for static, the DS-register shape
-- for dynamic), and the per-kind compiled clip payloads the samplers consume
-- (category/kind vocabulary, channel sources, curve rate/limit/storage and
-- key coverage, rotation-table ranges, pattern key indices). If validate
-- passed for the current schema version, the runtime constructors may assume
-- the serialized record is valid. Both MapAssetCache (readiness/reference
-- traversal) and MapCacheWriter (pre-publish validation) use this module, so
-- the writer/readiness and the loader cannot drift apart. Pure domain module.

local Errors = require("libs.errors.src.Errors")
local AnimationClip = require("libs.assets.src.model.AnimationClip")
local CompiledNsbtaClip = require("libs.assets.src.model.CompiledNsbtaClip")
local Contract = require("libs.assets.src.DerivedAssetContract")
local PolygonState = require("libs.assets.src.model.PolygonState")
local Validate = require("libs.assets.src.Validate")

local ModelAsset = {}

-- The descriptor schema is a generated contract identity: the map, cell,
-- field-effect, field-emote, bag, starter-choice, title, and opening families
-- embed these records, so the contract table carries the current value and its
-- revision history.
ModelAsset.SCHEMA = Contract.model.schema
ModelAsset.KINDS = { static = true, ["nitro-dynamic"] = true }

-- Structured error code owned by this module.
ModelAsset.ERROR_INVALID = "MODEL_DESC_INVALID"

-- The four DS base-material registers a material's `colors` block carries
-- (the dynamic compiler emits the block per channel; the static path emits
-- no block).
---@type table<string, boolean>
ModelAsset.MATERIAL_COLOR_CHANNELS = { diffuse = true, ambient = true, specular = true, emission = true }

-- The sampler wrap vocabulary (the pool configures images with it).
local WRAP_MODES = { clamp = true, ["repeat"] = true }

-- The render classification vocabulary of the dynamic material contract.
local ALPHA_MODES = { opaque = true, mask = true, blend = true }

-- The DS polygon modes the dynamic compiler emits (NsbmdDynamicModel); toon
-- and shadow never reach an animated material.
local DYNAMIC_POLYGON_MODES = { modulation = true, decal = true }

local TEXTURE_FORMATS = {
  [1] = true,
  [2] = true,
  [3] = true,
  [4] = true,
  [5] = true,
  [6] = true,
  [7] = true,
}

---@class ModelAsset.Channel
---@field source string
---@field value number?
---@field keys table[]?
---@field rate number?
---@field limit number?
---@field storage string?
---@field inverse number?

---@class ModelAsset.AnimationTarget
---@field nodeIndex integer?
---@field name string?
---@field index integer?
---@field rate number?
---@field keys table[]?
---@field channels ModelAsset.Channels

---@class ModelAsset.Channels
---@field trans table<string, ModelAsset.Channel>
---@field rot ModelAsset.Channel
---@field scale table<string, ModelAsset.Channel>

---@class ModelAsset.CurveOptions
---@field sources string[]
---@field limitIsFrameCount boolean?
---@field storage boolean?
---@field frameCount number?
---@field pairKeys boolean?

-- A generated geometry reference: a procedural mesh path for the genuine
-- non-DS/procedural callers, or one draw selected out of a native model bank by
-- its stable zero-based index.
---@class ModelAsset.GeometryReference
---@field file string native model bank path
---@field drawIndex integer zero-based draw index inside that bank

-- A generated texture reference: a G4IM image path, or a named texture and
-- (for paletted formats) a named palette inside one native texture bank.
---@class ModelAsset.TextureReference
---@field file string native texture bank path, or a G4IM image path
---@field textureName string name inside the texture bank
---@field paletteName string? name inside the texture bank; absent for direct colour

---@class ModelAsset.Variant
---@field name string
---@field texture string|ModelAsset.TextureReference?
---@field textureFormat number?
---@field width number?
---@field height number?
---@field alphaUsage table<string, unknown>?

---@class ModelAsset.Batch
---@field id string|integer
---@field geometry string|ModelAsset.GeometryReference
---@field materialIndex integer?

---@class ModelAsset.Material
---@field id integer
---@field variants ModelAsset.Variant[]?

---@class ModelAsset.RotData
---@field control integer
---@field a number
---@field b number

---@param reason string
---@param context string?
local function invalid(reason, context)
  Errors.raise(ModelAsset.ERROR_INVALID, "model descriptor is malformed: " .. reason, {
    reason = reason,
    modelKey = context,
  })
end

---@param value number
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
local function checkWrap(m, where, desc)
  local wrap = m.wrap
  if type(wrap) ~= "table" or not WRAP_MODES[wrap.x] or not WRAP_MODES[wrap.y] then
    invalid(where .. " material requires a wrap { x, y } of clamp/repeat", desc.key)
  end
end

---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
local function checkFlip(m, where, desc)
  local flip = m.flip
  if type(flip) ~= "table" or type(flip.x) ~= "boolean" or type(flip.y) ~= "boolean" then
    invalid(where .. " material requires flip { x, y } booleans", desc.key)
  end
end

-- The texture binding metadata: a bound texture carries its format (both
-- paths) and, for dynamic materials, its alpha usage; untextured dynamic
-- materials carry none (the compiler emits the trio together).
---@param alphaUsage table<string, unknown>
---@param where string
---@param desc unknown
local function checkAlphaUsage(alphaUsage, where, desc)
  if type(alphaUsage) ~= "table" then
    invalid(where .. " texture requires alphaUsage", desc.key)
  end
  for _, field in ipairs({ "hasZero", "hasPartial", "hasOpaque" }) do
    if type(alphaUsage[field]) ~= "boolean" then
      invalid(where .. " texture alphaUsage." .. field .. " must be a boolean", desc.key)
    end
  end
end

---@param textureFormat number
---@param where string
---@param desc table<string, unknown>
local function checkTextureFormat(textureFormat, where, desc)
  if not (isInteger(textureFormat) and TEXTURE_FORMATS[textureFormat]) then
    invalid(where .. " texture carries an unsupported textureFormat", desc.key)
  end
end

---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
---@param requireAlphaUsage boolean
local function checkTextureBinding(m, where, desc, requireAlphaUsage)
  if m.texture ~= nil then
    if type(m.texture) == "string" then
      if #m.texture == 0 then
        invalid(where .. " material has an empty texture path", desc.key)
      end
    elseif not ModelAsset.isTextureSelector(m.texture) then
      invalid(where .. " material has an unknown texture reference", desc.key)
    end
    checkTextureFormat(m.textureFormat, where, desc)
    if requireAlphaUsage then
      checkAlphaUsage(m.alphaUsage, where .. " material", desc)
    end
  else
    if m.textureFormat ~= nil then
      invalid(where .. " material carries a textureFormat without a texture", desc.key)
    end
    if requireAlphaUsage and m.alphaUsage ~= nil then
      invalid(where .. " material carries alphaUsage without a texture", desc.key)
    end
  end
end

---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
local function checkSrt(m, where, desc)
  local srt = m.srt ---@type table
  if type(srt) ~= "table" then
    return
  end
  for _, field in ipairs({ "transS", "transT", "scaleS", "scaleT" }) do
    if type(srt[field]) ~= "number" then
      invalid(where .. " material srt." .. field .. " must be a number", desc.key)
    end
  end
  local rot = srt.rot ---@type table?
  if rot ~= nil and (type(rot) ~= "table" or type(rot.sin) ~= "number" or type(rot.cos) ~= "number") then
    invalid(where .. " material srt.rot must be { sin, cos } numbers", desc.key)
  end
  for _, field in ipairs({ "transOne", "rotOne", "scaleOne" }) do
    if type(srt[field]) ~= "boolean" then
      invalid(where .. " material srt." .. field .. " must be a boolean", desc.key)
    end
  end
end

---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
local function checkVariants(m, where, desc)
  if m.variants ~= nil then
    if not Validate.isArray(m.variants) then
      invalid(where .. " material variants is not an array", desc.key)
    end
    local variants = m.variants ---@type ModelAsset.Variant[]
    for _, variant in ipairs(variants) do
      if type(variant) ~= "table" or type(variant.name) ~= "string" or #variant.name == 0 then
        invalid(where .. " material variant requires a name", desc.key)
      end
      -- A variant may be untextured: a pattern key whose texture the model's
      -- embedded TEX0 does not define still selects a variant, and it draws
      -- untextured exactly as the DS does.
      if
        variant.texture ~= nil
        and type(variant.texture) ~= "string"
        and not ModelAsset.isTextureSelector(variant.texture)
      then
        invalid(where .. " material variant has an unknown texture reference", desc.key)
      end
      local variantWhere = where .. " material variant " .. variant.name
      if variant.texture ~= nil then
        if type(variant.texture) == "string" and #variant.texture == 0 then
          invalid(variantWhere .. " has an empty texture path", desc.key)
        end
        checkTextureFormat(variant.textureFormat, variantWhere, desc)
        for _, field in ipairs({ "width", "height" }) do
          if not (isInteger(variant[field]) and variant[field] > 0) then
            invalid(variantWhere .. " " .. field .. " must be a positive integer", desc.key)
          end
        end
        checkAlphaUsage(variant.alphaUsage, variantWhere, desc)
      else
        for _, field in ipairs({ "width", "height", "textureFormat", "alphaUsage" }) do
          if variant[field] ~= nil then
            invalid(variantWhere .. " carries texture metadata without a texture", desc.key)
          end
        end
      end
    end
  end
end

-- The optional four-channel colors block: {diffuse|ambient|specular|
-- emission} -> { r, g, b } integers in 0..255, the shape the dynamic
-- compiler emits from the DS base-material registers.
---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
---@param required boolean
local function checkColors(m, where, desc, required)
  local colors = m.colors ---@type table<string, table>
  if colors == nil then
    if required then
      invalid(where .. " material requires the colors block", desc.key)
    end
    return
  end
  if type(colors) ~= "table" then
    invalid(where .. " material colors must be a table", desc.key)
  end
  for name, color in pairs(colors) do
    if not ModelAsset.MATERIAL_COLOR_CHANNELS[name] then
      invalid(where .. " material colors carries an unknown channel " .. tostring(name), desc.key)
    end
    if
      type(color) ~= "table"
      or not Validate.isNonNegativeInteger(color.r)
      or color.r > 255
      or not Validate.isNonNegativeInteger(color.g)
      or color.g > 255
      or not Validate.isNonNegativeInteger(color.b)
      or color.b > 255
    then
      invalid(where .. " material colors." .. name .. " must be { r, g, b } integers in 0..255", desc.key)
    end
  end
end

-- The scene-form material record the static path emits: id/name, the sampler
-- state, and the bound-texture metadata. The dynamic path's records add the
-- DS register block and the render fields (see checkDynamicMaterial).
---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
local function checkStaticMaterial(m, where, desc)
  if type(m) ~= "table" then
    invalid(where .. " material is not a record", desc.key)
  end
  if not Validate.isNonNegativeInteger(m.id) then
    invalid(where .. " material requires an id", desc.key)
  end
  if type(m.name) ~= "string" or #m.name == 0 then
    invalid(where .. " material requires a name", desc.key)
  end
  checkWrap(m, where, desc)
  checkFlip(m, where, desc)
  local diffuse = m.diffuse ---@type table
  if
    type(diffuse) ~= "table"
    or not Validate.isNonNegativeInteger(diffuse.r)
    or not Validate.isNonNegativeInteger(diffuse.g)
    or not Validate.isNonNegativeInteger(diffuse.b)
  then
    invalid(where .. " material requires a diffuse { r, g, b } record", desc.key)
  end
  checkTextureBinding(m, where, desc, false)
end

-- The dynamic material record: the DS base-material registers (baseColor +
-- the per-channel colors block), the render classification fields, and the
-- sampler state. Every field is required -- the runtime never defaults them.
---@param m table<string, unknown>
---@param where string
---@param desc table<string, unknown>
local function checkDynamicMaterial(m, where, desc)
  checkStaticMaterial(m, where, desc)
  local base = m.baseColor ---@type table
  if
    type(base) ~= "table"
    or not Validate.isNonNegativeInteger(base.r)
    or base.r > 255
    or not Validate.isNonNegativeInteger(base.g)
    or base.g > 255
    or not Validate.isNonNegativeInteger(base.b)
    or base.b > 255
    or not Validate.isNonNegativeInteger(base.a)
    or base.a > 255
  then
    invalid(where .. " material baseColor must be { r, g, b, a } integers in 0..255", desc.key)
  end
  checkColors(m, where, desc, true)
  if not ALPHA_MODES[m.alphaMode] then
    invalid(where .. " material alphaMode must be opaque, mask, or blend", desc.key)
  end
  if not DYNAMIC_POLYGON_MODES[m.polygonMode] then
    invalid(where .. " material polygonMode must be modulation or decal", desc.key)
  end
  if type(m.doubleSided) ~= "boolean" then
    invalid(where .. " material doubleSided must be a boolean", desc.key)
  end
  if not (isInteger(m.polygonAlpha) and m.polygonAlpha >= 0 and m.polygonAlpha <= 31) then
    invalid(where .. " material polygonAlpha must be an integer in 0..31", desc.key)
  end
  if not (isInteger(m.texMtxMode) and m.texMtxMode >= 0 and m.texMtxMode <= 3) then
    invalid(where .. " material texMtxMode must be an integer in 0..3", desc.key)
  end
  for _, field in ipairs({ "texWidth", "texHeight" }) do
    if not (type(m[field]) == "number" and m[field] >= 0) then
      invalid(where .. " material " .. field .. " must be a non-negative number", desc.key)
    end
  end
  checkTextureBinding(m, where, desc, true)
  checkSrt(m, where, desc)
  if m.srtMatrix ~= nil and type(m.srtMatrix) ~= "table" then
    invalid(where .. " material srtMatrix must be a table", desc.key)
  end
  checkVariants(m, where, desc)
end

-- ---- compiled clip payloads ----
--
-- The payload shape follows the clip kind; the samplers consume exactly
-- these shapes, so a payload that validates here cannot fail a sampler
-- structurally. Each curve carries source/rate/limit/storage/keys; the
-- rotation tables are compiled to the highest entry the keys reference, so
-- every key must fall inside its table.

local CURVE_RATES = { [1] = true, [2] = true, [4] = true }
local STORAGES = { fx16 = true, fx32 = true }

-- The clip-kind strings the compilers stamp (AnimationClip.KINDS is keyed
-- by constant name; the serialized records carry the values).
local KIND_STRINGS = {} ---@type table<string, boolean>
for _, kind in pairs(AnimationClip.KINDS) do
  KIND_STRINGS[kind] = true
end

-- Channel source vocabularies: the full set (NSBCA's
-- model/identity/constant/curve) and the material-animation set
-- (constant/curve -- NSBTA/NSBMA have no model or identity source, and the
-- samplers reject one).
local SOURCES_WITH_MODEL = { model = true, identity = true, constant = true, curve = true }
local SOURCES_PLAIN = { constant = true, curve = true }
local SOURCE_LISTS = {
  withModel = { "model", "identity", "constant", "curve" },
  plain = { "constant", "curve" },
}

-- One compiled curve channel: { source = "curve", rate, limit, storage,
-- keys }. `pairKeys` allows scale-pair tables ({ scale, inverse }) in the
-- key array; `limitIsFrameCount` requires limit == the clip's frameCount
-- (the NSBCA/NSBTA corpus invariant).
---@param channel table<string, unknown>
---@param where string
---@param desc table<string, unknown>
---@param opts table<string, unknown>
local function checkCurve(channel, where, desc, opts)
  opts = opts or {}
  if not CURVE_RATES[channel.rate] then
    invalid(where .. " curve rate must be 1, 2, or 4", desc.key)
  end
  if not (isInteger(channel.limit) and channel.limit >= 1) then
    invalid(where .. " curve limit must be a positive integer", desc.key)
  end
  if opts.limitIsFrameCount and channel.limit ~= opts.frameCount then
    invalid(where .. " curve limit must equal the clip frameCount", desc.key)
  end
  if opts.storage and not STORAGES[channel.storage] then
    invalid(where .. " curve storage must be fx16 or fx32", desc.key)
  end
  if not Validate.isArray(channel.keys) or #channel.keys == 0 then
    invalid(where .. " curve requires a non-empty keys array", desc.key)
  end
  local keys = channel.keys ---@type table[]
  for i, key in ipairs(keys) do
    local valid = type(key) == "number"
    if opts.pairKeys and not valid then
      valid = Validate.isArray(key) and #key == 2 and type(key[1]) == "number" and type(key[2]) == "number"
    end
    if not valid then
      invalid(where .. " curve key " .. i .. " is not a number", desc.key)
    end
  end
end

---@param channel table<string, unknown>
---@param where string
---@param desc table<string, unknown>
---@param sources table<string, unknown>
---@param curveOpts table<string, unknown>
local function checkChannel(channel, where, desc, sources, curveOpts)
  if type(channel) ~= "table" or not sources[channel.source] then
    invalid(where .. " channel source must be one of " .. table.concat(curveOpts.sources, "/"), desc.key)
  end
  if channel.source == "constant" and type(channel.value) ~= "number" then
    invalid(where .. " constant channel requires a numeric value", desc.key)
  end
  if channel.source == "curve" then
    checkCurve(channel, where, desc, curveOpts)
  end
end

-- ---- per-kind payload checks ----

-- NSBCA (trs): anmFlags, the pivot/compressed rotation tables, and one
-- target per clip track; each channel is model/constant/curve, and the
-- rotation keys must fall inside the compiled tables.
---@param compiled table<string, unknown>
---@param clip table<string, unknown>
---@param desc table<string, unknown>
local function checkTrsComponents(compiled, clip, desc)
  local where = "animation " .. clip.id ---@type string
  if not isInteger(compiled.anmFlags) then
    invalid(where .. " compiled payload requires an anmFlags integer", desc.key)
  end
  if not Validate.isArray(compiled.rotData) or not Validate.isArray(compiled.pivotData) then
    invalid(where .. " compiled payload requires the rotation tables", desc.key)
  end
  local rotData = compiled.rotData ---@type ModelAsset.RotData[]
  for i, entry in ipairs(rotData) do
    if
      type(entry) ~= "table"
      or not (isInteger(entry.control) and entry.control >= 0)
      or type(entry.a) ~= "number"
      or type(entry.b) ~= "number"
    then
      invalid(where .. " rotData entry " .. i .. " must be { control, a, b }", desc.key)
    end
    if entry.control % 16 > 8 then
      invalid(where .. " rotData entry " .. i .. " pivot index exceeds 8", desc.key)
    end
  end
  local pivotData = compiled.pivotData ---@type table[]
  for i, entry in ipairs(pivotData) do
    if not Validate.isArray(entry) or #entry ~= 5 then
      invalid(where .. " pivotData entry " .. i .. " must be a 5-cell array", desc.key)
    end
    for k = 1, 5 do
      if type(entry[k]) ~= "number" or entry[k] % 1 ~= 0 or entry[k] < -32768 or entry[k] > 32767 then
        invalid(where .. " pivotData entry " .. i .. " cell " .. k .. " must be an int16", desc.key)
      end
    end
  end
end

---@param target table<string, unknown>
---@param whereT string
---@param clip table<string, unknown>
---@param desc table<string, unknown>
local function checkTrsTarget(target, whereT, clip, desc)
  if not Validate.isNonNegativeInteger(target.nodeIndex) then
    invalid(whereT .. " requires a nodeIndex", desc.key)
  end
  local channels = target.channels
  ---@cast channels ModelAsset.Channels
  if type(channels) ~= "table" then
    invalid(whereT .. " requires channels", desc.key)
  end
  local frameCount = clip.frameCount ---@type number
  local curveOpts = {
    sources = SOURCE_LISTS.withModel,
    limitIsFrameCount = true,
    storage = true,
    frameCount = frameCount,
  } ---@type ModelAsset.CurveOptions
  local pairOpts = {
    sources = SOURCE_LISTS.withModel,
    limitIsFrameCount = true,
    storage = true,
    frameCount = frameCount,
    pairKeys = true,
  } ---@type ModelAsset.CurveOptions
  for _, axis in ipairs({ "x", "y", "z" }) do
    checkChannel(
      channels.trans and channels.trans[axis],
      whereT .. " trans." .. axis,
      desc,
      SOURCES_WITH_MODEL,
      curveOpts
    )
  end
  checkChannel(channels.rot, whereT .. " rot", desc, SOURCES_WITH_MODEL, curveOpts)
  for _, axis in ipairs({ "x", "y", "z" }) do
    local scale = channels.scale and channels.scale[axis]
    checkChannel(scale, whereT .. " scale." .. axis, desc, SOURCES_WITH_MODEL, pairOpts)
    if scale and scale.source == "constant" and scale.inverse ~= nil and type(scale.inverse) ~= "number" then
      invalid(whereT .. " scale." .. axis .. " inverse must be a number", desc.key)
    end
  end
end

---@param compiled table<string, unknown>
---@param clip table<string, unknown>
---@param desc table<string, unknown>
---@return ModelAsset.AnimationTarget[]
local function checkTrsTargets(compiled, clip, desc)
  local where = "animation " .. clip.id ---@type string
  if not Validate.isArray(compiled.targets) or #compiled.targets ~= #clip.tracks then
    invalid(where .. " compiled payload must carry one target per track", desc.key)
  end
  local targets = compiled.targets ---@type ModelAsset.AnimationTarget[]
  for i, target in ipairs(targets) do
    local whereT = where .. " target " .. i ---@type string
    checkTrsTarget(target, whereT, clip, desc)
  end
  return targets
end

local function checkTrsRotationKey(value, compiled, where, desc)
  if type(value) ~= "number" or not isInteger(value) or value < 0 then
    invalid(where .. " rotation key must be a u16 integer", desc.key)
    return
  end
  local index = value % 32768
  if value >= 0x8000 then
    if not compiled.rotData[index + 1] then
      invalid(where .. " rotation key " .. tostring(value) .. " is beyond the compiled pivot table", desc.key)
    end
  elseif not compiled.pivotData[index + 1] then
    invalid(where .. " rotation key " .. tostring(value) .. " is beyond the compiled compressed table", desc.key)
  end
end

local function checkTrsRotationChannels(compiled, clip, target, where, desc)
  local channels = target.channels
  ---@cast channels ModelAsset.Channels
  local rot = channels.rot
  if rot.source == "constant" then
    checkTrsRotationKey(assert(rot.value), compiled, where, desc)
  elseif rot.source == "curve" then
    if #rot.keys < math.ceil(clip.frameCount / rot.rate) then
      invalid(where .. " rotation curve carries fewer keys than its frames demand", desc.key)
    end
    for _, key in ipairs(rot.keys) do
      checkTrsRotationKey(key, compiled, where, desc)
    end
  end
end

local function checkTrsFrameCoverage(target, clip, where, desc)
  local channels = target.channels
  ---@cast channels ModelAsset.Channels
  -- The trans/scale curves must cover their frames too: the sampler walks
  -- the key array by frame, so a shorter array would read past the end.
  for _, axis in ipairs({ "x", "y", "z" }) do
    local channel = channels.trans[axis] ---@type ModelAsset.Channel?
    if channel and channel.source == "curve" and #channel.keys < math.ceil(clip.frameCount / channel.rate) then
      invalid(where .. " trans." .. axis .. " curve carries fewer keys than its frames demand", desc.key)
    end
  end
  for _, axis in ipairs({ "x", "y", "z" }) do
    local channel = channels.scale[axis] ---@type ModelAsset.Channel?
    if channel and channel.source == "curve" and #channel.keys < math.ceil(clip.frameCount / channel.rate) then
      invalid(where .. " scale." .. axis .. " curve carries fewer keys than its frames demand", desc.key)
    end
  end
end

---@param compiled table<string, unknown>
---@param clip table<string, unknown>
---@param desc table<string, unknown>
local function checkTrsPayload(compiled, clip, desc)
  checkTrsComponents(compiled, clip, desc)
  local targets = checkTrsTargets(compiled, clip, desc)
  -- The rotation tables are compiled to the highest key the clip references,
  -- so every rotation key (constant or curve) must land inside its table.
  for _, target in ipairs(targets) do
    local where = "animation " .. clip.id
    checkTrsRotationChannels(compiled, clip, target, where, desc)
  end
  for _, target in ipairs(targets) do
    local where = "animation " .. clip.id
    checkTrsFrameCoverage(target, clip, where, desc)
  end
end

-- NSBTA (texsrt): the compiled payload contract is the shared validator's
-- (five texture-SRT channels per target, exact curve key coverage, and
-- unique track targets); ModelAsset reports its violations under
-- ModelAsset.ERROR_INVALID.

-- NSBMA (color): one target per track, each carrying the five material
-- registers (diffuse/ambient/specular/emission/alpha).
---@param compiled table<string, unknown>
---@param clip table<string, unknown>
---@param desc table<string, unknown>
local function checkColorPayload(compiled, clip, desc)
  local where = "animation " .. clip.id ---@type string
  if not Validate.isArray(compiled.targets) or #compiled.targets ~= #clip.tracks then
    invalid(where .. " compiled payload must carry one target per track", desc.key)
  end
  local targets = compiled.targets ---@type ModelAsset.AnimationTarget[]
  for i, target in ipairs(targets) do
    local whereT = where .. " target " .. i ---@type string
    if type(target.name) ~= "string" or not Validate.isNonNegativeInteger(target.index) then
      invalid(whereT .. " requires a name and index", desc.key)
    end
    local channels = target.channels
    ---@cast channels ModelAsset.Channels
    if type(channels) ~= "table" then
      invalid(whereT .. " requires channels", desc.key)
    end
    local plain = { sources = SOURCE_LISTS.plain } ---@type ModelAsset.CurveOptions
    for _, name in ipairs({ "diffuse", "ambient", "specular", "emission", "alpha" }) do
      checkChannel(channels[name], whereT .. " " .. name, desc, SOURCES_PLAIN, plain)
    end
  end
end

-- NSBTP (pattern): the texture/palette name tables and one target per track,
-- whose keys index them. The payload trusts its arrays: no redundant
-- keyCount/numTextures/numPalettes counts are carried.
---@param compiled table<string, unknown>
---@param clip table<string, unknown>
---@param desc table<string, unknown>
local function checkPatternPayload(compiled, clip, desc)
  local where = "animation " .. clip.id ---@type string
  if not Validate.isArray(compiled.textureNames) or (#compiled.textureNames == 0 and #clip.tracks > 0) then
    invalid(where .. " compiled payload requires textureNames for its target tracks", desc.key)
  end
  local textureNames = compiled.textureNames ---@type string[]
  for i, name in ipairs(textureNames) do
    if type(name) ~= "string" then
      invalid(where .. " textureNames[" .. i .. "] must be a string", desc.key)
    end
  end
  if not Validate.isArray(compiled.paletteNames) then
    invalid(where .. " compiled payload requires a paletteNames array", desc.key)
  end
  local paletteNames = compiled.paletteNames ---@type string[]
  for i, name in ipairs(paletteNames) do
    if type(name) ~= "string" then
      invalid(where .. " paletteNames[" .. i .. "] must be a string", desc.key)
    end
  end
  if not Validate.isArray(compiled.targets) or #compiled.targets ~= #clip.tracks then
    invalid(where .. " compiled payload must carry one target per track", desc.key)
  end
  local targets = compiled.targets ---@type ModelAsset.AnimationTarget[]
  for i, target in ipairs(targets) do
    local whereT = where .. " target " .. i ---@type string
    if type(target.name) ~= "string" or not Validate.isNonNegativeInteger(target.index) then
      invalid(whereT .. " requires a name and index", desc.key)
    end
    if not Validate.isNonNegativeInteger(target.rate) then
      invalid(whereT .. " requires a rate", desc.key)
    end
    if not Validate.isArray(target.keys) or #target.keys == 0 then
      invalid(whereT .. " requires a non-empty keys array", desc.key)
    end
    for _, key in ipairs(target.keys) do
      if
        type(key) ~= "table"
        or not Validate.isNonNegativeInteger(key.frame)
        or not Validate.isNonNegativeInteger(key.texIdx)
        or not Validate.isNonNegativeInteger(key.plttIdx)
      then
        invalid(whereT .. " key record must be { frame, texIdx, plttIdx } non-negative integers", desc.key)
      end
      if not compiled.textureNames[key.texIdx + 1] then
        invalid(
          whereT .. " key texture index " .. tostring(key.texIdx) .. " is beyond the compiled texture list",
          desc.key
        )
      end
      if key.plttIdx ~= 0xFF and not compiled.paletteNames[key.plttIdx + 1] then
        invalid(
          whereT .. " key palette index " .. tostring(key.plttIdx) .. " is beyond the compiled palette list",
          desc.key
        )
      end
    end
  end
end

-- The clip envelope plus the per-kind compiled payload: the category and
-- kind vocabularies are the animation contract's (libs/assets owns them), and
-- the payload shape follows the kind, so a clip whose payload does not match
-- its kind is malformed generated data.
---@param clip table<string, unknown>
---@param desc table<string, unknown>
local function checkAnimation(clip, desc)
  local where = "animation " .. tostring(clip.id) ---@type string
  if
    type(clip) ~= "table"
    or type(clip.id) ~= "string"
    or #clip.id == 0
    or type(clip.name) ~= "string"
    or #clip.name == 0
    or not AnimationClip.CATEGORIES[clip.category]
    or not KIND_STRINGS[clip.kind]
    or not (type(clip.frameCount) == "number" and clip.frameCount >= 1 and clip.frameCount % 1 == 0)
    or not Validate.isArray(clip.tracks)
    or (#clip.tracks == 0 and clip.kind ~= AnimationClip.KINDS.PATTERN)
    or not Validate.isArray(clip.semanticNames)
  then
    invalid(
      "animation clip must carry id, name, a known category/kind, frameCount, tracks, and semanticNames",
      desc.key
    )
  end
  local semanticNames = clip.semanticNames ---@type string[]
  for _, semantic in ipairs(semanticNames) do
    if type(semantic) ~= "string" or #semantic == 0 then
      invalid(where .. " semantic names must be non-empty strings", desc.key)
    end
  end
  if type(clip.compiled) ~= "table" then
    invalid(where .. " requires a compiled payload table", desc.key)
  end
  if clip.kind == AnimationClip.KINDS.TRS then
    checkTrsPayload(clip.compiled, clip, desc)
  elseif clip.kind == AnimationClip.KINDS.TEXSRT then
    CompiledNsbtaClip.validate(clip, function(reason)
      invalid(where .. ": " .. reason, desc.key)
    end)
  elseif clip.kind == AnimationClip.KINDS.COLOR then
    checkColorPayload(clip.compiled, clip, desc)
  elseif clip.kind == AnimationClip.KINDS.PATTERN then
    checkPatternPayload(clip.compiled, clip, desc)
  end
end

---@param b table<string, unknown>
---@param where string
---@param desc table<string, unknown>
local function checkBatch(b, where, desc)
  if type(b) ~= "table" or not (type(b.geometry) == "string" or ModelAsset.isGeometrySelector(b.geometry)) then
    invalid(where .. " batch does not reference a geometry path", desc.key)
  end
  local ok, err = pcall(PolygonState.validate, b, where .. " batch")
  if not ok then
    -- The asset boundary reports polygon-state violations under its own
    -- error contract; anything else is a fault and re-raises.
    if Errors.is(err) then
      invalid(Errors.format(err), desc.key)
    end
    error(err)
  end
end

-- The most vertices of one primitive that can precede a matrix boundary
-- (a quad's first three).
local MAX_STRADDLE_VERTICES = 3

---@param source unknown
---@return boolean
local function isDrawSource(source)
  if source == "draw" then
    return true
  end
  if type(source) ~= "table" then
    return false
  end
  local keys = 0
  for _ in pairs(source) do
    keys = keys + 1
  end
  return keys == 1 and Validate.isNonNegativeInteger(source.slot)
end

-- A straddle record is `{ sources }`: one draw source per leading vertex of
-- the batch's segment, in vertex order. Batches fully baked at compile time
-- (billboards, no positionSource) never straddle.
---@param b table<string, unknown>
---@param desc table<string, unknown>
local function checkStraddle(b, desc)
  local straddle = b.straddle
  if straddle == nil then
    return
  end
  local where = "dynamic batch " .. tostring(b.id) .. " straddle"
  if b.positionSource == nil then
    invalid(where .. " requires a positionSource", desc.key)
  end
  local keys = 0
  local sources
  if type(straddle) == "table" then
    for _ in pairs(straddle) do
      keys = keys + 1
    end
    sources = straddle.sources
  end
  if keys ~= 1 or not Validate.isArray(sources) or #sources < 1 or #sources > MAX_STRADDLE_VERTICES then
    invalid(where .. " must be { sources } with 1 to " .. MAX_STRADDLE_VERTICES .. " draw sources", desc.key)
  end
  for _, source in ipairs(sources) do
    if not isDrawSource(source) then
      invalid(where .. " carries a malformed draw source", desc.key)
    end
  end
end

---@param b table<string, unknown>
---@param desc table<string, unknown>
local function checkDynamicBatch(b, desc)
  checkBatch(b, "dynamic", desc)
  checkStraddle(b, desc)
  if type(b.id) ~= "string" or #b.id == 0 then
    invalid("dynamic batch requires a non-empty id", desc.key)
  end
  if not Validate.isNonNegativeInteger(b.drawIndex) then
    invalid("dynamic batch " .. tostring(b.id) .. " drawIndex must be a non-negative integer", desc.key)
  end
  if not (Validate.isNonNegativeInteger(b.nodeIndex) and b.nodeIndex < #desc.dynamic.nodes) then
    invalid("dynamic batch " .. tostring(b.id) .. " nodeIndex is out of range", desc.key)
  end
  if not (Validate.isNonNegativeInteger(b.materialIndex) and b.materialIndex < #desc.materials) then
    invalid("dynamic batch " .. tostring(b.id) .. " materialIndex is out of range", desc.key)
  end
end

---@param materials ModelAsset.Material[]
---@param where string
---@param desc table<string, unknown>
local function checkMaterialIndices(materials, where, desc)
  for i, m in ipairs(materials) do
    if m.id ~= i - 1 then
      invalid(
        where .. " materials must be contiguous zero-based indices; material " .. i .. " has id " .. tostring(m.id),
        desc.key
      )
    end
  end
end

local function validateStaticDescriptor(desc)
  if not Validate.isArray(desc.batches) then
    invalid("static descriptor requires a batches array", desc.key)
  end
  if not Validate.isArray(desc.materials) then
    invalid("static descriptor requires a materials array", desc.key)
  end
  local batches = desc.batches ---@type ModelAsset.Batch[]
  for _, b in ipairs(batches) do
    checkBatch(b, "static", desc)
  end
  local materials = desc.materials ---@type ModelAsset.Material[]
  for _, m in ipairs(materials) do
    checkStaticMaterial(m, "static", desc)
  end
  checkMaterialIndices(materials, "static", desc)
end

local function validateDoorSoundType(desc, animations)
  local hasDoor = false
  for _, clip in ipairs(animations) do
    local semanticNames = clip.semanticNames ---@type string[]
    for _, semanticName in ipairs(semanticNames) do
      if semanticName == AnimationClip.ROLES.DOOR_OPEN or semanticName == AnimationClip.ROLES.DOOR_CLOSE then
        hasDoor = true
      end
    end
  end
  if hasDoor then
    if
      type(desc.doorSoundType) ~= "number"
      or desc.doorSoundType % 1 ~= 0
      or desc.doorSoundType < 1
      or desc.doorSoundType > 4
    then
      invalid("door animation descriptors require doorSoundType 1..4", desc.key)
    end
  elseif desc.doorSoundType ~= nil then
    invalid("non-door animation descriptors must not carry doorSoundType", desc.key)
  end
end

local function validateDynamicDescriptor(desc)
  if type(desc.dynamic) ~= "table" then
    invalid("nitro-dynamic descriptor requires a dynamic block", desc.key)
  end
  if not Validate.isArray(desc.dynamic.nodes) then
    invalid("dynamic block requires a nodes array", desc.key)
  end
  if type(desc.dynamic.transformProgram) ~= "table" then
    invalid("dynamic block requires a transformProgram", desc.key)
  end
  if not Validate.isArray(desc.dynamic.batches) then
    invalid("dynamic block requires a batches array", desc.key)
  end
  if not Validate.isArray(desc.materials) then
    invalid("nitro-dynamic descriptor requires a materials array", desc.key)
  end
  if not Validate.isArray(desc.animations) then
    invalid("nitro-dynamic descriptor requires an animations array", desc.key)
  end
  local seenBatchIds = {} ---@type table<string|integer, boolean>
  local dynamicBatches = desc.dynamic.batches ---@type ModelAsset.Batch[]
  for _, b in ipairs(dynamicBatches) do
    checkDynamicBatch(b, desc)
    if seenBatchIds[b.id] then
      invalid("dynamic descriptor lists batch id " .. tostring(b.id) .. " twice", desc.key)
    end
    seenBatchIds[b.id] = true
  end
  local materials = desc.materials ---@type ModelAsset.Material[]
  for _, m in ipairs(materials) do
    checkDynamicMaterial(m, "dynamic", desc)
  end
  checkMaterialIndices(materials, "dynamic", desc)
  local animations = desc.animations ---@type table[]
  for _, clip in ipairs(animations) do
    checkAnimation(clip, desc)
  end
  validateDoorSoundType(desc, animations)
end

-- Validate one descriptor record strictly. Raises ModelAsset.ERROR_INVALID on any
-- contract violation. The authoritative artifact gate: MapCacheWriter runs
-- every compiled descriptor through this before publishing, and the emitted
-- shape (both batch kinds carry the full polygon draw-state field set) must
-- validate -- a malformed variant is diagnosed here, never defaulted at the
-- load boundary.
---@param desc table<string, unknown>
---@return table<string, unknown>
function ModelAsset.validate(desc)
  if type(desc) ~= "table" then
    invalid("descriptor is not a table")
  end
  if desc.schema ~= ModelAsset.SCHEMA then
    invalid("schema must be " .. ModelAsset.SCHEMA .. ", got " .. tostring(desc.schema), desc.key)
  end
  if not ModelAsset.KINDS[desc.kind] then
    invalid("kind must be static or nitro-dynamic, got " .. tostring(desc.kind), desc.key)
  end

  if desc.kind == "static" then
    validateStaticDescriptor(desc)
    return desc
  end

  validateDynamicDescriptor(desc)
  return desc
end

-- Re-point one generated geometry reference into another generated directory
-- while keeping its draw selection. A family compiler that publishes its own
-- subset supplies the target path for a content key.
---@param reference string|ModelAsset.GeometryReference
---@param geometryPath fun(key: string): string
---@return string|ModelAsset.GeometryReference
function ModelAsset.retargetGeometry(reference, geometryPath)
  if type(reference) == "string" then
    return geometryPath(assert(reference:match("([^/]+)%.g4mesh$"), "generated mesh path is malformed"))
  end
  return {
    file = geometryPath(assert(reference.file:match("([^/]+)%.g4gx$"), "native model bank path is malformed")),
    drawIndex = reference.drawIndex,
  }
end

-- The stable identity of one generated asset reference: a plain path, or a
-- native selector's file plus its selected draw or named texture/palette pair.
-- Asset owners (GPU pools, the session image owner, presentation renderers)
-- key resident resources by this identity, so a reference that travels as a
-- table can never be mistaken for one that travels as a path.
---@param value string|ModelAsset.GeometryReference|ModelAsset.TextureReference
---@return string
function ModelAsset.assetIdentity(value)
  if type(value) == "string" then
    return value
  end
  if value.drawIndex ~= nil then
    return string.format("%s#draw%d", assert(value.file), value.drawIndex)
  end
  return string.format("%s#%s#%s", assert(value.file), tostring(value.textureName), tostring(value.paletteName))
end

-- Re-point one generated texture reference into another generated directory
-- while keeping its named texture/palette selection.
---@param reference string|ModelAsset.TextureReference
---@param texturePath fun(key: string): string
---@return string|ModelAsset.TextureReference
function ModelAsset.retargetTexture(reference, texturePath)
  if type(reference) == "string" then
    return texturePath(assert(reference:match("([^/]+)%.g4im$"), "generated texture path is malformed"))
  end
  return {
    file = texturePath(assert(reference.file:match("([^/]+)%.g4tx$"), "native texture bank path is malformed")),
    textureName = reference.textureName,
    paletteName = reference.paletteName,
  }
end

-- A generated scene selects one draw out of a native model bank: the selector
-- names the bank file and the draw's zero-based index inside it.
---@param value unknown
---@return boolean
function ModelAsset.isGeometrySelector(value)
  return type(value) == "table"
    and type(value.file) == "string"
    and value.file ~= ""
    and type(value.drawIndex) == "number"
    and value.drawIndex % 1 == 0
    and value.drawIndex >= 0
end

-- A material binds a named texture and, for paletted formats, a named palette
-- inside one native texture bank. A direct-colour texture names no palette.
---@param value unknown
---@return boolean
function ModelAsset.isTextureSelector(value)
  return type(value) == "table"
    and type(value.file) == "string"
    and value.file ~= ""
    and type(value.textureName) == "string"
    and value.textureName ~= ""
    and (value.paletteName == nil or (type(value.paletteName) == "string" and value.paletteName ~= ""))
end

-- The physical file a batch geometry reference reads, whether it is a
-- procedural mesh path or a native bank selector.
---@param value string|ModelAsset.GeometryReference
---@return string
function ModelAsset.geometryFile(value)
  if type(value) == "table" then
    return assert(value.file)
  end
  ---@cast value string
  return value
end

-- The physical file a material texture reference reads, whether it is a G4IM
-- path or a native texture-bank selector.
---@param value string|ModelAsset.TextureReference
---@return string
function ModelAsset.textureFile(value)
  if type(value) == "table" then
    return assert(value.file)
  end
  ---@cast value string
  return value
end

-- Every cache-relative path a descriptor references: batch geometry, base
-- material textures, and pattern-variant textures (a variant G4IM is a
-- referenced asset just like the base texture; readiness must cover it).
-- The descriptor is trusted: producers pass it through ModelAsset.validate.
---@param desc table<string, unknown>
---@return string[]
function ModelAsset.referencedPaths(desc)
  local paths = {} ---@type string[]
  ---@param b table<string, unknown>
  local function addBatch(b)
    paths[#paths + 1] = ModelAsset.geometryFile(b.geometry)
  end
  ---@param m table<string, unknown>
  local function addMaterial(m)
    if m.texture then
      paths[#paths + 1] = ModelAsset.textureFile(m.texture)
    end
    local variants = m.variants or {} ---@type ModelAsset.Variant[]
    for _, variant in ipairs(variants) do
      if variant.texture then
        paths[#paths + 1] = ModelAsset.textureFile(variant.texture)
      end
    end
  end
  if desc.kind == "static" then
    local batches = desc.batches ---@type ModelAsset.Batch[]
    for _, b in ipairs(batches) do
      addBatch(b)
    end
    local materials = desc.materials ---@type ModelAsset.Material[]
    for _, m in ipairs(materials) do
      addMaterial(m)
    end
  else
    local dynamicBatches = desc.dynamic.batches ---@type ModelAsset.Batch[]
    for _, b in ipairs(dynamicBatches) do
      addBatch(b)
    end
    local materials = desc.materials ---@type ModelAsset.Material[]
    for _, m in ipairs(materials) do
      addMaterial(m)
    end
  end
  return paths
end

return ModelAsset
