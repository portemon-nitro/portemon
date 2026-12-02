-- The hero's generated reflection through the production actor asset, mesh,
-- draw, and presentation sprite-layer paths: the reflection draws the hero's
-- own frame on the reflection geometry, below the hero's billboard on screen.

local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local FieldActorAssetProvider = require("libs.hgss.src.presentation.FieldActorAssetProvider")
local FieldActorDraw = require("libs.hgss.src.presentation.FieldActorDraw")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")

local HERO = 0

local function sceneRuntime()
  local fogTable = {}
  for index = 1, 32 do
    fogTable[index] = 0
  end
  return {
    mapDraws = {},
    buildingDraws = {},
    edgeColors = { [0] = 0, 0, 0, 0, 0, 0, 0, 0 },
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = fogTable },
  }
end

-- The rows of the target holding anything but the clear colour.
local function coveredRows(target)
  local data = target:newImageData()
  local top, bottom, pixels = math.huge, -math.huge, 0
  for y = 0, data:getHeight() - 1 do
    for x = 0, data:getWidth() - 1 do
      local r, g, b = data:getPixel(x, y)
      if math.abs(r - 0.1) > 0.02 or math.abs(g - 0.2) > 0.02 or math.abs(b - 0.3) > 0.02 then
        top, bottom, pixels = math.min(top, y), math.max(bottom, y), pixels + 1
      end
    end
  end
  data:release()
  return top, bottom, pixels
end

local function runVersion(scope, versionId)
  local cache = GeneratedCacheFixture.reader(versionId)
  local provider = FieldActorAssetProvider.new(cache)
  scope:own({
    release = function()
      provider:dispose()
    end,
  })
  local entry = provider:acquire(HERO)
  local reflection = assert(entry.visual.render.reflection, "the hero casts reflections")
  Assert.isTrue(#entry.meshes == entry.visual.render.frameCount * 2, "the reflection frames are resident meshes")

  local cameraProfiles = assert(cache:loadLua("data/generated/field/camera/profiles.lua"))
  local camera = FieldCamera.new(cameraProfiles.profiles[0], { canonicalAspect = 4 / 3 })
  local fieldRenderer = FieldRenderer.new({ clearColor = { 0.1, 0.2, 0.3, 1 } })
  scope:own({
    release = function()
      fieldRenderer:release()
    end,
  })
  local viewport = FieldViewport.new(256, 192, { mode = "strict" })
  local target = scope:own(love.graphics.newCanvas(256, 192))
  local function draw(record)
    local items = FieldActorDraw.items({ record }, function()
      return entry --[[@as FieldActorDraw.Entry]]
    end)
    love.graphics.setCanvas(target)
    love.graphics.clear(0.1, 0.2, 0.3, 1)
    fieldRenderer:draw(sceneRuntime(), camera, {}, items, viewport, 0, 1)
    love.graphics.setCanvas()
    return items[1]
  end

  local base = { actorId = "field:player", spriteId = HERO, facing = "south", pose = "idle", poseTick = 0 }
  local hero = {}
  for key, value in pairs(base) do
    hero[key] = value
  end
  hero.world = { x = 0, y = 0, z = 0 }
  draw(hero)
  local heroTop, heroBottom, heroPixels = coveredRows(target)
  Assert.isTrue(heroPixels > 0, "the hero billboard composites")

  local reflected = {}
  for key, value in pairs(base) do
    reflected[key] = value
  end
  reflected.actorId = "field:player#reflection"
  reflected.world = { x = 0, y = -14 / 16, z = -7 / 16 }
  reflected.reflection = { scaleX = 1 }
  local item = draw(reflected)
  Assert.equal(item.center, reflection.geometry.center, "the reflection item carries its own bounds")
  local top, bottom, pixels = coveredRows(target)
  Assert.isTrue(pixels > 0, "the reflection composites in the sprite layer")
  Assert.isTrue(top > heroTop and bottom > heroBottom, "the reflection hangs below the hero's billboard")
end

local T = GraphicsSmoke.suite({
  ["the generated hero reflection draws below the hero in the sprite layer"] = function(scope)
    local versions = 0
    for _, versionId in ipairs(GameVersion.ORDER) do
      if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
        versions = versions + 1
        runVersion(scope, versionId)
      end
    end
    Assert.isTrue(versions > 0, "a ready imported game version is required")
  end,
})
T.metadata.capabilities = { "graphics", "rom_dump" }
T.metadata.derivedAssets = { "actors:global", "field-camera:global" }
T.metadata.tags = { "field", "reflection" }
return T
