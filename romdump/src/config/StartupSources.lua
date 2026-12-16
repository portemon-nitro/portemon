-- Source selections for the startup bundles: the loader subjects the
-- walking catalog publishes (derived from the cache-owned walker
-- catalog, the pinned player-avatar catalog and the follower sprite
-- selection) and every title-screen source record (per-edition
-- resources, camera, lighting, projection, timeline and prompt ink).
-- This module is the one selection owner shared by the retired
-- compilers and the production recipe; the cache validators
-- independently re-derive the same contracts at readback.

local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
local MonSources = require("romdump.src.config.MonSources")
local PlayerAvatar = require("romdump.src.catalog.hgss.player_avatar")

local StartupSources = {}

-- Ordered loader subjects: both heroes walking first, then every catalog
-- follower species in ascending species order. Each record names its
-- atlas key under the loader subject root and its source sprite.
function StartupSources.loaderSubjects()
  local heroes = {
    { heroId = "ethan", spriteId = PlayerAvatar.statesForGender(0).walking },
    { heroId = "lyra", spriteId = PlayerAvatar.statesForGender(1).walking },
  }
  local followerSpecies = {}
  for pairIndex = 1, StartupAssetCache.walkerPairCount() do
    followerSpecies[StartupAssetCache.walkerChoice(pairIndex).followerSpeciesId] = true
  end
  local orderedSpecies = {}
  for speciesId in pairs(followerSpecies) do
    orderedSpecies[#orderedSpecies + 1] = speciesId
  end
  table.sort(orderedSpecies)
  local subjects = {}
  for _, hero in ipairs(heroes) do
    subjects[#subjects + 1] = {
      key = "heroes/" .. hero.heroId,
      spriteId = hero.spriteId,
      heroId = hero.heroId,
    }
  end
  for _, speciesId in ipairs(orderedSpecies) do
    local spriteId = MonSources.followerSpriteId(speciesId, 0, false)
    assert(spriteId ~= nil, "walking follower has no source sprite")
    subjects[#subjects + 1] = {
      key = "followers/" .. tostring(speciesId),
      spriteId = spriteId,
      speciesId = speciesId,
    }
  end
  return subjects
end

-- Title resources live in the retail demo-title archive. Each edition
-- record names its model, its four animation channels (note the
-- pattern/color member order differs per edition), the sparkle model
-- and channels, the two 2D surfaces, and the legendary cry identity.
StartupSources.TITLE_ARCHIVE = "NARC_demo_title_titledemo"

---@class TitleSurfaceSource
---@field char integer
---@field screen integer
---@field palette integer

---@class TitleSparkleSource
---@field model integer
---@field joint integer
---@field pattern integer

---@alias TitleClipField "joint"|"srt"|"color"|"pattern"

---@class TitleResources
---@field model integer
---@field clips table<TitleClipField, integer>
---@field sparkle TitleSparkleSource
---@field surfaces table<string, TitleSurfaceSource>
---@field crySpeciesId integer
---@field legendary string

---@type table<string, TitleResources>
StartupSources.TITLE_RESOURCES = {
  heartgold = {
    model = 25,
    clips = { joint = 26, srt = 27, color = 28, pattern = 29 },
    sparkle = { model = 38, joint = 39, pattern = 40 },
    surfaces = {
      editionLogo = { char = 34, screen = 35, palette = 4 },
      subscreenLower = { char = 3, screen = 0, palette = 4 },
    },
    crySpeciesId = 250,
    legendary = "ho-oh",
  },
  soulsilver = {
    model = 20,
    clips = { joint = 21, srt = 22, pattern = 23, color = 24 },
    sparkle = { model = 41, joint = 42, pattern = 43 },
    surfaces = {
      editionLogo = { char = 36, screen = 37, palette = 2 },
      subscreenLower = { char = 1, screen = 0, palette = 2 },
    },
    crySpeciesId = 249,
    legendary = "lugia",
  },
}

---@class TitleClipSpec
---@field field TitleClipField
---@field format string
---@field category string
---@field kind string

---@type TitleClipSpec[]
StartupSources.TITLE_CLIPS = {
  { field = "joint", format = "NSBCA", category = "joint", kind = "trs" },
  { field = "srt", format = "NSBTA", category = "material", kind = "texsrt" },
  { field = "pattern", format = "NSBTP", category = "material", kind = "pattern" },
  { field = "color", format = "NSBMA", category = "material", kind = "color" },
}

StartupSources.TITLE_MESSAGE_BANK = 719

StartupSources.TITLE_CAMERA = {
  heartgold = {
    endPosition = { 625, 152, 256 },
    points = {
      { position = { 180, 177, 301 }, durationSeconds = 10 },
      { position = { 335, -293, 296 }, durationSeconds = 5 },
      { position = { 180, 177, 301 }, durationSeconds = 5 },
      { position = { 625, 152, 256 }, durationSeconds = 10 },
    },
  },
  soulsilver = {
    endPosition = { 420, 87, 331 },
    points = {
      { position = { 105, 162, 291 }, durationSeconds = 10 },
      { position = { 395, 432, 191 }, durationSeconds = 5 },
      { position = { 105, 162, 291 }, durationSeconds = 5 },
      { position = { 420, 87, 331 }, durationSeconds = 10 },
    },
  },
}

-- The retail title camera uses Nitro perspective with half-angle 0xB60 on a
-- 4:3 source frame and a near/far clip pair of (0, 0.5). The source near
-- plane is not representable to a host depth projection, so the manifest
-- keeps the raw source clip facts while the runtime maps them onto a
-- stable positive GPU range that contains the whole camera script.
function StartupSources.titleProjection()
  return {
    nitroHalfAngleIndex = 0xB60,
    sourceAspect = { width = 4, height = 3 },
    sourceNear = 0,
    sourceFar = 0.5,
  }
end

-- The retail title screen enables exactly two white directional lights whose
-- source vectors normalize to straight up: (0, 0.635498, 0) and
-- (0, 0.476807, 0). Slots 2 and 3 stay disabled. Material registers are the
-- constant title profile: a white diffuse key over a mid ambient floor with
-- specular and emission off, so upward faces shade while the model can
-- never render unlit. Each slot carries the packed RGB555 register the GPU
-- upload reads plus the normalized float aliases the scene lighting record
-- exposes to the shared field-lighting selection.
local TITLE_WHITE_RGB555 = 31 + 31 * 32 + 31 * 1024
local TITLE_AMBIENT_RGB555 = 10 + 10 * 32 + 10 * 1024
local TITLE_FX12_ONE = 4096
function StartupSources.titleLighting()
  local function slot(enabled, x, y, z)
    local color = enabled and { 1, 1, 1 } or { 0, 0, 0 }
    return {
      enabled = enabled,
      colorRgb555 = enabled and TITLE_WHITE_RGB555 or 0,
      color = color,
      vectorFx12 = { x, y, z },
      direction = { x / TITLE_FX12_ONE, y / TITLE_FX12_ONE, z / TITLE_FX12_ONE },
    }
  end
  return {
    records = {
      {
        endHalfSeconds = 43200,
        lights = {
          slot(true, 0, TITLE_FX12_ONE, 0),
          slot(true, 0, TITLE_FX12_ONE, 0),
          slot(false, 0, 0, 0),
          slot(false, 0, 0, 0),
        },
        diffuseRgb555 = TITLE_WHITE_RGB555,
        ambientRgb555 = TITLE_AMBIENT_RGB555,
        specularRgb555 = 0,
        emissionRgb555 = 0,
      },
    },
  }
end

function StartupSources.titleCameraTimeline(versionId)
  local source = assert(StartupSources.TITLE_CAMERA[versionId])
  return {
    start = { position = { 0, 65, 72 }, target = { 0, 90, 0 } },
    target = { -2, 124, -38 },
    endPosition = source.endPosition,
    points = source.points,
    movement = { unitsPerFrame = 5, tolerance = 1, waitFramesPerSecond = 30 },
  }
end

function StartupSources.titleTimeline(versionId)
  return {
    camera = StartupSources.titleCameraTimeline(versionId),
    animation = { startFrame = 0, framesPerUpdate = 1 },
    titleReveal = { delayFrames = 3, durationFrames = 32 },
    start = { initialDelayFrames = 30, activeDurationFrames = 2340 },
    glow = {
      fadeInSteps = 61,
      fadeOutSteps = 61,
      pauseFrames = 21,
      color = { 12, 12, 12 },
    },
    attachments = {
      model = { framesPerUpdate = 1, endFrame = "wrap-to-zero" },
      sparkle = { framesPerUpdate = 1, endFrame = "wrap-to-zero" },
    },
  }
end

-- The retail prompt ink is an edition-specific text-palette entry
-- (src/title_screen.c, TitleScreenAnim_Load2dBgGfx): HeartGold prints
-- with foreground index 1 over RGB(27, 8, 0), SoulSilver with
-- foreground index 2 over RGB(0, 28, 31). Both are DS RGB555 literals
-- compiled here to 0..1 floats; the shadow index matches the
-- foreground index per edition, so both passes share one RGB.
local TITLE_PROMPT_COLORS = {
  heartgold = { foreground = 1, shadow = 1, rgb = { 27 / 31, 8 / 31, 0 } },
  soulsilver = { foreground = 2, shadow = 2, rgb = { 0, 28 / 31, 1 } },
}

function StartupSources.titlePromptColor(versionId)
  local source = assert(TITLE_PROMPT_COLORS[versionId])
  return {
    foreground = source.foreground,
    shadow = source.shadow,
    background = 0,
    foregroundRgb = { source.rgb[1], source.rgb[2], source.rgb[3] },
    shadowRgb = { source.rgb[1], source.rgb[2], source.rgb[3] },
  }
end

function StartupSources.titlePromptFlash()
  return {
    initialDelayFrames = 30,
    initialPhaseFrame = 30,
    cycleFrames = 45,
    visibleFrames = 30,
    hiddenFrames = 15,
  }
end

-- The startup-title leaf set: the stored-byte source facts, the two
-- dynamic models, one composed surface per role, and the prompt
-- message entries. The emit.bundle root finalizes from these.
function StartupSources.titleLeafNames()
  return {
    "startup-title.source-facts",
    "startup-title.model",
    "startup-title.sparkle",
    "startup-title.surface-editionLogo",
    "startup-title.surface-subscreenLower",
    "startup-title.prompt",
  }
end

return StartupSources
