-- App-owned installation-wide device settings: one durable record holding
-- the shared master volume beside the touch, shortcut, vibration, and
-- controller-family choices. Boot reads (or migrates) the committed gain
-- before any audio, previews change only the audible gain, commits
-- atomically publish the whole record, failures keep the previous
-- committed record, and cancellation restores it. The record lives under
-- the save directory (never the rebuildable cache) so it survives save
-- and version switches; publication stages a sibling file and atomically
-- replaces the authoritative one. Only the master gain is applied here --
-- never per-source or per-sample multiplication -- so muting preserves
-- rendering and voice completion. The pre-existing per-save volume file
-- is a migration source only while the unified record is absent; once the
-- unified record exists the legacy file is never read again.

local Errors = require("libs.errors.src.Errors")
local StorageErrors = require("libs.storage.src.errors")

local DevicePreferences = {}

DevicePreferences.INVALID = "DEVICE_PREFERENCES_INVALID"

local SCHEMA_V1 = "portemon-device-preferences-v1"
local SCHEMA_V2 = "portemon-device-preferences-v2"
local SCHEMA = "portemon-device-preferences-v3"
local AUTHORITATIVE_PATH = "preferences/device.lua"
local PENDING_PATH = "preferences/device.pending.lua"
local LEGACY_PATH = "preferences/audio.lua"
local LEGACY_SCHEMA = "portemon-audio-preferences-v1"

local DEFAULTS = {
  volumePercent = 80,
  touchMode = "tap",
  shortcuts = "auto",
  vibration = false,
  gamepadLayout = "auto",
  performanceOverlay = "off",
  uiScaling = "auto",
}

local TOUCH_MODES = { tap = true, pad = true }
local SHORTCUT_MODES = { auto = true, on = true, off = true }
local GAMEPAD_LAYOUTS = { auto = true, nds = true, xbox = true }
local OVERLAY_MODES = { off = true, simple = true, full = true }
local SCALING_MODES = { auto = true, integer = true, fit = true }

---@class DevicePreferencesPort
---@field current fun(): DevicePreferences.DeviceSettings the committed snapshot, stable identity until commit
---@field previewVolume fun(percent: integer) validate and change the audible gain without disk IO
---@field performanceOverlayMode fun(): string the effective preset, shortcut override beside the committed choice
---@field cyclePerformanceOverlay fun(): string step the session-only effective preset without IO or gain changes
---@field commit fun(candidate: DevicePreferences.DeviceCandidate) publish the whole record, then update the snapshot
---@field restore fun() reapply the committed gain without disk IO

---@class DevicePreferences.DeviceSettings
---@field schema string locked "portemon-device-preferences-v3"
---@field volumePercent integer 0..100
---@field touchMode string "tap"|"pad"
---@field shortcuts string "auto"|"on"|"off"
---@field vibration boolean
---@field gamepadLayout string "auto"|"nds"|"xbox"
---@field performanceOverlay string "off"|"simple"|"full"
---@field uiScaling string "auto"|"integer"|"fit"

---@class DevicePreferences.DeviceCandidate
---@field volumePercent integer 0..100
---@field touchMode string "tap"|"pad"
---@field shortcuts string "auto"|"on"|"off"
---@field vibration boolean
---@field gamepadLayout string "auto"|"nds"|"xbox"
---@field performanceOverlay string "off"|"simple"|"full"
---@field uiScaling string "auto"|"integer"|"fit"

---@param value unknown
---@return boolean
local function isValidPercent(value)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
    and value % 1 == 0
    and value >= 0
    and value <= 100
end

---@param percent unknown
local function assertValidPercent(percent)
  assert(isValidPercent(percent), "device volume percent must be an integer in 0..100")
end

---@param value unknown
---@param allowed table<string, boolean>
---@return boolean
local function isAllowed(value, allowed)
  return type(value) == "string" and allowed[value] == true
end

---@param candidate unknown
---@return string? cause the rejection cause, nil when the shared fields are usable
local function commonCause(candidate)
  if type(candidate) ~= "table" then
    return "device preference candidate must be a record"
  end
  if not isValidPercent(candidate.volumePercent) then
    return "device volume percent must be an integer in 0..100"
  end
  if not isAllowed(candidate.touchMode, TOUCH_MODES) then
    return "device touch mode must be tap or pad"
  end
  if not isAllowed(candidate.shortcuts, SHORTCUT_MODES) then
    return "device shortcuts must be auto, on, or off"
  end
  if type(candidate.vibration) ~= "boolean" then
    return "device vibration must be a boolean"
  end
  if not isAllowed(candidate.gamepadLayout, GAMEPAD_LAYOUTS) then
    return "device controller family must be auto, nds, or xbox"
  end
  return nil
end

---@param candidate unknown
---@return string? cause the rejection cause, nil when the candidate is usable
local function candidateCause(candidate)
  local cause = commonCause(candidate)
  if cause ~= nil then
    return cause
  end
  if not isAllowed(candidate.performanceOverlay, OVERLAY_MODES) then
    return "device overlay must be off, simple, or full"
  end
  if not isAllowed(candidate.uiScaling, SCALING_MODES) then
    return "device scaling must be auto, integer, or fit"
  end
  return nil
end

---@param record unknown
---@return string? cause the rejection cause, nil when the stored v2 record validates
local function v2Cause(record)
  if type(record) ~= "table" then
    return "device preference must be a record"
  end
  local cause = commonCause(record)
  if cause ~= nil then
    return cause
  end
  if not isAllowed(record.performanceOverlay, OVERLAY_MODES) then
    return "device overlay must be off, simple, or full"
  end
  return nil
end

---@param record unknown
---@return string? cause the rejection cause, nil when the record is usable
local function recordCause(record)
  if type(record) ~= "table" then
    return "device preference must be a record"
  end
  if record.schema == SCHEMA_V1 then
    -- A stored v1 record validates its five authored fields, then
    -- normalizes the overlay to off and the scaling to auto in memory
    -- without rewriting the file.
    return commonCause(record)
  end
  if record.schema == SCHEMA_V2 then
    -- A stored v2 record validates its six authored fields, then
    -- normalizes the scaling to auto in memory without rewriting the file.
    return v2Cause(record)
  end
  if record.schema ~= SCHEMA then
    return "unsupported device preference schema"
  end
  return candidateCause(record)
end

---@param record unknown
---@return string? cause the rejection cause, nil when the legacy record migrates
local function legacyCause(record)
  if type(record) ~= "table" then
    return "audio preference must be a record"
  end
  if record.schema ~= LEGACY_SCHEMA then
    return "unsupported audio preference schema"
  end
  if not isValidPercent(record.volumePercent) then
    return "audio volume percent must be an integer in 0..100"
  end
  return nil
end

---@param left DevicePreferences.DeviceSettings
---@param right DevicePreferences.DeviceSettings
---@return boolean
local function settingsEqual(left, right)
  return left.schema == right.schema
    and left.volumePercent == right.volumePercent
    and left.touchMode == right.touchMode
    and left.shortcuts == right.shortcuts
    and left.vibration == right.vibration
    and left.gamepadLayout == right.gamepadLayout
    and left.performanceOverlay == right.performanceOverlay
    and left.uiScaling == right.uiScaling
end

---@param record table<string, unknown> validated v1 record
---@return DevicePreferences.DeviceSettings normalized in-memory v3 record
local function normalizeV1(record)
  return {
    schema = SCHEMA,
    volumePercent = record.volumePercent,
    touchMode = record.touchMode,
    shortcuts = record.shortcuts,
    vibration = record.vibration,
    gamepadLayout = record.gamepadLayout,
    performanceOverlay = DEFAULTS.performanceOverlay,
    uiScaling = DEFAULTS.uiScaling,
  }
end

---@param record table<string, unknown> validated v2 record
---@return DevicePreferences.DeviceSettings normalized in-memory v3 record
local function normalizeV2(record)
  return {
    schema = SCHEMA,
    volumePercent = record.volumePercent,
    touchMode = record.touchMode,
    shortcuts = record.shortcuts,
    vibration = record.vibration,
    gamepadLayout = record.gamepadLayout,
    performanceOverlay = record.performanceOverlay,
    uiScaling = DEFAULTS.uiScaling,
  }
end

---@param storage table<string, unknown> SaveFs-shaped confined persistence
---@param path string
---@param what string "device"|"audio" legacy record kind for failure detail
---@return DevicePreferences.DeviceSettings? record the stored settings, nil when genuinely absent
local function loadStored(storage, path, what)
  local record, loadErr = storage:loadLua(path)
  if record ~= nil then
    local cause = recordCause(record)
    if what ~= "device" then
      cause = legacyCause(record)
    end
    if cause ~= nil then
      Errors.raise(DevicePreferences.INVALID, "stored device preference is invalid", {
        path = path,
        cause = cause,
      })
    end
    return record --[[@as DevicePreferences.DeviceSettings]]
  end
  if storage:exists(path) then
    local cause = "empty record"
    if loadErr ~= nil then
      cause = Errors.format(loadErr)
    end
    Errors.raise(DevicePreferences.INVALID, "stored device preference is invalid", {
      path = path,
      cause = cause,
    })
  end
  if loadErr ~= nil and (not Errors.is(loadErr) or loadErr.code ~= StorageErrors.SAVE_FILE_MISSING) then
    Errors.raise(DevicePreferences.INVALID, "stored device preference cannot be read", {
      path = path,
      cause = Errors.format(loadErr),
    })
  end
  return nil
end

-- Reads the unified record, migrating the legacy volume once when the
-- unified record is genuinely absent. A present-but-invalid unified
-- record never falls back to legacy; a failed migration never overwrites
-- legacy or pretends a default. The pending sibling is never authoritative.
---@param storage table<string, unknown> SaveFs-shaped confined persistence
---@return DevicePreferences.DeviceSettings committed the stored settings, or the defaults in memory
local function loadCommitted(storage)
  local record = loadStored(storage, AUTHORITATIVE_PATH, "device")
  if record ~= nil then
    if record.schema == SCHEMA_V1 then
      return normalizeV1(record)
    end
    if record.schema == SCHEMA_V2 then
      return normalizeV2(record)
    end
    return record
  end
  local legacy = loadStored(storage, LEGACY_PATH, "audio")
  if legacy ~= nil then
    local migrated = {
      schema = SCHEMA,
      volumePercent = legacy.volumePercent,
      touchMode = DEFAULTS.touchMode,
      shortcuts = DEFAULTS.shortcuts,
      vibration = DEFAULTS.vibration,
      gamepadLayout = DEFAULTS.gamepadLayout,
      performanceOverlay = DEFAULTS.performanceOverlay,
      uiScaling = DEFAULTS.uiScaling,
    }
    -- The migration publishes through the same atomic path as any
    -- commit: a failed write or replace propagates the storage layer's
    -- own failure and leaves the legacy file (and the absent unified
    -- record) exactly as they were.
    storage:writeLua(PENDING_PATH, migrated)
    storage:replace(PENDING_PATH, AUTHORITATIVE_PATH)
    return migrated
  end
  return {
    schema = SCHEMA,
    volumePercent = DEFAULTS.volumePercent,
    touchMode = DEFAULTS.touchMode,
    shortcuts = DEFAULTS.shortcuts,
    vibration = DEFAULTS.vibration,
    gamepadLayout = DEFAULTS.gamepadLayout,
    performanceOverlay = DEFAULTS.performanceOverlay,
    uiScaling = DEFAULTS.uiScaling,
  }
end

---@param opts { storage: table<string, unknown>, setGain: fun(gain: number) }
---@return DevicePreferencesPort port dot-call current/previewVolume/commit/restore operations
function DevicePreferences.new(opts)
  assert(type(opts) == "table", "DevicePreferences requires its storage and gain collaborators")
  local storage = assert(opts.storage, "DevicePreferences requires a storage")
  assert(
    type(storage.writeLua) == "function"
      and type(storage.loadLua) == "function"
      and type(storage.replace) == "function"
      and type(storage.exists) == "function",
    "DevicePreferences requires a SaveFs-shaped storage"
  )
  local setGain = opts.setGain
  assert(type(setGain) == "function", "DevicePreferences requires a gain applicator")
  -- The committed settings load (or migrate, or default) before boot
  -- audio exists; the gain applies here so the first audible output
  -- already carries it. Absent records publish nothing yet: defaults
  -- live in memory until the first successful commit.
  local committed = loadCommitted(storage)
  setGain(committed.volumePercent / 100)
  -- The session-only shortcut override: parked beside the committed
  -- record, never persisted. A successful commit retires it even when the
  -- stored values were unchanged; a failed commit leaves it in place.
  local override = nil
  local port = {}
  function port.current()
    return committed
  end
  -- The effective preset: the shortcut override while parked, else the
  -- committed choice. Reads the committed snapshot only, never disk or gain.
  function port.performanceOverlayMode()
    if override ~= nil then
      return override
    end
    return committed.performanceOverlay
  end
  -- Steps the effective preset off -> simple -> full -> off without IO or
  -- gain changes. The override never enters the persisted record.
  function port.cyclePerformanceOverlay()
    local current = committed.performanceOverlay
    if override ~= nil then
      current = override
    end
    local stepped
    if current == "off" then
      stepped = "simple"
    elseif current == "simple" then
      stepped = "full"
    else
      stepped = "off"
    end
    override = stepped
    return stepped
  end
  function port.previewVolume(percent)
    assertValidPercent(percent)
    setGain(percent / 100)
  end
  function port.commit(candidate)
    local cause = candidateCause(candidate)
    assert(cause == nil, cause or "device preference candidate must be a record")
    local published = {
      schema = SCHEMA,
      volumePercent = candidate.volumePercent,
      touchMode = candidate.touchMode,
      shortcuts = candidate.shortcuts,
      vibration = candidate.vibration,
      gamepadLayout = candidate.gamepadLayout,
      performanceOverlay = candidate.performanceOverlay,
      uiScaling = candidate.uiScaling,
    }
    -- The audible preview always matches the selected percent first, so
    -- a later retry or cancel starts from the requested level.
    setGain(published.volumePercent / 100)
    if settingsEqual(published, committed) then
      -- An unchanged commit rewrites nothing while the authoritative
      -- file still decodes; a file that changed underneath still
      -- republishes. A stored v1 record never equals its normalized v2
      -- memory image, so an explicit unchanged confirm still upgrades it.
      local current = storage:loadLua(AUTHORITATIVE_PATH)
      if current ~= nil and recordCause(current) == nil and settingsEqual(current, committed) then
        override = nil
        return
      end
    end
    -- The committed snapshot changes only after the atomic publication
    -- succeeds: a failed write or replace propagates the storage layer's
    -- own failure and leaves the previous snapshot (and file) in place.
    storage:writeLua(PENDING_PATH, published)
    storage:replace(PENDING_PATH, AUTHORITATIVE_PATH)
    committed = published
    override = nil
  end
  function port.restore()
    setGain(committed.volumePercent / 100)
  end
  return port
end

return DevicePreferences
