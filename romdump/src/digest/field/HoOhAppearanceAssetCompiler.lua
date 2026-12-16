-- Compiles the source Clear Bell, corner-bell, and Ho-Oh models for the
-- Bell Tower roof cutscene.

local Errors = require("libs.errors.src.Errors")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local HoOhCinematicParts = require("libs.assets.src.field.HoOhCinematicParts")
local Hashing = require("romdump.src.digest.Hashing")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local LegendAppearanceCompiler = require("romdump.src.digest.field.LegendAppearanceCompiler")

local Compiler = {}
local function animationKind(format)
  if format == "NSBCA" then
    return "joint", "trs"
  elseif format == "NSBMA" then
    return "material", "color"
  elseif format == "NSBTP" then
    return "material", "pattern"
  end
  assert(format == "NSBTA", "unknown Ho-Oh animation format")
  return "material", "texsrt"
end

local function cinematicModelList(config)
  local models = {}
  for _, source in ipairs(config.models) do
    local animations = {}
    for _, animation in ipairs(source.animations) do
      local category, kind = animationKind(animation.format)
      animations[#animations + 1] = {
        memberId = animation.memberId,
        format = animation.format,
        id = animation.id,
        category = category,
        kind = kind,
      }
    end
    local entry = { id = source.id, memberId = source.memberId, animations = animations }
    models[#models + 1] = entry
  end
  for _, scene in ipairs(config.cinematicScenes) do
    for variant, memberId in ipairs(scene.modelMembers) do
      local animations = {}
      for index, format in ipairs(scene.animationFormats) do
        local category, kind = animationKind(format)
        animations[#animations + 1] = {
          memberId = memberId + index,
          format = format,
          id = string.format("cinematic.%s.%d.%s", scene.scene, variant - 1, kind),
          category = category,
          kind = kind,
        }
      end
      models[#models + 1] = {
        id = string.format("cinematic.%s.%d", scene.scene, variant - 1),
        memberId = memberId,
        animations = animations,
        cinematic = true,
      }
    end
  end
  return models
end

local function readMember(archive, archiveName, memberId)
  if memberId < 0 or memberId >= archive:memberCount() then
    Errors.raise("FIELD_EFFECT_SOURCE_MISSING", "Ho-Oh legend model member is unavailable", {
      archive = archiveName,
      memberId = memberId,
      count = archive:memberCount(),
    })
  end
  local bytes, err = archive:readMember(memberId)
  if bytes == nil then
    Errors.raise("FIELD_EFFECT_SOURCE_MISSING", "Ho-Oh legend model member could not be read", {
      archive = archiveName,
      memberId = memberId,
      error = tostring(err),
    })
  end
  return assert(bytes)
end

local function decodeG2d(archive, archiveName, memberId, decoder, label)
  local value, err = decoder(readMember(archive, archiveName, memberId), { label = archiveName .. ":" .. memberId })
  if value == nil then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "Ho-Oh leaf resource could not be decoded", {
      archive = archiveName,
      memberId = memberId,
      role = label,
      error = tostring(err),
    })
  end
  return assert(value)
end

local function compileLeaves(archive, textures, hashes, config, archiveName)
  local charData = decodeG2d(archive, archiveName, config.charMemberId, G2dDecoder.decodeChar, "character tiles")
  local palette = decodeG2d(archive, archiveName, config.paletteMemberId, G2dDecoder.decodePalette, "palette")
  hashes[#hashes + 1] = {
    archive = archiveName,
    memberId = config.charMemberId,
    sha1 = Hashing.sha1hex(readMember(archive, archiveName, config.charMemberId)),
  }
  hashes[#hashes + 1] = {
    archive = archiveName,
    memberId = config.paletteMemberId,
    sha1 = Hashing.sha1hex(readMember(archive, archiveName, config.paletteMemberId)),
  }
  local layers = {}
  for _, layerSource in ipairs(config.layers) do
    local layerName, memberIds = layerSource.name, layerSource.members
    local frames = {}
    for frameIndex, memberId in ipairs(memberIds) do
      local screen = decodeG2d(archive, archiveName, memberId, G2dDecoder.decodeScreen, layerName .. " tilemap")
      if screen.width ~= 256 or screen.height ~= 256 then
        Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "Ho-Oh leaf tilemap is not a 32 by 32 screen", {
          archive = archiveName,
          memberId = memberId,
          width = screen.width,
          height = screen.height,
        })
      end
      for _, entry in ipairs(screen.entries) do
        -- Retail loads this NCLR at VRAM offset 0xC0 (slot 6), but its
        -- resource contains palette bank 0, which the tilemap entries select.
        entry.palette = 0
      end
      local image = G2dRasterizer.renderScreen(charData, palette, screen, {
        asset = archiveName,
        member = memberId,
        role = layerName,
      })
      local raster = RasterEncoder.encode(image.width, image.height, image.pixels)
      local sha1 = Hashing.sha1hex(raster)
      textures[sha1] = { data = raster, width = image.width, height = image.height }
      hashes[#hashes + 1] = {
        archive = archiveName,
        memberId = memberId,
        sha1 = Hashing.sha1hex(readMember(archive, archiveName, memberId)),
      }
      frames[frameIndex] = { path = FieldEffectAssetCache.imagePath(sha1), width = image.width, height = image.height }
    end
    layers[layerName] = { frames = frames }
  end
  return layers
end

-- Publishes the eleven compiled models in parts: the core (five models, the
-- leaf overlay and the clip summary), and per cinematic shot one shared part
-- plus one overlay per variant. Variants that differ beyond the stored
-- strings fail the build (HoOhCinematicParts.split).
local function buildParts(models, leaves, config)
  local coreModels, frames = {}, {}
  for index = 1, #config.models do
    coreModels[index] = models[index]
    for _, clip in ipairs(models[index].animations) do
      frames[clip.id] = clip.frameCount
    end
  end
  local definitions, cinematic = {}, {}
  local cursor = #config.models
  for _, scene in ipairs(config.cinematicScenes) do
    local variantModels = {}
    for variant = 1, #scene.modelMembers do
      cursor = cursor + 1
      variantModels[variant] = models[cursor]
    end
    local shared, overlays = HoOhCinematicParts.split(scene.scene, variantModels)
    definitions[FieldEffectAssetCache.hoOhCinematicKind(scene.scene)] = shared
    local longest = 0
    for _, clip in ipairs(shared.animations) do
      longest = math.max(longest, clip.frameCount)
    end
    cinematic[scene.scene] = {}
    for variant, overlay in ipairs(overlays) do
      definitions[FieldEffectAssetCache.hoOhCinematicKind(scene.scene, variant - 1)] = overlay
      cinematic[scene.scene][variant] = longest
    end
  end
  definitions.ho_oh_appearance =
    { models = coreModels, leaves = leaves, clips = { frames = frames, cinematic = cinematic } }
  return definitions
end

function Compiler.compile(romFs, config)
  assert(romFs and romFs.openNarc, "Ho-Oh appearance compiler requires RomFs")
  assert(config and config.archive and config.cinematicArchive, "Ho-Oh appearance source selection is required")
  local models, meshes, textures, hashes = LegendAppearanceCompiler.compileModels(romFs, {
    archive = config.archive,
    cinematicArchive = config.cinematicArchive,
    label = "Ho-Oh",
    role = "field-effect-ho-oh-appearance",
    keyPrefix = "field-effect:ho-oh-appearance:",
    models = cinematicModelList(config),
  })
  local archive, err = romFs:openNarc(config.archive)
  if archive == nil then
    Errors.raise("FIELD_EFFECT_SOURCE_MISSING", "Ho-Oh legend source archive is unavailable", {
      archive = config.archive,
      error = tostring(err),
    })
  end
  local leaves = romFs.version
      and romFs:version() == "heartgold"
      and compileLeaves(assert(archive), textures, hashes, config.leaf, config.archive)
    or nil
  return {
    definitions = buildParts(models, leaves, config),
    meshes = meshes,
    textures = textures,
    memberHashes = hashes,
  }
end

return Compiler
