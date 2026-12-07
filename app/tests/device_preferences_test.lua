-- Installation-wide device settings: one durable record holding the shared
-- master volume beside the touch, shortcut, vibration, and controller-family
-- choices. Boot applies the committed gain before any audio, previews change
-- only the audible gain, commits atomically publish the whole record,
-- failures keep the previous committed record, and cancellation restores it.
-- Headless: an isolated in-memory save backend and a recording gain
-- applicator stand in for the save directory and the host master volume.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local SaveFs = require("libs.storage.src.SaveFs")
local StorageErrors = require("libs.storage.src.errors")
local FakeCache = require("tests.support.FakeCache")

local T = {
  metadata = { tags = { "device", "preferences" } },
  tests = {},
}

local AUTHORITATIVE_PATH = "preferences/device.lua"
local PENDING_PATH = "preferences/device.pending.lua"
local LEGACY_PATH = "preferences/audio.lua"

local function deviceModule()
  local ok, module = pcall(require, "app.src.DevicePreferences")
  Assert.isTrue(ok, "the installation-wide device settings record owner is missing: " .. tostring(module))
  return module
end

local function gainRecorder()
  local calls = {}
  local function setGain(gain)
    calls[#calls + 1] = gain
  end
  return setGain, calls
end

local function storageFor(backend)
  return SaveFs.global(backend)
end

local function openPreferences(backend, setGain)
  return deviceModule().new({ storage = storageFor(backend), setGain = setGain })
end

local function authoritativeRecord(backend)
  local record, err = storageFor(backend):loadLua(AUTHORITATIVE_PATH)
  Assert.isNil(err, "the authoritative device file must decode: " .. tostring(err))
  return assert(record, "the authoritative device file must exist")
end

local function defaultSettings()
  return {
    schema = "portemon-device-preferences-v3",
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  }
end

local function committedSettings(port)
  return port.current()
end

function T.tests.boot_without_a_saved_record_applies_eighty_percent_gain_and_writes_nothing()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  local current = committedSettings(port)
  Assert.equal(#gains, 1, "boot applies the gain exactly once before any audio")
  Assert.equal(gains[1], 80 / 100, "an absent record starts at 80%")
  Assert.deepEqual(current, defaultSettings(), "an absent record starts from the documented defaults")
  Assert.isFalse(storageFor(backend):exists(AUTHORITATIVE_PATH), "booting without a record must publish nothing")
end

function T.tests.reading_current_performs_no_gain_or_io_work()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  local gainCount = #gains
  local first = committedSettings(port)
  local second = committedSettings(port)
  Assert.isTrue(first == second, "reads share one committed snapshot identity until a commit lands")
  Assert.equal(#gains, gainCount, "rereading the port performs no gain or IO work")
end

function T.tests.legacy_audio_volume_survives_migration_with_new_defaults()
  deviceModule()
  local backend = FakeCache.new()
  storageFor(backend):writeLua(LEGACY_PATH, { schema = "portemon-audio-preferences-v1", volumePercent = 37 })
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  Assert.equal(gains[1], 37 / 100, "migration preserves the legacy volume in the audible gain")
  local current = committedSettings(port)
  Assert.equal(current.volumePercent, 37, "migration preserves the legacy volume in the committed record")
  Assert.equal(current.touchMode, "tap", "migration defaults the touch choice")
  Assert.equal(current.shortcuts, "auto", "migration defaults the shortcut choice")
  Assert.equal(current.vibration, false, "migration defaults the vibration choice")
  Assert.equal(current.gamepadLayout, "auto", "migration defaults the controller-family choice")
  local record = authoritativeRecord(backend)
  Assert.equal(record.schema, "portemon-device-preferences-v3", "migration publishes the unified record schema")
  Assert.equal(record.volumePercent, 37, "migration publishes the preserved volume")
  local legacy, legacyErr = storageFor(backend):loadLua(LEGACY_PATH)
  Assert.isNil(legacyErr, "the legacy file must still decode after migration: " .. tostring(legacyErr))
  Assert.equal(legacy.volumePercent, 37, "migration leaves the legacy file intact as historical data")
  -- A later edit publishes through the new record; the legacy file is never
  -- read again once the new record exists.
  port.commit({
    volumePercent = 61,
    touchMode = "pad",
    shortcuts = "on",
    vibration = true,
    gamepadLayout = "xbox",
    performanceOverlay = "off",
    uiScaling = "auto",
  })
  local reopened = openPreferences(backend, gainRecorder())
  Assert.equal(committedSettings(reopened).volumePercent, 61, "the new record wins over legacy on later boots")
end

function T.tests.absent_record_stays_in_memory_until_first_commit()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  Assert.isFalse(storageFor(backend):exists(AUTHORITATIVE_PATH), "defaults live in memory before the first commit")
  port.commit({
    volumePercent = 61,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  })
  local record = authoritativeRecord(backend)
  Assert.equal(record.volumePercent, 61, "the first commit publishes the edited volume")
  Assert.equal(record.touchMode, "tap", "the first commit publishes every device field")
end

function T.tests.commit_publishes_the_whole_record_at_once_and_reload_keeps_it()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  local before = committedSettings(port)
  port.commit({
    volumePercent = 61,
    touchMode = "pad",
    shortcuts = "off",
    vibration = true,
    gamepadLayout = "nds",
    performanceOverlay = "off",
    uiScaling = "auto",
  })
  local after = committedSettings(port)
  Assert.isFalse(before == after, "a successful commit publishes a new committed snapshot identity")
  Assert.deepEqual(after, {
    schema = "portemon-device-preferences-v3",
    volumePercent = 61,
    touchMode = "pad",
    shortcuts = "off",
    vibration = true,
    gamepadLayout = "nds",
    performanceOverlay = "off",
    uiScaling = "auto",
  }, "one commit publishes every device field together")
  Assert.equal(gains[#gains], 61 / 100, "commit ensures the audible gain equals the committed percent")
  Assert.isFalse(storageFor(backend):exists(PENDING_PATH), "a published commit leaves no pending file behind")
  local restartGain, restartGains = gainRecorder()
  local restarted = openPreferences(backend, restartGain)
  Assert.deepEqual(
    committedSettings(restarted),
    committedSettings(port),
    "the committed record survives a restart and a version or save switch"
  )
  Assert.equal(#restartGains, 1, "restart applies the gain exactly once before any audio")
  Assert.equal(restartGains[1], 61 / 100, "restart applies the committed gain")
end

function T.tests.invalid_volumes_and_choices_are_rejected_without_side_effects()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  local gainCount = #gains
  local invalidVolumes = { 0 / 0, 1.5, 101, -1 }
  for _, percent in ipairs(invalidVolumes) do
    Assert.throws(function()
      port.previewVolume(percent)
    end, "preview must reject an invalid percent")
    Assert.throws(function()
      port.commit({
        volumePercent = percent,
        touchMode = "tap",
        shortcuts = "auto",
        vibration = false,
        gamepadLayout = "auto",
        performanceOverlay = "off",
        uiScaling = "auto",
      })
    end, "commit must reject an invalid percent")
  end
  local invalidChoices = {
    {
      volumePercent = 80,
      touchMode = "swipe",
      shortcuts = "auto",
      vibration = false,
      gamepadLayout = "auto",
      performanceOverlay = "off",
      uiScaling = "auto",
    },
    {
      volumePercent = 80,
      touchMode = "tap",
      shortcuts = "sometimes",
      vibration = false,
      gamepadLayout = "auto",
      performanceOverlay = "off",
      uiScaling = "auto",
    },
    {
      volumePercent = 80,
      touchMode = "tap",
      shortcuts = "auto",
      vibration = "yes",
      gamepadLayout = "auto",
      performanceOverlay = "off",
      uiScaling = "auto",
    },
    {
      volumePercent = 80,
      touchMode = "tap",
      shortcuts = "auto",
      vibration = false,
      gamepadLayout = "deck",
      performanceOverlay = "off",
      uiScaling = "auto",
    },
  }
  for _, candidate in ipairs(invalidChoices) do
    Assert.throws(function()
      port.commit(candidate)
    end, "commit must reject an invalid candidate")
  end
  Assert.throws(function()
    port.previewVolume(nil)
  end, "preview must reject nil")
  Assert.throws(function()
    port.commit(nil)
  end, "commit must reject nil")
  Assert.equal(#gains, gainCount, "rejected candidates change no gain")
  Assert.deepEqual(committedSettings(port), defaultSettings(), "rejected candidates change no committed value")
  Assert.isFalse(storageFor(backend):exists(AUTHORITATIVE_PATH), "rejected candidates write nothing")
end

function T.tests.present_but_invalid_new_record_fails_explicitly_and_never_falls_back_to_legacy()
  deviceModule()
  local invalidBodies = {
    "this is not lua",
    "return 5",
    'return { schema = "something-else", volumePercent = 80 }',
    'return { schema = "portemon-device-preferences-v1", volumePercent = 101 }',
    'return { schema = "portemon-device-preferences-v1", volumePercent = 8.5 }',
    'return { schema = "portemon-device-preferences-v1", volumePercent = 80, touchMode = "swipe" }',
    'return { schema = "portemon-device-preferences-v1", volumePercent = 80 }',
  }
  for _, body in ipairs(invalidBodies) do
    local backend = FakeCache.new()
    storageFor(backend):write(AUTHORITATIVE_PATH, body)
    storageFor(backend):writeLua(LEGACY_PATH, { schema = "portemon-audio-preferences-v1", volumePercent = 37 })
    local setGain, gains = gainRecorder()
    local err = Assert.throws(function()
      openPreferences(backend, setGain)
    end, "an invalid device record must fail explicitly: " .. body)
    Assert.isTrue(Errors.is(err), "the failure is a structured error: " .. tostring(err))
    Assert.equal(err.context.path, AUTHORITATIVE_PATH, "the failure carries the device file path")
    Assert.isTrue(type(err.context.cause) == "string" and err.context.cause ~= "", "the failure carries its cause")
    Assert.equal(#gains, 0, "an invalid record applies no gain: " .. body)
    Assert.equal(
      storageFor(backend):read(AUTHORITATIVE_PATH),
      body,
      "an invalid record is never overwritten as a default: " .. body
    )
    Assert.equal(
      storageFor(backend):loadLua(LEGACY_PATH).volumePercent,
      37,
      "an invalid new record never silently falls back to legacy: " .. body
    )
  end
end

function T.tests.failed_write_keeps_the_previous_committed_record()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  port.commit({
    volumePercent = 61,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  })
  local committed = committedSettings(port)
  backend.write = function()
    return nil, "injected write failure"
  end
  local err = Assert.throws(function()
    port.commit({
      volumePercent = 40,
      touchMode = "pad",
      shortcuts = "on",
      vibration = true,
      gamepadLayout = "xbox",
      performanceOverlay = "off",
      uiScaling = "auto",
    })
  end, "a failed publication must propagate")
  Assert.equal(err.code, StorageErrors.SAVE_WRITE_FAILED, "the storage write failure is reused: " .. tostring(err))
  Assert.isTrue(committedSettings(port) == committed, "a failed publication keeps the committed snapshot identity")
  Assert.equal(
    authoritativeRecord(backend).volumePercent,
    61,
    "a failed publication keeps the old authoritative file readable"
  )
  Assert.equal(gains[#gains], 40 / 100, "the audible preview may remain until retry or cancel")
  port.restore()
  Assert.equal(gains[#gains], 61 / 100, "cancel restores the committed gain")
  Assert.isTrue(committedSettings(port) == committed, "cancel leaves the committed snapshot alone")
end

function T.tests.failed_replace_keeps_the_previous_committed_record()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  port.commit({
    volumePercent = 61,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  })
  local committed = committedSettings(port)
  backend.replace = function()
    return nil, "injected replace failure"
  end
  local err = Assert.throws(function()
    port.commit({
      volumePercent = 40,
      touchMode = "pad",
      shortcuts = "on",
      vibration = true,
      gamepadLayout = "xbox",
      performanceOverlay = "off",
      uiScaling = "auto",
    })
  end, "a failed atomic replacement must propagate")
  Assert.equal(err.code, StorageErrors.SAVE_REPLACE_FAILED, "the storage replace failure is reused: " .. tostring(err))
  Assert.isTrue(committedSettings(port) == committed, "a failed replacement keeps the committed snapshot identity")
  Assert.equal(
    authoritativeRecord(backend).volumePercent,
    61,
    "a failed replacement keeps the old authoritative file readable"
  )
end

function T.tests.preview_changes_gain_without_touching_the_committed_snapshot()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  local committed = committedSettings(port)
  port.previewVolume(0)
  port.previewVolume(100)
  Assert.deepEqual(gains, { 80 / 100, 0 / 100, 100 / 100 }, "previews drive the audible gain in order")
  Assert.isTrue(committedSettings(port) == committed, "a preview never changes the committed snapshot")
  Assert.isFalse(storageFor(backend):exists(AUTHORITATIVE_PATH), "a preview must never touch the disk")
  Assert.isFalse(storageFor(backend):exists(PENDING_PATH), "a preview stages no pending file")
  port.restore()
  Assert.equal(gains[#gains], 80 / 100, "restore reapplies the committed gain")
end

function T.tests.commit_copies_the_candidate_instead_of_borrowing_it()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  local candidate = {
    volumePercent = 61,
    touchMode = "pad",
    shortcuts = "on",
    vibration = true,
    gamepadLayout = "xbox",
    performanceOverlay = "off",
    uiScaling = "auto",
  }
  port.commit(candidate)
  candidate.volumePercent = 0
  candidate.touchMode = "tap"
  Assert.equal(committedSettings(port).volumePercent, 61, "later caller mutation never leaks into the commit")
  Assert.equal(committedSettings(port).touchMode, "pad", "the committed snapshot owns its own copy")
  Assert.equal(authoritativeRecord(backend).volumePercent, 61, "the published record owns its own copy")
end

function T.tests.stale_pending_file_never_overrides_the_authoritative_record()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  port.commit({
    volumePercent = 61,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  })
  storageFor(backend):write(
    PENDING_PATH,
    'return { schema = "portemon-device-preferences-v1", volumePercent = 23, touchMode = "pad",'
      .. ' shortcuts = "on", vibration = true, gamepadLayout = "xbox" }'
  )
  local restartGain, restartGains = gainRecorder()
  local restarted = openPreferences(backend, restartGain)
  Assert.equal(committedSettings(restarted).volumePercent, 61, "a stale pending file never overrides the record")
  Assert.equal(restartGains[1], 61 / 100, "restart applies the authoritative gain")
  local lonely = FakeCache.new()
  storageFor(lonely):write(
    PENDING_PATH,
    'return { schema = "portemon-device-preferences-v1", volumePercent = 23, touchMode = "pad",'
      .. ' shortcuts = "on", vibration = true, gamepadLayout = "xbox" }'
  )
  local lonelyGain, lonelyGains = gainRecorder()
  local fresh = openPreferences(lonely, lonelyGain)
  Assert.deepEqual(committedSettings(fresh), defaultSettings(), "a lone pending file is not authoritative")
  Assert.equal(lonelyGains[1], 80 / 100, "a lone pending file boots the default gain")
end

local function settingsWithOverlay(overrides)
  local base = {
    schema = "portemon-device-preferences-v3",
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      base[key] = value
    end
  end
  return base
end

local function overlayCandidate(overrides)
  local base = {
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      base[key] = value
    end
  end
  return base
end

function T.tests.records_without_an_overlay_choice_normalize_it_off_without_rewriting_the_file()
  deviceModule()
  local bodies = {
    v1 = 'return { schema = "portemon-device-preferences-v1", volumePercent = 61, touchMode = "pad",'
      .. ' shortcuts = "off", vibration = true, gamepadLayout = "xbox" }',
  }
  for _, body in pairs(bodies) do
    local backend = FakeCache.new()
    storageFor(backend):write(AUTHORITATIVE_PATH, body)
    local setGain, gains = gainRecorder()
    local port = openPreferences(backend, setGain)
    local current = committedSettings(port)
    Assert.equal(current.performanceOverlay, "off", "a record without the overlay choice normalizes it off")
    Assert.equal(current.volumePercent, 61, "normalization preserves the stored volume")
    Assert.equal(current.touchMode, "pad", "normalization preserves the stored touch choice")
    Assert.equal(current.shortcuts, "off", "normalization preserves the stored shortcut choice")
    Assert.equal(current.vibration, true, "normalization preserves the stored vibration choice")
    Assert.equal(current.gamepadLayout, "xbox", "normalization preserves the stored controller family")
    Assert.equal(
      storageFor(backend):read(AUTHORITATIVE_PATH),
      body,
      "normalization never rewrites the stored file on read"
    )
    Assert.equal(gains[1], 61 / 100, "boot applies the stored gain")
  end
  local legacyBackend = FakeCache.new()
  storageFor(legacyBackend):writeLua(LEGACY_PATH, { schema = "portemon-audio-preferences-v1", volumePercent = 37 })
  local legacyGain, legacyGains = gainRecorder()
  local migrated = openPreferences(legacyBackend, legacyGain)
  Assert.equal(committedSettings(migrated).performanceOverlay, "off", "legacy migration normalizes the overlay off")
  Assert.equal(legacyGains[1], 37 / 100, "migration still applies the legacy volume")
  local absentGain, absentGains = gainRecorder()
  local absent = openPreferences(FakeCache.new(), absentGain)
  Assert.equal(committedSettings(absent).performanceOverlay, "off", "a fresh installation starts with the overlay off")
  Assert.equal(absentGains[1], 80 / 100, "a fresh installation boots the default gain")
end

function T.tests.commit_publishes_the_overlay_choice_and_survives_restart()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  port.commit(overlayCandidate({ performanceOverlay = "full" }))
  Assert.equal(committedSettings(port).performanceOverlay, "full", "the commit publishes the overlay choice")
  local record = authoritativeRecord(backend)
  Assert.equal(record.schema, "portemon-device-preferences-v3", "the commit publishes the unified schema")
  Assert.equal(record.performanceOverlay, "full", "the published file carries the overlay choice")
  local restartGain, _ = gainRecorder()
  local restarted = openPreferences(backend, restartGain)
  Assert.deepEqual(
    committedSettings(restarted),
    settingsWithOverlay({ performanceOverlay = "full" }),
    "the overlay choice survives a restart beside every other device field"
  )
  port.commit(overlayCandidate({ performanceOverlay = "off" }))
  Assert.isFalse(
    committedSettings(port) == restarted.current(),
    "the overlay choice alone distinguishes committed snapshots"
  )
end

function T.tests.unchanged_confirm_of_a_normalized_v1_record_still_publishes_v3()
  deviceModule()
  local body = 'return { schema = "portemon-device-preferences-v1", volumePercent = 61, touchMode = "pad",'
    .. ' shortcuts = "off", vibration = true, gamepadLayout = "xbox" }'
  local backend = FakeCache.new()
  storageFor(backend):write(AUTHORITATIVE_PATH, body)
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  port.commit({
    volumePercent = 61,
    touchMode = "pad",
    shortcuts = "off",
    vibration = true,
    gamepadLayout = "xbox",
    performanceOverlay = "off",
    uiScaling = "auto",
  })
  local record = authoritativeRecord(backend)
  Assert.equal(
    record.schema,
    "portemon-device-preferences-v3",
    "an explicit confirm upgrades the normalized record even when values were unchanged"
  )
  Assert.equal(record.performanceOverlay, "off", "the upgraded file carries the normalized overlay choice")
  Assert.equal(record.volumePercent, 61, "the upgrade preserves the stored volume")
end

function T.tests.malformed_overlay_values_are_rejected_without_side_effects()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  local gainCount = #gains
  local badCandidates = {
    overlayCandidate({ performanceOverlay = "loud" }),
    overlayCandidate({ performanceOverlay = "" }),
    overlayCandidate({ performanceOverlay = true }),
    overlayCandidate({ performanceOverlay = 0 }),
    {
      volumePercent = 80,
      touchMode = "tap",
      shortcuts = "auto",
      vibration = false,
      gamepadLayout = "auto",
      uiScaling = "auto",
    },
  }
  for _, candidate in ipairs(badCandidates) do
    Assert.throws(function()
      port.commit(candidate)
    end, "the commit must reject the malformed overlay choice")
  end
  Assert.equal(#gains, gainCount, "rejected overlay choices change no gain")
  Assert.deepEqual(committedSettings(port), defaultSettings(), "rejected overlay choices change no committed value")
  Assert.isFalse(storageFor(backend):exists(AUTHORITATIVE_PATH), "rejected overlay choices write nothing")
end

function T.tests.scaling_choice_alone_distinguishes_committed_snapshots()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  local automatic = committedSettings(port)
  Assert.equal(automatic.uiScaling, "auto", "a fresh installation starts automatic")
  port.commit(overlayCandidate({ uiScaling = "fit" }))
  Assert.isFalse(committedSettings(port) == automatic, "the density choice alone distinguishes committed snapshots")
  port.commit(overlayCandidate({ uiScaling = "fit" }))
  Assert.equal(authoritativeRecord(backend).uiScaling, "fit", "the published file carries the density choice")
  port.commit(overlayCandidate({ uiScaling = "integer" }))
  Assert.equal(committedSettings(port).uiScaling, "integer", "an explicit lane publishes beside the automatic default")
end

function T.tests.present_but_invalid_overlay_record_fails_explicitly()
  deviceModule()
  local invalidBodies = {
    'return { schema = "portemon-device-preferences-v2", volumePercent = 80, touchMode = "tap",'
      .. ' shortcuts = "auto", vibration = false, gamepadLayout = "auto", performanceOverlay = "loud" }',
    'return { schema = "portemon-device-preferences-v2", volumePercent = 80, touchMode = "tap",'
      .. ' shortcuts = "auto", vibration = false, gamepadLayout = "auto" }',
  }
  for _, body in ipairs(invalidBodies) do
    local backend = FakeCache.new()
    storageFor(backend):write(AUTHORITATIVE_PATH, body)
    storageFor(backend):writeLua(LEGACY_PATH, { schema = "portemon-audio-preferences-v1", volumePercent = 37 })
    local setGain, gains = gainRecorder()
    local err = Assert.throws(function()
      openPreferences(backend, setGain)
    end, "an invalid overlay record must fail explicitly: " .. body)
    Assert.isTrue(Errors.is(err), "the failure is a structured error: " .. tostring(err))
    Assert.equal(err.context.path, AUTHORITATIVE_PATH, "the failure carries the device file path")
    Assert.equal(#gains, 0, "an invalid overlay record applies no gain: " .. body)
    Assert.equal(
      storageFor(backend):read(AUTHORITATIVE_PATH),
      body,
      "an invalid overlay record is never overwritten as a default: " .. body
    )
    Assert.equal(
      storageFor(backend):loadLua(LEGACY_PATH).volumePercent,
      37,
      "an invalid overlay record never silently falls back to legacy: " .. body
    )
  end
end

return T
