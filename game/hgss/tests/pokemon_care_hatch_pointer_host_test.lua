-- The care host routes ordered pointer events into the hatch scene only after
-- the presentation lease is ready and only while the source nickname answer
-- stage admits them.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local EggHatchSurface = require("libs.hgss.src.ui.EggHatchSurface")
local FakeCache = require("tests.support.FakeCache")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local PokemonCareScriptHost = require("game.hgss.src.field.PokemonCareScriptHost")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = { tests = {} }

local function audio()
  return {
    play = function() end,
    playMusic = function() end,
    playFanfare = function() end,
    playCry = function() end,
    isCryFinished = function()
      return true
    end,
    isFanfarePlaying = function()
      return false
    end,
  }
end

local function hatchManifest()
  local steps = {}
  for index = 1, 10 do
    steps[index] = { next = -1, duration = 0, xOffset = 0 }
  end
  local function clip(playback, ticks)
    return {
      playback = playback,
      loopFrom = 1,
      totalTicks = ticks,
      frames = { { image = "stub", width = 1, height = 1, offsetX = 0, offsetY = 0, durationTicks = ticks } },
    }
  end
  local triple = {
    foreground = { r = 255, g = 255, b = 255 },
    shadow = { r = 88, g = 88, b = 88 },
    background = { r = 0, g = 0, b = 0 },
  }
  return {
    schema = PokemonCareCache.HATCH_SCHEMA,
    background = { image = "stub-bg", width = 256, height = 192 },
    window = { x = 16, y = 152, width = 216, height = 32 },
    egg = {
      frames = { { image = "stub-egg", width = 32, height = 32, offsetX = -16, offsetY = -16, durationTicks = 1 } },
    },
    bars = {
      frames = { { image = "stub-bars", width = 256, height = 48, offsetX = 0, offsetY = 0, durationTicks = 4 } },
    },
    sub = {
      background = { image = "stub-sub-bg", width = 256, height = 192 },
      overlay = { image = "stub-sub-overlay", width = 256, height = 192 },
      windows = {
        yes = { x = 32, y = 64, width = 192, height = 16 },
        no = { x = 32, y = 112, width = 192, height = 16 },
      },
      cursor = { idle = clip("loop", 4), press = clip("once", 14) },
    },
    texts = {
      hatched = { id = 0, tokens = { { kind = "glyph", code = 65 } } },
      nicknameQuestion = { id = 1, tokens = { { kind = "glyph", code = 65 } } },
      yes = { id = 2, tokens = { { kind = "glyph", code = 65 } } },
      no = { id = 3, tokens = { { kind = "glyph", code = 65 } } },
    },
    textColors = { window = triple, answer = triple },
    pictures = {
      heights = { ["PICHU/f0/male/plain"] = 32 },
      animations = { PICHU = { cryDelay = 20, steps = steps } },
      motion = {
        species = {
          PICHU = { program = 0, delay = 0, totalTicks = 1 },
        },
        programs = {
          [0] = {
            samples = {
              { durationTicks = 1, dx = 0, dy = 0, scaleX = 1, scaleY = 1, rotationTurns = 0, visible = true },
            },
          },
        },
      },
    },
    particles = {
      egg = {
        emitters = { { id = 0, textureImage = "stub-particle" } },
        textures = { { image = "stub-particle", width = 8, height = 8 } },
      },
      manaphy = {
        emitters = { { id = 0, textureImage = "stub-particle" } },
        textures = { { image = "stub-particle", width = 8, height = 8 } },
      },
    },
  }
end

local function measurement()
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "hatch-host-pointer:256x192",
  }
end

local function rendererFor(manifest)
  local graphics = {
    draw = function() end,
    setColor = function() end,
    rectangle = function() end,
  }
  local fontDef = { charmap = {}, lineHeight = 16, glyphs = { [0] = { advance = 8 } } }
  local function textRenderer()
    return {
      fontDef = fontDef,
      windowBackgroundColor = function()
        return { 0, 0, 0 }
      end,
      prepareLineQuads = function() end,
      drawLineWithPalette = function() end,
    }
  end
  local renderer = EggHatchSurface.newRenderer({
    graphics = graphics,
    manifest = manifest,
    prepared = {},
    images = {},
    texts = { script = { [0] = { lines = {} }, [1] = { lines = {} } }, yes = { lines = {} }, no = { lines = {} } },
    clips = { idle = {}, press = {} },
    text1 = textRenderer(),
    text4 = textRenderer(),
    picture = nil,
    measureDisplay = measurement,
  })
  renderer.emitParticles = function() end
  renderer.updateFixed = function() end
  renderer.particlesRunning = function()
    return false
  end
  return renderer
end

-- Single-pane touch coordinates: the source Yes row y 50..91 and No row
-- y 99..139 sit in the canonical 256x192 pane.
local YES_POINTER = {
  { type = "pointer_down", pointerId = "touch:1", x = 128, y = 70 },
  { type = "pointer_up", pointerId = "touch:1", x = 128, y = 70 },
}
local NO_POINTER = {
  { type = "pointer_down", pointerId = "touch:no", x = 128, y = 120 },
  { type = "pointer_up", pointerId = "touch:no", x = 128, y = 120 },
}

function T.tests.ready_hatch_routes_answer_pointer_and_pending_hatch_discards_it()
  local manifest = hatchManifest()
  local renderer = rendererFor(manifest)
  local prepares = 0
  local lease = {
    prepare = function()
      prepares = prepares + 1
      if prepares == 1 then
        return { kind = "pending" }
      end
      return { kind = "ready", assets = {}, presentation = { renderer = renderer, name = "PICHU" } }
    end,
    presentation = function()
      if prepares == 0 then
        return nil
      end
      return { renderer = renderer, name = "PICHU" }
    end,
    release = function() end,
  }
  local cacheFs = CacheFs.forVersion("heartgold", FakeCache.new())
  cacheFs:writeLua(PokemonCareCache.hatchManifestPath(), manifest)
  local drains = 0
  local host = PokemonCareScriptHost.new({
    runtime = {
      cacheFs = cacheFs,
      audio = audio(),
      input = {
        takePointerEvents = function()
          drains = drains + 1
          return {}
        end,
      },
      acquirePokemonCarePresentation = function()
        return lease
      end,
    },
  })
  local request = {
    kind = "hatch",
    variant = "egg",
    species = 172,
    speciesKey = "PICHU",
    form = 0,
    gender = "male",
    shiny = false,
    nickname = "PICHU",
  }
  local handle = host:open(request)
  host:step(handle, { uiEvents = YES_POINTER })
  Assert.equal(drains, 1, "pending preparation drains the field pointer tail")

  for _ = 1, 2000 do
    host:step(handle, {})
    local status = assert(host:snapshot())
    if status.question then
      break
    end
  end
  Assert.isTrue(assert(host:snapshot()).question, "the ready scene reaches its nickname question")
  host:step(handle, { uiEvents = {
    { type = "pointer_down", pointerId = "abandoned", x = 128, y = 70 },
  } })
  host:cancelPointerCapture()
  host:step(handle, { uiEvents = {
    { type = "pointer_up", pointerId = "abandoned", x = 128, y = 70 },
  } })
  Assert.isTrue(assert(host:snapshot()).question, "focus cancellation discards the abandoned answer gesture")
  host:step(handle, { uiEvents = YES_POINTER })
  Assert.equal(host:snapshot().phase, "answer_press", "the mapped Yes enters the cursor press transition")

  for _ = 1, 40 do
    host:step(handle, {})
    if host:result(handle) ~= nil then
      break
    end
  end
  Assert.isTrue(assert(host:result(handle)).wantToName, "the host publishes the pointer Yes result")
  host:close(handle)

  local noHandle = host:open(request)
  for _ = 1, 2000 do
    host:step(noHandle, {})
    if assert(host:snapshot()).question then
      break
    end
  end
  host:step(noHandle, { uiEvents = NO_POINTER })
  for _ = 1, 40 do
    host:step(noHandle, {})
    if host:result(noHandle) ~= nil then
      break
    end
  end
  Assert.isFalse(assert(host:result(noHandle)).wantToName, "the painted No answer reaches the no-nickname result")
  host:close(noHandle)
end

return T
