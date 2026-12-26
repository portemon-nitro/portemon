-- Readiness and paths for the derived battle presentation class. The
-- global manifest stages apart from scenes: one lazy scene artifact owns
-- the exact composed source scene for one context, while portrait pages
-- stay owned by the mon class and audio banks by the audio class. A launch
-- demand names exactly its scene, its portrait selectors, and its audio
-- roles/banks/cries; readiness means every named artifact validates for
-- the staged files, never mere marker presence. Paths are cache-relative;
-- all IO goes through a CacheFs. No ROM handle is retained and no LOVE
-- image is allocated to report readiness.
--
-- The background/terrain/time key lists below are the runtime-owned
-- semantic scene selectors behind demand construction. The producer owns
-- the archive/member mapping behind them and never leaks it here.

---@class BattlePresentationCache
local BattlePresentationCache = {}

---@class BattlePresentationEffect
---@field schema string
---@field key string
---@field catalogIdentity string
---@field program table<string, unknown>
---@field dependencies string[]
---@field resources table<string, table<string, unknown>>
---@field requiredContext table<string, unknown>
---@field displayPolicy string

local Contract = require("libs.assets.src.DerivedAssetContract")
local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
local MonAssetSchema = require("libs.assets.src.MonAssetSchema")
local MonCache = require("libs.assets.src.MonCache")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local Validate = require("libs.assets.src.Validate")

local function rasterDimensions(bytes)
  if type(bytes) ~= "string" then
    return nil, nil
  end
  local ok, raster = pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
  if not ok or raster == nil then
    return nil, nil
  end
  return raster.width, raster.height
end

BattlePresentationCache.MANIFEST_SCHEMA = Contract.battlePresentation.schema
BattlePresentationCache.SCENE_SCHEMA = Contract.battlePresentation.sceneSchema

local DATA_DIR = "data/generated/battle"
local ASSET_DIR = "assets/generated/battle"

BattlePresentationCache.BACKGROUNDS = {
  "general",
  "ocean",
  "city",
  "forest",
  "mountain",
  "snow",
  "building_1",
  "building_2",
  "building_3",
  "cave_1",
  "cave_2",
  "cave_3",
  "will",
  "koga",
  "bruno",
  "karen",
  "lance",
  "distortion_world",
}

BattlePresentationCache.TERRAINS = {
  "plain",
  "sand",
  "grass",
  "puddle",
  "mountain",
  "cave",
  "snow",
  "water",
  "ice",
  "building",
  "great_marsh",
  "unknown",
  "will",
  "koga",
  "bruno",
  "karen",
  "lance",
  "distortion_world",
}

BattlePresentationCache.TIMES = { "day", "evening", "night" }

-- The first six backgrounds (through snow) are outdoor: their palettes
-- follow the time of day. Every other background plays under its
-- interior day band.
BattlePresentationCache.OUTDOOR_BACKGROUND_COUNT = 6

---@param background string
---@return boolean true for the outdoor backgrounds whose scenes follow the time band
function BattlePresentationCache.isOutdoorBackground(background)
  for index = 1, BattlePresentationCache.OUTDOOR_BACKGROUND_COUNT do
    if BattlePresentationCache.BACKGROUNDS[index] == background then
      return true
    end
  end
  return false
end

-- Default battle terrain per background when the standing tile names no
-- special class (FieldSystem_GetTerrainFromStandingTile precedence in
-- the source battle setup).
BattlePresentationCache.DEFAULT_BATTLE_TERRAINS = {
  general = "plain",
  ocean = "water",
  city = "building",
  forest = "grass",
  mountain = "mountain",
  snow = "snow",
  building_1 = "building",
  building_2 = "building",
  building_3 = "building",
  cave_1 = "cave",
  cave_2 = "cave",
  cave_3 = "cave",
  will = "will",
  koga = "koga",
  bruno = "bruno",
  karen = "karen",
  lance = "lance",
  distortion_world = "distortion_world",
}

-- Terrain classes a standing tile can select over the background
-- default, in source precedence order.
BattlePresentationCache.STANDING_TERRAINS = { "ice", "grass", "sand", "snow", "great_marsh", "cave", "water" }

-- Every scene key battle selection can produce: each background's own
-- default terrain plus every standing terrain, under every time band
-- for outdoor backgrounds and the day band only elsewhere. This is the
-- one enumeration the producer's complete scope and the field's scene
-- demand both derive from.
---@return string[] scene keys in background, terrain, then time order
function BattlePresentationCache.battleSceneKeys()
  local keys = {}
  for _, background in ipairs(BattlePresentationCache.BACKGROUNDS) do
    local terrains = { BattlePresentationCache.DEFAULT_BATTLE_TERRAINS[background] }
    for _, terrain in ipairs(BattlePresentationCache.STANDING_TERRAINS) do
      if terrain ~= terrains[1] then
        terrains[#terrains + 1] = terrain
      end
    end
    local times = BattlePresentationCache.isOutdoorBackground(background) and BattlePresentationCache.TIMES or { "day" }
    for _, terrain in ipairs(terrains) do
      for _, time in ipairs(times) do
        keys[#keys + 1] = BattlePresentationCache.sceneKey(background, terrain, time)
      end
    end
  end
  return keys
end

---@class BattlePresentationCache.SceneResource
---@field key string semantic resource identity
---@field path string generated cache path
---@field format string normalized payload format

---@class BattlePresentationCache.SourceIndices
---@field path string cache-relative raw RGBA8 source-index map
---@field format "source-index-rgba8"
---@field plane "mainObj"|"subBg"|"subObj" native palette plane
---@field width integer
---@field height integer
---@field variants table<string, { path: string, firstSlot: integer }> physical source-index layouts by palette variant

---@class BattlePresentationCache.SafariProjectileFrame
---@field drawableKey string semantic projectile frame identity
---@field image string staged frame image path
---@field width integer staged frame width in source pixels
---@field height integer staged frame height in source pixels
---@field durationTicks integer source frame duration in ticks

---@class BattlePresentationCache.SafariProjectileClip
---@field playMode string source animation play mode
---@field loopStartFrameIdx integer zero-based source loop start frame
---@field frames BattlePresentationCache.SafariProjectileFrame[] source cells in order

---@class BattlePresentationCache.SafariProjectileRecord
---@field flight BattlePresentationCache.SafariProjectileClip airborne source sequence
---@field landed BattlePresentationCache.SafariProjectileClip landed source sequence

---@class BattlePresentationCache.MenuPatchSourceIndices
---@field path string cache-relative raw RGBA8 source-index map
---@field format "source-index-rgba8"
---@field plane "subBg"
---@field width integer
---@field height integer

---@class BattlePresentationCache.SceneLayer
---@field key string semantic layer identity
---@field backing { width: integer, height: integer, mapWidth: integer, mapHeight: integer }
---@field viewport { x: integer, y: integer, width: integer, height: integer }
---@field scroll { x: integer, y: integer }
---@field characters BattlePresentationCache.SceneResource
---@field baseCharacters BattlePresentationCache.SceneResource unbaked 8bpp intro characters for palette fades
---@field map BattlePresentationCache.SceneResource
---@field palette BattlePresentationCache.SceneResource

---@class BattlePresentationCache.EncounterParticleTexture
---@field id integer texture id the set's emitters, children, and texture animations name
---@field width integer
---@field height integer
---@field image string cache-relative staged G4IM path
---@field sampler? { wrapX: string, wrapY: string, minFilter: string, magFilter: string } staged SPL sampler state (wrap values clamp, repeat, or mirroredrepeat)

---@class BattlePresentationCache.EncounterParticleSet
---@field startTick integer encounter animation tick the set starts on
---@field emitters table<string, unknown>[] compiled emitter records
---@field textures BattlePresentationCache.EncounterParticleTexture[]

---@class BattlePresentationCache.BallParticleSet
---@field emitters table<string, unknown>[] compiled emitter records
---@field textures BattlePresentationCache.EncounterParticleTexture[]

---@class BattlePresentationCache.EvolutionParticleSet
---@field emitters table<string, unknown>[] retail EvolutionScene emitters, in source order
---@field textures BattlePresentationCache.EncounterParticleTexture[] staged texture metadata

---@class BattlePresentationCache.EvolutionGraphicsImage
---@field image string cache-relative staged 256×192 G4IM raster
---@field width integer
---@field height integer

---@class BattlePresentationCache.EvolutionGraphics
---@field main BattlePresentationCache.EvolutionGraphicsImage visible main-screen background
---@field sub BattlePresentationCache.EvolutionGraphicsImage visible sub-screen background
---@field menu BattlePresentationCache.EvolutionGraphicsImage lower menu background enabled during evolution menus
---@field menuTextPalette { colors: table[] } source palette bank for EvolutionScene menu text
---@field cursor { animations: { idle: { playMode: string, loopStartFrameIdx: integer, frames: { drawableKey: string, image: string, width: integer, height: integer, rasterOffset: { x: number, y: number }, durationTicks: integer, sourceFrame: integer, userAttr: integer }[] }, select: { playMode: string, loopStartFrameIdx: integer, frames: { drawableKey: string, image: string, width: integer, height: integer, rasterOffset: { x: number, y: number }, durationTicks: integer, sourceFrame: integer, userAttr: integer }[] } } } animated menu cursor sprite

-- The ball particles of one ball: its send-out sparkle, its opening burst,
-- and the shared generic burst (with the burst's capture-click emitter and
-- its start tick after the ball begins opening). Absent for balls whose
-- source members use unsupported draw kinds.
---@class BattlePresentationCache.BallParticles
---@field seal BattlePresentationCache.BallParticleSet
---@field burst BattlePresentationCache.BallParticleSet
---@field genericBurst BattlePresentationCache.BallParticleSet shared generic burst the recall mode-5 open plays
---@field clickEmitter integer burst emitter the capture click plays alone and the opening burst skips
---@field burstStartTick integer ticks after the ball starts opening until the burst emits

---@class BattlePresentationCache.BallOpening
---@field playMode string source play mode of the opening animation
---@field loopStartFrameIdx integer
---@field frames { drawableKey: string, image: string, width: integer, height: integer, durationTicks: integer, sourceIndices: BattlePresentationCache.SourceIndices }[]

---@class BattlePresentationCache.BallEntry
---@field frames { drawableKey: string, image: string, width: integer, height: integer, durationTicks: integer, sourceIndices: BattlePresentationCache.SourceIndices }[]
---@field opening BattlePresentationCache.BallOpening
---@field fadeColor integer
---@field particles BattlePresentationCache.BallParticles|nil

---@class BattlePresentationCache.TrainerPictureEntry
---@field drawableKey string
---@field image string cache-relative staged G4IM path
---@field width integer
---@field height integer
---@field rasterOffset { x: integer, y: integer }
---@field animation table<string, unknown> source trainer animation sequences and frames
---@field throwOffsets table<string, unknown> source throw anchor offsets

---@class BattlePresentationCache.TrainerPictureRecord
---@field schema string
---@field selector string
---@field catalogIdentity string
---@field entry BattlePresentationCache.TrainerPictureEntry

---@class BattlePresentationCache.BallRecord
---@field schema string
---@field selector string
---@field catalogIdentity string
---@field entry BattlePresentationCache.BallEntry

---@class BattlePresentationCache.EvolutionRecord
---@field schema string
---@field kind string
---@field catalogIdentity string
---@field particles BattlePresentationCache.EvolutionParticleSet
---@field graphics BattlePresentationCache.EvolutionGraphics

---@class BattlePresentationCache.SceneRecord
---@field schema string
---@field key string
---@field background string
---@field terrain string
---@field time string
---@field canvasWidth integer
---@field canvasHeight integer
---@field viewport { x: integer, y: integer, width: integer, height: integer }
---@field layers BattlePresentationCache.SceneLayer[]
---@field imagePath string
---@field introLayer { image: string, width: integer, height: integer }
---@field terrainSprites table<string, { image: string, width: integer, height: integer, origin: { x: integer, y: integer }, sourceIndices: BattlePresentationCache.SourceIndices }>
---@field paletteSource { key: string, path: string, format: string }
---@field encounterParticles BattlePresentationCache.EncounterParticleSet[] the two retail terrain emitter sets in start order

---@return string
function BattlePresentationCache.dir()
  return DATA_DIR
end

---@return string
function BattlePresentationCache.assetDir()
  return ASSET_DIR
end

---@return string cache-relative staged global manifest path
function BattlePresentationCache.manifestPath()
  return DATA_DIR .. "/battle_presentation.lua"
end

---@return string cache-relative producer provenance path
function BattlePresentationCache.provenancePath()
  return DATA_DIR .. "/battle_presentation_provenance.lua"
end

---@return string cache-relative global completion marker path
function BattlePresentationCache.markerPath()
  return DATA_DIR .. "/battle_presentation.complete"
end

---@param name string staged slice name without extension
---@return string cache-relative staged slice image path
function BattlePresentationCache.globalImagePath(name)
  assert(type(name) == "string" and name ~= "", "global image name is required")
  assert(name:find("/", 1, true) == nil, "global image names stay flat: " .. name)
  return ASSET_DIR .. "/" .. name .. ".g4im"
end

---@param name string staged lower-screen image name without extension
---@return string cache-relative raw RGBA8 source-index map path
function BattlePresentationCache.globalSourceIndexPath(name)
  assert(type(name) == "string" and name ~= "", "global source-index name is required")
  assert(name:find("/", 1, true) == nil, "global source-index names stay flat: " .. name)
  return ASSET_DIR .. "/" .. name .. ".source-index.rgba8"
end

---@param slug string party page slug after "party:page/", e.g. "summary"
---@param layer integer 1 or 2 LoadPageTilemaps tilemap layer
---@return string cache-relative staged party page layer image path
function BattlePresentationCache.partyPageImagePath(slug, layer)
  assert(
    type(slug) == "string" and slug:match("^[a-z][a-z%-]*$") ~= nil,
    "party page slugs are path-safe: " .. tostring(slug)
  )
  assert(layer == 1 or layer == 2, "party pages stage their two tilemap layers")
  return BattlePresentationCache.globalImagePath("party-page-" .. slug .. "-" .. layer)
end

---@param button integer BattlePartyButton order 0-33
---@param frame integer zero-based staged face frame
---@param variant string "self" or "partner" mon button variant
---@return string cache-relative staged party button face image path
function BattlePresentationCache.partyButtonImagePath(button, frame, variant)
  assert(
    type(button) == "number" and button % 1 == 0 and button >= 0 and button <= 33,
    "party button faces name their button"
  )
  assert(
    type(frame) == "number" and frame % 1 == 0 and frame >= 0 and frame <= 3,
    "party button faces name their frame"
  )
  assert(variant == "self" or variant == "partner", "party button faces name their variant")
  local suffix = variant == "partner" and "p" or ""
  return BattlePresentationCache.globalImagePath(("party-button-%d-%d%s"):format(button, frame, suffix))
end

---@param resourceKey string semantic resource key
---@return string cache-relative staged decoded resource path
function BattlePresentationCache.globalResourcePath(resourceKey)
  assert(type(resourceKey) == "string" and resourceKey ~= "", "global resource key is required")
  assert(resourceKey:match("^[a-z0-9][a-z0-9/_-]*$") ~= nil, "global resource keys are path-safe")
  return DATA_DIR .. "/resources/" .. resourceKey .. ".lua"
end

---@param sceneKey string semantic scene key
---@return string file-safe scene file stem
local function sceneStem(sceneKey)
  assert(type(sceneKey) == "string" and sceneKey ~= "", "scene keys are non-empty strings")
  local stem, slashes = sceneKey:gsub("/", "-")
  assert(slashes == 2, "scene keys join background, terrain, and time: " .. sceneKey)
  return stem
end

---@param sceneKey string semantic scene key
---@return string cache-relative staged scene record path
function BattlePresentationCache.scenePath(sceneKey)
  return DATA_DIR .. "/scenes/" .. sceneStem(sceneKey) .. ".lua"
end

---@param sceneKey string semantic scene key
---@return string cache-relative staged scene image path
function BattlePresentationCache.sceneImagePath(sceneKey)
  return ASSET_DIR .. "/scenes/" .. sceneStem(sceneKey) .. ".g4im"
end

---@param sceneKey string semantic scene key
---@return string cache-relative staged unbaked intro BG3 image path
function BattlePresentationCache.sceneIntroImagePath(sceneKey)
  return ASSET_DIR .. "/scenes/" .. sceneStem(sceneKey) .. "-intro.g4im"
end

---@param sceneKey string semantic scene key
---@param side "player"|"foe" terrain OBJ side
---@return string cache-relative staged terrain OBJ image path
function BattlePresentationCache.sceneTerrainSpritePath(sceneKey, side)
  assert(side == "player" or side == "foe", "terrain sprite side is player or foe")
  return ASSET_DIR .. "/scenes/" .. sceneStem(sceneKey) .. "-terrain-" .. side .. ".g4im"
end

---@param sceneKey string semantic scene key
---@param side "player"|"foe" terrain OBJ side
---@return string cache-relative raw RGBA8 source-index map path
function BattlePresentationCache.sceneTerrainSourceIndexPath(sceneKey, side)
  assert(side == "player" or side == "foe", "terrain source-index side is player or foe")
  return ASSET_DIR .. "/scenes/" .. sceneStem(sceneKey) .. "-terrain-" .. side .. "-source-index.rgba8"
end

---@param sceneKey string semantic scene key
---@param side "player"|"foe" terrain OBJ side
---@param firstSlot integer physical MAIN_OBJ slot the variant indices start at
---@return string cache-relative raw RGBA8 source-index map path for one physical slot variant
---@return integer substitution count
function BattlePresentationCache.sceneTerrainSourceIndexVariantPath(sceneKey, side, firstSlot)
  assert(side == "player" or side == "foe", "terrain source-index side is player or foe")
  assert(
    type(firstSlot) == "number" and firstSlot % 1 == 0 and firstSlot >= 0,
    "terrain source-index variant names its slot"
  )
  return BattlePresentationCache.sceneTerrainSourceIndexPath(sceneKey, side)
    :gsub("%.rgba8$", "-slot-" .. tostring(firstSlot) .. ".rgba8")
end

---@param sceneKey string semantic scene key
---@return string cache-relative native encounter palette source path
function BattlePresentationCache.scenePaletteSourcePath(sceneKey)
  return DATA_DIR .. "/scenes/" .. sceneStem(sceneKey) .. ".native-palettes.lua"
end

---@param itemKey string semantic ball key
---@param kind "seal"|"burst"|"genericBurst" ball particle set
---@param textureId integer texture id within the set
---@return string cache-relative staged ball particle texture image path
function BattlePresentationCache.ballParticleTexturePath(itemKey, kind, textureId)
  assert(type(itemKey) == "string" and itemKey:match("^[A-Z][A-Z0-9_]*$"), "ball particle textures name a ball key")
  assert(kind == "seal" or kind == "burst" or kind == "genericBurst", "ball particle sets are seal, burst, or generic")
  assert(
    type(textureId) == "number" and textureId % 1 == 0 and textureId >= 0,
    "particle texture ids are non-negative integers"
  )
  return ASSET_DIR .. "/battle-ball-particles-" .. itemKey:lower() .. "-" .. kind .. "-" .. textureId .. ".g4im"
end

---@param sceneKey string semantic scene key
---@param setIndex integer 1-based encounter emitter set, in start order
---@param textureId integer texture id within the set
---@return string cache-relative staged encounter particle texture image path
function BattlePresentationCache.sceneParticleTexturePath(sceneKey, setIndex, textureId)
  assert(setIndex == 1 or setIndex == 2, "encounter particle sets are numbered 1 and 2")
  assert(
    type(textureId) == "number" and textureId % 1 == 0 and textureId >= 0,
    "particle texture ids are non-negative integers"
  )
  return ASSET_DIR .. "/scenes/" .. sceneStem(sceneKey) .. "-particles-" .. setIndex .. "-" .. textureId .. ".g4im"
end

---@param textureId integer source texture id
---@return string cache-relative evolution particle texture G4IM path
function BattlePresentationCache.evolutionParticleTexturePath(textureId)
  assert(
    type(textureId) == "number" and textureId % 1 == 0 and textureId >= 0,
    "evolution particle texture ids are non-negative integers"
  )
  return ASSET_DIR .. "/evolution-particles-" .. textureId .. ".g4im"
end

---@param layer "main"|"sub"|"menu" visible evolution screen layer
---@return string cache-relative staged EvolutionScene background G4IM path
function BattlePresentationCache.evolutionGraphicsPath(layer)
  assert(layer == "main" or layer == "sub" or layer == "menu", "evolution graphics name a retail screen layer")
  return ASSET_DIR .. "/evolution-" .. layer .. ".g4im"
end

---@param animationRole "idle"|"select" semantic cursor animation role
---@param sourceFrame integer zero-based source animation frame index
---@return string cache-relative staged EvolutionScene cursor frame G4IM path
function BattlePresentationCache.evolutionCursorFramePath(animationRole, sourceFrame)
  assert(animationRole == "idle" or animationRole == "select", "evolution cursor names a supported animation role")
  assert(
    type(sourceFrame) == "number" and sourceFrame % 1 == 0 and sourceFrame >= 0,
    "evolution cursor frames are zero-based non-negative integers"
  )
  return ASSET_DIR .. "/evolution-cursor-" .. animationRole .. "-" .. sourceFrame .. ".g4im"
end

---@param sceneKey string semantic scene key
---@return string cache-relative native BG3 character payload path
function BattlePresentationCache.sceneCharactersPath(sceneKey)
  return DATA_DIR .. "/scenes/" .. sceneStem(sceneKey) .. ".bg3.chars"
end

---@param sceneKey string semantic scene key
---@return string cache-relative normalized BG3 tilemap path
function BattlePresentationCache.sceneMapPath(sceneKey)
  return DATA_DIR .. "/scenes/" .. sceneStem(sceneKey) .. ".bg3.map.lua"
end

---@param sceneKey string semantic scene key
---@return string cache-relative normalized BG3 palette path
function BattlePresentationCache.scenePalettePath(sceneKey)
  return DATA_DIR .. "/scenes/" .. sceneStem(sceneKey) .. ".bg3.palette.lua"
end

---@param sceneKey string semantic scene key
---@return string cache-relative unbaked intro BG3 character payload path
function BattlePresentationCache.sceneIntroCharactersPath(sceneKey)
  return DATA_DIR .. "/scenes/" .. sceneStem(sceneKey) .. "-intro.bg3.chars"
end

---@param sceneKey string semantic scene key
---@return string cache-relative build provenance path
function BattlePresentationCache.sceneProvenancePath(sceneKey)
  return DATA_DIR .. "/provenance/scenes/" .. sceneStem(sceneKey) .. ".lua"
end

---@param sceneKey string semantic scene key
---@return string cache-relative scene completion marker path
function BattlePresentationCache.sceneMarkerPath(sceneKey)
  return DATA_DIR .. "/scenes/" .. sceneStem(sceneKey) .. ".complete"
end

---@param effectKey string semantic effect key without slashes
---@return string cache-relative staged effect record path
function BattlePresentationCache.effectPath(effectKey)
  assert(type(effectKey) == "string" and effectKey ~= "", "effect keys are non-empty strings")
  assert(effectKey:find("/", 1, true) == nil, "effect keys stay flat: " .. effectKey)
  return DATA_DIR .. "/effects/" .. effectKey .. ".lua"
end

---@param effectKey string semantic effect key without slashes
---@return string cache-relative effect completion marker path
function BattlePresentationCache.effectMarkerPath(effectKey)
  assert(type(effectKey) == "string" and effectKey ~= "", "effect keys are non-empty strings")
  assert(effectKey:find("/", 1, true) == nil, "effect keys stay flat: " .. effectKey)
  return DATA_DIR .. "/effects/" .. effectKey .. ".complete"
end

---@param romSha1 string
---@param depHash string
---@return string
function BattlePresentationCache.marker(romSha1, depHash)
  return string.format("%s:%s:%s", Contract.battlePresentation.cacheFormat, romSha1, depHash)
end

---@param background string
---@param terrain string
---@param time string
---@return string canonical semantic scene key
function BattlePresentationCache.sceneKey(background, terrain, time)
  return background .. "/" .. terrain .. "/" .. time
end

local backgroundSet = {}
for _, background in ipairs(BattlePresentationCache.BACKGROUNDS) do
  backgroundSet[background] = true
end

local terrainSet = {}
for _, terrain in ipairs(BattlePresentationCache.TERRAINS) do
  terrainSet[terrain] = true
end

local timeSet = {}
for _, time in ipairs(BattlePresentationCache.TIMES) do
  timeSet[time] = true
end

---@param key string
---@return { background: string, terrain: string, time: string }|nil
function BattlePresentationCache.parseSceneKey(key)
  if type(key) ~= "string" then
    return nil
  end
  local background, terrain, time = key:match("^([^/]+)/([^/]+)/([^/]+)$")
  if background == nil or backgroundSet[background] == nil then
    return nil
  end
  if terrain == nil or terrainSet[terrain] == nil then
    return nil
  end
  if time == nil or timeSet[time] == nil then
    return nil
  end
  return { background = background, terrain = terrain, time = time }
end

---@param key string
---@return boolean
function BattlePresentationCache.validateSceneKey(key)
  return BattlePresentationCache.parseSceneKey(key) ~= nil
end

-- Every ordinary background/terrain/time combination in deterministic
-- order: backgrounds, then terrains, then times.
---@return { key: string, background: string, terrain: string, time: string }[]
function BattlePresentationCache.sceneInventory()
  local inventory = {}
  for _, background in ipairs(BattlePresentationCache.BACKGROUNDS) do
    for _, terrain in ipairs(BattlePresentationCache.TERRAINS) do
      for _, time in ipairs(BattlePresentationCache.TIMES) do
        inventory[#inventory + 1] = {
          key = background .. "/" .. terrain .. "/" .. time,
          background = background,
          terrain = terrain,
          time = time,
        }
      end
    end
  end
  return inventory
end

-- The planning manifest behind demand construction on an unstaged cache:
-- the scene inventory without dump-verified roles. Only a staged manifest
-- proves roles; planning data never reads as ready.
---@param versionId string
---@return { schema: string, version: { id: string, language: string }, verified: boolean, scenes: { key: string, background: string, terrain: string, time: string }[] } planning manifest
local function planningManifest(versionId)
  assert(type(versionId) == "string" and versionId ~= "", "planning requires a version identity")
  return {
    schema = BattlePresentationCache.MANIFEST_SCHEMA,
    version = { id = versionId, language = "en" },
    verified = false,
    scenes = BattlePresentationCache.sceneInventory(),
  }
end

-- Strict audit readback behind every explicit readiness check: the staged
-- record must parse as a table, satisfy its schema, and name the requested
-- identity. Runtime loads below intentionally skip these checks; an audit
-- never treats a successful load as proof of validity.
---@param cacheFs CacheFs
---@param sceneKey string
---@return BattlePresentationCache.SceneRecord|nil
local function strictSceneRecord(cacheFs, sceneKey)
  if BattlePresentationCache.parseSceneKey(sceneKey) == nil then
    return nil
  end
  local record = cacheFs:loadLua(BattlePresentationCache.scenePath(sceneKey))
  if type(record) ~= "table" or not pcall(BattlePresentationSchema.assertScene, record) then
    return nil
  end
  if record.key ~= sceneKey then
    return nil
  end
  return record
end

---@param cacheFs CacheFs
---@param selector string
---@return BattlePresentationCache.TrainerPictureRecord|nil
local function strictTrainerPictureRecord(cacheFs, selector)
  if
    type(selector) ~= "string"
    or (selector:match("^front:[A-Z][A-Z0-9_]*$") == nil and selector:match("^back:[A-Z][A-Z0-9_]*$") == nil)
  then
    return nil
  end
  local record = cacheFs:loadLua(BattlePresentationCache.trainerPicturePath(selector))
  if type(record) ~= "table" or not pcall(BattlePresentationSchema.assertTrainerPicture, record) then
    return nil
  end
  if record.selector ~= selector then
    return nil
  end
  return record
end

---@param cacheFs CacheFs
---@param selector string
---@return BattlePresentationCache.BallRecord|nil
local function strictBallRecord(cacheFs, selector)
  if type(selector) ~= "string" or selector:match("^ball:[A-Z][A-Z0-9_]*$") == nil then
    return nil
  end
  local record = cacheFs:loadLua(BattlePresentationCache.ballPath(selector))
  if type(record) ~= "table" or not pcall(BattlePresentationSchema.assertBall, record) then
    return nil
  end
  if record.selector ~= selector then
    return nil
  end
  return record
end

---@param cacheFs CacheFs
---@return BattlePresentationCache.EvolutionRecord|nil
local function strictEvolutionRecord(cacheFs)
  local record = cacheFs:loadLua(BattlePresentationCache.evolutionPath())
  if type(record) ~= "table" or not pcall(BattlePresentationSchema.assertEvolution, record) then
    return nil
  end
  return record
end

---@param cacheFs CacheFs
---@param effectKey string
---@return BattlePresentationEffect|nil
local function strictEffectRecord(cacheFs, effectKey)
  if type(effectKey) ~= "string" or effectKey == "" or effectKey:find("/", 1, true) ~= nil then
    return nil
  end
  local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
  local record = cacheFs:loadLua(BattlePresentationCache.effectPath(effectKey))
  if type(record) ~= "table" or not pcall(BattleAnimationSchema.assertEffect, record) then
    return nil
  end
  if record.key ~= effectKey then
    return nil
  end
  return record
end

-- Trusted runtime load: a staged manifest table whose verified flag marks
-- the published family, else the planning inventory so demands stay
-- constructible before staging. Content edits never redirect the load:
-- the verified flag tells staged roles apart from planning data.
---@param cacheFs CacheFs
---@return { schema: string, version: { id: string, language: string }, verified: boolean, scenes: { key: string, background: string, terrain: string, time: string }[], audioRoles?: { wild: string, trainer: string, rival: string, select: string, cries: string }, evolutionParticles?: BattlePresentationCache.EvolutionParticleSet, evolutionGraphics?: BattlePresentationCache.EvolutionGraphics } global or planning manifest
function BattlePresentationCache.load(cacheFs)
  assert(cacheFs ~= nil, "presentation loading requires a cache filesystem")
  local staged = cacheFs:loadLua(BattlePresentationCache.manifestPath())
  if type(staged) == "table" and staged.verified == true then
    return staged
  end
  return planningManifest(assert(cacheFs.versionId, "presentation loading requires a versioned cache"))
end

-- Returns the source-normalized EvolutionScene particle set from the
-- standalone evolution leaf record. An unstaged leaf has no playable
-- particle payload.
---@param cacheFs CacheFs
---@return BattlePresentationCache.EvolutionParticleSet|nil particles
function BattlePresentationCache.loadEvolutionParticles(cacheFs)
  local record, _ = BattlePresentationCache.loadEvolution(cacheFs)
  if record == nil then
    return nil
  end
  return record.particles
end

-- Returns screen-sized EvolutionScene BG rasters from the standalone
-- evolution leaf record.
---@param cacheFs CacheFs
---@return BattlePresentationCache.EvolutionGraphics|nil graphics
function BattlePresentationCache.loadEvolutionGraphics(cacheFs)
  local record, _ = BattlePresentationCache.loadEvolution(cacheFs)
  if record == nil then
    return nil
  end
  return record.graphics
end

-- Checks the particle texture closure behind the evolution leaf marker.
---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean ready
function BattlePresentationCache.isEvolutionParticlesReady(cacheFs, expectedMarker)
  if cacheFs:read(BattlePresentationCache.evolutionMarkerPath()) ~= expectedMarker then
    return false
  end
  local record = strictEvolutionRecord(cacheFs)
  if record == nil then
    return false
  end
  local particles = record.particles
  if particles == nil then
    return false
  end
  for _, texture in ipairs(particles.textures) do
    local bytes = cacheFs:read(texture.image)
    if type(bytes) ~= "string" then
      return false
    end
    local width, height = rasterDimensions(bytes)
    if width ~= texture.width or height ~= texture.height then
      return false
    end
  end
  return true
end

-- Checks the visible main, sub, and menu EvolutionScene BG images behind
-- the exact evolution leaf marker and validated leaf record.
---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean ready
function BattlePresentationCache.isEvolutionGraphicsReady(cacheFs, expectedMarker)
  if cacheFs:read(BattlePresentationCache.evolutionMarkerPath()) ~= expectedMarker then
    return false
  end
  local record = strictEvolutionRecord(cacheFs)
  if record == nil then
    return false
  end
  local graphics = record.graphics
  if graphics == nil then
    return false
  end
  local function checkImage(image)
    local bytes = cacheFs:read(image.image)
    if type(bytes) ~= "string" then
      return false
    end
    local width, height = rasterDimensions(bytes)
    if width ~= image.width or height ~= image.height then
      return false
    end
    return true
  end
  for _, layer in ipairs({ "main", "sub", "menu" }) do
    if not checkImage(graphics[layer]) then
      return false
    end
  end
  for _, animationRole in ipairs({ "idle", "select" }) do
    for _, frame in ipairs(graphics.cursor.animations[animationRole].frames) do
      if not checkImage(frame) then
        return false
      end
    end
  end
  return true
end

-- Trusted runtime load of one staged scene record: any readable table
-- staged under the requested key is returned unchanged. Schema and key
-- agreement are explicit audit work, never a load gate. A missing or
-- unreadable record is pending, never a fallback scene.
---@param cacheFs CacheFs
---@param sceneKey string
---@return BattlePresentationCache.SceneRecord|nil scene record
---@return unknown|nil reason
function BattlePresentationCache.loadScene(cacheFs, sceneKey)
  assert(cacheFs ~= nil, "scene loading requires a cache filesystem")
  if BattlePresentationCache.parseSceneKey(sceneKey) == nil then
    return nil, "unknown battle scene key: " .. tostring(sceneKey)
  end
  local record, loadErr = cacheFs:loadLua(BattlePresentationCache.scenePath(sceneKey))
  if type(record) ~= "table" then
    local reason = loadErr == nil and "no staged battle scene table" or tostring(loadErr)
    return nil, "no staged battle scene for " .. tostring(sceneKey) .. ": " .. reason
  end
  return record
end

---@param cacheFs CacheFs
---@param record BattlePresentationCache.SceneRecord validated scene record
---@return boolean
local function hasSceneLayerClosure(cacheFs, record)
  local layer = record.layers[1]
  local characters = cacheFs:read(layer.characters.path)
  if type(characters) ~= "string" or #characters ~= 65536 then
    return false
  end
  local baseCharacters = cacheFs:read(layer.baseCharacters.path)
  if type(baseCharacters) ~= "string" or #baseCharacters ~= 65536 then
    return false
  end
  local map = cacheFs:loadLua(layer.map.path)
  if
    type(map) ~= "table"
    or map.width ~= 512
    or map.height ~= 256
    or type(map.entries) ~= "table"
    or #map.entries ~= 2048
  then
    return false
  end
  for _, entry in ipairs(map.entries) do
    if
      type(entry) ~= "table"
      or type(entry.tile) ~= "number"
      or entry.tile % 1 ~= 0
      or entry.tile < 0
      or entry.tile > 1023
      or type(entry.flipH) ~= "boolean"
      or type(entry.flipV) ~= "boolean"
      or type(entry.palette) ~= "number"
      or entry.palette % 1 ~= 0
      or entry.palette < 0
      or entry.palette > 15
    then
      return false
    end
  end
  local palette = cacheFs:loadLua(layer.palette.path)
  if type(palette) ~= "table" or type(palette.colors) ~= "table" or #palette.colors ~= 256 then
    return false
  end
  for _, color in ipairs(palette.colors) do
    if
      type(color) ~= "table"
      or type(color.r) ~= "number"
      or color.r % 1 ~= 0
      or color.r < 0
      or color.r > 255
      or type(color.g) ~= "number"
      or color.g % 1 ~= 0
      or color.g < 0
      or color.g > 255
      or type(color.b) ~= "number"
      or color.b % 1 ~= 0
      or color.b < 0
      or color.b > 255
    then
      return false
    end
  end
  local paletteSource = cacheFs:loadLua(record.paletteSource.path)
  if type(paletteSource) ~= "table" then
    return false
  end
  local mainObjSources = paletteSource.mainObjSources
  if type(mainObjSources) ~= "table" then
    return false
  end
  for key, expectedSlot in pairs({ hud = 0, hudAuxiliary = 16, safariHud = 32, terrain = 32 }) do
    local source = mainObjSources[key]
    if
      type(source) ~= "table"
      or source.firstSlot ~= expectedSlot
      or type(source.words) ~= "table"
      or #source.words ~= 16
    then
      return false
    end
  end
  local function hasSlotRun(bytes, firstSlot, slotCount)
    for offset = 1, #bytes, 4 do
      local index = string.byte(bytes, offset)
      local green = string.byte(bytes, offset + 1)
      local blue = string.byte(bytes, offset + 2)
      local alpha = string.byte(bytes, offset + 3)
      if
        green ~= 0
        or blue ~= 0
        or (alpha ~= 0 and alpha ~= 255)
        or (alpha == 255 and (index < firstSlot or index >= firstSlot + slotCount))
      then
        return false
      end
    end
    return true
  end
  for _, sprite in pairs(record.terrainSprites) do
    local sourceIndices = sprite.sourceIndices
    local bytes = cacheFs:read(sourceIndices.path)
    if type(bytes) ~= "string" or #bytes ~= sourceIndices.width * sourceIndices.height * 4 then
      return false
    end
    if not hasSlotRun(bytes, mainObjSources.terrain.firstSlot, #mainObjSources.terrain.words) then
      return false
    end
    -- The slot:48 safari variant is mandatory closure: without it a
    -- safari launch would assert at palette staging on a scene this
    -- readiness check just accepted.
    local variants = sourceIndices.variants
    if type(variants) ~= "table" then
      return false
    end
    local safariVariant = variants["slot:48"]
    if type(safariVariant) ~= "table" or safariVariant.firstSlot ~= 48 then
      return false
    end
    for _, variant in pairs(variants) do
      local variantBytes = cacheFs:read(variant.path)
      if type(variantBytes) ~= "string" or #variantBytes ~= sourceIndices.width * sourceIndices.height * 4 then
        return false
      end
      if not hasSlotRun(variantBytes, variant.firstSlot, 16) then
        return false
      end
    end
  end
  return true
end

local function hasSceneImageClosure(cacheFs, record)
  local intro = record.introLayer
  local width, height = rasterDimensions(cacheFs:read(intro.image))
  if width ~= intro.width or height ~= intro.height then
    return false
  end
  for _, sprite in pairs(record.terrainSprites) do
    width, height = rasterDimensions(cacheFs:read(sprite.image))
    if width ~= sprite.width or height ~= sprite.height then
      return false
    end
  end
  for _, set in ipairs(record.encounterParticles) do
    for _, texture in ipairs(set.textures) do
      width, height = rasterDimensions(cacheFs:read(texture.image))
      if width ~= texture.width or height ~= texture.height then
        return false
      end
    end
  end
  return true
end

---@param selectors unknown
---@return string[]|nil sorted deduplicated portrait selectors
---@return string|nil reason
local function checkSelectors(selectors)
  if type(selectors) ~= "table" or #selectors == 0 then
    return nil, "a battle demand requires its portrait selectors"
  end
  local seen = {}
  for _, selector in ipairs(selectors) do
    if type(selector) ~= "string" or selector == "" then
      return nil, "portrait selectors must be non-empty strings"
    end
    if selector:match("^([^/]+)/") == nil then
      return nil, "portrait selector has no species key: " .. selector
    end
    seen[selector] = true
  end
  local pages = {}
  for selector in pairs(seen) do
    pages[#pages + 1] = selector
  end
  table.sort(pages)
  return pages
end

---@param roles string[] adopted role symbols to resolve
---@param audioPlan { index?: { sequences?: { bankId?: integer }[], sequenceBySymbol?: table<string, integer> } }|nil adopted normalized audio membership
---@return integer[] resolved audio bank identities
local function resolveBanks(roles, audioPlan)
  if type(audioPlan) ~= "table" or type(audioPlan.index) ~= "table" then
    return {}
  end
  local index = audioPlan.index
  assert(index ~= nil, "audio membership carries its sequence index")
  if type(index.sequences) ~= "table" or type(index.sequenceBySymbol) ~= "table" then
    return {}
  end
  assert(index.sequences ~= nil and index.sequenceBySymbol ~= nil, "audio sequences carry their lookup")
  local seen, banks = {}, {}
  for _, role in ipairs(roles) do
    local sequenceId = index.sequenceBySymbol[role]
    local entry = type(sequenceId) == "number" and index.sequences[sequenceId] or nil
    if type(entry) == "table" and type(entry.bankId) == "number" then
      if not seen[entry.bankId] then
        seen[entry.bankId] = true
        banks[#banks + 1] = entry.bankId
      end
    end
  end
  table.sort(banks)
  return banks
end

---@param cacheFs CacheFs
---@param record BattlePresentationCache.TrainerPictureRecord validated trainer picture leaf record
---@return boolean true only when every staged frame image parses with its staged size
local function hasTrainerPictureImageClosure(cacheFs, record)
  local function hasSourceIndexClosure(sourceIndices)
    for _, variant in pairs(sourceIndices.variants) do
      local pixels = cacheFs:read(variant.path)
      if type(pixels) ~= "string" or #pixels ~= sourceIndices.width * sourceIndices.height * 4 then
        return false
      end
    end
    return true
  end
  local entry = record.entry
  local seen = {}
  local firstImage = nil
  local animation = entry.animation
  local sequences = animation.sequences
  for _, sequence in ipairs(sequences) do
    for frameIndex, frame in ipairs(sequence.frames) do
      if not hasSourceIndexClosure(frame.sourceIndices) then
        return false
      end
      if seen[frame.image] == nil then
        seen[frame.image] = true
        local width, height = rasterDimensions(cacheFs:read(frame.image))
        if width == nil or height == nil then
          return false
        end
        if sequence.sourceSequence == 0 and frameIndex == 1 then
          firstImage = frame.image
          if width ~= entry.width or height ~= entry.height then
            return false
          end
        end
      end
    end
  end
  return firstImage == entry.image
end

---@param cacheFs CacheFs
---@param record BattlePresentationCache.BallRecord validated ball leaf record
---@return boolean true only when every staged frame and particle texture parses
local function hasBallImageClosure(cacheFs, record)
  local entry = record.entry
  local function cellsComplete(cells)
    for _, frame in ipairs(cells) do
      for _, variant in pairs(frame.sourceIndices.variants) do
        local pixels = cacheFs:read(variant.path)
        if type(pixels) ~= "string" or #pixels ~= frame.width * frame.height * 4 then
          return false
        end
      end
      local width, height = rasterDimensions(cacheFs:read(frame.image))
      if width ~= frame.width or height ~= frame.height then
        return false
      end
    end
    return true
  end
  if not cellsComplete(entry.frames) then
    return false
  end
  if not cellsComplete(assert(entry.opening, "a staged ball carries its opening animation").frames) then
    return false
  end
  local particles = entry.particles
  if particles ~= nil then
    -- The recall mode-5 open needs the shared generic burst beside
    -- the per-ball seal/burst: an older manifest lacking it cannot play
    -- the current set.
    if type(particles.genericBurst) ~= "table" then
      return false
    end
    for _, set in ipairs({ particles.seal, particles.burst, particles.genericBurst }) do
      if type(set) == "table" then
        for _, texture in ipairs(set.textures) do
          local width, height = rasterDimensions(cacheFs:read(texture.image))
          if width ~= texture.width or height ~= texture.height then
            return false
          end
        end
      end
    end
  end
  return true
end

---@param cacheFs CacheFs
---@param record BattlePresentationCache.EvolutionRecord validated evolution leaf record
---@return boolean true only when every staged screen and texture parses
local function hasEvolutionImageClosure(cacheFs, record)
  local graphics = record.graphics
  for _, layer in ipairs({ "main", "sub", "menu" }) do
    local image = graphics[layer]
    local width, height = rasterDimensions(cacheFs:read(image.image))
    if width ~= image.width or height ~= image.height then
      return false
    end
  end
  for _, animationRole in ipairs({ "idle", "select" }) do
    for _, frame in ipairs(graphics.cursor.animations[animationRole].frames) do
      local width, height = rasterDimensions(cacheFs:read(frame.image))
      if width ~= frame.width or height ~= frame.height then
        return false
      end
    end
  end
  for _, texture in ipairs(record.particles.textures) do
    local width, height = rasterDimensions(cacheFs:read(texture.image))
    if width ~= texture.width or height ~= texture.height then
      return false
    end
  end
  return true
end

-- Build the exact deduplicated demand for one battle context: the single
-- inventoried scene, the sorted portrait selectors, and the audio
-- roles/banks/cries the launch reaches. Returns whether all planning
-- prerequisites are known: a planning manifest yields a shapely but
-- incomplete demand, never readiness.
---@param manifest { scenes: { key: string }[], verified?: boolean, audioRoles?: { wild?: string, trainer?: string, rival?: string, select?: string }, battleBalls?: { entries: table<string, unknown> } } global or planning manifest
---@param context { background: string, terrain: string, time: string }
---@param portraitSelectors string[]
---@param audioPlan { index?: { sequences?: { bankId?: integer }[], sequenceBySymbol?: table<string, integer> } }|nil adopted normalized audio membership
---@param trainerSelectors string[] semantic front/back trainer selectors
---@param battleBallSelectors string[] semantic `ball:<item>` selectors required by active send-outs
---@return { scenes: string[], pages: string[], trainerPictures: string[], battleBalls: string[], iconKeys: string[], audio: { roles: string[], banks: integer[], cries: string[] } }|nil demand
---@return unknown|nil second value is the planning-complete flag or the rejection reason
function BattlePresentationCache.requirements(
  manifest,
  context,
  portraitSelectors,
  audioPlan,
  trainerSelectors,
  battleBallSelectors
)
  if type(manifest) ~= "table" or type(manifest.scenes) ~= "table" then
    return nil, "battle demands require a manifest with its scene inventory"
  end
  if type(context) ~= "table" then
    return nil, "battle demands require their background, terrain, and time"
  end
  local wanted = BattlePresentationCache.sceneKey(context.background, context.terrain, context.time)
  local resolved = nil
  for _, entry in ipairs(manifest.scenes) do
    if type(entry) == "table" and entry.key == wanted then
      resolved = entry.key
      break
    end
  end
  if resolved == nil then
    return nil, "unknown battle context: " .. tostring(wanted)
  end
  local pages, pagesErr = checkSelectors(portraitSelectors)
  if pages == nil then
    return nil, pagesErr
  end
  if type(trainerSelectors) ~= "table" then
    return nil, "battle demands require semantic trainer selectors"
  end
  local trainerPictures = {}
  local seenTrainerSelectors = {}
  for _, selector in ipairs(trainerSelectors) do
    if type(selector) ~= "string" then
      return nil, "trainer selectors must be semantic strings"
    end
    local validTrainer = selector:match("^front:[A-Z][A-Z0-9_]*$") ~= nil
      or selector:match("^back:[A-Z][A-Z0-9_]*$") ~= nil
    if not validTrainer then
      return nil, "unknown trainer picture selector: " .. selector
    end
    if not seenTrainerSelectors[selector] then
      seenTrainerSelectors[selector] = true
      trainerPictures[#trainerPictures + 1] = selector
    end
  end
  table.sort(trainerPictures)
  if type(battleBallSelectors) ~= "table" then
    return nil, "battle demands require semantic ball selectors"
  end
  -- Ball selectors validate by shape alone: the producer owns source
  -- catalog membership, never a global all-ball inventory on the demand
  -- path. Each named leaf resolves through its own staged record.
  local battleBalls = {}
  local seenBattleBalls = {}
  for _, selector in ipairs(battleBallSelectors) do
    if type(selector) ~= "string" or selector:match("^ball:[A-Z][A-Z0-9_]*$") == nil then
      return nil, "unknown battle ball selector: " .. tostring(selector)
    end
    if not seenBattleBalls[selector] then
      seenBattleBalls[selector] = true
      battleBalls[#battleBalls + 1] = selector
    end
  end
  table.sort(battleBalls)
  local roles = {}
  if manifest.verified == true and type(manifest.audioRoles) == "table" then
    for _, role in ipairs({ "wild", "trainer", "rival", "select" }) do
      if type(manifest.audioRoles[role]) == "string" then
        roles[#roles + 1] = manifest.audioRoles[role]
      end
    end
  end
  local cries, seenCries = {}, {}
  for _, selector in ipairs(pages) do
    local species = selector:match("^([^/]+)")
    assert(species ~= nil, "portrait selectors carry their species key")
    local cry = "cry:" .. species
    if not seenCries[cry] then
      seenCries[cry] = true
      cries[#cries + 1] = cry
    end
  end
  table.sort(cries)
  local demand = {
    scenes = { resolved },
    pages = pages,
    trainerPictures = trainerPictures,
    battleBalls = battleBalls,
    iconKeys = {},
    audio = { roles = roles, banks = resolveBanks(roles, audioPlan), cries = cries },
  }
  local ok = pcall(BattlePresentationSchema.assertDemand, demand)
  if not ok then
    return nil, "battle demand construction failed its own validation"
  end
  return demand, manifest.verified == true
end

---@param cacheFs CacheFs
---@param demand { scenes: string[], pages: string[], trainerPictures: string[], battleBalls: string[], iconKeys: string[], audio: { roles: string[], banks: integer[], cries: string[] } } exact launch demand
---@return boolean true only when every named artifact validates
function BattlePresentationCache.isReady(cacheFs, demand)
  assert(cacheFs ~= nil, "readiness requires a cache filesystem")
  if not pcall(BattlePresentationSchema.assertDemand, demand) then
    return false
  end
  assert(demand ~= nil, "the demand carries its members")
  local staged = cacheFs:loadLua(BattlePresentationCache.manifestPath())
  if type(staged) ~= "table" or not pcall(BattlePresentationSchema.assertManifest, staged) then
    return false
  end
  assert(staged ~= nil, "the staged manifest carries its roles")
  local stagedRoles = {}
  for _, role in ipairs({ "wild", "trainer", "rival", "select" }) do
    stagedRoles[staged.audioRoles[role]] = true
  end
  for _, role in ipairs(demand.audio.roles) do
    if not stagedRoles[role] then
      return false
    end
  end
  for _, sceneKey in ipairs(demand.scenes) do
    local record = strictSceneRecord(cacheFs, sceneKey)
    if record == nil then
      return false
    end
    local bytes = cacheFs:read(BattlePresentationCache.sceneImagePath(sceneKey))
    local imageWidth, imageHeight = rasterDimensions(bytes)
    if
      imageWidth ~= record.canvasWidth
      or imageHeight ~= record.canvasHeight
      or not hasSceneLayerClosure(cacheFs, record)
      or not hasSceneImageClosure(cacheFs, record)
    then
      return false
    end
  end
  local portraits = cacheFs:loadLua(MonCache.portraitManifestPath())
  if type(portraits) ~= "table" or not pcall(MonAssetSchema.assertPortraitManifest, portraits) then
    return false
  end
  assert(portraits ~= nil, "the staged portrait manifest carries its entries")
  local index = cacheFs:loadLua(MonCache.indexPath())
  if type(index) ~= "table" or not pcall(MonAssetSchema.assertIndex, index) then
    return false
  end
  assert(index ~= nil, "the staged mon index carries its page markers")
  for _, selector in ipairs(demand.pages) do
    local entry = portraits.entries[selector]
    if type(entry) ~= "table" or type(entry.pageId) ~= "number" then
      return false
    end
    local marker = index.portraitPages[entry.pageId + 1]
    if type(marker) ~= "string" or not MonCache.isPageReady(cacheFs, "portraits", entry.pageId, marker) then
      return false
    end
  end
  for _, selector in ipairs(demand.trainerPictures) do
    local record = strictTrainerPictureRecord(cacheFs, selector)
    if record == nil or not hasTrainerPictureImageClosure(cacheFs, record) then
      return false
    end
  end
  for _, selector in ipairs(demand.battleBalls) do
    local record = strictBallRecord(cacheFs, selector)
    if record == nil or not hasBallImageClosure(cacheFs, record) then
      return false
    end
  end
  return true
end

-- True only when the global marker is exact and the staged manifest still
-- satisfies its schema. Page and scene stages never satisfy this alone.
---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function BattlePresentationCache.isGlobalReady(cacheFs, expectedMarker)
  if cacheFs:read(BattlePresentationCache.markerPath()) ~= expectedMarker then
    return false
  end
  local staged = cacheFs:loadLua(BattlePresentationCache.manifestPath())
  if type(staged) ~= "table" or not pcall(BattlePresentationSchema.assertManifest, staged) then
    return false
  end
  local function sourceMapReady(source)
    if type(source) ~= "table" then
      return false
    end
    local bytes = cacheFs:read(source.path)
    if type(bytes) ~= "string" or #bytes ~= source.width * source.height * 4 then
      return false
    end
    for offset = 1, #bytes, 4 do
      local green = string.byte(bytes, offset + 1)
      local blue = string.byte(bytes, offset + 2)
      local alpha = string.byte(bytes, offset + 3)
      if green ~= 0 or blue ~= 0 or (alpha ~= 0 and alpha ~= 255) then
        return false
      end
    end
    return true
  end
  for _, sectionName in ipairs({ "command", "moves", "target", "twoOption" }) do
    for _, screen in ipairs(staged.menus[sectionName].screens) do
      if not sourceMapReady(screen.sourceIndices) then
        return false
      end
      if screen.feedback ~= nil then
        for _, states in pairs(screen.feedback) do
          for _, patch in pairs(states) do
            if not sourceMapReady(patch.sourceIndices) then
              return false
            end
          end
        end
      end
      if screen.targetButtons ~= nil then
        for _, patches in pairs(screen.targetButtons) do
          for _, patch in pairs(patches) do
            if not sourceMapReady(patch.sourceIndices) then
              return false
            end
          end
        end
      end
      if screen.moveButtons ~= nil then
        for _, button in ipairs(screen.moveButtons) do
          local indices = button.sourceIndices
          if not sourceMapReady(indices.empty) then
            return false
          end
          for _, typeStates in pairs(indices.types) do
            for _, source in pairs(typeStates) do
              if not sourceMapReady(source) then
                return false
              end
            end
          end
        end
      end
    end
  end
  -- Safari projectile frames are color cells inventoried with the
  -- global images; they carry no source-index closure.
  return true
end

-- True only when the scene marker is exact and the staged scene record
-- names exactly the requested key with its complete staged image.
---@param cacheFs CacheFs
---@param sceneKey string
---@param expectedMarker string
---@return boolean
function BattlePresentationCache.isSceneReady(cacheFs, sceneKey, expectedMarker)
  if cacheFs:read(BattlePresentationCache.sceneMarkerPath(sceneKey)) ~= expectedMarker then
    return false
  end
  local record = strictSceneRecord(cacheFs, sceneKey)
  if record == nil then
    return false
  end
  local bytes = cacheFs:read(BattlePresentationCache.sceneImagePath(sceneKey))
  local imageWidth, imageHeight = rasterDimensions(bytes)
  return imageWidth == record.canvasWidth
    and imageHeight == record.canvasHeight
    and hasSceneLayerClosure(cacheFs, record)
    and hasSceneImageClosure(cacheFs, record)
end

-- Standalone leaf records: one trainer picture, one ball, and the
-- evolution bundle stage apart from the shared core manifest. Each leaf
-- owns exactly its selector-scoped images under a versioned record path;
-- markers publish last, exactly like the global receipt.
local LEAF_TRAINER_DIR = DATA_DIR .. "/trainer-pictures"
local LEAF_BALL_DIR = DATA_DIR .. "/balls"
local LEAF_EVOLUTION_DIR = DATA_DIR .. "/evolution"

---@param selector string `front:CLASS` or `back:CLASS` semantic trainer selector
---@return string file-safe leaf stem
local function trainerStem(selector)
  assert(
    type(selector) == "string"
      and (selector:match("^front:[A-Z][A-Z0-9_]*$") ~= nil or selector:match("^back:[A-Z][A-Z0-9_]*$") ~= nil),
    "unknown trainer picture selector: " .. tostring(selector)
  )
  return (selector:gsub(":", "-"))
end

---@param selector string `front:CLASS` or `back:CLASS` semantic trainer selector
---@return string cache-relative staged leaf record path
function BattlePresentationCache.trainerPicturePath(selector)
  return LEAF_TRAINER_DIR .. "/" .. trainerStem(selector) .. ".lua"
end

---@param selector string `front:CLASS` or `back:CLASS` semantic trainer selector
---@return string cache-relative leaf completion marker path
function BattlePresentationCache.trainerPictureMarkerPath(selector)
  return LEAF_TRAINER_DIR .. "/" .. trainerStem(selector) .. ".complete"
end

---@param selector string `ball:ITEM` semantic ball selector
---@return string file-safe leaf item key
local function ballItemKey(selector)
  assert(
    type(selector) == "string" and selector:match("^ball:[A-Z][A-Z0-9_]*$") ~= nil,
    "unknown battle ball selector: " .. tostring(selector)
  )
  return selector:sub(6)
end

---@param selector string `ball:ITEM` semantic ball selector
---@return string cache-relative staged leaf record path
function BattlePresentationCache.ballPath(selector)
  return LEAF_BALL_DIR .. "/" .. ballItemKey(selector) .. ".lua"
end

---@param selector string `ball:ITEM` semantic ball selector
---@return string cache-relative leaf completion marker path
function BattlePresentationCache.ballMarkerPath(selector)
  return LEAF_BALL_DIR .. "/" .. ballItemKey(selector) .. ".complete"
end

---@return string cache-relative staged evolution bundle record path
function BattlePresentationCache.evolutionPath()
  return LEAF_EVOLUTION_DIR .. "/presentation.lua"
end

---@return string cache-relative evolution completion marker path
function BattlePresentationCache.evolutionMarkerPath()
  return LEAF_EVOLUTION_DIR .. "/presentation.complete"
end

-- Trusted runtime load of one staged trainer picture leaf: any readable
-- table staged under the requested selector is returned unchanged. Schema
-- and selector agreement are explicit audit work, never a load gate. A
-- missing leaf is pending, never a fallback record.
---@param cacheFs CacheFs
---@param selector string
---@return BattlePresentationCache.TrainerPictureRecord|nil leaf record
---@return unknown|nil reason
function BattlePresentationCache.loadTrainerPicture(cacheFs, selector)
  assert(cacheFs ~= nil, "trainer picture loading requires a cache filesystem")
  if
    type(selector) ~= "string"
    or (selector:match("^front:[A-Z][A-Z0-9_]*$") == nil and selector:match("^back:[A-Z][A-Z0-9_]*$") == nil)
  then
    return nil, "unknown trainer picture selector: " .. tostring(selector)
  end
  local record, loadErr = cacheFs:loadLua(BattlePresentationCache.trainerPicturePath(selector))
  if type(record) ~= "table" then
    local reason = loadErr == nil and "no staged trainer picture table" or tostring(loadErr)
    return nil, "no staged trainer picture for " .. tostring(selector) .. ": " .. reason
  end
  return record
end

-- Trusted runtime load of one staged ball leaf: any readable table staged
-- under the requested selector is returned unchanged. Schema and selector
-- agreement are explicit audit work, never a load gate. A missing leaf is
-- pending, never a fallback.
---@param cacheFs CacheFs
---@param selector string
---@return BattlePresentationCache.BallRecord|nil leaf record
---@return unknown|nil reason
function BattlePresentationCache.loadBall(cacheFs, selector)
  assert(cacheFs ~= nil, "ball loading requires a cache filesystem")
  if type(selector) ~= "string" or selector:match("^ball:[A-Z][A-Z0-9_]*$") == nil then
    return nil, "unknown battle ball selector: " .. tostring(selector)
  end
  local record, loadErr = cacheFs:loadLua(BattlePresentationCache.ballPath(selector))
  if type(record) ~= "table" then
    local reason = loadErr == nil and "no staged ball table" or tostring(loadErr)
    return nil, "no staged ball for " .. tostring(selector) .. ": " .. reason
  end
  return record
end

-- Trusted runtime load of the staged evolution bundle leaf: any readable
-- table staged under the bundle path is returned unchanged. Schema
-- agreement is explicit audit work, never a load gate. A missing leaf is
-- pending, never a fallback record.
---@param cacheFs CacheFs
---@return BattlePresentationCache.EvolutionRecord|nil leaf record
---@return unknown|nil reason
function BattlePresentationCache.loadEvolution(cacheFs)
  assert(cacheFs ~= nil, "evolution loading requires a cache filesystem")
  local record, loadErr = cacheFs:loadLua(BattlePresentationCache.evolutionPath())
  if type(record) ~= "table" then
    local reason = loadErr == nil and "no staged evolution table" or tostring(loadErr)
    return nil, "no staged evolution bundle: " .. reason
  end
  return record
end

-- True only when the trainer leaf marker is exact and the staged leaf
-- record names exactly the requested selector with its complete image
-- closure.
---@param cacheFs CacheFs
---@param selector string
---@param expectedMarker string
---@return boolean
function BattlePresentationCache.isTrainerPictureReady(cacheFs, selector, expectedMarker)
  if cacheFs:read(BattlePresentationCache.trainerPictureMarkerPath(selector)) ~= expectedMarker then
    return false
  end
  local record = strictTrainerPictureRecord(cacheFs, selector)
  if record == nil then
    return false
  end
  return hasTrainerPictureImageClosure(cacheFs, record)
end

-- True only when the ball leaf marker is exact and the staged leaf record
-- names exactly the requested selector with its complete image closure.
---@param cacheFs CacheFs
---@param selector string
---@param expectedMarker string
---@return boolean
function BattlePresentationCache.isBallReady(cacheFs, selector, expectedMarker)
  if cacheFs:read(BattlePresentationCache.ballMarkerPath(selector)) ~= expectedMarker then
    return false
  end
  local record = strictBallRecord(cacheFs, selector)
  if record == nil then
    return false
  end
  return hasBallImageClosure(cacheFs, record)
end

-- True only when the evolution marker is exact and the staged bundle
-- record carries its complete screen and texture closure.
---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function BattlePresentationCache.isEvolutionReady(cacheFs, expectedMarker)
  if cacheFs:read(BattlePresentationCache.evolutionMarkerPath()) ~= expectedMarker then
    return false
  end
  local record = strictEvolutionRecord(cacheFs)
  if record == nil then
    return false
  end
  return hasEvolutionImageClosure(cacheFs, record)
end

-- Trusted runtime load of one staged effect record: any readable table
-- staged under the requested key is returned unchanged. Schema and key
-- agreement are explicit audit work, never a load gate. A missing record
-- is pending, never a fallback effect.
---@param cacheFs CacheFs
---@param effectKey string
---@return BattlePresentationEffect|nil effect record
---@return unknown|nil reason
function BattlePresentationCache.loadEffect(cacheFs, effectKey)
  assert(cacheFs ~= nil, "effect loading requires a cache filesystem")
  if type(effectKey) ~= "string" or effectKey == "" or effectKey:find("/", 1, true) ~= nil then
    return nil, "unknown battle effect key: " .. tostring(effectKey)
  end
  local record, loadErr = cacheFs:loadLua(BattlePresentationCache.effectPath(effectKey))
  if type(record) ~= "table" then
    return nil, loadErr or ("no staged battle effect for " .. effectKey)
  end
  return record
end

-- True only when the staged effect record and requested closure agree and
-- every payload path exists. Producer publication owns payload validation;
-- this check uses file metadata and does not read or decode payload bytes.
---@param cacheFs CacheFs
---@param demand { key: string, resources: string[] } exact effect demand with its transitive resource keys
---@return boolean true only when the closed effect is staged
function BattlePresentationCache.isEffectReady(cacheFs, demand)
  assert(cacheFs ~= nil, "effect readiness requires a cache filesystem")
  if
    type(demand) ~= "table"
    or type(demand.key) ~= "string"
    or demand.key == ""
    or not Validate.isArray(demand.resources)
  then
    return false
  end
  local record = strictEffectRecord(cacheFs, demand.key)
  if record == nil then
    return false
  end
  local marker = cacheFs:read(BattlePresentationCache.effectMarkerPath(demand.key))
  if type(marker) ~= "string" or marker == "" then
    return false
  end
  local dependencies = record.dependencies
  local resources = record.resources
  if type(dependencies) ~= "table" or type(resources) ~= "table" or #demand.resources ~= #dependencies then
    return false
  end
  local dependencySet = {}
  for _, key in ipairs(dependencies) do
    if type(key) ~= "string" or dependencySet[key] ~= nil or resources[key] == nil then
      return false
    end
    dependencySet[key] = true
  end
  local demandedSet = {}
  for _, key in ipairs(demand.resources) do
    if type(key) ~= "string" or demandedSet[key] ~= nil or dependencySet[key] == nil then
      return false
    end
    demandedSet[key] = true
  end
  local resourceCount = 0
  for key, descriptor in pairs(resources) do
    resourceCount = resourceCount + 1
    if dependencySet[key] == nil or type(descriptor) ~= "table" then
      return false
    end
    if type(descriptor.payload) ~= "string" or not cacheFs:exists(descriptor.payload, "file") then
      return false
    end
  end
  return resourceCount == #dependencies
end

return BattlePresentationCache
