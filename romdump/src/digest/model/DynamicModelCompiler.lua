-- Compiles animated model descriptors and their content-addressed model bank.

local MaterialCompiler = require("romdump.src.digest.model.MaterialCompiler")
local DsPolygonAttr = require("libs.nds.src.gx.DsPolygonAttr")
local Hashing = require("romdump.src.digest.Hashing")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local MapUnits = require("romdump.src.digest.map.MapUnits")
local NativeGeometryCompiler = require("romdump.src.digest.model.NativeGeometryCompiler")
local PoseContract = require("libs.assets.src.model.PoseContract")
local NsbmdStaticTransforms = require("romdump.src.digest.model.NsbmdStaticTransforms")
local AnimationClip = require("libs.assets.src.model.AnimationClip")
local NsbmdDynamicModel = require("romdump.src.digest.model.NsbmdDynamicModel")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local PolygonState = require("libs.assets.src.model.PolygonState")
local TextureDecoder = require("libs.nds.src.gx.TextureDecoder")

local DynamicModelCompiler = {}

-- Omit clips that bind zero elements of this model: a material clip needs a
-- track target naming a model material, a joint clip a track target naming a
-- valid node index. Partially-binding clips keep every track (per-target
-- omission is the runtime's, as in Nitro name-binding); pattern clips keep
-- their existing handling in patternVariants. Witness: the presented
-- Goldenrod Game Corner boot (tests/graphics/
-- voltorb_flip_production_graphics_test.lua) faults on a building prop
-- whose record carries a clip binding zero elements of its model: the
-- runtime zero-binding attach guard raises where Nitro's permissive
-- binding leaves the clip inert. A fully unbound clip can apply no
-- track, so omitting it changes no pixels; but a clip carrying a
-- semantic role (door.open/close and kin) or a time band is addressed
-- by role at runtime, so those are never silently dropped: a
-- zero-binding roled clip is a malformed association and stays to fail
-- loudly at play.
local function bindableClips(clips, materials, nodes)
  local materialNames = {}
  for _, material in ipairs(materials) do
    materialNames[material.name] = true
  end
  local retained = {}
  for _, clip in ipairs(clips) do
    local roled = (type(clip.semanticNames) == "table" and #clip.semanticNames > 0) or clip.timeBand ~= nil
    local bindable = true
    if
      not roled
      and clip.kind ~= AnimationClip.KINDS.PATTERN
      and clip.category == AnimationClip.CATEGORIES.material
    then
      bindable = false
      for _, track in ipairs(clip.tracks or {}) do
        if materialNames[track.target] then
          bindable = true
          break
        end
      end
    elseif
      not roled
      and clip.kind ~= AnimationClip.KINDS.PATTERN
      and clip.category == AnimationClip.CATEGORIES.joint
    then
      bindable = false
      for _, track in ipairs(clip.tracks or {}) do
        local target = track.target
        if type(target) == "number" and target % 1 == 0 and target >= 0 and target < #nodes then
          bindable = true
          break
        end
      end
    end
    if bindable then
      retained[#retained + 1] = clip
    end
  end
  return retained
end

local function patternVariants(clips, materials)
  local modelMaterials, byMaterial = {}, {}
  for _, material in ipairs(materials) do
    modelMaterials[material.name] = true
  end
  for _, clip in ipairs(clips) do
    if clip.kind == AnimationClip.KINDS.PATTERN then
      local names = clip.compiled.textureNames
      local pltts = clip.compiled.paletteNames
      for _, target in ipairs(clip.compiled.targets) do
        -- NNSi_G3dAnmObjInitNsBtp binds PAT0 target dictionary entries to
        -- model material IDs by exact name and leaves absent names unmapped.
        if modelMaterials[target.name] then
          local set = byMaterial[target.name] or {}
          for _, key in ipairs(target.keys) do
            local texName = names[key.texIdx + 1]
            local plttName
            if key.plttIdx ~= 0xFF then
              plttName = pltts[key.plttIdx + 1]
            end
            local variantName = plttName and (texName .. "+" .. plttName) or texName
            if not set[variantName] then
              set[variantName] = { texName = texName, plttName = plttName }
            end
          end
          byMaterial[target.name] = set
        end
      end
    end
  end
  return byMaterial
end

local function resolvePatternVariants(embeddedTex, variantSets, textures, unresolved, context, pairCache, scratch)
  local byMaterial = {}
  for materialName, set in pairs(variantSets) do
    local variants = {}
    for variantName, pair in pairs(set) do
      local fakeMat = { name = variantName, textureName = pair.texName, paletteName = pair.plttName }
      local resolved = MaterialCompiler.resolveTexture(
        fakeMat,
        embeddedTex,
        textures,
        unresolved,
        { context = context, pairs = pairCache, scratch = scratch }
      )
      local variant = { name = variantName }
      if resolved.texture then
        variant.texture = resolved.texture
        variant.width = resolved.texWidth
        variant.height = resolved.texHeight
        variant.textureFormat = resolved.textureFormat
        variant.alphaUsage = resolved.alphaUsage
      end
      variants[variantName] = variant
    end
    byMaterial[materialName] = variants
  end
  return byMaterial
end

local function dynamicMaterials(dynamicModel, matCompiled, variantsByName)
  local out = {}
  for _, base in ipairs(dynamicModel.materials) do
    local merged = {}
    for k, v in pairs(base) do
      merged[k] = v
    end
    local m = matCompiled.materials[base.id + 1]
    if m then
      if m.texture then
        merged.texture = m.texture
        merged.textureFormat = m.textureFormat
        merged.alphaUsage = m.alphaUsage
      end
      merged.wrap = m.wrap
      merged.flip = m.flip
      merged.diffuse = m.diffuse
    end
    local variants = variantsByName[base.name]
    if variants then
      local list = {}
      for _, variant in pairs(variants) do
        list[#list + 1] = variant
      end
      table.sort(list, function(a, b)
        return a.name < b.name
      end)
      merged.variants = list
    end
    out[#out + 1] = merged
  end
  return out
end

-- One native bank draw per visible pose segment: the producer persists the
-- segment's prepared geometry while the descriptor keeps its runtime transform
-- source and pose segment identity.
---@param dynamicModel table<string, unknown>
---@param model table<string, unknown>
---@param meshes table<string, unknown>
---@return table[] batches
local function dynamicBatches(dynamicModel, model, meshes)
  local draws = NsbmdStaticTransforms.evaluate(model)
  -- The authored texture extent is the UV divisor the producer applies while
  -- packing this segment's prepared vertices.
  local textureSizes = dynamicModel.textureSizes
  local shapeByIndex = {}
  for _, shape in ipairs(model.shapes) do
    shapeByIndex[shape.index] = shape
  end
  local out, bankDraws = {}, {}
  for _, mesh in
    ipairs(dynamicModel.meshes --[[@as table[] ]])
  do
    local poly = DsPolygonAttr.decode(mesh.polygonAttrRaw)
    if poly.polygonMode ~= "modulation" and poly.polygonMode ~= "decal" then
      require("libs.errors.src.Errors").raise(
        "MAP_COMPILE_UNSUPPORTED_POLYGON_MODE",
        "polygon mode " .. poly.polygonMode .. " is not supported",
        { polygonMode = poly.polygonMode, meshId = mesh.id }
      )
    end
    if poly.cullMode ~= "all" then
      local source = assert(draws[mesh.drawIndex + 1], "dynamic mesh references a draw that is not in the model")
      local shape = assert(shapeByIndex[source.shapeIndex], "dynamic draw references a missing shape")
      local textureSize = textureSizes[mesh.materialIndex]
      local seed = mesh.initialState
      bankDraws[#bankDraws + 1] = {
        commands = shape.displayListBytes,
        nodeIndex = mesh.nodeIndex,
        materialIndex = mesh.materialIndex,
        shapeIndex = source.shapeIndex,
        transformMode = mesh.transformMode,
        segmentIndex = mesh.segmentIndex,
        texWidth = textureSize and textureSize.width or nil,
        texHeight = textureSize and textureSize.height or nil,
        positionScale = 1 / MapUnits.MODEL_UNITS_PER_TILE,
        -- A billboard bakes its pose-independent post-BB draw matrix (POSSCALE
        -- folds there) exactly like the reference mesh compile, so the runtime
        -- replay reproduces the same shape extent. Other segments defer their
        -- pose-derived matrix to their position source instead.
        matrix = mesh.transformMode == PoseContract.BILLBOARD and source.matrix or nil,
        -- The engine state this draw's commands inherit before their first
        -- vertex: the material seed or the previous shape's final state.
        seedColorSource = seed and seed.colorSource or nil,
        seedColor = seed and seed.color or nil,
        seedNormal = seed and seed.normal or nil,
      }
      local record = {
        id = mesh.id,
        drawIndex = mesh.drawIndex,
        segmentIndex = mesh.segmentIndex,
        nodeIndex = mesh.nodeIndex,
        materialIndex = mesh.materialIndex,
        transformMode = mesh.transformMode,
        -- A billboard segment is fully baked (its pose-independent matrix rides
        -- in the bank), so it carries no position source; every other segment
        -- names the runtime draw state that resolves its matrix.
        positionSource = mesh.positionSource,
      }
      for _, field in ipairs(PolygonState.FIELDS) do
        record[field] = poly[field]
      end
      if mesh.straddle then
        record.straddle = mesh.straddle
      end
      out[#out + 1] = record
    end
  end
  local bankBytes = NativeGeometryCompiler.compile(bankDraws)
  local bankKey = Hashing.sha1hex(bankBytes)
  meshes[bankKey] = bankBytes
  local bankFile = MapAssetCache.modelBankPath(bankKey)
  for index, record in ipairs(out) do
    record.geometry = { file = bankFile, drawIndex = index - 1 }
  end
  return out
end

---@param buildingModel table<string, unknown>
---@param buildingNsbmd table<string, unknown>
---@param texPack table<string, unknown>
---@param animResult table<string, unknown>
---@param context table<string, unknown>
---@param memberId integer
---@param textures table<string, string>
---@param meshes table<string, table<string, unknown>>
---@return table<string, unknown>, table[]
function DynamicModelCompiler.compile(
  buildingModel,
  buildingNsbmd,
  texPack,
  animResult,
  context,
  memberId,
  textures,
  meshes
)
  if context.finalizeMeshes and context.geometryArena then
    context.geometryArena:reset()
  end
  local dynamicModel = NsbmdDynamicModel.compile(buildingModel, context)
  local texturePairs, textureScratch = {}, TextureDecoder.newScratch()
  local base = MaterialCompiler.compile(buildingModel.materials, texPack, {
    context = context,
    pairs = texturePairs,
    scratch = textureScratch,
    textures = textures,
  })

  local unresolved = {}
  local variantsByName = {}
  local embeddedTex = buildingNsbmd.embeddedTextures
  local clips = bindableClips(animResult.clips, buildingModel.materials, buildingModel.nodes)
  local variants = patternVariants(clips, buildingModel.materials)
  if embeddedTex then
    variantsByName =
      resolvePatternVariants(embeddedTex, variants, textures, unresolved, context, texturePairs, textureScratch)
  elseif next(variants) then
    unresolved[#unresolved + 1] = {
      material = buildingModel.name,
      kind = "texture",
      name = "<pattern variants>",
      source = "model has no embedded TEX0",
    }
  end

  local wrapped = {}
  for _, entry in ipairs(unresolved) do
    wrapped[#wrapped + 1] = {
      role = context.role,
      modelArchive = context.modelArchive,
      modelMemberId = context.modelMemberId,
      modelName = context.modelName,
      material = entry.material,
      kind = entry.kind,
      name = entry.name,
      source = entry.source,
    }
  end

  return {
    schema = ModelAsset.SCHEMA,
    memberId = memberId,
    kind = "nitro-dynamic",
    dynamic = {
      nodes = dynamicModel.program.nodes,
      transformProgram = dynamicModel.program,
      batches = dynamicBatches(dynamicModel, buildingModel, meshes),
    },
    materials = dynamicMaterials(dynamicModel, base, variantsByName),
    animations = clips,
    doorSoundType = animResult.doorSoundType,
  },
    wrapped
end

return DynamicModelCompiler
