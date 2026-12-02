-- App-private best-effort host haptic effect behind the committed
-- vibration choice. Short finite pulses answer fresh accepted touch or
-- virtual activation, explicit rejected outcomes, and stronger important
-- confirmations only. The adapter never blocks, queues, or raises into
-- gameplay: unsupported hardware, a disconnected controller, or a
-- disabled choice stays silent. Host APIs and the monotonic clock arrive
-- injected so unit tests drive deterministic fakes; the game layers
-- receive only a narrow callable, never this module or love.

---@class HapticFeedbackOptions
---@field devicePreferences table<string, function> borrowed committed device record port
---@field platform string? host platform identity under resolution
---@field systemVibrate (fun(seconds: number): boolean?)? injected system vibration seam
---@field joystickFor (fun(source: string): love.Joystick?)? injected originating controller resolver
---@field monotonic (fun(): number)? injected monotonic host clock

---@class HapticFeedback
---@field devicePreferences table<string, function>
---@field platform string
---@field systemVibrate (fun(seconds: number): boolean?)?
---@field joystickFor (fun(source: string): love.Joystick?)?
---@field monotonic fun(): number
local HapticFeedback = {}
HapticFeedback.__index = HapticFeedback

-- Initial pulse engineering choices, approximated by host hardware: the
-- system seconds drive mobile vibration, the paired strengths share both
-- controller motors for one finite controller window.
local PULSES = {
  accept = { system = 0.025, strength = 0.12, duration = 0.025 },
  reject = { system = 0.050, strength = 0.25, duration = 0.050 },
  confirm = { system = 0.070, strength = 0.35, duration = 0.070 },
}

-- Minimum interval per output backend: all physical controllers share the
-- rumble window, while the system vibration backend keeps its own. Pulses
-- inside a backend's window are discarded, never queued. Both windows
-- survive cancel; cancel only drops the retained rumble handle.
local MIN_INTERVAL_SECONDS = 0.060
-- The 60ms boundary compares with a small tolerance so an injected clock
-- stepping exactly one window still admits the next pulse despite binary
-- floating-point dust.
local INTERVAL_TOLERANCE = 1e-9

---@param platform string? host platform identity under resolution
---@return boolean true on a touch-first mobile backend
local function isMobilePlatform(platform)
  if type(platform) ~= "string" then
    return false
  end
  local lowered = platform:lower()
  return lowered == "android" or lowered == "ios"
end

---@param platform string? host platform identity under resolution
---@return boolean true while the backend vibrates a fixed long pulse
local function isFixedDurationBackend(platform)
  return type(platform) == "string" and platform:lower() == "ios"
end

---@param value unknown candidate source identity under classification
---@return boolean true for a touch-like originating source
local function isTouchLikeSource(value)
  return value == "touch"
    or value == "virtual"
    or value == "pointer"
    or (type(value) == "string" and value:match("^virtual:") ~= nil)
end

---@param options HapticFeedbackOptions host seams under construction
---@return HapticFeedback
function HapticFeedback.new(options)
  assert(type(options) == "table", "haptic feedback requires its host seams")
  assert(
    type(options.devicePreferences) == "table" and type(options.devicePreferences.current) == "function",
    "haptic feedback borrows the committed device record port"
  )
  if options.monotonic ~= nil then
    assert(type(options.monotonic) == "function", "haptic feedback reads a monotonic host clock")
  end
  return setmetatable({
    devicePreferences = options.devicePreferences,
    platform = options.platform or "desktop",
    systemVibrate = options.systemVibrate,
    joystickFor = options.joystickFor,
    monotonic = options.monotonic or os.clock,
    _lastSystemAt = nil,
    _lastRumbleAt = nil,
    _activeJoystick = nil,
  }, HapticFeedback)
end

---@param stick love.Joystick candidate controller under probing
---@param name string joystick method name
---@return (fun(self: love.Joystick): unknown)? callable method when supported
local function method(stick, name)
  local ok, value = pcall(function()
    return stick[name]
  end)
  if ok and type(value) == "function" then
    return value
  end
  return nil
end

local function isStickConnected(stick)
  local connected = method(stick, "isConnected")
  if connected == nil then
    return true
  end
  local ok, result = pcall(function()
    return connected(stick)
  end)
  return ok and result == true
end

---@param stick love.Joystick candidate controller under probing
---@return boolean true while the stick supports finite rumble
local function isStickSupported(stick)
  local supported = method(stick, "isVibrationSupported")
  if supported == nil or method(stick, "setVibration") == nil then
    return false
  end
  local ok, result = pcall(function()
    return supported(stick)
  end)
  return ok and result == true
end

---@param last number? previous hardware call time under comparison
---@param now number current monotonic time under comparison
---@return boolean true while the device window still guards the backend
local function deviceThrottled(last, now)
  return last ~= nil and now - last < MIN_INTERVAL_SECONDS - INTERVAL_TOLERANCE
end

---@param pulse table<string, number> pulse strengths and durations under emission
---@param source string? originating effect source under emission
function HapticFeedback:_emitGuarded(pulse, source)
  local port = self.devicePreferences
  local okRecord, record = pcall(function()
    return port.current()
  end)
  if not okRecord or type(record) ~= "table" or record.vibration ~= true then
    return
  end
  local clock = self.monotonic
  local okClock, now = pcall(clock)
  if not okClock or type(now) ~= "number" then
    return
  end
  if deviceThrottled(self._lastSystemAt, now) and deviceThrottled(self._lastRumbleAt, now) then
    return
  end
  -- The originating stick arrives pre-resolved from the application
  -- shell, which owns the last-controller connectivity and family match;
  -- the adapter never buzzes a stick it was not handed.
  local stick = nil
  if type(source) == "string" and source:match("^gamepad:%d+:") and type(self.joystickFor) == "function" then
    local okStick, resolved = pcall(self.joystickFor, source)
    if okStick and resolved ~= nil then
      stick = resolved
    end
  end
  -- Routine short pulses never trigger the fixed-duration backend; one
  -- important confirmation still earns its single bounded call there.
  -- Keyboard, mouse, and unknown sources never reach the system backend.
  if
    isTouchLikeSource(source)
    and isMobilePlatform(self.platform)
    and type(self.systemVibrate) == "function"
    and (pulse == PULSES.confirm or not isFixedDurationBackend(self.platform))
    and not deviceThrottled(self._lastSystemAt, now)
  then
    local vibrate = self.systemVibrate
    assert(type(vibrate) == "function", "the system vibration backend stays callable inside its guard")
    local systemSeconds = pulse.system
    local okVibrate = pcall(function()
      vibrate(systemSeconds)
    end)
    if okVibrate then
      self._lastSystemAt = now
    end
  end
  if
    stick ~= nil
    and isStickConnected(stick)
    and isStickSupported(stick)
    and not deviceThrottled(self._lastRumbleAt, now)
  then
    local okRumble = pcall(function()
      stick:setVibration(pulse.strength, pulse.strength, pulse.duration)
    end)
    if okRumble then
      self._lastRumbleAt = now
      self._activeJoystick = stick
    end
  end
end

-- Emits one bounded pulse for an accepted, rejected, or important
-- confirmation outcome. Unknown kinds, a disabled or unreadable choice,
-- unsupported hardware, and backend failures stay silent: nothing here
-- ever propagates into the activating action.
---@param kind string effect kind under emission
---@param source string? originating effect source under emission
function HapticFeedback:emit(kind, source)
  local pulse = PULSES[kind]
  if pulse == nil then
    return
  end
  pcall(function()
    self:_emitGuarded(pulse, source)
  end)
end

-- Stops the retained rumble where the backend allows and drops the
-- handle so disconnect, focus loss, option changes, and teardown never
-- touch a stale stick. Never raises; the rate window keeps guarding the
-- hardware across the cancel.
function HapticFeedback:cancel()
  local stick = self._activeJoystick
  self._activeJoystick = nil
  if stick == nil then
    return
  end
  pcall(function()
    if isStickConnected(stick) and isStickSupported(stick) then
      stick:setVibration(0, 0, 0)
    end
  end)
end

---@return HapticFeedback
return HapticFeedback
