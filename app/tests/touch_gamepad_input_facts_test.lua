-- Synthetic touch-pad input facts: admitted virtual presses bypass physical
-- letter mapping and report virtual use to the host input record, while
-- touches outside admitted controls never count as input.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local Game = require("game.src.Game")
local SaveFs = require("libs.storage.src.SaveFs")
local FakeCache = require("tests.support.FakeCache")

local T = { tests = {} }

local function controllerModule()
  local ok, moduleOrError = pcall(require, "app.src.input.TouchGamepad")
  Assert.isTrue(ok, "the app-private touch controller must be available: " .. tostring(moduleOrError))
  return moduleOrError
end

local function recordingRenderer()
  local calls = {}
  return {
    calls = calls,
    drawButton = function(_, rect, label, iconKey, visualState)
      calls[#calls + 1] = { rect = rect, label = label }
    end,
  }
end

local function recordingChild(events)
  local child = { disposals = 0 }
  function child:gamepadpressed(joystick, button)
    events[#events + 1] = { "gamepadpressed", joystick:getID(), button }
  end
  function child:gamepadreleased(joystick, button)
    events[#events + 1] = { "gamepadreleased", joystick:getID(), button }
  end
  function child:dispose()
    self.disposals = self.disposals + 1
  end
  return child
end

local function portraitPad(game, inputProfile)
  local TouchGamepad = controllerModule()
  local pad = TouchGamepad.new(recordingRenderer(), { inputProfile = inputProfile })
  pad:setGeometry(360, 800, { x = 0, y = 0, width = 360, height = 800 }, 1)
  pad:setTarget(game)
  return pad
end

local function withGraphics(graphics, fn)
  local original = love.graphics
  rawset(love, "graphics", graphics)
  local ok, err = pcall(fn)
  rawset(love, "graphics", original)
  if not ok then
    error(err, 0)
  end
end

local function appModule()
  local ok, moduleOrError = pcall(require, "app.src.App")
  Assert.isTrue(ok, "the product shell owns physical gamepad ingress: " .. tostring(moduleOrError))
  return moduleOrError
end

function T.tests.virtual_face_tokens_survive_any_committed_letter_layout()
  local events = {}
  local game = Game.new({ onExit = function() end })
  game:setState(recordingChild(events))
  local pad = portraitPad(game)
  withGraphics(FakeGraphics.new(), function()
    -- East/west synthetic buttons dispatch their semantic letters even when
    -- the committed layout swaps ambiguous physical pads to Nintendo order.
    local DevicePreferences = require("app.src.DevicePreferences")
    local port = DevicePreferences.new({ storage = SaveFs.global(FakeCache.new()), setGain = function() end })
    local committed = port.current()
    port.commit({
      volumePercent = committed.volumePercent,
      touchMode = committed.touchMode,
      shortcuts = committed.shortcuts,
      vibration = committed.vibration,
      gamepadLayout = "nds",
      performanceOverlay = committed.performanceOverlay,
      uiScaling = committed.uiScaling,
    })
    Assert.isTrue(pad:touchpressed(2, 280, 768))
    Assert.isTrue(pad:touchreleased(2, 280, 768))
    Assert.isTrue(pad:touchpressed(3, 280, 672))
    Assert.isTrue(pad:touchreleased(3, 280, 672))
  end)
  Assert.deepEqual(events, {
    { "gamepadpressed", -1, "b" },
    { "gamepadreleased", -1, "b" },
    { "gamepadpressed", -1, "x" },
    { "gamepadreleased", -1, "x" },
  }, "synthetic tokens bypass the physical letter override")
end

function T.tests.admitted_virtual_press_reports_the_virtual_family_to_the_host_record()
  local App = appModule()
  local events = {}
  local game = Game.new({ onExit = function() end })
  game:setState(recordingChild(events))
  local savedState = App.state
  local savedSwallowed = App._bootSwallowedInputs
  local savedSuspended = App._touchGamepadSuspended
  local savedPad = App._touchGamepad
  local savedProfile = App.inputProfile
  local ok, err = pcall(function()
    App.state = game
    if App._bootSwallowedInputs == nil then
      App._bootSwallowedInputs = {}
    end
    App._touchGamepadSuspended = false
    local pad = portraitPad(game, App.inputProfile)
    App._touchGamepad = pad
    Assert.notNil(
      App.inputProfile,
      "the host record is available alongside the running game and reports the virtual family"
    )
    withGraphics(FakeGraphics.new(), function()
      Assert.isTrue(pad:touchpressed(2, 328, 720))
      Assert.isTrue(pad:touchreleased(2, 328, 720))
    end)
    Assert.equal(App.inputProfile:current().family, "virtual", "the admitted synthetic press claims virtual use")
  end)
  App.state = savedState
  App._bootSwallowedInputs = savedSwallowed
  App._touchGamepadSuspended = savedSuspended
  App._touchGamepad = savedPad
  App.inputProfile = savedProfile
  if not ok then
    error(err, 0)
  end
end

function T.tests.touches_outside_admitted_controls_never_report_virtual_use()
  local App = appModule()
  local events = {}
  local game = Game.new({ onExit = function() end })
  game:setState(recordingChild(events))
  local InputProfile = require("app.src.input.InputProfile")
  local profile = InputProfile.new()
  local pad = portraitPad(game, profile)
  withGraphics(FakeGraphics.new(), function()
    Assert.isFalse(pad:touchpressed(9, 180, 500), "an unreserved touch admits no control")
    Assert.isFalse(pad:touchreleased(9, 180, 500), "its release consumes nothing either")
  end)
  Assert.deepEqual(events, {}, "unreserved touches dispatch no synthetic tokens")
  Assert.isTrue(profile:current().family ~= "virtual", "an unreserved touch never claims virtual use on its own")
end

return { tests = T.tests }
