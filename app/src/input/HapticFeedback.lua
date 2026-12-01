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
---@field inputProfile table<string, function>? borrowed host input record port
---@field platform string? host platform identity under resolution
---@field systemVibrate (fun(seconds: number): boolean?)? injected system vibration seam
---@field joystickFor (fun(): table<string, unknown>?)? injected originating controller resolver
---@field monotonic (fun(): number)? injected monotonic host clock

---@class HapticFeedback
---@field devicePreferences table<string, function>
---@field inputProfile table<string, function>?
---@field platform string
---@field systemVibrate (fun(seconds: number): boolean?)?
---@field joystickFor (fun(): table<string, unknown>?)?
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

-- Minimum interval per actual output device: pulses inside a device's
-- window are discarded, never queued. Each backend keeps its own window:
-- a skipped or throttled controller never steals the system backend's
-- window and vice versa. The windows survive cancel: cancel drops the
-- retained rumble handle so no stale stick is ever reused, while the rate
-- guards keep guarding the hardware.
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
  return value == "touch" or value == "virtual" or value == "pointer"
end

---@param options HapticFeedbackOptions host seams under construction
---@return HapticFeedback
function HapticFeedback.new(options)
  assert(type(options) == "table", "haptic feedback requires its host seams")
  assert(
    type(options.devicePreferences) == "table" and type(options.devicePreferences.current) == "function",
    "haptic feedback borrows the committed device record port"
  )
  if options.inputProfile ~= nil then
    assert(
      type(options.inputProfile) == "table" and type(options.inputProfile.current) == "function",
      "haptic feedback borrows the host input record port"
    )
  end
  if options.monotonic ~= nil then
    assert(type(options.monotonic) == "function", "haptic feedback reads a monotonic host clock")
  end
  return setmetatable({
    devicePreferences = options.devicePreferences,
    inputProfile = options.inputProfile,
    platform = options.platform or "desktop",
    systemVibrate = options.systemVibrate,
    joystickFor = options.joystickFor,
    monotonic = options.monotonic or os.clock,
    _lastSystemAt = nil,
    _lastRumbleAt = nil,
    _activeJoystick = nil,
  }, HapticFeedback)
end

---@param stick table<string, unknown> candidate controller under probing
---@return boolean true while the stick stays connected
local function isStickConnected(stick)
  if type(stick.isConnected) ~= "function" then
    return true
  end
  local ok, connected = pcall(function()
    return stick:isConnected()
  end)
  return ok and connected == true
end

---@param stick table<string, unknown> candidate controller under probing
---@return boolean true while the stick supports finite rumble
local function isStickSupported(stick)
  if type(stick.isVibrationSupported) ~= "function" or type(stick.setVibration) ~= "function" then
    return false
  end
  local ok, supported = pcall(function()
    return stick:isVibrationSupported()
  end)
  return ok and supported == true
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
  if
    (isTouchLikeSource(source) or source == "controller" or source == nil) and type(self.joystickFor) == "function"
  then
    local okStick, resolved = pcall(self.joystickFor)
    if okStick and type(resolved) == "table" then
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
