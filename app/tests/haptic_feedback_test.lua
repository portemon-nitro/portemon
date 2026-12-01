-- Optional device-local haptic feedback behind the committed vibration
-- choice: brief bounded pulses on fresh accepted touch/virtual activation,
-- explicit rejected outcomes, and stronger important confirmations only.
-- The adapter never blocks, queues, or raises into gameplay; unsupported
-- hardware, a disconnected controller, or a disabled choice stays silent.
-- Host APIs and the monotonic clock are injected fakes; only the missing
-- adapter itself is the red seam these tests own.

local Assert = require("tests.support.Assert")

local T = {}

local MODULE = "app.src.input.HapticFeedback"

---@return table the host feedback adapter under test driving
local function feedbackModule()
  local ok, module = pcall(require, MODULE)
  Assert.isTrue(
    ok and type(module) == "table",
    "the app-private host feedback adapter emits bounded pulses on accepted touch activation"
  )
  return module
end

---@param vibration boolean committed choice under test driving
---@return table C01 device port under test driving
local function devicePort(vibration)
  local record = { vibration = vibration }
  return {
    current = function()
      return record
    end,
    _setForTest = function(value)
      record.vibration = value
    end,
  }
end

---@param overrides table? profile fields under test driving
---@return table C02 input profile port under test driving
local function profilePort(overrides)
  local profile = {
    family = "pointer",
    physicalGamepadPresent = false,
    keyboardPresent = false,
    lastController = nil,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      profile[key] = value
    end
  end
  return {
    current = function()
      return profile
    end,
  }
end

---@return table fake joystick, table calls
local function fakeJoystick()
  local calls = {}
  local joystick = { calls = calls, connected = true, supported = true }
  function joystick:isVibrationSupported()
    return self.supported
  end
  function joystick:isConnected()
    return self.connected
  end
  function joystick:setVibration(left, right, duration)
    calls[#calls + 1] = { left = left, right = right, duration = duration }
    return true
  end
  return joystick, calls
end

---@param options table? host seams under test driving
---@return table adapter, table vibrateCalls, table clock
local function adapterWith(options)
  options = options or {}
  local HapticFeedback = feedbackModule()
  local vibrateCalls = {}
  local now = { value = options.startTime or 1000 }
  local joystick, joystickCalls = nil, {}
  if options.joystick ~= false then
    joystick, joystickCalls = fakeJoystick()
  end
  local adapter = HapticFeedback.new({
    devicePreferences = devicePort(options.vibration == nil and true or options.vibration),
    inputProfile = profilePort(options.profile),
    platform = options.platform or "android",
    systemVibrate = function(seconds)
      vibrateCalls[#vibrateCalls + 1] = seconds
      if options.vibrateThrows == true then
        error("host vibration unavailable", 2)
      end
      return true
    end,
    joystickFor = function(source)
      options.joystickSource = source
      return joystick
    end,
    monotonic = function()
      return now.value
    end,
  })
  return adapter, vibrateCalls, now, joystick, joystickCalls
end

-- Touch feedback uses the system backend only; it never borrows an
-- unrelated connected controller.
function T.accept_pulse_uses_the_documented_strength_and_duration()
  local adapter, vibrateCalls, _, _, joystickCalls = adapterWith({})
  adapter:emit("accept", "touch")
  Assert.equal(#vibrateCalls, 1, "an accepted touch activation pulses once")
  Assert.near(vibrateCalls[1], 0.025, 1e-9, "the accept system pulse stays brief")
  Assert.equal(#joystickCalls, 0, "a touch activation never rumbles an unrelated controller")
end

function T.virtual_gamepad_provenance_uses_system_vibration_without_controller_rumble()
  local adapter, vibrateCalls, _, _, joystickCalls = adapterWith({})
  adapter:emit("accept", "virtual:gamepad:-1:x")
  Assert.equal(#vibrateCalls, 1, "the synthetic pad reaches the mobile vibration backend")
  Assert.equal(#joystickCalls, 0, "the synthetic identifier never resolves to a physical joystick")
end

function T.controller_feedback_rumbles_only_for_controller_origin()
  local options = {}
  local adapter, _, _, _, joystickCalls = adapterWith(options)
  adapter:emit("accept", "gamepad:7:a")
  Assert.equal(#joystickCalls, 1, "controller feedback reaches its admitted physical destination")
  Assert.equal(options.joystickSource, "gamepad:7:a", "the originating physical source reaches the host")
end

function T.host_resolves_only_the_controller_named_by_the_source()
  local App = require("app.src.App")
  local original = love.joystick
  local function stick(id)
    return {
      getID = function()
        return id
      end,
      isConnected = function()
        return true
      end,
    }
  end
  local first, second = stick(1), stick(2)
  rawset(love, "joystick", {
    getJoysticks = function()
      return { first, second }
    end,
  })
  local ok, result = pcall(function()
    Assert.equal(App._resolveHapticJoystick("gamepad:2:a"), second, "the source ID selects its own pad")
    Assert.isNil(App._resolveHapticJoystick("controller"), "unknown provenance never selects a fallback pad")
  end)
  rawset(love, "joystick", original)
  if not ok then
    error(result, 0)
  end
end

-- Rejected outcomes and important confirmations use their own stronger
-- pulses, never the accept pulse.
function T.reject_and_confirm_pulses_stay_distinct()
  local adapter, vibrateCalls, now = adapterWith({})
  adapter:emit("reject", "touch")
  Assert.equal(#vibrateCalls, 1, "a rejected outcome pulses once")
  Assert.near(vibrateCalls[1], 0.050, 1e-9, "the reject pulse exceeds the accept pulse")
  now.value = now.value + 1
  adapter:emit("confirm", "touch")
  Assert.equal(#vibrateCalls, 2, "an important confirmation pulses once")
  Assert.near(vibrateCalls[2], 0.070, 1e-9, "the confirmation pulse exceeds the reject pulse")
end

-- Pulses inside the 60ms per-device window are discarded, never queued: a
-- burst of activations causes at most one hardware call per window.
function T.pulses_inside_the_rate_window_are_discarded_never_queued()
  local adapter, vibrateCalls, now = adapterWith({})
  adapter:emit("accept", "touch")
  adapter:emit("accept", "touch")
  adapter:emit("reject", "touch")
  Assert.equal(#vibrateCalls, 1, "in-window duplicates never queue extra pulses")
  now.value = now.value + 0.060
  adapter:emit("accept", "touch")
  Assert.equal(#vibrateCalls, 2, "the next window admits exactly one fresh pulse")
end

-- A disabled committed choice stays silent: no system or controller call,
-- even for accepted activations.
function T.disabled_choice_stays_silent()
  local adapter, vibrateCalls, _, _, joystickCalls = adapterWith({ vibration = false })
  adapter:emit("accept", "touch")
  adapter:emit("reject", "touch")
  adapter:emit("confirm", "touch")
  Assert.equal(#vibrateCalls, 0, "disabled vibration never touches the system API")
  Assert.equal(#joystickCalls, 0, "disabled vibration never touches a controller")
end

-- Unsupported hardware is a no-op: no calls, no errors, gameplay untouched.
function T.unsupported_hardware_stays_a_silent_no_op()
  local adapter, vibrateCalls = adapterWith({ joystick = false })
  adapter.platform = "desktop"
  local ok, err = pcall(function()
    adapter:emit("accept", "touch")
    adapter:emit("confirm", "touch")
  end)
  Assert.isTrue(ok, "unsupported hardware never raises into gameplay: " .. tostring(err))
  Assert.equal(#vibrateCalls, 0, "desktop without a controller never vibrates")
end

-- Keyboard or mouse activation without an originating supported controller
-- never pulses: only real touch/virtual or a connected controller source
-- may rumble.
function T.keyboard_activation_without_a_controller_never_pulses()
  local adapter, vibrateCalls, _, _, joystickCalls = adapterWith({
    joystick = false,
    profile = { family = "keyboard", physicalGamepadPresent = false, lastController = nil },
  })
  adapter:emit("accept", "keyboard")
  Assert.equal(#vibrateCalls, 0, "keyboard activation without a controller stays silent")
  Assert.equal(#joystickCalls, 0, "no dormant controller is buzzed for keyboard input")
end

-- Disconnect, focus loss, and shutdown cancel through one seam: the active
-- rumble stops where possible and the throttle clears without a stale
-- handle.
function T.cancel_stops_rumble_and_clears_throttle_without_stale_handles()
  local adapter, vibrateCalls, now, joystick = adapterWith({})
  adapter:emit("accept", "touch")
  Assert.equal(#vibrateCalls, 1, "the first activation pulses")
  joystick.connected = false
  local ok, err = pcall(function()
    adapter:cancel()
  end)
  Assert.isTrue(ok, "cancel never raises: " .. tostring(err))
  adapter:emit("accept", "touch")
  Assert.equal(#vibrateCalls, 1, "a disconnected controller is never touched again")
  now.value = now.value + 10
  joystick.connected = true
  adapter:emit("accept", "touch")
  Assert.equal(#vibrateCalls, 2, "clearing the throttle admits the next live activation")
end

-- Host failures stay local: a throwing vibration backend never propagates
-- into the activating action.
function T.host_failures_never_reach_gameplay()
  local adapter, _ = adapterWith({ vibrateThrows = true })
  local ok, err = pcall(function()
    adapter:emit("accept", "touch")
    adapter:emit("confirm", "touch")
  end)
  Assert.isTrue(ok, "backend failures never propagate into gameplay: " .. tostring(err))
end

-- The fixed-duration system backend skips routine pulses: only an
-- important confirmation earns its single bounded call there.
function T.fixed_duration_backend_skips_routine_pulses()
  local adapter, vibrateCalls = adapterWith({ platform = "ios" })
  adapter:emit("accept", "touch")
  adapter:emit("reject", "touch")
  Assert.equal(#vibrateCalls, 0, "routine pulses never trigger the fixed half-second backend")
  local ok, err = pcall(function()
    adapter:emit("confirm", "touch")
  end)
  Assert.isTrue(ok, "the confirmation path never raises: " .. tostring(err))
  Assert.equal(#vibrateCalls, 1, "an important confirmation earns exactly one bounded call")
end

-- The installation-wide vibration choice defaults to off and commits
-- through the existing device record: feedback needs an explicit opt-in.
function T.vibration_defaults_off_in_the_committed_device_record()
  local DevicePreferences = require("app.src.DevicePreferences")
  local SaveFs = require("libs.storage.src.SaveFs")
  local FakeCache = require("tests.support.FakeCache")
  local backend = FakeCache.new()
  local port = DevicePreferences.new({ storage = SaveFs.global(backend), setGain = function() end })
  Assert.equal(port.current().vibration, false, "vibration defaults to off")
end

return { tests = T }
