-- Options Return to Title through the booted field: distinct from Quit,
-- draft resolution before exit, cancelled returns stay in game, discard
-- writes nothing, and Save-and-return publishes through the ordinary save
-- path (a failed write stays in game; a retry exits to the title route).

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
    derivedAssets = { "field-runtime", "map:7", "map-data:7", "audio-bank:730", "mon-catalog:global",
      "pokewalker:global" },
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
  local seen = {}
  for _ = 1, 40 do
    local view = optionsView(game)
    if view.focusId == targetId then
      return view
    end
    if seen[view.focusId] then
      break
    end
    seen[view.focusId] = true
    pressKey(game, state, "s")
  end
  local view = optionsView(game)
  if view.focusId == targetId then
    return view
  end
  if view.titleReturnPrompt == nil then
    for _ = 1, 20 do
      view = optionsView(game)
      if view.focusId == targetId then
        return view
      end
      if view.focusId == "confirm" then
        break
      end
      pressKey(game, state, "s")
    end
    view = optionsView(game)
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

function T.tests.return_to_title_resolves_draft_then_saves_or_discards_explicitly()
  local exits = 0
  local bootWidth, bootHeight = love.graphics.getDimensions()
  local game = AcceptanceHarness.new():boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      returnToMainMenu = function()
        exits = exits + 1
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

    -- Existing Quit keeps its meaning: it abandons the draft and returns
    -- to the rebuilt start menu, never to the title route.
    openOptions(game, state)
    local view = optionsView(game)
    Assert.notNil(view.footer.returnToTitle, "options carries the distinct Return to Title footer action")
    Assert.isTrue(
      view.footer.confirm ~= nil and view.footer.quit ~= nil,
      "Confirm and Quit keep their footer places beside it"
    )
    waitForFocus(game, state, "quit")
    confirm(game)
    game:advanceUntil("quit returns to the start menu", function()
      return hostPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
    Assert.equal(exits, 0, "Quit never routes to the title")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "Quit writes no game save")
    closeOptionsToField(game, state)

    -- A cancelled return keeps the field and the open options exactly as
    -- they were, dirty draft included.
    openOptions(game, state)
    pressKey(game, state, "a")
    Assert.isTrue(optionsView(game).dirty, "the draft edit is dirty before returning")
    waitForFocus(game, state, "return_to_title")
    confirm(game)
    local promptView = optionsView(game)
    Assert.isTrue(
      promptView.titleReturnPrompt ~= nil or promptView.focusId ~= "return_to_title",
      "Return to Title asks before it changes anything"
    )
    waitForFocus(game, state, "cancel")
    confirm(game)
    Assert.equal(hostPhase(game), FieldApplicationHost.PHASES.application, "cancelling stays in options")
    Assert.isTrue(optionsView(game).dirty, "cancelling keeps the dirty draft untouched")
    Assert.equal(exits, 0, "cancelling never exits")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "cancelling writes nothing")

    -- Discarding the draft and returning without saving exits to title
    -- through the existing route and writes no game save.
    waitForFocus(game, state, "return_to_title")
    confirm(game)
    waitForFocus(game, state, "discard_draft")
    confirm(game)
    waitForFocus(game, state, "return_without_saving")
    confirm(game)
    game:advanceUntil("discard returns to the title route", function()
      return exits == 1
    end, 240)
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "returning without saving writes nothing")
    game:advanceUntil("options closes after the return decision", function()
      return hostPhase(game) ~= FieldApplicationHost.PHASES.application
    end, 240)
    closeOptionsToField(game, state)

    -- Save and return: a failed ordinary write stays in game; the retry
    -- publishes and only then takes the title route.
    openOptions(game, state)
    waitForFocus(game, state, "return_to_title")
    confirm(game)
    waitForFocus(game, state, "save_and_return")
    game:failNextSave()
    confirm(game)
    for _ = 1, 60 do
      game:step()
    end
    Assert.equal(exits, 1, "a failed save never routes to the title")
    Assert.isTrue(
      hostPhase(game) == FieldApplicationHost.PHASES.application or hostPhase(game) == FieldApplicationHost.PHASES.menu,
      "a failed save stays in the game"
    )
    if hostPhase(game) == FieldApplicationHost.PHASES.application then
      waitForFocus(game, state, "return_to_title")
      confirm(game)
      waitForFocus(game, state, "save_and_return")
      confirm(game)
    else
      openOptions(game, state)
      waitForFocus(game, state, "return_to_title")
      confirm(game)
      waitForFocus(game, state, "save_and_return")
      confirm(game)
    end
    game:advanceUntil("the successful save returns to the title route", function()
      return exits == 2
    end, 480)
    Assert.isTrue(game.lifecycle.saveWrites > baselineWrites, "Save and return publishes through the ordinary path")
    Assert.equal(game:renderAttempts(), 0, "return-to-title acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
