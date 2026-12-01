-- The closed-field touch menu through the production field composition: a
-- single-screen tap or click on the bottom-left menu affordance opens the
-- existing Start Menu exactly once, a tap issued mid-step opens it at the
-- next idle boundary without teleporting the player, and no tap ever draws
-- before the GPU. Acceptance stops before GPU rendering; audio output is a
-- deterministic recording fake and the save root is isolated per boot.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local StartMenuInterface = require("game.hgss.src.field.StartMenuInterface")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map:7", "map-data:7", "audio-bank:730" },
    tags = { "field", "menu" },
  },
  tests = {},
}

local OPTIONS_ACTION = "vanilla.options"
local FLAG_GOT_OPTIONS = FieldScriptSymbols.flagsByName.FLAG_GOT_OPTIONS_BUTTON

-- The bottom-left corner the compact menu affordance must cover: a 44px
-- host-pixel target anchored to the usable corner. The implementation owns the
-- exact frame, but the contract pins the corner it must answer.
local function menuProbe(bounds)
  return bounds.x + 28, bounds.y + bounds.height - 28
end

local function withGame(fn)
  local bootWidth, bootHeight = love.graphics.getDimensions()
  local game = AcceptanceHarness.new():boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
    fieldOptions = {
      screenTopology = ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = bootWidth, height = bootHeight },
        touch = true,
        role = "world",
      }),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game, bootWidth, bootHeight)
    Assert.equal(game:renderAttempts(), 0, "closed-field touch acceptance must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- The production FieldState pointer lane and closed-menu plan over the real
-- runtime owners. The render-trapped suite publishes the owner's resolved
-- plan into the presented-frame slot; only measurement and glyph loading are inert.
local function hostCallbacks(game)
  local width, height = love.graphics.getDimensions()
  local runtime = {}
  for key, value in pairs(game.runtime) do
    runtime[key] = value
  end
  local viewport = {}
  for key, value in pairs(runtime.viewport) do
    viewport[key] = value
  end
  viewport.worldViewport = { x = 12, y = 8, width = width - 24, height = height - 16 }
  runtime.viewport = viewport
  local presentation = setmetatable({
    uiManifest = runtime.uiManifest,
    _shortcutLayout = ApplicationPresentation.new(
      StartMenuInterface.defaults(),
      runtime.presentationOverrides ~= nil and runtime.presentationOverrides.start_menu or nil
    ),
    _measureDisplay = function()
      return assert(runtime.presentationDisplay, "the field menu uses the live display measurement")
    end,
    textRenderer = {
      textWidth = function(_, text)
        return #text * 8
      end,
    },
    inputGlyphs = function()
      return nil
    end,
  }, FieldPresentationResources)
  local state = setmetatable({
    runtime = setmetatable(runtime, getmetatable(game.runtime)),
    presentationResources = presentation,
    _actorDesiredReady = true,
    _presentedRuntimeMap = runtime.runtimeMap,
    _stalePointerTails = {},
    _shortcutTabPresses = {},
    _menuPresses = {},
    _suppressedHudPointers = {},
    _closedHudRevision = 0,
    _presentedClosedHudRevision = 0,
    _presentedClosedHudPlan = nil,
  }, FieldState)
  local bounds = assert(state:_hudUsableBounds(), "the field runtime publishes usable HUD bounds")
  local shortcutSlide = runtime.shortcutSlide
  local visibleShortcuts = shortcutSlide ~= nil
    and not shortcutSlide:isHidden()
    and state:_closedHudVisible()
    and state:_closedHudAvailable()
  local shortcuts = visibleShortcuts and runtime:fieldShortcuts() or nil
  local plan = presentation:closedHudPlan(
    bounds,
    shortcuts ~= nil and #shortcuts.registeredItems or 0,
    shortcuts ~= nil and shortcuts.runningShoes ~= nil,
    visibleShortcuts and assert(shortcutSlide):offset() or 0,
    assert(state.runtime.inputProfile).current(),
    true
  )
  state._presentedClosedHudPlan = assert(plan, "the production HUD plan resolves for the live runtime bounds")
  local x, y = menuProbe(bounds)
  local hit = assert(plan.menu).hit
  Assert.isTrue(
    x >= hit.x and x < hit.x + hit.width and y >= hit.y and y < hit.y + hit.height,
    "the independent usable-corner probe lies inside the production plan's menu target"
  )
  return state
end

local function hostPhase(game)
  return game.runtime.applicationHost:status().phase
end

-- Installation-wide device choices behind the committed-settings seam, as in
-- the device-preferences journey: single touch display, tap navigation, and
-- automatic shortcuts. The suite exercises what the closed HUD must do with
-- the committed snapshot; the Options commit path itself is proven there.
local function installPorts(game, backing, touchMode)
  local settings = {
    schema = "portemon-device-preferences-v1",
    volumePercent = 80,
    touchMode = touchMode or "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
  }
  if backing.record ~= nil then
    settings = {}
    for key, value in pairs(backing.record) do
      settings[key] = value
    end
  end
  local device = { commits = 0 }
  function device.current()
    return settings
  end
  function device.previewVolume(_) end
  function device.commit(candidate)
    device.commits = device.commits + 1
    local published = {}
    for key, value in pairs(candidate) do
      published[key] = value
    end
    published.schema = "portemon-device-preferences-v1"
    settings = published
    backing.record = {}
    for key, value in pairs(published) do
      backing.record[key] = value
    end
  end
  function device.restore() end
  game.runtime.devicePreferences = device
  local profile = {
    family = "pointer",
    physicalGamepadPresent = false,
    keyboardPresent = false,
    lastController = nil,
  }
  game.runtime.inputProfile = {
    current = function()
      return profile
    end,
  }
  return device
end

local function menuStatus(game)
  local status = game.runtime.applicationHost:status()
  Assert.equal(status.phase, FieldApplicationHost.PHASES.menu, "the start menu must own the tick")
  return assert(status.menu, "the menu phase must expose the controller status")
end

local function actionById(game, id)
  for _, action in ipairs(assert(menuStatus(game).actions, "menu status must list actions")) do
    if action.id == id then
      return action
    end
  end
  return nil
end

local function closeStartMenu(game)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("start menu closes", function(snapshot)
    return hostPhase(game) == FieldApplicationHost.PHASES.closed and not snapshot.fieldLocked
  end, 120)
end

function T.tests.touch_and_mouse_share_one_closed_menu_button_on_a_single_screen()
  withGame(function(game)
    installPorts(game, {})
    game:setWorldState({ flag = FLAG_GOT_OPTIONS })
    local state = hostCallbacks(game)
    local bounds = assert(state:_hudUsableBounds())
    local x, y = menuProbe(bounds)
    state:touchpressed(11, x, y)
    game:step()
    state:touchreleased(11, x, y)
    state:mousepressed(x, y, 1)
    game:step()
    state:mousereleased(x, y, 1)
    game:advanceUntil("the closed-field menu tap opens the start menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    local options = actionById(game, OPTIONS_ACTION)
    Assert.isTrue(
      options ~= nil and options.enabled == true,
      "the opened screen is the ordinary start menu with its unlocked options entry"
    )
    closeStartMenu(game)
  end)
end

function T.tests.committed_pad_mode_blocks_touch_world_capture_but_not_mouse()
  withGame(function(game)
    local device = installPorts(game, {}, "pad")
    local state = hostCallbacks(game)
    Assert.isFalse(state:_acceptsWorldPointer(true), "committed PAD mode rejects a real world touch")
    Assert.isTrue(state:_acceptsWorldPointer(false), "PAD mode leaves desktop mouse navigation enabled")
    device.commit({
      volumePercent = 80,
      touchMode = "tap",
      shortcuts = "auto",
      vibration = false,
      gamepadLayout = "auto",
    })
    Assert.isTrue(state:_acceptsWorldPointer(true), "committing TAP admits the same touch-capable world")
  end)
end

function T.tests.menu_tapped_mid_step_opens_once_at_the_next_idle_boundary()
  withGame(function(game)
    installPorts(game, {})
    game:setWorldState({ flag = FLAG_GOT_OPTIONS })
    local state = hostCallbacks(game)
    local before = game:snapshot().player
    game.runtime:press("north")
    game:step()
    game:step()
    local bounds = assert(state:_hudUsableBounds())
    local x, y = menuProbe(bounds)
    state:touchpressed(12, x, y)
    game:step()
    state:touchreleased(12, x, y)
    game.runtime:release("north")
    game:advanceUntil("the mid-step menu tap opens the start menu once idle", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 180)
    local after = game:snapshot().player
    local drift = math.abs(after.fieldX - before.fieldX) + math.abs(after.fieldZ - before.fieldZ)
    Assert.isTrue(drift <= 2, "the buffered menu edge never teleports the player")
    Assert.equal(hostPhase(game), FieldApplicationHost.PHASES.menu, "exactly one menu owns the tick")
    closeStartMenu(game)
  end)
end

return T
