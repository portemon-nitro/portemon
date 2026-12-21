local Assert = require("tests.support.Assert")
local Overlay117Effect = require("libs.hgss.src.transition.battle.Overlay117Effect")

local T = {}

local function spriteSet(prefix)
  return {
    [prefix .. "-palette"] = { colors = { { r = 0, g = 0, b = 0 }, { r = 250, g = 30, b = 20 } } },
    [prefix .. "-character"] = { depth = 3, tiles = string.rep(string.char(0x11), 32) },
    [prefix .. "-cell"] = {
      cells = { { objs = { { tile = 0, width = 8, height = 8, x = -4, y = -4, palette = 0 } } } },
    },
    [prefix .. "-animation"] = {
      anims = {
        {
          frames = { { cell = 0, duration = 1, translateX = 0, translateY = 0, scaleX = 1, scaleY = 1, rotation = 0 } },
        },
      },
    },
  }
end

local function introRoute()
  local resources = spriteSet("grunt")
  return {
    key = "trainer/team-rocket",
    role = "trainer-transition",
    assetGroups = {
      sprite = {
        palette = "grunt-palette",
        character = "grunt-character",
        cell = "grunt-cell",
        animation = "grunt-animation",
      },
    },
  },
    resources
end

local function backgroundMap()
  local entries = {}
  for index = 1, 32 * 24 do
    entries[index] = { tile = 0, palette = 0, flipH = false, flipV = false }
  end
  return { width = 256, height = 192, entries = entries }
end

local function workerRoute()
  local resources = spriteSet("executive")
  resources["rocket-bg-palette"] = {
    colors = {
      { r = 0, g = 0, b = 0 },
      { r = 200, g = 40, b = 40 },
      { r = 0, g = 0, b = 0 },
    },
  }
  resources["rocket-bg-character"] = { depth = 3, tiles = string.rep(string.char(0x11), 32) }
  resources["rocket-bg-map-scroll"] = backgroundMap()
  resources["rocket-bg-map-banner"] = backgroundMap()
  resources["rocket-bg-map-slide"] = backgroundMap()
  resources["rocket-name-palette"] = {
    colors = {
      { r = 0, g = 0, b = 0 },
      { r = 248, g = 248, b = 248 },
      { r = 80, g = 80, b = 80 },
      { r = 0, g = 0, b = 0 },
    },
  }
  return {
    key = "trainer/archer",
    role = "trainer-transition",
    messages = { "transition/trainer-name" },
    assetGroups = {
      record = {
        palette = "executive-palette",
        character = "executive-character",
        cell = "executive-cell",
        animation = "executive-animation",
      },
      background = {
        palette = "rocket-bg-palette",
        character = "rocket-bg-character",
        maps = { "rocket-bg-map-scroll", "rocket-bg-map-banner", "rocket-bg-map-slide" },
      },
      nameWindow = { palette = "rocket-name-palette" },
    },
  },
    resources
end

local function startEffect(route, resources, context)
  local effect = Overlay117Effect.new(route, resources, context)
  effect:prepareGraphics(love.graphics)
  effect:start()
  return effect
end

local function startWorker(route, resources)
  return startEffect(route, resources, { messageText = { ["transition/trainer-name"] = "ARCHER" } })
end

local function stepTo(effect, phase, bound)
  local ticks = 0
  while effect:frame().sourcePhase < phase and ticks < bound do
    effect:stepSourceTick()
    ticks = ticks + 1
  end
  return ticks
end

function T.intro_flies_six_sprites_to_the_center_and_hides_each_on_arrival()
  local route, resources = introRoute()
  local effect = startEffect(route, resources)
  Assert.equal(effect:frame().shape, "intro", "sprite-only routes run the intro")
  Assert.equal(effect:stepSourceTick(), false, "intro initializes with planes on")
  stepTo(effect, 3, 40)
  Assert.equal(effect:frame().sourcePhase, 3, "the flash wait ends in the sprite launch state")
  local maxVisible = 0
  local launched = false
  local ticks = 0
  while effect:frame().sourcePhase == 3 and ticks < 120 do
    effect:stepSourceTick()
    ticks = ticks + 1
    local visible = 0
    for _, sprite in ipairs(effect:frame().sprites) do
      if sprite.visible then
        visible = visible + 1
      end
    end
    maxVisible = math.max(maxVisible, visible)
    if not launched and effect:frame().sprites[1].visible then
      launched = true
      Assert.equal(
        effect:frame().sprites[1].position.x,
        260 * 4096,
        "the first sprite launches from its native start corner"
      )
      Assert.equal(effect:frame().sprites[1].affine.scaleX, 2, "a launched sprite starts at native double scale")
    end
  end
  Assert.isTrue(launched, "the launch state sends the first sprite")
  Assert.isTrue(maxVisible <= 3, "sprites fly one or two at a time instead of resting in a row")
  stepTo(effect, 5, 60)
  for index, sprite in ipairs(effect:frame().sprites) do
    Assert.isFalse(sprite.visible, "sprite " .. index .. " hides once it reaches the center")
  end
  Assert.equal(effect:frame().sourcePhase, 5, "the settled sprites arm the intro fade")
  Assert.deepEqual(
    effect:frame().paletteFade.args,
    { 0xC, 1, 4, 0, 3, 0x22 },
    "intro fade reports its raw native words"
  )
  local ticks = 0
  while not effect:stepSourceTick() and ticks < 100 do
    ticks = ticks + 1
  end
  Assert.isNil(effect._resources, "intro teardown releases its sprite set")
  Assert.equal(#effect._sprites, 0, "intro teardown deletes its six sprites")
  effect:dispose()
end

function T.worker_runs_the_thirteen_phase_trainer_sequence_with_raw_counts()
  local route, resources = workerRoute()
  local effect = startWorker(route, resources)
  Assert.equal(effect:frame().shape, "worker", "record routes run the shared worker")
  Assert.equal(effect:stepSourceTick(), false, "worker initializes with planes on")
  Assert.isTrue(effect:frame().planesEnabled, "worker enables engine-A planes at phase zero")
  Assert.isFalse(effect:frame().sprites[1].visible, "the portrait stays hidden during setup")
  Assert.equal(effect:frame().sprites[1].position.x, 320 * 4096, "the portrait parks offscreen right at setup")
  Assert.isFalse(effect:frame().window.visible, "the name window stays hidden until the slide-in")
  stepTo(effect, 2, 30)
  Assert.equal(effect:frame().background.screen, "rocket-bg-map-scroll", "the scroll phase shows the first screen")
  Assert.equal(
    effect:frame().background.scrollX,
    24,
    "the first scroll tick advances the background by its native step"
  )
  stepTo(effect, 3, 30)
  Assert.equal(effect:frame().background.scrollX, 24 * 12, "twelve scroll ticks advance the background")
  stepTo(effect, 6, 60)
  Assert.equal(effect:frame().windowOpenHeight, 96, "the middle window opens to its full native height")
  Assert.equal(effect:frame().background.screen, "rocket-bg-map-banner", "the opened window shows the banner screen")
  effect:stepSourceTick()
  Assert.isTrue(effect:frame().sprites[1].visible, "the portrait appears for the slide-in")
  Assert.isTrue(
    effect:frame().sprites[1].position.x < 320 * 4096 and effect:frame().sprites[1].position.x > 128 * 4096,
    "the portrait slides in from the right edge"
  )
  Assert.equal(effect:frame().background.screen, "rocket-bg-map-slide", "the slide-in swaps in its own screen")
  stepTo(effect, 8, 60)
  Assert.equal(effect:frame().sprites[1].position.x, 128 * 4096, "the portrait settles at screen center")
  Assert.isTrue(effect:frame().window.visible, "the name window shows once the portrait settles")
  Assert.equal(effect:frame().window.scrollX, -(128 + 8), "the name window follows the portrait position")
  effect:stepSourceTick()
  Assert.equal(effect:frame().screenBrightness, 14, "the brightness transition steps down from white")
  stepTo(effect, 11, 80)
  Assert.equal(effect:frame().sprites[1].position.x, -96 * 4096, "the portrait slides out to its native endpoint")
  Assert.isFalse(effect:frame().window.visible, "the name window hides as the portrait leaves")
  Assert.deepEqual(
    effect:frame().paletteFade.args,
    { 4, 1, 0, 4, 0, 0x7FFF },
    "final fade reports its raw native words"
  )
  local doneTicks = 0
  while not effect:stepSourceTick() and doneTicks < 100 do
    doneTicks = doneTicks + 1
  end
  Assert.isNil(effect._resources, "worker teardown releases its record and background")
  effect:dispose()
end

function T.worker_reports_window_message_and_brightness_sentinel()
  local route, resources = workerRoute()
  local effect = startWorker(route, resources)
  local window = effect:frame().window
  Assert.equal(window.messageRoute, "transition/trainer-name", "worker exposes its selected trainer-name message")
  Assert.equal(window.text, "ARCHER", "worker window prints the expanded trainer name")
  Assert.equal(window.x, 0, "worker window opens at its native tile column")
  Assert.equal(window.y, 20, "worker window opens at its native tile row")
  Assert.deepEqual(
    window.palette.foreground,
    { r = 248, g = 248, b = 248 },
    "worker window text uses the first name-window colour"
  )
  Assert.deepEqual(window.palette.shadow, { r = 80, g = 80, b = 80 }, "worker window text uses the second colour")
  stepTo(effect, 8, 80)
  effect:stepSourceTick()
  Assert.deepEqual(
    effect:frame().brightness.args,
    { 8, 0, 0x10, 0x1E },
    "brightness transition reports its raw native words"
  )
  Assert.equal(effect:frame().brightness.sentinel, 0x14A5, "brightness carries its raw completion sentinel")
  effect:dispose()
end

function T.tasked_trainer_routes_and_unknown_shapes_fail_closed()
  local intro, introResources = introRoute()
  local tasked =
    { role = "trainer-transition", task = { kind = "overlay115-gym-rival-intro" }, assetGroups = intro.assetGroups }
  local ok = pcall(function()
    return Overlay117Effect.new(tasked, introResources)
  end)
  Assert.equal(ok, false, "tasked trainer routes stay with their intro-task family")
  local worker, workerResources = workerRoute()
  local rival = { role = "rival-transition", assetGroups = worker.assetGroups }
  local rivalOk = pcall(function()
    return Overlay117Effect.new(rival, workerResources)
  end)
  Assert.equal(rivalOk, false, "rival roles stay with their intro-task family")
  local empty = pcall(function()
    return Overlay117Effect.new({ role = "trainer-transition", assetGroups = {} }, {})
  end)
  Assert.equal(empty, false, "trainer routes without a sprite or record group fail closed")
  local effect = startEffect(intro, introResources)
  local doneTicks = 0
  while not effect:stepSourceTick() and doneTicks < 100 do
    doneTicks = doneTicks + 1
  end
  local again = pcall(function()
    return effect:stepSourceTick()
  end)
  Assert.equal(again, false, "completed rocket tasks cannot advance")
  effect:dispose()
end

return { tests = T }
