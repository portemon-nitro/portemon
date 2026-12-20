-- Compiles the shared Safari object-model closure: one native model
-- descriptor per semantic model key (both genders where the source
-- layout is gendered) out of the build-model archive, with the
-- model-info animation companions attached where the source names
-- them. The preview and the field projection consume the same
-- descriptors by semantic key; no runtime source identity survives.

local BuildModelAnimList = require("romdump.src.digest.model.BuildModelAnimList")
local DynamicModelCompiler = require("romdump.src.digest.model.DynamicModelCompiler")
local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local MapPropAnimCompiler = require("romdump.src.digest.model.MapPropAnimCompiler")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local ModelAssetCompiler = require("romdump.src.digest.model.ModelAssetCompiler")
local NitroAnimation = require("libs.nds.src.nitro.g3d.NitroAnimation")
local Nsbmd = require("libs.nds.src.nitro.g3d.Nsbmd")
local SafariDecorationSources = require("romdump.src.config.SafariDecorationSources")
local SafariObjectModelCache = require("libs.assets.src.SafariObjectModelCache")

---@class SafariObjectModelCompiler
local SafariObjectModelCompiler = {}

SafariObjectModelCompiler.ERROR = { SOURCE_INVALID = "SAFARI_OBJECT_MODEL_SOURCE_INVALID" }

local function sourceError(message, context)
  Errors.raise(SafariObjectModelCompiler.ERROR.SOURCE_INVALID, "safari object model " .. message, context or {})
end

---@param narc table<string, unknown>
---@param memberId integer
---@param archiveName string
---@return string
local function readMember(narc, memberId, archiveName)
  assert(memberId >= 0 and memberId < narc:memberCount(), "safari object model member is unavailable")
  local bytes, err = narc:readMember(memberId)
  if bytes == nil then
    sourceError("member could not be read", { archive = archiveName, memberId = memberId, error = tostring(err) })
  end
  return assert(bytes)
end

-- Re-points one compiled descriptor's generated references into the
-- object-model asset roots.
---@param value unknown
local function retargetPaths(value)
  if type(value) ~= "table" then
    return
  end
  local record = value --[[@as table<string, unknown>]]
  if record.geometry ~= nil then
    record.geometry = ModelAsset.retargetGeometry(record.geometry, SafariObjectModelCache.geometryPath)
  end
  if record.texture ~= nil then
    record.texture = ModelAsset.retargetTexture(record.texture, SafariObjectModelCache.texturePath)
  end
  for _, child in pairs(record) do
    retargetPaths(child)
  end
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>|nil, Errors.Error|string|nil
local function compile(romFs, versionId)
  assert(romFs ~= nil and type(romFs.metadata) == "function", "safari object model compilation needs RomFs")
  assert(type(versionId) == "string" and #versionId > 0, "safari object model compilation needs its version")
  local metadata = romFs:metadata()
  assert(
    type(metadata) == "table" and type(metadata.sha1) == "string",
    "object model source metadata needs a ROM SHA-1"
  )

  local modelArchiveName = SafariDecorationSources.modelArchive.alias
  local infoArchiveName = SafariDecorationSources.modelInfoArchive.alias
  local animArchiveName = SafariDecorationSources.animationArchive.alias
  local modelsNarc = assert(romFs:openNarc(modelArchiveName))
  local infosNarc = assert(romFs:openNarc(infoArchiveName))
  local animsNarc = assert(romFs:openNarc(animArchiveName))

  local keys = {}
  for modelKey in pairs(SafariDecorationSources.buildModels) do
    keys[#keys + 1] = modelKey
  end
  table.sort(keys)

  local meshes, textures = {}, {}
  local dependencies = {
    { name = "assetContract", sha1 = SafariObjectModelCache.FORMAT .. ":" .. SafariObjectModelCache.SCHEMA },
    { name = "safariDecorationSources", sha1 = Hashing.hashLua(SafariDecorationSources) },
  }
  local models = {}
  for _, modelKey in ipairs(keys) do
    local memberId = SafariDecorationSources.buildModels[modelKey]
    local modelBytes = readMember(modelsNarc, memberId, modelArchiveName)
    dependencies[#dependencies + 1] = {
      name = "model." .. modelKey,
      sha1 = Hashing.sha1hex(modelBytes),
    }
    local decoded, decodeErr = Nsbmd.decode(modelBytes, { alias = modelArchiveName, memberId = memberId })
    if decoded == nil or decoded.models[1] == nil or decoded.embeddedTextures == nil then
      sourceError("model has no geometry or embedded textures", {
        modelKey = modelKey,
        memberId = memberId,
        error = tostring(decodeErr),
      })
    end
    decoded = assert(decoded)
    local model = assert(decoded.models[1])

    local infoBytes = readMember(infosNarc, memberId, infoArchiveName)
    -- The model info record shares the exterior map-prop animation-list
    -- layout: byte 0 is the source animated/registration flag, byte 1 the
    -- animation policy, and u32 slots at 8+ hold the companion archive
    -- ids (terminated by 0xFFFFFFFF). The preview uses the raw gate
    -- (animated and type != 8), while field playback policy -- including
    -- the lamp's four banded slots -- comes from the decoded record.
    local record = BuildModelAnimList.decode(infoBytes)
    local previewStatic = record.policy == 8 or record.registration == 0
    local clips = {}
    for _, animId in ipairs(record.ids) do
      local animBytes = readMember(animsNarc, animId, animArchiveName)
      local decodedAnim, animErr = NitroAnimation.decode(animBytes, { alias = animArchiveName, memberId = animId })
      if decodedAnim == nil or #decodedAnim.animations ~= 1 then
        sourceError("animation companion has an unexpected Nitro format", {
          modelKey = modelKey,
          animId = animId,
          error = tostring(animErr),
        })
      end
      decodedAnim = assert(decodedAnim)
      local animation = assert(decodedAnim.animations[1])
      local clip = MapPropAnimCompiler.compileDecoded(decodedAnim, {
        name = animation.name,
        id = modelKey .. "." .. animId,
        source = {
          type = "nitro",
          format = decodedAnim.format,
          archive = animArchiveName,
          memberId = animId,
          sha1 = Hashing.sha1hex(animBytes),
        },
      })
      clip.id = modelKey .. "." .. animId
      clip.source = nil
      clips[#clips + 1] = clip
    end
    MapPropAnimCompiler.annotatePolicy(clips, record)

    local context = {
      role = "safari_object",
      modelArchive = modelArchiveName,
      modelMemberId = memberId,
      modelName = model.name,
      textureArchive = modelArchiveName,
      textureMemberId = memberId,
      finalizeMeshes = true,
    }
    local descriptor
    if #clips > 0 then
      local dynamic, unresolved = DynamicModelCompiler.compile(
        model,
        decoded,
        decoded.embeddedTextures,
        { clips = clips },
        context,
        memberId,
        textures,
        meshes
      )
      if #unresolved > 0 then
        sourceError("animated model has unresolved material resources", { modelKey = modelKey })
      end
      descriptor = dynamic
    else
      local compiled = ModelAssetCompiler.compileModel(model, decoded.embeddedTextures, meshes, textures, context)
      if #compiled.unresolved > 0 then
        sourceError("model has unresolved material resources", { modelKey = modelKey })
      end
      descriptor = {
        schema = ModelAsset.SCHEMA,
        kind = "static",
        batches = compiled.batches,
        materials = compiled.materials,
      }
    end
    if previewStatic then
      descriptor.previewStatic = true
    end
    descriptor.key = modelKey
    retargetPaths(descriptor)
    ModelAsset.validate(descriptor)
    models[modelKey] = descriptor
  end

  local manifest = {
    schema = SafariObjectModelCache.SCHEMA,
    models = models,
  }
  local assets = {}
  for sha1, bytes in pairs(meshes) do
    assets[SafariObjectModelCache.geometryPath(sha1)] = bytes
  end
  for key, bytes in pairs(textures) do
    assets[SafariObjectModelCache.texturePath(key)] = bytes
  end
  for _, path in ipairs(SafariObjectModelCache.referencedPaths(manifest)) do
    assert(type(assets[path]) == "string", "every referenced object model bank is staged: " .. path)
  end

  local provenance = {
    cacheFormat = SafariObjectModelCache.FORMAT,
    schema = SafariObjectModelCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = SafariDecorationSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = SafariObjectModelCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function SafariObjectModelCompiler.compile(romFs, versionId)
  local ok, result = xpcall(compile, function(err)
    if Errors.is(err) then
      return err
    end
    return { raw = err, trace = debug.traceback("", 2) }
  end, romFs, versionId)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  if type(result) == "table" and result.trace then
    error(result.raw, 0)
  end
  error(result, 0)
end

return SafariObjectModelCompiler
