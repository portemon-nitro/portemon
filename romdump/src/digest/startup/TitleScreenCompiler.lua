-- Compiles the HGSS title creature and source animation channels from the retail title NARC.
-- Source basis: the retail HGSS title resources in NARC_demo_title_titledemo.

local Errors = require("libs.errors.src.Errors")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local Hashing = require("romdump.src.digest.Hashing")
local Nsbmd = require("libs.nds.src.nitro.g3d.Nsbmd")
local NitroAnimation = require("libs.nds.src.nitro.g3d.NitroAnimation")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local RgbaImage = require("romdump.src.digest.ui.RgbaImage")
local Lz10 = require("romdump.src.digest.Lz10")
local DynamicModelCompiler = require("romdump.src.digest.model.DynamicModelCompiler")
local MapPropAnimCompiler = require("romdump.src.digest.model.MapPropAnimCompiler")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local charmap = require("romdump.src.catalog.hgss.charmap")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local StartupSources = require("romdump.src.config.StartupSources")

local TitleScreenCompiler = {}

local ARCHIVE = StartupSources.TITLE_ARCHIVE
local RESOURCES = StartupSources.TITLE_RESOURCES
local CLIPS = StartupSources.TITLE_CLIPS

---@param message string
---@param context Errors.Context
local function sourceError(message, context)
  error(Errors.new("STARTUP_TITLE_SOURCE_INVALID", message, context), 0)
end

local function finalizedData(value, role)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" or type(value) == "userdata" then
    if type(value.getSize) == "function" then
      return value
    end
  end
  sourceError("compiled title " .. role .. " is not finalized binary data", { role = role })
end

local function readMember(archive, memberId, role, dependencies, archiveName)
  archiveName = archiveName or ARCHIVE
  if memberId < 0 or memberId >= archive:memberCount() then
    sourceError("title source member is unavailable", {
      archive = archiveName,
      memberId = memberId,
      role = role,
      count = archive:memberCount(),
    })
  end
  local bytes, err = archive:readMember(memberId)
  if type(bytes) ~= "string" then
    sourceError("title source member could not be read", {
      archive = archiveName,
      memberId = memberId,
      role = role,
      error = tostring(err),
    })
  end
  dependencies[#dependencies + 1] = { role = role, sha1 = Hashing.sha1hex(bytes) }
  return bytes
end

local function unpack2d(bytes, role)
  if string.byte(bytes, 1) == 0x10 then
    local unpacked, err = Lz10.decode(bytes)
    if unpacked == nil then
      sourceError("title 2D source could not be decompressed", { role = role, error = tostring(err) })
    end
    return assert(unpacked)
  end
  return bytes
end

---@param bytes string
---@param role string
---@param memberId integer
---@return { depth: integer, tiles: string }
local function decodeChar(bytes, role, memberId)
  local decoded, err = G2dDecoder.decodeChar(unpack2d(bytes, role), { label = "title:" .. role })
  if decoded == nil then
    sourceError("title 2D member has an unexpected format", {
      role = role,
      memberId = memberId,
      error = tostring(err),
    })
  end
  return assert(decoded)
end

---@param bytes string
---@param role string
---@param memberId integer
---@return { width: integer, height: integer, entries: table[] }
local function decodeScreen(bytes, role, memberId)
  local decoded, err = G2dDecoder.decodeScreen(unpack2d(bytes, role), { label = "title:" .. role })
  if decoded == nil then
    sourceError("title 2D member has an unexpected format", {
      role = role,
      memberId = memberId,
      error = tostring(err),
    })
  end
  return assert(decoded)
end

---@param bytes string
---@param role string
---@param memberId integer
---@return { colors: { r: integer, g: integer, b: integer }[] }
local function decodePalette(bytes, role, memberId)
  local decoded, err = G2dDecoder.decodePalette(unpack2d(bytes, role), { label = "title:" .. role })
  if decoded == nil then
    sourceError("title 2D member has an unexpected format", {
      role = role,
      memberId = memberId,
      error = tostring(err),
    })
  end
  return assert(decoded)
end

local function compileClip(bytes, resource, spec)
  local decoded, decodeError = NitroAnimation.decode(bytes, { alias = ARCHIVE, memberId = resource })
  if
    type(decoded) ~= "table"
    or decoded.format ~= spec.format
    or type(decoded.animations) ~= "table"
    or #decoded.animations ~= 1
  then
    sourceError("title animation member has an unexpected format or entry count", {
      archive = ARCHIVE,
      memberId = resource,
      expectedFormat = spec.format,
      actualFormat = decoded and decoded.format,
      animationCount = decoded and type(decoded.animations) == "table" and #decoded.animations or 0,
      error = tostring(decodeError),
    })
  end
  decoded = assert(decoded)
  local animation = assert(decoded.animations[1])
  local clip = MapPropAnimCompiler.compileDecoded(decoded, {
    name = animation.name,
    id = "title:" .. spec.field,
    source = { type = "nitro", format = spec.format, archive = ARCHIVE, memberId = resource },
  })
  if clip.category ~= spec.category or clip.kind ~= spec.kind then
    sourceError("title animation compiled with an unexpected channel", {
      archive = ARCHIVE,
      memberId = resource,
      expectedCategory = spec.category,
      expectedKind = spec.kind,
      category = clip.category,
      kind = clip.kind,
    })
  end
  clip.source = nil
  return clip
end

local function compileSurface(archive, spec, role, dependencies, files)
  local charBytes = readMember(archive, spec.char, role .. "-characters", dependencies)
  local screenBytes = readMember(archive, spec.screen, role .. "-screen", dependencies)
  local paletteBytes = readMember(archive, spec.palette, role .. "-palette", dependencies)
  local charData = decodeChar(charBytes, role .. "-characters", spec.char)
  local screenData = decodeScreen(screenBytes, role .. "-screen", spec.screen)
  local paletteData = decodePalette(paletteBytes, role .. "-palette", spec.palette)
  if screenData.width ~= 256 or screenData.height < 192 then
    sourceError("title screen map must cover the retail 256 by 192 display", {
      role = role,
      width = screenData.width,
      height = screenData.height,
    })
  end
  local rendered = G2dRasterizer.renderScreen(charData, paletteData, screenData, {
    asset = ARCHIVE,
    member = spec.screen,
    role = role,
  })
  local surface = RgbaImage.crop(rendered, { x = 0, y = 0, width = 256, height = 192 }, "title " .. role)
  local path = "assets/generated/startup/title/surfaces/" .. role .. ".g4im"
  files[path] = RasterEncoder.encode(surface.width, surface.height, surface.pixels)
  return {
    width = surface.width,
    height = surface.height,
    image = path,
    sourceHash = Hashing.hashLua({
      characters = Hashing.sha1hex(charBytes),
      screen = Hashing.sha1hex(screenBytes),
      palette = Hashing.sha1hex(paletteBytes),
    }),
  }
end

local function compilePrompt(romFs, versionId, dependencies)
  local archive, err = romFs:openNarc("messages")
  if archive == nil then
    sourceError("title prompt message archive is unavailable", { error = tostring(err) })
  end
  archive = assert(archive)
  local bytes =
    readMember(archive, StartupSources.TITLE_MESSAGE_BANK, "touch-to-start-message", dependencies, "messages")
  local bank, decodeError = FieldMessageBank.decode(bytes, { label = "title-message-bank-719" })
  if bank == nil then
    sourceError("title prompt message bank is malformed", { error = tostring(decodeError) })
  end
  bank = assert(bank)
  local message = bank.messages[1]
  if message == nil then
    sourceError("title prompt message is missing", { bankId = StartupSources.TITLE_MESSAGE_BANK, messageId = 0 })
  end
  message = assert(message)
  local tokens, tokenizeError =
    FieldMessageTokenizer.tokenize(message.raw, charmap, { bankId = StartupSources.TITLE_MESSAGE_BANK, messageId = 0 })
  if tokens == nil then
    sourceError("title prompt message could not be tokenized", { error = tostring(tokenizeError) })
  end
  tokens = assert(tokens) ---@type FieldMessageText.Token[]
  local parsedText = FieldMessageText.tokensToText(tokens)
  if parsedText ~= "{ALN_CENTER}TOUCH TO START" then
    sourceError("title prompt message differs from the retail centered start instruction", { text = parsedText })
  end
  -- The stored text is the extracted message after its alignment tag,
  -- not a retyped literal: the retail wording flows through untouched.
  local displayText = parsedText:sub(#"{ALN_CENTER}" + 1)
  assert(displayText ~= "", "title prompt carries no display text after its alignment tag")
  return {
    text = displayText,
    alignment = "center",
    tokens = tokens,
    color = StartupSources.titlePromptColor(versionId),
    flash = StartupSources.titlePromptFlash(),
  }
end

local titleProjection = StartupSources.titleProjection
local titleLighting = StartupSources.titleLighting

local function baseTexturePack(model, modelPack)
  local missing = {}
  for _, material in ipairs(model.materials) do
    if material.textureName and modelPack.textureByName[material.textureName] == nil then
      missing[material.textureName] = true
    end
  end
  if next(missing) then
    sourceError("title model TEX0 is missing a referenced base texture", { model = model.name, textures = missing })
  end
  return modelPack
end

local function titleGeometryPath(key)
  return "assets/generated/startup/title/geometry/" .. key .. ".g4gx"
end

local function titleTexturePath(key)
  return "assets/generated/startup/title/textures/" .. key .. ".g4tx"
end

local function rewriteAssetPaths(model)
  for _, batch in ipairs(model.dynamic.batches) do
    batch.geometry = ModelAsset.retargetGeometry(batch.geometry, titleGeometryPath)
  end
  for _, material in ipairs(model.materials) do
    if material.texture then
      material.texture = ModelAsset.retargetTexture(material.texture, titleTexturePath)
    end
    for _, variant in ipairs(material.variants or {}) do
      variant.texture = ModelAsset.retargetTexture(variant.texture, titleTexturePath)
    end
  end
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>
local function compile(romFs, versionId)
  assert(type(romFs) == "table" and type(romFs.openNarc) == "function", "title compilation requires a ROM filesystem")
  local resources = RESOURCES[versionId]
  if resources == nil then
    sourceError("unsupported title edition", { versionId = versionId })
  end
  resources = assert(resources)
  local archive, archiveError = romFs:openNarc(ARCHIVE)
  if archive == nil then
    error(archiveError, 0)
  end
  local dependencies = {}
  local modelBytes = readMember(archive, resources.model, "title-model", dependencies)
  local decodedModel, modelError = Nsbmd.decode(modelBytes, { alias = ARCHIVE, memberId = resources.model })
  if
    type(decodedModel) ~= "table"
    or type(decodedModel.models) ~= "table"
    or type(decodedModel.models[1]) ~= "table"
    or type(decodedModel.embeddedTextures) ~= "table"
  then
    sourceError("title model member is not a textured NSBMD", {
      archive = ARCHIVE,
      memberId = resources.model,
      error = tostring(modelError),
    })
  end
  decodedModel = assert(decodedModel)

  local clips = {} ---@type table<string, table<string, unknown>>
  local memberIds = { resources.model } ---@type integer[]
  for _, spec in ipairs(CLIPS) do
    local memberId = assert(resources.clips[spec.field])
    memberIds[#memberIds + 1] = memberId
    local bytes = readMember(archive, memberId, "title-" .. spec.field, dependencies)
    clips[spec.field] = compileClip(bytes, memberId, spec)
  end
  -- Retail soulsilver's title PAT0 carries no texture targets, so that
  -- edition has no pattern animation. The channel is omitted instead of
  -- published as a trackless clip the model contract rejects; every other
  -- title channel must stay animated.
  local patternTracks = assert(clips.pattern).tracks
  assert(type(patternTracks) == "table", "title pattern channel lost its tracks")
  if #patternTracks == 0 then
    clips.pattern = nil
  end
  local animationClips = { clips.joint, clips.srt }
  if clips.pattern ~= nil then
    animationClips[#animationClips + 1] = clips.pattern
  end
  animationClips[#animationClips + 1] = clips.color

  local modelData = assert(decodedModel.models[1])
  local modelTextures = assert(decodedModel.embeddedTextures)
  local basePack = baseTexturePack(modelData, modelTextures)
  local textures, meshes = {}, {}
  local model, unresolved = DynamicModelCompiler.compile(
    modelData,
    decodedModel,
    basePack,
    { clips = animationClips },
    {
      role = "startup-title-legendary",
      modelArchive = ARCHIVE,
      modelMemberId = resources.model,
      modelName = modelData.name,
      finalizeMeshes = true,
    },
    resources.model,
    textures,
    meshes
  )
  if #unresolved > 0 then
    sourceError("title model has unresolved material resources", {
      archive = ARCHIVE,
      memberId = resources.model,
      unresolved = unresolved,
    })
  end
  model.memberId = nil
  rewriteAssetPaths(model)
  ModelAsset.validate(model)

  memberIds[#memberIds + 1] = resources.sparkle.model
  memberIds[#memberIds + 1] = resources.sparkle.joint
  memberIds[#memberIds + 1] = resources.sparkle.pattern
  local sparkleModelBytes = readMember(archive, resources.sparkle.model, "title-sparkle-model", dependencies)
  local decodedSparkle, sparkleModelError = Nsbmd.decode(sparkleModelBytes, {
    alias = ARCHIVE,
    memberId = resources.sparkle.model,
  })
  if
    type(decodedSparkle) ~= "table"
    or type(decodedSparkle.models) ~= "table"
    or type(decodedSparkle.models[1]) ~= "table"
  then
    sourceError("title sparkle member is not an NSBMD model", {
      archive = ARCHIVE,
      memberId = resources.sparkle.model,
      error = tostring(sparkleModelError),
    })
  end
  decodedSparkle = assert(decodedSparkle)
  local sparkleClips = {
    joint = compileClip(
      readMember(archive, resources.sparkle.joint, "title-sparkle-joint", dependencies),
      resources.sparkle.joint,
      CLIPS[1]
    ),
    pattern = compileClip(
      readMember(archive, resources.sparkle.pattern, "title-sparkle-pattern", dependencies),
      resources.sparkle.pattern,
      CLIPS[3]
    ),
  }
  local sparkleData = assert(decodedSparkle.models[1])
  -- Lugia's sparkle mesh is untextured (one lambert material, no texture
  -- reference), so its NSBMD carries no embedded TEX0. An empty pack flows
  -- through: a genuinely referenced texture still fails at the unresolved
  -- check below.
  local sparkleTextures = decodedSparkle.embeddedTextures or { textureByName = {} }
  local sparkleModel, sparkleUnresolved = DynamicModelCompiler.compile(
    sparkleData,
    decodedSparkle,
    baseTexturePack(sparkleData, sparkleTextures),
    { clips = { sparkleClips.joint, sparkleClips.pattern } },
    {
      role = "startup-title-sparkle",
      modelArchive = ARCHIVE,
      modelMemberId = resources.sparkle.model,
      modelName = sparkleData.name,
      finalizeMeshes = true,
    },
    resources.sparkle.model,
    textures,
    meshes
  )
  if #sparkleUnresolved > 0 then
    sourceError("title sparkle model has unresolved material resources", {
      archive = ARCHIVE,
      memberId = resources.sparkle.model,
      unresolved = sparkleUnresolved,
    })
  end
  sparkleModel.memberId = nil
  rewriteAssetPaths(sparkleModel)
  ModelAsset.validate(sparkleModel)

  local files = {}
  for key, bank in pairs(meshes) do
    files[titleGeometryPath(key)] = finalizedData(bank, "geometry")
  end
  for key, bank in pairs(textures) do
    files[titleTexturePath(key)] = finalizedData(bank, "texture")
  end

  local surfaces = {}
  for role, spec in pairs(resources.surfaces) do
    surfaces[role] = compileSurface(archive, spec, role, dependencies, files)
  end
  local prompt = compilePrompt(romFs, versionId, dependencies)

  local romMetadata = assert(romFs:metadata())
  dependencies.versionId = versionId
  dependencies.romSha1 = assert(romMetadata.sha1)
  dependencies.modelMembers = memberIds
  return {
    manifest = {
      schema = DerivedAssetContract.startupTitle.schema,
      versionId = versionId,
      kind = "animated-title",
      legendary = resources.legendary,
      crySpeciesId = resources.crySpeciesId,
      sequence = "SEQ_GS_POKEMON_THEME",
      menuSelectSequence = "SEQ_SE_DP_SELECT",
      model = model,
      clips = clips,
      surfaces = surfaces,
      sparkle = { model = sparkleModel, clips = sparkleClips },
      timeline = StartupSources.titleTimeline(versionId),
      prompt = prompt,
      projection = titleProjection(),
      lighting = titleLighting(),
    },
    files = files,
    dependencies = dependencies,
    sourceHash = Hashing.hashLua(dependencies),
  }
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function TitleScreenCompiler.compile(romFs, versionId)
  local ok, result = pcall(compile, romFs, versionId)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  error(result, 0)
end

return TitleScreenCompiler
