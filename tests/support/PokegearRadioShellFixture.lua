-- Shared synthetic production composition for radio shell scenarios: a
-- schema-validated six-skin companion manifest carrying the supplied shell,
-- radio, setup, map, fly, and phone visual roles, the complete broadcast
-- show catalog and audio role bindings, and one live-field runtime record
-- enough to open the real pocket-gear composition. Only caller-supplied
-- boundaries such as the image owner, clock, and audio facade vary; the
-- shell, card factories, controller, program, and host interaction remain
-- production-owned.

local FakePreparationQueue = require("tests.support.FakePreparationQueue")
local LocalClock = require("game.src.LocalClock")
local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
local PokegearComposition = require("game.hgss.src.pokegear.PokegearComposition")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local PokegearState = require("libs.hgss.src.save.PokegearState")
local RadioAudioFixture = require("tests.support.RadioAudioFixture")
local BroadcastFixture = require("tests.support.PokegearBroadcastFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local Fixture = {}

local SHOWS = {
  "radio.music",
  "radio.talk",
  "radio.search-party",
  "radio.serial-drama",
  "radio.buena",
  "radio.trainer-profiles",
  "radio.town-people",
  "radio.poke-flute",
  "radio.unown",
  "radio.rocket",
  "radio.mahogany",
  "radio.commercial",
}

---@param path string
---@param width integer
---@param height integer
---@return table<string, unknown>
local function visualRef(path, width, height)
  return { image = path, width = width, height = height, anchorX = 0, anchorY = 0 }
end

---@param prefix string
---@param width integer
---@param height integer
---@return table<integer, table<string, unknown>>
local function perSkin(prefix, width, height)
  local visuals = {}
  for skin = 0, 5 do
    visuals[skin] = visualRef("assets/generated/pokegear/" .. prefix .. "-skin-" .. skin .. ".g4im", width, height)
  end
  return visuals
end

---@return table radio textPalette section
local function radioTextPalette()
  local bank = {}
  for index = 1, 16 do
    bank[index] = { r = index, g = index, b = index }
  end
  local palettes = {}
  for skin = 0, 5 do
    palettes[skin] = { title = bank, window = bank }
  end
  return palettes
end

---@return table<string, unknown>
local function phoneSection()
  local palette = {}
  for index = 1, 16 do
    palette[index] = { r = index, g = index, b = index }
  end
  local listPalette = {}
  for skin = 0, 5 do
    listPalette[skin] = palette
  end
  local sprites = {}
  for sequence = 1, 9 do
    sprites[sequence] = {
      frames = {
        {
          image = "assets/generated/pokegear/phone-sprite-phone-" .. sequence .. "-1.g4im",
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
  local spritesDim = {}
  for sequence = 1, 9 do
    spritesDim[sequence] = {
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
  return {
    foreground = perSkin("phone-foreground", 256, 192),
    foregroundDim = perSkin("phone-foreground-dim", 256, 192),
    foregroundDimChoice = perSkin("phone-foreground-dim-choice", 256, 192),
    dimShellForeground = perSkin("phone-dim-shell-foreground", 256, 192),
    upper = perSkin("phone-upper", 256, 192),
    listPalette = listPalette,
    listPaletteDim = listPalette,
    tooltipPalette = listPalette,
    windowPalette = listPalette,
    sprites = { phone = sprites },
    spritesDim = { phone = spritesDim },
  }
end

---@return table<string, unknown>
local function spriteSet(prefix, count)
  local sequences = {}
  for sequence = 1, count do
    sequences[sequence] = {
      frames = {
        {
          image = "assets/generated/pokegear/" .. prefix .. "-" .. sequence .. "-1.g4im",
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
  return sequences
end


local function mapSection()
  local foreground = perSkin("map-foreground", 256, 296)
  local world = perSkin("map-world", 512, 512)
  local markingPanel = perSkin("map-marking-panel", 256, 192)
  local markingBackdrop = perSkin("map-marking-backdrop", 256, 192)
  local upper = perSkin("map-upper", 256, 192)
  local previews = perSkin("map-previews", 256, 280)
  local textPalette = {}
  for skin = 0, 5 do
    textPalette[skin] = {
      upper = { { r = 1, g = 1, b = 1 } },
      lower = { { r = 1, g = 1, b = 1 } },
    }
  end
  return {
    foreground = foreground,
    world = world,
    markingPanel = markingPanel,
    markingBackdrop = markingBackdrop,
    upper = upper,
    previews = previews,
    textPalette = textPalette,
    wordPalette = { { r = 1, g = 1, b = 1 } },
    sprites = {
      markers = spriteSet("map-sprite-markers", 2),
      mapObjects = spriteSet("map-sprite-objects", 2),
      wordPlate = spriteSet("map-sprite-word-plate", 1),
    },
  }
end

-- Builds the complete companion manifest matching the producer's normalized
-- section roles for every skin. Callers may mutate the returned record
-- before validation to remove one required role for failure scenarios.
---@return table<string, unknown>
function Fixture.manifest()
  local shows = {}
  for _, key in ipairs(SHOWS) do
    shows[#shows + 1] = { key = key }
  end
  return {
    schema = PokegearAssetSchema.SCHEMA,
    skins = { 0, 1, 2, 3, 4, 5 },
    shell = {
      foreground = perSkin("shell-foreground", 256, 192),
      information = perSkin("shell-information", 256, 192),
    },
    configure = {
      foreground = perSkin("configure-foreground", 256, 192),
      patch = perSkin("configure-patch", 48, 40),
      sprites = {
        configure = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/configure-sprite-configure-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
          [2] = {
            frames = {
              {
                image = "assets/generated/pokegear/configure-sprite-configure-2-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
          [3] = {
            frames = {
              {
                image = "assets/generated/pokegear/configure-sprite-configure-3-1.g4im",
                width = 16,
                height = 16,
                anchorX = 8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
          [4] = {
            frames = {
              {
                image = "assets/generated/pokegear/configure-sprite-configure-4-1.g4im",
                width = 16,
                height = 16,
                anchorX = 8,
                anchorY = 8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
    },
    phone = phoneSection(),
    map = mapSection(),
    fly = {
      world = visualRef("assets/generated/pokegear/fly-world.g4im", 512, 512),
      foreground = visualRef("assets/generated/pokegear/fly-foreground.g4im", 256, 256),
      top = visualRef("assets/generated/pokegear/fly-top.g4im", 256, 192),
      upper = visualRef("assets/generated/pokegear/fly-upper.g4im", 256, 192),
      previews = visualRef("assets/generated/pokegear/fly-previews.g4im", 256, 280),
      menuTiles = visualRef("assets/generated/pokegear/fly-menu-tiles.g4im", 216, 8),
      menuPalette = { { r = 1, g = 1, b = 1 } },
      textPalette = { upper = { { r = 1, g = 1, b = 1 } }, lower = { { r = 1, g = 1, b = 1 } } },
    },
    radio = {
      main = perSkin("radio-main", 256, 304),
      second = perSkin("radio-second", 256, 192),
      upper = perSkin("radio-upper", 256, 192),
      sprites = { radio = spriteSet("radio-sprite-radio", 5) },
      textPalette = radioTextPalette(),
    },
    catalog = {
      contacts = {
        { key = "radio.caller.mom", sortWeight = 10 },
      },
      contactOrder = { "radio.caller.mom" },
      callDefinitions = {},
      callTriggers = {},
      rematches = {},
      gifts = {},
      momPurchases = {},
      locations = {
        { key = "radio.place.new-bark" },
      },
      flypoints = {},
      regionMap = require("tests.support.PokegearRegionMapFixture").build(),
      reception = {
        alph = {},
        mahogany = {},
        forbidden = {},
      },
      shows = shows,
      radioEffects = {},
      radioAudio = RadioAudioFixture.binding(),
      outbreakMaps = {},
      outbreakOrder = {},
      talkMaps = {},
    },
    text = {},
    sequences = {},
  }
end

---@param mutate (fun(manifest: table<string, unknown>))?
---@return table<string, unknown>
function Fixture.validatedManifest(mutate)
  local record = PokegearAssetSchema.assertManifest(Fixture.manifest())
  if mutate ~= nil then
    mutate(record)
    record = PokegearAssetSchema.assertManifest(record)
  end
  return record
end

---@param width number
---@param height number
---@param topology table<string, unknown>?
---@return table<string, unknown>
function Fixture.displayFacts(width, height, topology)
  return {
    width = width,
    height = height,
    topology = topology or ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "pokegear-radio-shell:" .. tostring(width) .. "x" .. tostring(height),
  }
end

---@param opts table<string, unknown>?
---@return table<string, unknown>
local function makeMessageProvider()
  local provider = {}
  function provider:acquireBank(bank)
    assert(type(bank) == "number", "message bank identity is numeric")
    return { messageCount = 128 }
  end
  function provider:releaseBank(_) end
  function provider:get(bank, entry)
    assert(type(bank) == "number" and type(entry) == "number", "message references are numeric")
    return {
      text = "line " .. tostring(bank) .. "." .. tostring(entry),
      tokens = {},
    }
  end
  function provider:format(template)
    assert(type(template) == "table" and type(template.text) == "string", "formatted lines carry text")
    return {
      text = template.text,
      tokens = template.tokens or {},
      hadUnresolvedSubstitutions = false,
    }
  end
  return provider
end

---@return table<string, unknown>
local function makeEventState()
  local flags = {}
  local variables = {}
  local eventState = {}
  function eventState:isFlagSet(flagId)
    return flags[flagId] == true
  end
  function eventState:setFlag(flagId)
    flags[flagId] = true
  end
  function eventState:clearFlag(flagId)
    flags[flagId] = false
  end
  function eventState:getVar(varId)
    return variables[varId] or 0
  end
  function eventState:setVar(varId, value)
    variables[varId] = value
  end
  return eventState
end

---@param opts table<string, unknown>?
---@return table<string, unknown> box
function Fixture.compose(opts)
  opts = opts or {}
  local record = opts.manifest or PokegearAssetSchema.assertManifest(Fixture.manifest())
  local facts = opts.facts or Fixture.displayFacts(512, 192)
  local state = opts.state or PokegearState.new({ seed = opts.seed or 4177 }, { catalog = record.catalog })
  if opts.state == nil then
    if opts.radioRegistered ~= false then
      state:registerCard("radio")
    end
    if opts.skin ~= nil then
      state:setPreference("skin", opts.skin)
    end
    if opts.radioCursor ~= nil then
      state:setPreference("radioCursor", opts.radioCursor)
    end
    if opts.lastApp ~= nil then
      state:setPreference("lastApp", opts.lastApp)
    else
      state:setPreference("lastApp", "radio")
    end
  end
  local moment = opts.moment or { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 }
  local clock = opts.clock
    or LocalClock.new(function()
      return {
        year = moment.year,
        month = moment.month,
        day = moment.day,
        hour = moment.hour,
        minute = moment.minute,
        second = moment.second,
      }
    end)
  local random = PokegearRandom.new(opts.seed or 4177)
  local calendar = PokegearCalendar.new(state)
  local eventState = makeEventState()
  local provider = makeMessageProvider()
  local runtime = {
    presentation = opts.pool ~= nil,
    session = {
      currentMap = {
        mapSymbol = "MAP_NEW_BARK",
        mapId = 60,
        mapSectionNativeId = 60,
        fieldData = {
          region = "JOHTO",
          transitionEnvironment = "outdoors",
          worldMap = { mainMatrix = true, x = 0, y = 0 },
        },
      },
    },
    scripts = { worldState = eventState },
    eventState = eventState,
    currentOutbreak = opts.currentOutbreak or function()
      return nil
    end,
    radioTalkMaps = function(_, _)
      return BroadcastFixture.newTalkMaps()("johto", false)
    end,
    dexKnowledge = {
      hasNationalDex = function()
        return false
      end,
      hasPokedex = function()
        return false
      end,
      isCaught = function()
        return false
      end,
    },
    bagService = {
      has = function()
        return false
      end,
      quantity = function()
        return 0
      end,
    },
    playerData = { profile = { name = "GOLD", gender = 0, badges = {} } },
    monCatalog = {
      species = function()
        return { name = "EEVEE" }
      end,
    },
    fontDef = { charmap = {}, glyphs = { [0] = { advance = 6 } } },
    messageProvider = provider,
    pokegearRandom = random,
    pokegearCalendar = calendar,
    pokegearState = state,
    pokegearCatalog = record.catalog,
    presentationDisplay = facts,
    localClock = clock,
    imageAssets = opts.pool,
    assetPreparation = opts.preparationQueue or FakePreparationQueue.new(),
    radioMusicIs = function()
      return false
    end,
    mapLoader = require("tests.support.MapHeaderWorld").loader({ 60 }),
  }
  local audio = opts.audio
  if audio == nil then
    audio = require("tests.support.PokegearBroadcastFixture").newAudioStandIn()
    audio.effectiveMusic = function()
      return 0
    end
    audio.fadeMusicOut = function(self, _spec)
      self.fades = (self.fades or 0) + 1
    end
    audio.finishRadioUi = function(self)
      self.finishCalls = (self.finishCalls or 0) + 1
    end
    audio.play = function() end
    audio.stop = function() end
    audio.isEffectPlaying = function()
      return false
    end
    audio.isAnyEffectPlaying = function()
      return false
    end
    audio.isEffectWaitComplete = function()
      return true
    end
    audio.playFanfare = function() end
    audio.isFanfarePlaying = function()
      return false
    end
  end
  local messages = {
    greeting = "radio.greeting.ref",
    resolvePhoneUiMessage = function(_, entryId)
      return { text = "ui" .. tostring(entryId), tokens = { { kind = "glyph", text = "u" } } }
    end,
  }
  local bundle = PokegearComposition.compose(runtime, {
    state = state,
    catalog = record.catalog,
    assets = record,
    clock = clock,
    audio = audio,
    messages = messages,
    world = {
      phoneSignal = function()
        return true
      end,
      locationMarkers = function()
        return {}
      end,
    },
  })
  runtime.pokegear = bundle
  return {
    runtime = runtime,
    bundle = bundle,
    state = state,
    catalog = record.catalog,
    manifest = record,
    audio = audio,
    clock = clock,
    eventState = eventState,
    facts = facts,
  }
end

return Fixture
