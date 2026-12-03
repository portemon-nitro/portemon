-- The installation-wide device settings through the production field
-- composition: the real Start Menu unlock opens the real Options child, the
-- full player-plus-device row list publishes its committed defaults, a
-- keyboard edit and a true touch tap change installation choices, Confirm
-- publishes one whole device record beside the player record without
-- touching the save schema, the values survive an ordinary save and a
-- runtime replacement, and a failed publication keeps the screen open with
-- its draft. A second journey proves Quit restores the committed gain.
-- Acceptance stops before GPU rendering; audio output is a deterministic
-- recording fake and the save root is isolated per boot.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local OptionsInterface = require("game.hgss.src.options.OptionsInterface")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map:7", "map-data:7", "audio-bank:730" },
    tags = { "field", "menu", "options" },
  },
  tests = {},
}

local OPTIONS_ACTION = "vanilla.options"
local OPTIONS_APPLICATION = FieldApplicationIds.OPTIONS
local FLAG_GOT_OPTIONS = FieldScriptSymbols.flagsByName.FLAG_GOT_OPTIONS_BUTTON
local FLAG_GOT_SAVE = FieldScriptSymbols.flagsByName.FLAG_GOT_SAVE_BUTTON

local EXPECTED_ROWS = {
  "textSpeed",
  "battleScene",
  "battleStyle",
  "battleSpeed",
  "soundMode",
  "textFrame",
  "touchMode",
  "shortcuts",
  "vibration",
  "gamepadLayout",
  "performanceOverlay",
  "volume",
}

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
        touch = false,
        role = "world",
      }),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "device options acceptance must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- The production FieldState callbacks LOVE dispatches. No synthetic input
-- behavior of its own. The shortcut-press table mirrors what FieldState.new
-- installs so the production press/release path observes the same shape.
local function hostCallbacks(game)
  return FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      input = game.runtime.input,
      actionKeys = game.runtime.actionKeys,
      cancelKeys = game.runtime.cancelKeys,
      menuKeys = game.runtime.menuKeys,
    },
  }, FieldState))
end

local function hostPhase(game)
  return game.runtime.applicationHost:status().phase
end

local function openStartMenu(game)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  return game:advanceUntil("start menu becomes modal", function()
    return hostPhase(game) == FieldApplicationHost.PHASES.menu
  end, 120)
end

local function closeStartMenu(game)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("start menu closes", function(snapshot)
    return hostPhase(game) == FieldApplicationHost.PHASES.closed and not snapshot.fieldLocked
  end, 120)
end

local function menuStatus(game)
  local status = game.runtime.applicationHost:status()
  Assert.equal(status.phase, FieldApplicationHost.PHASES.menu, "the start menu must own the tick")
  return assert(status.menu, "the menu phase must expose the controller status")
end

local function actionById(status, id)
  for _, action in ipairs(assert(status.actions, "menu status must list actions")) do
    if action.id == id then
      return action
    end
  end
  return nil
end

local function cursorActionId(status)
  local position = assert(status.selectedPosition, "menu status must expose the selected position")
  for _, action in ipairs(assert(status.actions, "menu status must list actions")) do
    if action.position == position then
      return action.id
    end
  end
  error("start menu cursor does not resolve to a visible action", 0)
end

local function navigateTo(game, state, id)
  local status = menuStatus(game)
  for _ = 1, #status.actions + 1 do
    if cursorActionId(menuStatus(game)) == id then
      return
    end
    state:keypressed("s")
    game:step()
    state:keyreleased("s")
  end
  error("start menu never focuses " .. id, 0)
end

local function confirm(game)
  game.runtime.input:pressAction("key:return")
  game:step()
  game.runtime.input:releaseAction("key:return")
end

local function optionsView(game)
  local status = game.runtime.applicationHost:status()
  Assert.equal(
    status.phase,
    FieldApplicationHost.PHASES.application,
    "the options application must own the tick while open"
  )
  Assert.equal(status.applicationId, OPTIONS_APPLICATION, "the launched application must be options")
  local view = assert(status.application, "the options application must expose its status")
  assert(type(view) == "table", "the options status must be a record")
  return view
end

local function openOptions(game, state)
  game:setWorldState({ flag = FLAG_GOT_OPTIONS })
  openStartMenu(game)
  local action = actionById(menuStatus(game), OPTIONS_ACTION)
  Assert.isTrue(
    action ~= nil and action.enabled == true,
    "the unlocked options entry enables through source policy and catalogue capability"
  )
  navigateTo(game, state, OPTIONS_ACTION)
  confirm(game)
  game:advanceUntil("options application opens over the retained menu", function()
    return hostPhase(game) == FieldApplicationHost.PHASES.application
  end, 120)
  return optionsView(game)
end

local function rowIds(view)
  local ids = {}
  for _, row in ipairs(assert(view.rows, "the options status must publish its rows")) do
    ids[#ids + 1] = row.id
  end
  return ids
end

local function rowById(view, id)
  for _, row in ipairs(assert(view.rows, "the options status must publish its rows")) do
    if row.id == id then
      return row
    end
  end
  error("row " .. id .. " is not published", 0)
end

local function pressKey(game, state, key)
  state:keypressed(key)
  game:step()
  state:keyreleased(key)
end

local function navigateDownTo(game, state, id)
  for _ = 1, 14 do
    if optionsView(game).focusId == id then
      return
    end
    pressKey(game, state, "s")
  end
  error("options never focuses " .. id, 0)
end

-- In-memory installation settings behind the committed-settings seam: the
-- suite exercises the real Options commit/restore path without touching
-- the global preference file. The journey installs only the device port
-- the composition borrows.
local function installPorts(game, backing, failDeviceCommit)
  local gains = {}
  local settings = {
    schema = "portemon-device-preferences-v1",
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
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
  function device.previewVolume(percent)
    gains[#gains + 1] = percent
  end
  function device.commit(candidate)
    device.commits = device.commits + 1
    if failDeviceCommit ~= nil then
      error(failDeviceCommit, 0)
    end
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
  function device.restore()
    gains[#gains + 1] = settings.volumePercent
  end
  game.runtime.devicePreferences = device
  return nil, device, gains
end

-- Reloads the published save record through the actual save store and
-- reinstalls the installation ports on the fresh runtime, mirroring an
-- ordinary version or save switch. The shared backing proves the commit
-- durably published instead of living in the old port object.
local function reloadRuntime(game, backing)
  local saveId = game.runtime.saveId
  local persisted = assert(game.runtime.saveStore:load(saveId), "the actual save store reloads the published record")
  game:_disposeRuntime()
  local runtime =
    game.harness:_newRuntime(persisted, game.saveNamespace, game.faults, game.lifecycle, game.fieldOptions, false)
  game.runtime = runtime
  game.hosts = runtime.scriptHosts or {}
  game.runtimeDisposed = false
  game.disposeErr = nil
  game.saveStatus = runtime.saveStatus
  local _, device = installPorts(game, backing)
  return device
end

local function logicalHitFor(content, predicate)
  for y = 0, 191 do
    for x = 0, 255 do
      local hit = OptionsInterface.hitTest(content, x, y)
      if predicate(hit, x, y) then
        return x, y
      end
    end
  end
  error("no logical point matched the wanted control", 0)
end

function T.tests.device_rows_confirm_installation_wide_and_survive_save_reload()
  withGame(function(game)
    local state = hostCallbacks(game)
    local backing = {}
    local _, device = installPorts(game, backing)
    local view = openOptions(game, state)
    Assert.deepEqual(
      rowIds(view),
      EXPECTED_ROWS,
      "the menu carries the player rows, the five installation rows, then volume"
    )
    Assert.equal(rowById(view, "touchMode").value, "tap", "the touch row opens on its committed default")
    Assert.equal(rowById(view, "shortcuts").value, "auto", "the shortcut row opens on its committed default")
    Assert.equal(rowById(view, "vibration").value, false, "the vibration row opens on its committed default")
    Assert.equal(rowById(view, "gamepadLayout").value, "auto", "the controller-family row opens on its default")
    Assert.equal(device.current().volumePercent, 80, "the installation volume opens on its default")
    -- Keyboard reaches the installation rows through the scrolling list and
    -- the right key steps the touch choice without moving focus.
    navigateDownTo(game, state, "touchMode")
    Assert.equal(optionsView(game).focusId, "touchMode", "keyboard navigation reaches the touch row")
    pressKey(game, state, "d")
    Assert.equal(rowById(optionsView(game), "touchMode").value, "pad", "the right key steps the touch choice")
    Assert.equal(optionsView(game).focusId, "touchMode", "stepping the choice keeps focus on its row")
    -- A true touch tap on a shortcut pill travels through the production
    -- pointer path and selects its stop.
    navigateDownTo(game, state, "shortcuts")
    local tapped = optionsView(game)
    local content = assert(tapped.presentation.content, "the presented options carry their content")
    local pane = nil
    for _, entry in ipairs(assert(tapped.presentation.panes, "the plan carries its panes")) do
      if entry.id == "content" then
        pane = entry
      end
    end
    Assert.notNil(pane, "the plan carries its content pane")
    local lx, ly = logicalHitFor(content, function(hit)
      return hit ~= nil and hit.target == "shortcuts" and hit.control == "value" and hit.index == 2
    end)
    local hx, hy = LayoutGeometry.logicalToHost(pane.placement, lx, ly)
    state:touchpressed(0, hx, hy)
    game:step()
    state:touchreleased(0, hx, hy)
    game:step()
    Assert.equal(rowById(optionsView(game), "shortcuts").value, "on", "a touch tap selects the shortcut stop")
    -- The footer stays reachable past the new rows; Confirm publishes one
    -- whole installation record beside the player record.
    navigateDownTo(game, state, "confirm")
    game:advanceUntil("options finishes presenting before confirm", function()
      return optionsView(game).preparing == false
    end, 120)
    Assert.equal(optionsView(game).focusId, "confirm", "the footer confirm stays reachable past the new rows")
    confirm(game)
    game:advanceUntil("confirm returns to the rebuilt start menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    local committed = device.current()
    Assert.equal(committed.touchMode, "pad", "the confirmed touch choice publishes installation-wide")
    Assert.equal(committed.shortcuts, "on", "the confirmed shortcut choice publishes installation-wide")
    Assert.equal(device.commits, 1, "Confirm publishes exactly one whole installation record")
    local playerOptions = game.runtime.playerData.options
    Assert.isNil(playerOptions.touchMode, "the touch choice never enters the player record")
    Assert.isNil(playerOptions.shortcuts, "the shortcut choice never enters the player record")
    Assert.isNil(playerOptions.vibration, "the vibration choice never enters the player record")
    Assert.isNil(playerOptions.gamepadLayout, "the controller family never enters the player record")
    -- An ordinary save and a runtime replacement keep the player record
    -- while the installation record carries across the boundary.
    closeStartMenu(game)
    local reopened = openOptions(game, state)
    Assert.equal(rowById(reopened, "touchMode").value, "pad", "reopening observes the committed touch choice")
    pressKey(game, state, "w")
    Assert.equal(optionsView(game).focusId, "quit", "one up from the first row reaches quit")
    confirm(game)
    game:advanceUntil("quit returns to the rebuilt start menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    closeStartMenu(game)
    -- An ordinary save publishes the player record so the runtime
    -- replacement below reloads it through the production store.
    game:setWorldState({ flag = FLAG_GOT_SAVE })
    openStartMenu(game)
    local saveEntry = actionById(menuStatus(game), "vanilla.save")
    Assert.isTrue(saveEntry ~= nil and saveEntry.enabled, "the granted save entry enables on the recomposed menu")
    navigateTo(game, state, "vanilla.save")
    confirm(game)
    game:advanceUntil("the ordinary save publishes", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.closed and game.lifecycle.saveWrites > 0
    end, 240)
    local reloaded = reloadRuntime(game, backing)
    game:waitForFieldEntry()
    Assert.equal(reloaded.current().touchMode, "pad", "the installation record carries across the save boundary")
    Assert.equal(reloaded.current().shortcuts, "on", "the shortcut choice carries across the save boundary")
  end)
end

function T.tests.overlay_choice_publishes_installation_wide_and_survives_save_reload()
  withGame(function(game)
    local state = hostCallbacks(game)
    local backing = {}
    local _, device = installPorts(game, backing)
    local view = openOptions(game, state)
    Assert.deepEqual(
      rowIds(view),
      {
        "textSpeed",
        "battleScene",
        "battleStyle",
        "battleSpeed",
        "soundMode",
        "textFrame",
        "touchMode",
        "shortcuts",
        "vibration",
        "gamepadLayout",
        "performanceOverlay",
        "volume",
      },
      "the menu carries the player rows, the installation rows with the overlay choice, then volume"
    )
    Assert.equal(
      rowById(view, "performanceOverlay").value,
      "off",
      "the overlay row opens on its committed default"
    )
    -- A true touch tap on the full stop travels through the production
    -- pointer path and selects it.
    navigateDownTo(game, state, "performanceOverlay")
    local tapped = optionsView(game)
    local content = assert(tapped.presentation.content, "the presented options carry their content")
    local pane = nil
    for _, entry in ipairs(assert(tapped.presentation.panes, "the plan carries its panes")) do
      if entry.id == "content" then
        pane = entry
      end
    end
    Assert.notNil(pane, "the plan carries its content pane")
    local lx, ly = logicalHitFor(content, function(hit)
      return hit ~= nil and hit.target == "performanceOverlay" and hit.control == "value" and hit.index == 3
    end)
    local hx, hy = LayoutGeometry.logicalToHost(pane.placement, lx, ly)
    state:touchpressed(0, hx, hy)
    game:step()
    state:touchreleased(0, hx, hy)
    game:step()
    Assert.equal(
      rowById(optionsView(game), "performanceOverlay").value,
      "full",
      "a touch tap selects the full stop"
    )
    -- Quitting discards the tap: the committed preset stays untouched.
    navigateDownTo(game, state, "confirm")
    pressKey(game, state, "d")
    Assert.equal(optionsView(game).focusId, "quit", "right from confirm reaches quit")
    confirm(game)
    game:advanceUntil("quit returns to the rebuilt start menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    Assert.equal(device.current().performanceOverlay, "off", "quit leaves the committed preset alone")
    closeStartMenu(game)
    -- Keyboard reselection through the scrolling list confirms the whole
    -- installation record beside the player record.
    local reopened = openOptions(game, state)
    Assert.equal(
      rowById(reopened, "performanceOverlay").value,
      "off",
      "reopening observes the still-committed preset"
    )
    navigateDownTo(game, state, "performanceOverlay")
    pressKey(game, state, "d")
    pressKey(game, state, "d")
    Assert.equal(
      rowById(optionsView(game), "performanceOverlay").value,
      "full",
      "the right key steps the overlay choice to full"
    )
    navigateDownTo(game, state, "confirm")
    game:advanceUntil("options finishes presenting before confirm", function()
      return optionsView(game).preparing == false
    end, 120)
    confirm(game)
    game:advanceUntil("confirm returns to the rebuilt start menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    Assert.equal(device.current().performanceOverlay, "full", "the confirmed preset publishes installation-wide")
    Assert.equal(device.commits, 1, "Confirm publishes exactly one whole installation record")
    Assert.isNil(
      game.runtime.playerData.options.performanceOverlay,
      "the overlay choice never enters the player record"
    )
    closeStartMenu(game)
    local confirmed = openOptions(game, state)
    Assert.equal(
      rowById(confirmed, "performanceOverlay").value,
      "full",
      "reopening observes the confirmed preset"
    )
    pressKey(game, state, "w")
    Assert.equal(optionsView(game).focusId, "quit", "one up from the first row reaches quit")
    confirm(game)
    game:advanceUntil("quit returns to the rebuilt start menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    closeStartMenu(game)
    game:setWorldState({ flag = FLAG_GOT_SAVE })
    openStartMenu(game)
    local saveEntry = actionById(menuStatus(game), "vanilla.save")
    Assert.isTrue(saveEntry ~= nil and saveEntry.enabled, "the granted save entry enables on the recomposed menu")
    navigateTo(game, state, "vanilla.save")
    confirm(game)
    game:advanceUntil("the ordinary save publishes", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.closed and game.lifecycle.saveWrites > 0
    end, 240)
    local reloaded = reloadRuntime(game, backing)
    game:waitForFieldEntry()
    Assert.equal(
      reloaded.current().performanceOverlay,
      "full",
      "the overlay preset carries across the save boundary"
    )
  end)
end

function T.tests.failed_installation_publish_keeps_the_screen_open_with_its_draft()
  withGame(function(game)
    local state = hostCallbacks(game)
    local _, device = installPorts(game, {}, "injected installation publication failure")
    local committedBefore = device.current()
    local committedSpeed = game.runtime.playerData.options.textSpeed
    openOptions(game, state)
    navigateDownTo(game, state, "volume")
    pressKey(game, state, "d")
    pressKey(game, state, "d")
    navigateDownTo(game, state, "confirm")
    game:advanceUntil("options finishes presenting before confirm", function()
      return optionsView(game).preparing == false
    end, 120)
    confirm(game)
    game:advanceUntil("the footer press settles", function()
      local settled = game.runtime.applicationHost:status()
      return settled.phase ~= FieldApplicationHost.PHASES.application
        or (settled.application ~= nil and settled.application.error ~= nil)
    end, 240)
    local status = game.runtime.applicationHost:status()
    Assert.equal(
      status.phase,
      FieldApplicationHost.PHASES.application,
      "a failed installation publication never closes the screen"
    )
    Assert.isTrue(
      type(status.application.error) == "string" and status.application.error ~= "",
      "the failed confirm names its error"
    )
    Assert.isTrue(device.current() == committedBefore, "the failed publish keeps the committed identity")
    Assert.equal(
      game.runtime.playerData.options.textSpeed,
      committedSpeed,
      "the failed publish leaves the live player record alone"
    )
  end)
end

return T
