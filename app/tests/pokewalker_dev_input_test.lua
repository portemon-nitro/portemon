-- Desktop development pedometer input: a focused, nonrepeat Insert in dev
-- mode credits exactly one simulated step per press through the app-owned
-- step source and is consumed before ordinary routing, in every screen
-- state. Unfocused, repeated, and non-dev presses never credit the simulated
-- stream. Headless: an isolated in-memory backend and recording screen
-- states stand in for the save directory and the running game.

local Assert = require("tests.support.Assert")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")

local T = {}

local function stepSourceModule()
  local ok, module = pcall(require, "app.src.pokewalker.StepSource")
  Assert.isTrue(
    ok,
    "the app-owned step source must give desktop dev Insert a durable simulated stream: " .. tostring(module)
  )
  return module
end

local function simulatedSource(backend)
  return stepSourceModule().new({
    storage = SaveFs.global(backend),
    simulated = true,
    now = function()
      return 1704110400
    end,
  })
end

-- Until the durable source exists, a counting stand-in keeps the routing
-- assertions behavioral: the press itself must reach addDebugStep on the
-- app-owned source, whatever backs it.
local function simulatedSourceOrStandIn(backend)
  local ok, module = pcall(require, "app.src.pokewalker.StepSource")
  if ok then
    return module.new({
      storage = SaveFs.global(backend),
      simulated = true,
      now = function()
        return 1704110400
      end,
    })
  end
  local standIn = { total = 0 }
  function standIn:addDebugStep()
    self.total = self.total + 1
  end
  function standIn:snapshot()
    return { status = "ready", total = self.total }
  end
  function standIn:close() end
  return standIn
end

local SAVED_FIELDS = {
  "state",
  "devicePreferences",
  "inputProfile",
  "opts",
  "stepSource",
  "_foreground",
  "_bootSwallowedInputs",
  "_touchGamepadSuspended",
  "_touchGamepad",
  "_bootIntro",
  "_importAttempt",
  "importer",
  "drawableWidth",
  "drawableHeight",
  "pixelRatio",
  "_safeRect",
}

local function recordingState()
  local forwarded = {}
  local state = { forwarded = forwarded }
  function state:keypressed(key)
    forwarded[#forwarded + 1] = key
  end
  function state:keyreleased(key)
    forwarded[#forwarded + 1] = "release:" .. key
  end
  function state:focus() end
  return state
end

local function withApp(backend, fn)
  local ok, App = pcall(require, "app.src.App")
  Assert.isTrue(ok, "the app shell must provide app.src.App: " .. tostring(App))
  local saved = {}
  for _, key in ipairs(SAVED_FIELDS) do
    saved[key] = App[key]
  end
  local savedGetOS = love.system.getOS
  local keyboard = love.keyboard
  local savedIsDown = keyboard ~= nil and keyboard.isDown or nil
  local window = love.window
  local savedHasFocus = window ~= nil and window.hasFocus or nil
  local source = simulatedSourceOrStandIn(backend)
  local okRun, runErr = pcall(function()
    App.state = recordingState()
    App.devicePreferences = nil
    App.inputProfile = {
      observeKeyboard = function() end,
      clear = function() end,
    }
    App.opts = { dev = true }
    App.stepSource = source
    App._foreground = true
    App._bootSwallowedInputs = {}
    App._touchGamepadSuspended = false
    App._touchGamepad = nil
    App._bootIntro = nil
    App._importAttempt = nil
    App.importer = nil
    local width, height = love.graphics.getDimensions()
    App.drawableWidth, App.drawableHeight = width, height
    App.pixelRatio = love.graphics.getDPIScale()
    App._safeRect = { x = 0, y = 0, width = width, height = height }
    love.system.getOS = function()
      return "Linux"
    end
    if window ~= nil then
      window.hasFocus = function()
        return App._foreground == true
      end
    end
    fn(App, source)
  end)
  for key, value in pairs(saved) do
    App[key] = value
  end
  love.system.getOS = savedGetOS
  if keyboard ~= nil and savedIsDown ~= nil then
    keyboard.isDown = savedIsDown
  end
  if window ~= nil and savedHasFocus ~= nil then
    window.hasFocus = savedHasFocus
  end
  if not okRun then
    error(runErr, 0)
  end
end

local function pressInsert(App, isrepeat)
  App.keypressed("insert", "insert", isrepeat == true)
end

local function simulatedTotal(App)
  Assert.notNil(App.stepSource, "the app must own the installation step source")
  local snapshot = App.stepSource:snapshot()
  Assert.notNil(snapshot, "the app-owned source must publish a snapshot")
  return snapshot.total
end

local function containsKey(keys, wanted)
  for _, key in ipairs(keys) do
    if key == wanted then
      return true
    end
  end
  return false
end

function T.focused_insert_presses_credit_one_step_each_and_are_consumed()
  withApp(FakeCache.new(), function(App)
    local firstState = App.state
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 1, "one focused dev Insert press credits exactly one step")
    Assert.isFalse(containsKey(firstState.forwarded, "insert"), "the consumed press never reaches game routing")

    pressInsert(App, true)
    Assert.equal(simulatedTotal(App), 1, "key autorepeat never credits another step")
    App.keyreleased("insert", "insert")
    Assert.equal(simulatedTotal(App), 1, "releasing Insert credits nothing")

    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 2, "a second physical press credits exactly one more step")

    local otherState = recordingState()
    App.state = otherState
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 3, "the simulated stream accepts steps in any screen state")
    Assert.isFalse(containsKey(otherState.forwarded, "insert"), "consumption holds across screen changes")

    App.keypressed("a", "a", false)
    Assert.isTrue(containsKey(otherState.forwarded, "a"), "ordinary keys keep their normal routing beside Insert")
  end)
end

function T.unfocused_and_non_dev_insert_never_credit_the_simulated_stream()
  withApp(FakeCache.new(), function(App)
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 1, "setup credits one focused dev press")

    App._foreground = false
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 1, "an unfocused press credits nothing")

    App._foreground = true
    App.opts = { dev = false }
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 1, "a non-dev press never credits the simulated stream")

    App.opts = { dev = true }
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 2, "returning to focused dev input resumes crediting")
  end)
end

function T.simulated_total_survives_source_replacement_and_non_dev_never_reads_it()
  local backend = FakeCache.new()
  withApp(backend, function(App, source)
    pressInsert(App, false)
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 2, "setup credits two presses")
    if type(source.close) == "function" then
      source:close()
    end

    App.stepSource = simulatedSource(backend)
    Assert.equal(simulatedTotal(App), 2, "a replacement source republishes the durable simulated total")

    App.opts = { dev = false }
    pressInsert(App, false)
    Assert.equal(simulatedTotal(App), 2, "non-dev input neither credits nor consumes the simulated stream")
  end)
end

return { tests = T }
