-- Synthetic region-map companion for the map and fly suites: a small valid
-- manifest whose region map carries a handful of source-shaped locations and
-- flypoints, the matching catalog locations, message and flag fakes, and a
-- controller opener. Every value is synthetic; only the record shapes follow
-- the generated contract, so the suites never read ROM data.

local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
local PokegearState = require("libs.hgss.src.save.PokegearState")

local PokegearMapFixture = {}

---@param path string
---@param width integer?
---@param height integer?
---@return table
local function visualRef(path, width, height)
  return { image = path, width = width or 32, height = height or 32, anchorX = 0, anchorY = 0 }
end

---@param colors integer
---@return table<integer, table<string, integer>>
local function paletteBank(colors)
  local bank = {}
  for index = 1, colors do
    bank[index] = { r = index * 10, g = index * 5, b = index * 3 }
  end
  return bank
end

---@param set string
---@param count integer
---@param frames integer
---@return table
local function spriteSet(set, count, frames)
  local sequences = {}
  for sequence = 1, count do
    local list = {}
    for frame = 1, frames do
      list[frame] = {
        image = "assets/generated/pokegear/map-sprite-" .. set .. "-" .. sequence .. "-" .. frame .. ".g4im",
        width = 16,
        height = 16,
        anchorX = -8,
        anchorY = -8,
        duration = 1,
      }
    end
    sequences[sequence] = { frames = list, playMode = "forward", loopStartFrameIdx = 0 }
  end
  return sequences
end

-- The synthetic source tables: location A (a 2x2 map with a preview, an
-- overlay highlight, and a flavor entry), B (one cell beside it), a hidden
-- Sinjoh Ruins entry placed first, and two flypoints. Filler records pad
-- the tables to their source sizes (100 locations, 27 flypoints) behind
-- the named entries, clear of every fixture coordinate.
---@return table regionMap
function PokegearMapFixture.regionMap()
  local function location(fields)
    local record = {
      mapId = fields.mapId,
      mapSymbol = fields.mapSymbol,
      x = fields.x,
      y = fields.y,
      width = fields.width or 1,
      height = fields.height or 1,
      objXOffset = fields.objXOffset or 0,
      objYOffset = fields.objYOffset or 0,
      flavorEntry = fields.flavorEntry or 5,
      previewBlock = fields.previewBlock or 0,
      sectionEntry = fields.sectionEntry or 40,
      overlay = fields.overlay or { srcX = 0, srcY = 0, width = 0, height = 0 },
    }
    return record
  end
  local locations = {
    location({ mapId = 521, mapSymbol = "MAP_SINJOH_RUINS_EXTERIOR", x = 19, y = 2, width = 3, height = 3 }),
    location({
      mapId = 10,
      mapSymbol = "MAP_A",
      x = 12,
      y = 10,
      width = 2,
      height = 2,
      flavorEntry = 6,
      previewBlock = 3,
      sectionEntry = 41,
      overlay = { srcX = 10, srcY = 30, width = 3, height = 3 },
    }),
    location({ mapId = 11, mapSymbol = "MAP_B", x = 14, y = 10, flavorEntry = 7, sectionEntry = 42 }),
    location({ mapId = 12, mapSymbol = "MAP_KANTO", x = 30, y = 12, flavorEntry = 8, sectionEntry = 43 }),
  }
  for index = 5, 100 do
    local offset = index - 5
    locations[index] = location({
      mapId = 1000 + index,
      mapSymbol = "MAP_FIXTURE_FILLER_" .. index,
      x = offset % 47,
      y = 19 - math.floor(offset / 47),
      sectionEntry = 100 + index,
    })
  end
  local flypoints = {
    {
        nameMapId = 10,
        nameSectionEntry = 41,
        warpMapId = 10,
        key = "test.fly.violet",
        flypoint = 3,
        x = 12,
        y = 8,
        width = 2,
        height = 2,
        overlay = { srcX = 5, srcY = 20, destX = 1, destY = 1, width = 4, height = 4 },
      },
      {
        nameMapId = 75,
        nameSectionEntry = 44,
        warpMapId = 75,
        key = "test.fly.new-bark",
        flypoint = 15,
        x = 5,
        y = 8,
        width = 1,
        height = 2,
        overlay = { srcX = 30, srcY = 24, destX = 1, destY = 1, width = 3, height = 4 },
      },
  }
  for index = 3, 27 do
    flypoints[index] = {
      nameMapId = 2000 + index,
      nameSectionEntry = 200 + index,
      warpMapId = 2000 + index,
      key = "test.fly.filler" .. index,
      flypoint = 100 + index,
      x = (index - 3) % 47,
      y = 19,
      width = 1,
      height = 1,
      overlay = { srcX = 0, srcY = 0, destX = 0, destY = 0, width = 0, height = 0 },
    }
  end
  return { locations = locations, flypoints = flypoints }
end

-- Synthetic phone call-dim roles beside the panel stub: the map and fly
-- suites never paint the phone, but the generated family identity
-- requires the dim roles on every validating manifest.
---@return table phone section with the required dim roles
local function phoneDimSection()
  local section = {
    panel = visualRef("assets/generated/pokegear/phone-panel.g4im"),
    foregroundDim = {},
    foregroundDimChoice = {},
    dimShellForeground = {},
    listPaletteDim = {},
  }
  for skin = 0, 5 do
    local suffix = "-skin-" .. skin .. ".g4im"
    section.foregroundDim[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim" .. suffix, 256, 192)
    section.foregroundDimChoice[skin] =
      visualRef("assets/generated/pokegear/phone-foreground-dim-choice" .. suffix, 256, 192)
    section.dimShellForeground[skin] =
      visualRef("assets/generated/pokegear/phone-dim-shell-foreground" .. suffix, 256, 192)
    section.listPaletteDim[skin] = paletteBank(16)
  end
  local dimSprites = {}
  for sequence = 1, 9 do
    dimSprites[sequence] = {
      frames = {
        {
          image = "assets/generated/pokegear/phone-sprite-dim-phone-" .. sequence .. "-1.g4im",
          width = 16,
          height = 16,
          anchorX = -8,
          anchorY = -8,
          duration = 1,
        },
      },
      playMode = "forward",
      loopStartFrameIdx = 0,
    }
  end
  section.spritesDim = { phone = dimSprites }
  return section
end

---@return table manifest a schema-valid synthetic companion family
function PokegearMapFixture.manifest()
  local foreground, world, markingPanel, markingBackdrop, upper, previews, textPalette = {}, {}, {}, {}, {}, {}, {}
  for skin = 0, 5 do
    local suffix = "-skin-" .. skin .. ".g4im"
    foreground[skin] = visualRef("assets/generated/pokegear/map-foreground" .. suffix, 256, 296)
    world[skin] = visualRef("assets/generated/pokegear/map-world" .. suffix, 512, 512)
    markingPanel[skin] = visualRef("assets/generated/pokegear/map-marking-panel" .. suffix, 256, 192)
    markingBackdrop[skin] = visualRef("assets/generated/pokegear/map-marking-backdrop" .. suffix, 256, 192)
    upper[skin] = visualRef("assets/generated/pokegear/map-upper" .. suffix, 256, 192)
    previews[skin] = visualRef("assets/generated/pokegear/map-previews" .. suffix, 256, 280)
    textPalette[skin] = { upper = paletteBank(16), lower = paletteBank(16) }
  end
  return {
    schema = "g4-pokegear-assets-v9",
    skins = { 0, 1, 2, 3, 4, 5 },
    shell = { foreground = visualRef("assets/generated/pokegear/shell-foreground-skin-0.g4im") },
    configure = {
      panel = visualRef("assets/generated/pokegear/configure-panel.g4im"),
      foreground = { [0] = visualRef("assets/generated/pokegear/configure-foreground-skin-0.g4im") },
      patch = { [0] = visualRef("assets/generated/pokegear/configure-patch-skin-0.g4im") },
      sprites = { configure = { [1] = { frames = { { image = "assets/generated/pokegear/configure-sprite-1-1.g4im", width = 16, height = 16, anchorX = -8, anchorY = -8, duration = 1 } }, playMode = "forward", loopStartFrameIdx = 0 } } },
    },
    phone = phoneDimSection(),
    map = {
      foreground = foreground,
      world = world,
      markingPanel = markingPanel,
      markingBackdrop = markingBackdrop,
      upper = upper,
      previews = previews,
      textPalette = textPalette,
      wordPalette = paletteBank(16),
      sprites = {
        markers = spriteSet("markers", 2, 9),
        mapObjects = spriteSet("mapObjects", 12, 4),
        wordPlate = spriteSet("wordPlate", 1, 1),
      },
    },
    fly = {
      world = visualRef("assets/generated/pokegear/fly-world.g4im", 512, 512),
      foreground = visualRef("assets/generated/pokegear/fly-foreground.g4im", 256, 256),
      top = visualRef("assets/generated/pokegear/fly-top.g4im", 256, 192),
      upper = visualRef("assets/generated/pokegear/fly-upper.g4im", 256, 192),
      previews = visualRef("assets/generated/pokegear/fly-previews.g4im", 256, 280),
      menuTiles = visualRef("assets/generated/pokegear/fly-menu-tiles.g4im", 216, 8),
      menuPalette = paletteBank(16),
      textPalette = { upper = paletteBank(16), lower = paletteBank(16) },
    },
    radio = {
      dial = visualRef("assets/generated/pokegear/radio-dial.g4im"),
      main = { [0] = visualRef("assets/generated/pokegear/radio-main-skin-0.g4im") },
      second = { [0] = visualRef("assets/generated/pokegear/radio-second-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/radio-upper-skin-0.g4im") },
      sprites = { radio = { [1] = { frames = { { image = "assets/generated/pokegear/radio-sprite-radio-1-1.g4im", width = 16, height = 16, anchorX = -8, anchorY = -8, duration = 1 } }, playMode = "forward", loopStartFrameIdx = 0 } } },
      textPalette = { [0] = { title = paletteBank(16), window = paletteBank(16) } },
    },
    catalog = {
      contacts = { { key = "test.caller.falkner", sortWeight = 10 } },
      contactOrder = { "test.caller.falkner" },
      callDefinitions = {},
      callTriggers = {},
      rematches = {},
      gifts = {},
      momPurchases = {},
      locations = {
        {
          key = "test.place.a",
          mapRef = 10,
        },
        {
          key = "test.place.far",
          mapRef = 99,
        },
      },
      flypoints = {},
      regionMap = PokegearMapFixture.regionMap(),
      reception = {},
      shows = {},
      radioEffects = {},
      radioAudio = {},
      outbreakMaps = {},
      outbreakOrder = {},
      talkMaps = {},
    },
    text = {},
    sequences = {},
  }
end

-- Message fakes with source-shaped entry arguments: landmark names by section
-- entry, flavor by entry, regions by name, and the fly prompt strings.
---@return table
function PokegearMapFixture.messages()
  return {
    region = function(name)
      return name == "johto" and "Johto" or "Kanto"
    end,
    landmark = function(entry)
      return "Landmark " .. tostring(entry)
    end,
    flavor = function(entry)
      return "Flavor " .. tostring(entry) .. "\nsecond line"
    end,
    word = function(key)
      return "Word " .. key
    end,
    flyPrompt = function(landmark)
      return landmark == nil and "Choose your destination." or ("Fly to " .. landmark .. "?")
    end,
    close = function()
      return "Close"
    end,
    menuLabel = function(index)
      return index == 0 and "Fly" or "Quit"
    end,
  }
end

---@param visited table<integer, boolean>?
---@return table facts
function PokegearMapFixture.facts(visited)
  visited = visited or { [3] = true, [15] = true }
  return {
    flypointVisited = function(index)
      return visited[index] == true
    end,
  }
end

---@return table the region-map context standing on location A
function PokegearMapFixture.context()
  return {
    fieldMap = "MAP_A",
    cellX = 12,
    cellY = 8,
    unlockLevel = 2,
    playerGender = "male",
  }
end

---@param manifest table?
---@return table record the validated asset record
function PokegearMapFixture.record(manifest)
  local record, err = PokegearAssetSchema.validate(manifest or PokegearMapFixture.manifest())
  assert(record ~= nil, "the synthetic map family validates: " .. tostring(err and err.message or err))
  return record
end

---@param params table?
---@return table box { controller, state, record }
function PokegearMapFixture.openMap(params)
  params = params or {}
  local MapController = require("game.hgss.src.pokegear.MapController")
  local record = params.record or PokegearMapFixture.record()
  local state = params.state or PokegearState.new({ seed = 4177 }, { catalog = record.catalog })
  state:registerCard("map")
  local controller = MapController.new({
    state = state,
    assets = record,
    mapContext = params.mapContext or PokegearMapFixture.context(),
    messages = params.messages or PokegearMapFixture.messages(),
    facts = params.facts or PokegearMapFixture.facts(),
    phoneProjection = params.phoneProjection or function()
      return {}
    end,
    roamerProjection = params.roamerProjection or {},
    switched = params.switched,
    effect = params.effect,
  })
  return { controller = controller, state = state, record = record }
end

---@param controller table
---@param count integer?
function PokegearMapFixture.tick(controller, count)
  for _ = 1, count or 1 do
    controller:updateFixed({})
  end
end

return PokegearMapFixture
