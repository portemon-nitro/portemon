-- Host-owned physical gamepad normalization and active-input observation.
-- Physical face buttons reach the running game as their printed letters:
-- Nintendo positions swap to semantic letters, Xbox/Deck pass through,
-- PlayStation keeps its positional identity, unknown controllers behave
-- Xbox-like, and the synthetic touch pad is never renormalized. The host
-- also reports which input family was meaningfully used last and which
-- physical devices are actually present, without hover or noise flicker.

---@class InputProfileSnapshot
---@field family string the meaningfully used input family
---@field physicalGamepadPresent boolean an actual connected gamepad is tracked, never the synthetic pad
---@field keyboardPresent boolean a physical keyboard was observed on this host
---@field lastController love.Joystick? the borrowed active controller while connected, nil otherwise

---@class InputProfile
---@field new fun(opts: { devicePreferences: table<string, function>? }?): InputProfile
---@field current fun(self: InputProfile): InputProfileSnapshot the borrowed live snapshot, stable identity until a real change
---@field normalizePressed fun(self: InputProfile, joystick: love.Joystick?, raw: string): string? the semantic token, nil when the held source repeats
---@field normalizeReleased fun(self: InputProfile, joystick: love.Joystick?, raw: string): string? the press-time token, nil when stale
---@field observeKeyboard fun(self: InputProfile, key: string, isRepeat: boolean)
---@field observePointer fun(self: InputProfile)
---@field observeVirtual fun(self: InputProfile)
---@field observeAxis fun(self: InputProfile, joystick: love.Joystick?, axis: string, value: number)
---@field onAdded fun(self: InputProfile, joystick: love.Joystick?)
---@field onRemoved fun(self: InputProfile, joystick: love.Joystick?): { buttons: { token: string, raw: string }[] }
---@field clear fun(self: InputProfile) retires held presses and stick contributions without synthesizing releases
---@field setDevicePreferences fun(self: InputProfile, port: table<string, function>?) installs the committed layout port
---@field _port table<string, function>? the borrowed committed layout port
---@field _held table<string, { token: string, raw: string, controller: string }> held press map keyed by controller and raw token
---@field _devices table<string, love.Joystick> tracked physical devices keyed by controller
---@field _axes table<string, boolean> stick activity keyed by controller
---@field _keyboardPresent boolean whether a physical keyboard was observed
---@field _snapshot InputProfileSnapshot the borrowed live snapshot, stable identity until a real change
local InputProfile = {}
InputProfile.__index = InputProfile

local NINTENDO_VENDOR = 0x057e
local SONY_VENDOR = 0x054c
local VIRTUAL_ID = -1

-- LÖVE reports the virtual pad positions in Xbox order; the Nintendo
-- override swaps the face pairs once at physical ingress so repeats and
-- releases keep the press-time token.
local FACE_SWAP = { a = "b", b = "a", x = "y", y = "x" }

-- The stick threshold pair the field input already uses: a real crossing
-- claims the family, settling inside the band publishes nothing.
local AXIS_ON = 0.6
local AXIS_OFF = 0.4

-- Case-insensitive literal name fragments; never single letters. Anything
-- without PlayStation or Nintendo evidence stays Xbox-like.
local PLAYSTATION_NAMES = { "dualsense", "dualshock", "playstation" }
local NINTENDO_NAMES = { "nintendo", "joy-con", "joycon", "switch" }

---@param value unknown
---@return boolean
local function finiteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function hostIsTouchOnly()
  local ok, system = pcall(function()
    return love.system
  end)
  if not ok or system == nil or type(system.getOS) ~= "function" then
    return false
  end
  local okOs, name = pcall(system.getOS)
  return okOs and (name == "Android" or name == "iOS") or false
end

---@param joystick love.Joystick?
---@return number? id
local function joystickId(joystick)
  if joystick == nil then
    return nil
  end
  local okMethod, method = pcall(function()
    return joystick.getID
  end)
  if not okMethod or type(method) ~= "function" then
    return nil
  end
  local ok, id = pcall(method, joystick)
  if ok and type(id) == "number" then
    return id
  end
  return nil
end

---@param joystick love.Joystick?
---@return string controller key: the host id when exposed, the instance otherwise
local function controllerKey(joystick)
  local id = joystickId(joystick)
  if id ~= nil then
    return "id:" .. tostring(id)
  end
  return "instance:" .. tostring(joystick)
end

---@param joystick love.Joystick?
---@return boolean
local function isVirtualPad(joystick)
  return joystickId(joystick) == VIRTUAL_ID
end

---@param joystick love.Joystick?
---@param method string joystick text method name
---@return string callsafe text
local function safeText(joystick, method)
  if joystick == nil then
    return ""
  end
  local okMethod, callable = pcall(function()
    return joystick[method]
  end)
  if not okMethod or type(callable) ~= "function" then
    return ""
  end
  local ok, text = pcall(callable, joystick)
  if ok and type(text) == "string" then
    return text
  end
  return ""
end

---@param joystick love.Joystick?
---@return number? vendor
local function vendorOf(joystick)
  if joystick == nil then
    return nil
  end
  local okMethod, method = pcall(function()
    return joystick.getDeviceInfo
  end)
  if not okMethod or type(method) ~= "function" then
    return nil
  end
  local ok, vendor = pcall(method, joystick)
  if ok and type(vendor) == "number" then
    return vendor
  end
  return nil
end

---@param haystack string
---@param fragments string[]
---@return boolean
local function hasFragment(haystack, fragments)
  for _, fragment in ipairs(fragments) do
    if haystack:find(fragment, 1, true) ~= nil then
      return true
    end
  end
  return false
end

-- Classifies one connected controller by vendor and literal name hints.
-- Unknown hardware stays Xbox-like; PlayStation keeps its own family so
-- hints resolve to positional symbols instead of printed letters.
---@param joystick love.Joystick?
---@return string "nintendo"|"playstation"|"xbox"
local function classifyDevice(joystick)
  local vendor = vendorOf(joystick)
  if vendor == SONY_VENDOR then
    return "playstation"
  end
  if vendor == NINTENDO_VENDOR then
    return "nintendo"
  end
  local evidence = (safeText(joystick, "getName") .. "\0" .. safeText(joystick, "getGamepadMappingString")):lower()
  if hasFragment(evidence, PLAYSTATION_NAMES) then
    return "playstation"
  end
  if hasFragment(evidence, NINTENDO_NAMES) then
    return "nintendo"
  end
  return "xbox"
end

---@param joystick love.Joystick?
---@return boolean
local function isMappedGamepad(joystick)
  if joystick == nil then
    return false
  end
  local ok, mapped = pcall(function()
    return joystick:isGamepad()
  end)
  return ok and mapped == true
end

---@param opts { devicePreferences: table<string, function>? }?
---@return InputProfile
function InputProfile.new(opts)
  opts = opts or {}
  local touchOnly = hostIsTouchOnly()
  local self = setmetatable({
    _port = opts.devicePreferences,
    _held = {},
    _devices = {},
    _axes = {},
    _keyboardPresent = not touchOnly,
    _snapshot = {
      family = touchOnly and "pointer" or "keyboard",
      physicalGamepadPresent = false,
      keyboardPresent = not touchOnly,
      lastController = nil,
    },
  }, InputProfile)
  return self
end

---@param port table<string, function>?
function InputProfile:setDevicePreferences(port)
  self._port = port
end

---@return string "auto"|"nds"|"xbox" the committed layout, auto when the port is absent or unreadable
function InputProfile:_layout()
  local port = self._port
  if type(port) ~= "table" or type(port.current) ~= "function" then
    return "auto"
  end
  local ok, committed = pcall(port.current)
  if not ok or type(committed) ~= "table" then
    return "auto"
  end
  if committed.gamepadLayout == "nds" or committed.gamepadLayout == "xbox" then
    return committed.gamepadLayout
  end
  return "auto"
end

-- The effective face mapping for one device under the committed layout:
-- the Nintendo override swaps ambiguous printed layouts, the Xbox
-- override pins letter positions, and PlayStation always keeps its
-- positional identity so hints never pretend it has printed letters.
---@param device string classified device family
---@return string "nintendo"|"playstation"|"xbox"
function InputProfile:_effectiveMapping(device)
  if device == "playstation" then
    return "playstation"
  end
  local layout = self:_layout()
  if layout == "nds" then
    return "nintendo"
  end
  if layout == "xbox" then
    return "xbox"
  end
  return device
end

---@param family string
---@param controller love.Joystick?
function InputProfile:_publishFamily(family, controller)
  local snap = self._snapshot
  local sameController = (snap.lastController == nil and controller == nil)
    or (
      snap.lastController ~= nil
      and controller ~= nil
      and controllerKey(snap.lastController) == controllerKey(controller)
    )
  if snap.family == family and sameController then
    return
  end
  self._snapshot = {
    family = family,
    physicalGamepadPresent = snap.physicalGamepadPresent,
    keyboardPresent = self._keyboardPresent,
    lastController = controller,
  }
end

---@param joystick love.Joystick?
---@param mappedInput boolean? true when a normalized host event proves a usable mapped path
function InputProfile:_noteDevice(joystick, mappedInput)
  if isVirtualPad(joystick) then
    return
  end
  if not mappedInput and not isMappedGamepad(joystick) then
    return
  end
  local key = controllerKey(joystick)
  if self._devices[key] == nil then
    self._devices[key] = joystick
    self._snapshot.physicalGamepadPresent = true
  end
end

---@return InputProfileSnapshot
function InputProfile:current()
  return self._snapshot
end

-- Normalizes one physical press once at host ingress and records it until
-- its release. A repeat of an already held source is suppressed so a held
-- button never double-fires; the synthetic pad bypasses mapping entirely.
---@param joystick love.Joystick?
---@param raw string
---@return string? the semantic token, nil when suppressed
function InputProfile:normalizePressed(joystick, raw)
  if isVirtualPad(joystick) then
    return raw
  end
  local key = controllerKey(joystick) .. "\0" .. tostring(raw)
  if self._held[key] ~= nil then
    return nil
  end
  local device = classifyDevice(joystick)
  local effective = self:_effectiveMapping(device)
  local token = raw
  if effective == "nintendo" and FACE_SWAP[raw] ~= nil then
    token = FACE_SWAP[raw]
  end
  self._held[key] = { token = token, raw = raw, controller = controllerKey(joystick) }
  self:_noteDevice(joystick, true)
  local family = effective == "nintendo" and "nintendo" or effective
  self:_publishFamily(family, joystick)
  return token
end

-- Retires one recorded press with its press-time token: a layout change or
-- removal between press and release never reinterprets the release.
---@param joystick love.Joystick?
---@param raw string
---@return string? the press-time token, nil when nothing was held
function InputProfile:normalizeReleased(joystick, raw)
  if isVirtualPad(joystick) then
    return raw
  end
  local key = controllerKey(joystick) .. "\0" .. tostring(raw)
  local held = self._held[key]
  if held == nil then
    return nil
  end
  self._held[key] = nil
  return held.token
end

---@param isRepeat boolean
function InputProfile:observeKeyboard(_, isRepeat)
  if isRepeat then
    return
  end
  if not self._keyboardPresent then
    self._keyboardPresent = true
  end
  self._snapshot.keyboardPresent = true
  self:_publishFamily("keyboard", nil)
end

function InputProfile:observePointer()
  self:_publishFamily("pointer", nil)
end

function InputProfile:observeVirtual()
  self:_publishFamily("virtual", nil)
end

-- Tracks one stick per controller and axis with the shared hysteresis:
-- only a real threshold crossing claims the family, settling inside the
-- band or returning to rest publishes nothing.
---@param joystick love.Joystick?
---@param axis string
---@param value number
function InputProfile:observeAxis(joystick, axis, value)
  if isVirtualPad(joystick) or not finiteNumber(value) then
    return
  end
  local key = controllerKey(joystick) .. "\0" .. tostring(axis)
  local active = self._axes[key] == true
  local magnitude = math.abs(value)
  if not active and magnitude >= AXIS_ON then
    self._axes[key] = true
    self:_noteDevice(joystick)
    local device = classifyDevice(joystick)
    local effective = self:_effectiveMapping(device)
    local family = effective == "nintendo" and "nintendo" or effective
    self:_publishFamily(family, joystick)
  elseif active and magnitude <= AXIS_OFF then
    self._axes[key] = nil
  end
end

---@param joystick love.Joystick?
function InputProfile:onAdded(joystick)
  self:_noteDevice(joystick)
end

-- Drops one controller's held buttons and stick contribution without
-- synthesizing actions; a stale release after removal fires nothing.
---@param joystick love.Joystick?
---@return { buttons: { token: string, raw: string }[] } retired button contributions admitted by this device
function InputProfile:onRemoved(joystick)
  local gone = controllerKey(joystick)
  local retired = { buttons = {} }
  if self._devices[gone] ~= nil then
    self._devices[gone] = nil
  end
  for key, held in pairs(self._held) do
    if held.controller == gone then
      retired.buttons[#retired.buttons + 1] = { token = held.token, raw = held.raw }
      self._held[key] = nil
    end
  end
  for key in pairs(self._axes) do
    if key:sub(1, #gone + 1) == gone .. "\0" then
      self._axes[key] = nil
    end
  end
  local snap = self._snapshot
  local changed = false
  if next(self._devices) == nil and snap.physicalGamepadPresent then
    snap.physicalGamepadPresent = false
    changed = true
  end
  if snap.lastController ~= nil and controllerKey(snap.lastController) == gone then
    snap.lastController = nil
    changed = true
  end
  if changed then
    self._snapshot = {
      family = snap.family,
      physicalGamepadPresent = snap.physicalGamepadPresent,
      keyboardPresent = self._keyboardPresent,
      lastController = snap.lastController,
    }
  end
  return retired
end

function InputProfile:clear()
  self._held = {}
  self._axes = {}
end

return InputProfile
