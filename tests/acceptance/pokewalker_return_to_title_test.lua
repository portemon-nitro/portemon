-- Options Quit Game through the booted field: Back returns to the
-- rebuilt field Start Menu, while Quit Game requests the Main Menu
-- save-selection route immediately without saving or applying the draft.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:7",
      "map-data:7",
      "audio-bank:730",
      "mon-catalog:global",
      "pokewalker:global",
    },
    tags = { "options", "pokewalker", "acceptance" },
  },
  tests = {},
}

local OPTIONS_ACTION = "vanilla.options"
local OPTIONS_APPLICATION = FieldApplicationIds.OPTIONS
local FLAG_GOT_OPTIONS = FieldScriptSymbols.flagsByName.FLAG_GOT_OPTIONS_BUTTON

local function hostCallbacks(game)
  return setmetatable({
    runtime = {
      input = game.runtime.input,
      actionKeys = game.runtime.actionKeys,
      cancelKeys = game.runtime.cancelKeys,
      menuKeys = game.runtime.menuKeys,
    },
  }, FieldState)
end

local function hostPhase(game)
  return game.runtime.applicationHost:status().phase
end

local function pressKey(game, state, key)
  state:keypressed(key)
  game:step()
  state:keyreleased(key)
end

local function confirm(game)
  game.runtime.input:pressAction("key:return")
  game:step()
  game.runtime.input:releaseAction("key:return")
end

local function optionsView(game)
  local status = game.runtime.applicationHost:status()
  Assert.equal(status.phase, FieldApplicationHost.PHASES.application, "the options application owns the tick")
  Assert.equal(status.applicationId, OPTIONS_APPLICATION, "the launched application is options")
  return assert(status.application, "the options application exposes its status")
end

local function waitForFocus(game, state, targetId)
  for _ = 1, 40 do
    local view = optionsView(game)
    if view.focusId == targetId then
      return view
    end
    pressKey(game, state, "s")
  end
  for _ = 1, 20 do
    local view = optionsView(game)
    if view.focusId == targetId then
      return view
    end
    if view.focusId == "confirm" then
      break
    end
    pressKey(game, state, "s")
  end
  local view = optionsView(game)
  if view.focusId == "confirm" then
    pressKey(game, state, "a")
    view = optionsView(game)
    if view.focusId == targetId then
      return view
    end
    pressKey(game, state, "d")
    view = optionsView(game)
    if view.focusId == targetId then
      return view
    end
    pressKey(game, state, "d")
    view = optionsView(game)
    if view.focusId == targetId then
      return view
    end
  end
  error("focus never reaches " .. targetId .. " in the options screen", 0)
end

local function openOptions(game, state)
  if hostPhase(game) == FieldApplicationHost.PHASES.menu then
    game.runtime:pressMenu()
    game:step()
    game.runtime:releaseMenu()
    game:advanceUntil("start menu closes before options reopen", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.closed
    end, 120)
  end
  game:setWorldState({ flag = FLAG_GOT_OPTIONS })
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("start menu becomes modal", function()
    return hostPhase(game) == FieldApplicationHost.PHASES.menu
  end, 120)
  local menu = game.runtime.applicationHost:status().menu
  local found = false
  for _, action in ipairs(assert(menu.actions)) do
    if action.id == OPTIONS_ACTION then
      found = action.enabled == true
    end
  end
  Assert.isTrue(found, "the unlocked options entry is enabled")
  for _ = 1, #menu.actions + 1 do
    local current = game.runtime.applicationHost:status().menu
    local focused = nil
    for _, action in ipairs(current.actions) do
      if action.position == current.selectedPosition then
        focused = action.id
      end
    end
    if focused == OPTIONS_ACTION then
      break
    end
    pressKey(game, state, "s")
  end
  confirm(game)
  game:advanceUntil("options application opens", function()
    return hostPhase(game) == FieldApplicationHost.PHASES.application
  end, 120)
  return optionsView(game)
end

local volumeFiles = {}

local function installDevicePort(game)
  local DevicePreferences = require("app.src.DevicePreferences")
  local storage = {}
  function storage.writeLua(_, path, record)
    volumeFiles[path] = record
  end
  function storage.loadLua(_, path)
    return volumeFiles[path]
  end
  function storage.replace(_, from, to)
    volumeFiles[to] = assert(volumeFiles[from], "replace requires the staged record")
    volumeFiles[from] = nil
  end
  function storage.exists(_, path)
    return volumeFiles[path] ~= nil
  end
  local gains = {}
  local port = DevicePreferences.new({
    storage = storage,
    setGain = function(gain)
      gains[#gains + 1] = gain
    end,
  })
  game.runtime.devicePreferences = port
  return port
end

local function closeOptionsToField(game, state)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("the start menu closes", function()
    return hostPhase(game) == FieldApplicationHost.PHASES.closed
  end, 120)
  local _ = state
end

local function clickLogical(game, view, logicalX, logicalY)
  local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
  local presentation = assert(view.presentation, "the presented options expose their plan")
  local placement = nil
  for _, pane in ipairs(assert(presentation.panes, "the plan exposes its panes")) do
    if pane.interactive == true then
      placement = assert(pane.placement, "the interactive pane carries its placement")
      break
    end
  end
  assert(placement ~= nil, "the presented options expose an interactive pane")
  local hostX, hostY = LayoutGeometry.logicalToHost(placement, logicalX, logicalY)
  game.runtime.input:pointerDown("touch:0", hostX, hostY)
  game:step()
  game.runtime.input:pointerUp("touch:0", hostX, hostY)
  game:step()
end

function T.tests.quit_game_returns_to_main_menu_without_saving()
  local mainMenuReturns = 0
  local observedSpeed = nil
  local bootWidth, bootHeight = love.graphics.getDimensions()
  local game
  game = AcceptanceHarness.new():boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      returnToMainMenu = function()
        mainMenuReturns = mainMenuReturns + 1
        observedSpeed = game.runtime.playerData.options.textSpeed
        game:_disposeRuntime()
      end,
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
    installDevicePort(game)
    local state = hostCallbacks(game)
    local baselineWrites = game.lifecycle.saveWrites

    -- Back keeps its meaning: it abandons the draft and returns to the
    -- rebuilt field Start Menu, never to the Main Menu save selection.
    openOptions(game, state)
    local view = optionsView(game)
    Assert.notNil(view.footer.returnToTitle, "options carries the Quit Game footer action")
    Assert.equal(view.footer.returnToTitle.label, "QUIT GAME", "the return action publishes its Quit Game label")
    Assert.isTrue(
      view.footer.confirm ~= nil and view.footer.quit ~= nil,
      "Confirm and Back keep their footer places beside it"
    )
    Assert.equal(view.footer.quit.label, "BACK", "the abandon action publishes its Back label")
    waitForFocus(game, state, "quit")
    confirm(game)
    game:advanceUntil("Back returns to the field Start Menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    Assert.equal(mainMenuReturns, 0, "Back never routes to the Main Menu save selection")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "Back writes no game save")
    closeOptionsToField(game, state)

    -- Quit Game leaves immediately without saving or applying a dirty draft.
    openOptions(game, state)
    local committedSpeed = game.runtime.playerData.options.textSpeed
    pressKey(game, state, "a")
    Assert.isTrue(optionsView(game).dirty, "the draft edit is dirty before quitting")
    local beforeQuit = optionsView(game)
    local footer = assert(
      assert(beforeQuit.presentation, "the presented options expose their plan").content.footer,
      "the plan carries its footer geometry"
    )
    local quitRect = assert(footer.returnToTitleRect, "the plan publishes the Quit Game touch region")
    clickLogical(
      game,
      beforeQuit,
      quitRect.x + math.floor(quitRect.width / 2),
      quitRect.y + math.floor(quitRect.height / 2)
    )
    game:advanceUntil("Quit Game requests the Main Menu save selection", function()
      return mainMenuReturns == 1
    end, 240)
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "Quit Game writes no game save")
    Assert.equal(observedSpeed, committedSpeed, "Quit Game applies no draft edits before the host disposes the field")
    Assert.isNil(game.runtime.session, "the Main Menu route disposes the field synchronously")
    Assert.equal(game:renderAttempts(), 0, "Quit Game acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
