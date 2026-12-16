-- The one script-owned field capture child for the photographer
-- command: one admitted transaction, one private capture scene, one
-- prepared visual lease, and the source-tick exposure choreography.
-- Admission snapshots the live profile, avatar, party, and clock
-- through the existing owners and prepares a detached record through
-- PhotoCapture; a full album or a party with no living lead refuses
-- with no staging, shutter, or write (the latter deliberately replaces
-- the retail GetFirstAliveMonInParty_CrashIfNone assert). The private
-- scene stages behind the retained cover while prepare() advances bounded preparation;
-- step() alone advances the source evaluations (placement waits,
-- reveal and final brightness fades, the pre- and post-shutter holds,
-- and the two six-step main-screen shutter wipes) and samples the
-- clock once at the first shutter fade's completion for the single
-- exposure commit. Cancellation before exposure writes nothing and
-- cannot roll back a committed record; the borrowed opening cover is
-- retired only on abnormal termination and only while its generation
-- is still current. Game-side leaf: never imported by the libraries.

local CivilDate = require("libs.hgss.src.field.CivilDate")
local Mon = require("libs.mons.src.Mon")
local Personality = require("libs.mons.src.gen4.Personality")
local PhotoCapture = require("game.hgss.src.pc.PhotoCapture")

---@class PhotoCaptureHost
---@field private _runtime table<string, unknown> owning field runtime behind every snapshot owner
---@field private _nextId integer handle identity counter
---@field private _active table<string, unknown>? live capture transaction
---@field private _last { handle: table<string, unknown>, result: table<string, unknown>? }? retained terminal behind the just-closed child
---@field private _lastScriptId string? script that most recently opened a capture
---@field private _disposed boolean teardown flag
local PhotoCaptureHost = {}
PhotoCaptureHost.__index = PhotoCaptureHost

local PREPARE_WORK_UNITS = 16
-- Source fade shape (field_overworld_transition.c, screen_fade.c):
-- brightness fades run six steps at one frame per step and report
-- finished on the clean-up update after the final step (seven
-- advances); a line-shutter wipe runs six steps, one further advance
-- reports the step sequence complete, and clean-up finishes on the
-- eighth advance after the fade began.
local BRIGHTNESS_STEPS = 6
local BRIGHTNESS_ADVANCES = 7
local SHUTTER_STEPS = 6
local SHUTTER_ADVANCES = 8
local SHUTTER_SOUND = "SEQ_SE_GS_SHUTTER"

---@param args table<string, unknown> { runtime }
---@return PhotoCaptureHost
function PhotoCaptureHost.new(args)
  assert(type(args) == "table", "capture host requires its owner")
  assert(type(args.runtime) == "table", "capture host borrows its field runtime")
  return setmetatable({
    _runtime = args.runtime,
    _nextId = 0,
    _active = nil,
    _last = nil,
    _lastScriptId = nil,
    _disposed = false,
  }, PhotoCaptureHost)
end

-- One coherent civil-clock sample from the runtime clock owner: the
-- date, its Sunday-based weekday, the time of day, and the seconds
-- used to relight the private capture scene.
---@param runtime table<string, unknown>
---@return { date: table<string, unknown>, hour: integer, minute: integer, seconds: integer }
local function clockSample(runtime)
  local clock = assert(runtime.localClock, "capture borrows the field local clock")
  local now = clock:nowLocal()
  local _, weekday = CivilDate.parts({ year = now.year, month = now.month, day = now.day })
  return {
    date = { year = now.year, month = now.month, day = now.day, weekday = weekday },
    hour = now.hour,
    minute = now.minute,
    seconds = now.hour * 3600 + now.minute * 60 + (now.second or 0),
  }
end

---@param runtime table<string, unknown>
---@return table<integer, table<string, unknown>> compiled photo location rows { [photoId] = row }
local function photoLocations(runtime)
  local partyMenu = assert(runtime.partyMenu, "capture borrows the party menu composition")
  local manifest = assert(partyMenu.pcManifest, "capture borrows the compiled PC manifest")
  local album = assert(manifest.photoAlbum, "capture borrows the compiled photo rows")
  return assert(album.photoLocations, "capture borrows the compiled photo rows") --[[@as table<integer, table<string, unknown>>]]
end

-- One party slot projected to the flat fact shape PhotoCapture
-- snapshots: the live record nests health under its condition and
-- carries neither gender nor shininess, so those reads go through
-- their existing owners (the mon service gender query and the
-- personality derivation) rather than the record's storage shape.
---@param runtime table<string, unknown>
---@param monService table<string, unknown>
---@param slot integer zero-based party slot
---@return table<string, unknown> flat party fact
local function partyFact(runtime, monService, slot)
  local mon = monService:partyMon(slot)
  assert(type(mon) == "table", "capture party slots carry mon records")
  assert(type(mon.origin) == "table" and type(mon.origin.trainerId) == "number", "capture mons carry their origin")
  assert(type(mon.personality) == "number", "capture mons carry their personality")
  assert(type(mon.form) == "number", "capture mons carry their form")
  assert(
    type(mon.condition) == "table" and type(mon.condition.currentHp) == "number",
    "capture mons carry their current health"
  )
  local nickname = mon.nickname
  if nickname == nil then
    nickname = Mon.displayName(mon, assert(runtime.monCatalog, "capture borrows the mon catalog"))
  end
  return {
    species = mon.species,
    form = mon.form,
    gender = monService:monGender(slot),
    shiny = Personality.shiny(mon.origin.trainerId, mon.personality),
    isEgg = mon.isEgg == true,
    currentHp = mon.condition.currentHp,
    nickname = nickname,
  }
end

-- The detached admission snapshot, read once from the live owners in
-- native party slot order (the mon service speaks zero-based slots;
-- PhotoCapture facts are a dense one-based array).
---@param runtime table<string, unknown>
---@param sample table<string, unknown> admission clock sample
---@return table<string, unknown> PhotoCapture facts
local function admissionFacts(runtime, sample)
  local profile = runtime.playerData and runtime.playerData.profile or runtime.profile
  assert(type(profile) == "table", "capture borrows the live player profile")
  assert(profile.name ~= nil and profile.gender ~= nil, "capture profile carries its name and gender")
  local avatar = assert(runtime.playerAvatar, "capture borrows the live player avatar")
  local avatarState = avatar:durableState()
  assert(type(avatarState) == "string", "capture avatar state is a durable state name")
  local monService = assert(runtime.monService, "capture borrows the live party service")
  local party = {}
  for slot = 0, monService:partyCount() - 1 do
    party[#party + 1] = partyFact(runtime, monService, slot)
  end
  return {
    playerName = profile.name,
    playerGender = profile.gender,
    avatarState = avatarState,
    party = party,
    date = sample.date,
    hour = sample.hour,
    minute = sample.minute,
  }
end

---@param runtime table<string, unknown>
---@return table<string, unknown>? screen fade owner when composed
local function screenFor(runtime)
  local screen = runtime.screenFade or runtime.screen
  if type(screen) == "table" then
    return screen
  end
  return nil
end

-- Borrow the retained opening cover generation, only while that cover
-- is the opaque fade-out the invoking script waited on.
---@param runtime table<string, unknown>
---@return integer?
local function borrowedFadeLease(runtime)
  local screen = screenFor(runtime)
  if screen == nil or type(screen.isOpaque) ~= "function" or type(screen.currentLease) ~= "function" then
    return nil
  end
  if screen:isOpaque() ~= true then
    return nil
  end
  return screen:currentLease() --[[@as integer?]]
end

---@param active table<string, unknown>
---@return table<string, unknown>? private capture scene behind the lease
local function sceneOf(active)
  local lease = active.lease
  if type(lease) == "table" and type(lease.scene) == "table" then
    return lease.scene
  end
  return nil
end

-- Preparation status of the lease: the scene's phase when the lease
-- publishes none of its own, or the lease's combined phase.
---@param active table<string, unknown>
---@return table<string, unknown> { phase, failure? }
local function leaseStatus(active)
  local lease = assert(active.lease, "an admitted capture owns its preparation lease")
  if type(lease.status) == "function" then
    local status = lease:status()
    if type(status) == "table" and type(status.phase) == "string" then
      return status
    end
  end
  local scene = sceneOf(active)
  if scene ~= nil and type(scene.status) == "function" then
    local status = scene:status()
    if type(status) == "table" then
      return status
    end
  end
  return { phase = "pending" }
end

-- Releases every interest an active transaction acquired, exactly
-- once: the uncommitted token, the scene/visual lease, and (only on
-- abnormal termination) the borrowed cover generation. A committed
-- exposure is never rolled back. Returns the first cleanup failure.
---@param active table<string, unknown>
---@param clearCover boolean
---@return string? first cleanup failure
function PhotoCaptureHost:_releaseActive(active, clearCover)
  local firstFailure = nil
  local function note(ok, failure)
    if not ok then
      firstFailure = firstFailure or tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  if active.token ~= nil and active.exposed ~= true and active.capture ~= nil then
    local ok, failure = pcall(active.capture.cancel, active.capture, active.token)
    note(ok, failure)
    active.token = nil
  end
  local lease = active.lease
  active.lease = nil
  active.view = nil
  if lease ~= nil and type(lease.release) == "function" then
    local ok, failure = pcall(lease.release, lease)
    note(ok, failure)
  elseif lease ~= nil then
    local scene = type(lease) == "table" and lease.scene or nil
    if type(scene) == "table" and type(scene.dispose) == "function" then
      local ok, failure = pcall(scene.dispose, scene)
      note(ok, failure)
    end
  end
  if clearCover == true and active.fadeLease ~= nil then
    local screen = screenFor(self._runtime)
    if screen ~= nil and type(screen.clearIfCurrent) == "function" then
      local ok, failure = pcall(screen.clearIfCurrent, screen, active.fadeLease)
      if not ok then
        note(ok, failure)
      end
    end
    active.fadeLease = nil
  end
  return firstFailure
end

-- Abnormal termination of the live transaction: detach first, then
-- release everything it owns, and surface the original cause.
---@param active table<string, unknown>
---@param message string
---@return nil
function PhotoCaptureHost:_failActive(active, message)
  if self._active == active then
    self._active = nil
  end
  self._last = { handle = active.handle, result = nil }
  local cleanup = self:_releaseActive(active, true)
  if cleanup ~= nil then
    message = message .. "; cleanup: " .. cleanup
  end
  error(message, 0)
end

---@param active table<string, unknown>
---@return boolean refused terminal already published
local function isRefused(active)
  return active.result ~= nil and active.result.refused == true
end

-- Source placement sequence: ordinary rows iterate every party slot up
-- to the source count (egg holes included); special rows evaluate two
-- placement groups, the subject then the living lead.
---@param active table<string, unknown>
---@return integer placement group count
local function placementGroups(active)
  local record = assert(active.record, "an admitted capture carries its prepared record")
  if record.subjectSprite ~= nil then
    return 2
  end
  return assert(record.sourcePartyCount, "the prepared record carries its source party count")
end

-- Opens the one capture transaction for a literal photo index.
-- Refusals publish their terminal here with no lease, scene, sound,
-- or write; every other admission failure cancels the prepared token
-- and raises before any handle exists.
---@param request table<string, unknown> { photoId, scriptId? }
---@return table<string, unknown> handle live transaction identity
function PhotoCaptureHost:open(request)
  assert(not self._disposed, "disposed capture host cannot open a capture")
  assert(self._active == nil, "a capture already owns the field modal")
  assert(type(request) == "table", "capture requests are records")
  local photoId = request.photoId
  assert(
    type(photoId) == "number" and photoId % 1 == 0 and photoId >= 0 and photoId <= 92,
    "capture requests carry a literal photo index in 0..92"
  )
  local runtime = self._runtime
  local capture = PhotoCapture.new({
    photoAlbum = assert(runtime.photoAlbum, "capture borrows the saved photo album"),
    photoLocations = photoLocations(runtime),
  })
  local token, refusal = capture:prepare(photoId, admissionFacts(runtime, clockSample(runtime)))
  if token == nil then
    if refusal == "full" or refusal == "no_living_lead" then
      self._nextId = self._nextId + 1
      local handle = { id = self._nextId }
      if type(request.scriptId) == "string" then
        self._lastScriptId = request.scriptId
      end
      self._active = {
        handle = handle,
        capture = capture,
        token = nil,
        lease = nil,
        record = nil,
        result = {
          kind = "closed",
          outcome = "refused",
          status = "refused",
          complete = true,
          captured = false,
          refused = true,
          reason = refusal,
        },
        exposed = false,
        phase = "done",
        coverAlpha = 0,
        preparationError = nil,
      }
      self._last = nil
      return handle
    end
    error("photographer capture refused admission: " .. tostring(refusal), 0)
  end
  local active = {
    handle = nil,
    capture = capture,
    token = token,
    lease = nil,
    record = token.record,
    result = nil,
    exposed = false,
    phase = "staging",
    view = nil,
    counter = 0,
    advance = 0,
    coverAlpha = 1,
    shutterDirection = nil,
    shutterStep = 0,
    slot = 0,
    preparationError = nil,
    fadeLease = nil,
  }
  local binding = runtime._photoCapturePreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    capture:cancel(token)
    error("photographer capture requires the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire)
  if not okLease then
    capture:cancel(token)
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")
  active.lease = lease
  local scene = sceneOf(active)
  if scene == nil or type(scene.request) ~= "function" then
    local cleanup = self:_releaseActive(active, false)
    if cleanup ~= nil then
      error("capture preparation lease carries no scene; cleanup: " .. cleanup, 0)
    end
    error("capture preparation lease carries no scene", 0)
  end
  local okRequest, requestFailure = pcall(scene.request, scene, token.record, "capture")
  if not okRequest then
    local cleanup = self:_releaseActive(active, false)
    if cleanup ~= nil then
      error(tostring(requestFailure) .. "; cleanup: " .. cleanup, 0)
    end
    error(requestFailure, 0)
  end
  active.fadeLease = borrowedFadeLease(runtime)
  if type(request.scriptId) == "string" then
    self._lastScriptId = request.scriptId
  end
  self._nextId = self._nextId + 1
  active.handle = { id = self._nextId }
  self._active = active
  self._last = nil
  return active.handle
end

---@return table<string, unknown>? handle live transaction identity when open
function PhotoCaptureHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.handle
end

---@param handle table<string, unknown>
---@return table<string, unknown> live transaction
function PhotoCaptureHost:_activeFor(handle)
  local active = assert(self._active, "no capture is open")
  assert(handle == active.handle, "capture handle is stale or foreign")
  return active
end

-- Bounded preparation cadence: advances the private scene and the
-- visual lease only. Source phase progression never happens here.
function PhotoCaptureHost:prepare()
  local active = self._active
  if active == nil or active.lease == nil or active.result ~= nil then
    return nil
  end
  local lease = active.lease
  local ok, failure = pcall(function()
    if type(lease.prepare) == "function" then
      lease:prepare(PREPARE_WORK_UNITS)
    elseif type(lease.advance) == "function" then
      lease:advance(PREPARE_WORK_UNITS)
    else
      local scene = sceneOf(active)
      if scene ~= nil and type(scene.advance) == "function" then
        scene:advance(PREPARE_WORK_UNITS)
      end
    end
  end)
  if not ok and active.preparationError == nil then
    active.preparationError = tostring(failure)
  end
  return nil
end

-- The single exposure: one fresh coherent clock sample relights the
-- private scene and commits through PhotoCapture exactly once. A
-- stale commit faults and writes nothing.
---@param active table<string, unknown>
function PhotoCaptureHost:_expose(active)
  local sample = clockSample(self._runtime)
  local scene = sceneOf(active)
  if scene ~= nil and type(scene.setCaptureTime) == "function" then
    scene:setCaptureTime(sample.seconds)
  end
  local ok, reason = active.capture:commitAtShutter(active.token, {
    date = sample.date,
    hour = sample.hour,
    minute = sample.minute,
  })
  if ok ~= true then
    self:_failActive(active, "photographer exposure refused the shutter commit: " .. tostring(reason))
  end
  active.exposed = true
  active.token = nil
end

-- Advances the live transaction by exactly one source-tick evaluation.
-- Held and placement waits count evaluations in the native shape
-- (test the counter, then advance it); fades advance one step per
-- evaluation after the tick that began them.
---@param handle table<string, unknown> live transaction identity
---@param _ table[] scheduler UI events (the capture is noninteractive)
function PhotoCaptureHost:step(handle, _)
  local active = self:_activeFor(handle)
  if active.preparationError ~= nil then
    self:_failActive(active, tostring(active.preparationError))
  end
  if isRefused(active) then
    return
  end
  if active.phase ~= "done" and active.result == nil and active.view ~= nil then
    local scene = sceneOf(active)
    if scene ~= nil and type(scene.setCaptureTime) == "function" then
      local sample = clockSample(self._runtime)
      scene:setCaptureTime(sample.seconds)
    end
  end
  local phase = active.phase
  if phase == "staging" then
    local status = leaseStatus(active)
    if status.phase == "failed" then
      self:_failActive(active, "photographer scene preparation failed: " .. tostring(status.failure))
    end
    if status.phase ~= "ready" then
      return
    end
    local scene = sceneOf(active)
    if scene ~= nil and type(scene.takeReady) == "function" then
      active.view = scene:takeReady()
    end
    active.phase = "camera"
  elseif phase == "camera" then
    active.phase = "releaseUnused"
  elseif phase == "releaseUnused" then
    active.phase = "facePlayer"
  elseif phase == "facePlayer" then
    active.slot = 0
    active.phase = "place"
  elseif phase == "place" then
    active.counter = 0
    active.phase = "adjust"
  elseif phase == "adjust" then
    local done = active.counter > 4
    active.counter = active.counter + 1
    if done then
      active.counter = 0
      active.slot = active.slot + 1
      if active.slot >= placementGroups(active) then
        active.phase = "props"
      else
        active.phase = "place"
      end
    end
  elseif phase == "props" then
    active.phase = "drawGfx"
  elseif phase == "drawGfx" then
    active.phase = "reveal"
    active.advance = 0
    active.coverAlpha = 1
  elseif phase == "reveal" then
    active.advance = active.advance + 1
    if active.advance <= BRIGHTNESS_STEPS then
      active.coverAlpha = 1 - active.advance / BRIGHTNESS_STEPS
    elseif active.advance >= BRIGHTNESS_ADVANCES then
      active.coverAlpha = 0
      active.counter = 0
      active.phase = "prehold"
    end
  elseif phase == "prehold" then
    local done = active.counter >= 30
    active.counter = active.counter + 1
    if done then
      active.counter = 0
      active.phase = "shutterBegin"
    end
  elseif phase == "shutterBegin" then
    local runtime = self._runtime
    local audio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.audio)
    if audio ~= nil and type(audio.play) == "function" then
      audio:play(SHUTTER_SOUND)
    end
    active.shutterDirection = "close"
    active.shutterStep = 0
    active.advance = 0
    active.phase = "shutterWait"
  elseif phase == "shutterWait" then
    active.advance = active.advance + 1
    if active.advance <= SHUTTER_STEPS then
      active.shutterStep = active.advance
    elseif active.advance >= SHUTTER_ADVANCES then
      self:_expose(active)
      active.shutterDirection = nil
      active.shutterStep = 0
      active.phase = "shutterInBegin"
    end
  elseif phase == "shutterInBegin" then
    active.shutterDirection = "open"
    active.shutterStep = 0
    active.advance = 0
    active.phase = "shutterWaitIn"
  elseif phase == "shutterWaitIn" then
    active.advance = active.advance + 1
    if active.advance <= SHUTTER_STEPS then
      active.shutterStep = active.advance
    elseif active.advance >= SHUTTER_ADVANCES then
      active.shutterDirection = nil
      active.shutterStep = 0
      active.phase = "hblankResume"
    end
  elseif phase == "hblankResume" then
    active.counter = 0
    active.phase = "posthold"
  elseif phase == "posthold" then
    local done = active.counter >= 30
    active.counter = active.counter + 1
    if done then
      active.counter = 0
      active.phase = "finalBegin"
    end
  elseif phase == "finalBegin" then
    active.advance = 0
    active.coverAlpha = 0
    active.phase = "finalWait"
  elseif phase == "finalWait" then
    active.advance = active.advance + 1
    if active.advance <= BRIGHTNESS_STEPS then
      active.coverAlpha = active.advance / BRIGHTNESS_STEPS
    elseif active.advance >= BRIGHTNESS_ADVANCES then
      active.coverAlpha = 1
      active.view = nil
      active.phase = "done"
      active.result = {
        kind = "closed",
        outcome = "captured",
        status = "complete",
        complete = true,
        captured = true,
        refused = false,
      }
    end
  elseif phase == "done" then
    return
  else
    self:_failActive(active, "photographer capture reached an unknown phase: " .. tostring(phase))
  end
end

-- Alias matching the adjacent hosts' advance spelling.
---@param handle table<string, unknown>
---@return nil
function PhotoCaptureHost:advance(handle)
  return self:step(handle, {})
end

-- Reads the terminal result: nil until the capture settles, then the
-- closed result. The just-closed handle answers exactly one further
-- read, mirroring the adjacent script-owned hosts.
---@param handle table<string, unknown> live or just-closed identity
---@return table<string, unknown>? terminal capture result
function PhotoCaptureHost:result(handle)
  local active = self._active
  if active ~= nil then
    assert(handle == active.handle, "capture handle is stale or foreign")
    return active.result
  end
  local last = self._last
  if last ~= nil and handle == last.handle then
    self._last = nil
    return last.result
  end
  assert(false, "capture handle is stale or foreign")
  error("unreachable", 0)
end

-- Releases the live transaction and its lease exactly once, retaining
-- its terminal publication for one post-close read. A normal close
-- never clears the invoking script's retained cover.
---@param handle table<string, unknown>? live transaction identity
---@return string? first cleanup failure
function PhotoCaptureHost:close(handle)
  local active = self._active
  if active == nil then
    return nil
  end
  assert(handle == active.handle, "capture handle is stale or foreign")
  self._active = nil
  self._last = { handle = active.handle, result = active.result }
  return self:_releaseActive(active, false)
end

-- Save ownership: the capture blocks capture while open, and the
-- owning script keeps blocking it through its post-photo return tail
-- until its foreground actually releases.
---@param scheduler table<string, unknown>? script scheduler query host
---@return boolean
function PhotoCaptureHost:blocksSave(scheduler)
  if self:isActive() then
    return true
  end
  local scriptId = self._lastScriptId
  return scriptId ~= nil
    and scheduler ~= nil
    and type(scheduler.foregroundScriptId) == "function"
    and scheduler:foregroundScriptId() == scriptId
end

---@return boolean
function PhotoCaptureHost:isActive()
  return self._active ~= nil
end

-- Presentation status for the field draw: read-only phase, view,
-- cover, and shutter-wipe state. Never ticks or prepares.
---@return table<string, unknown>? live capture status
function PhotoCaptureHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  return {
    phase = active.phase,
    view = active.view,
    coverAlpha = active.coverAlpha or 1,
    shutterDirection = active.shutterDirection,
    shutterStep = active.shutterStep or 0,
    captured = active.exposed == true,
    preparationError = active.preparationError,
  }
end

-- The capture is noninteractive: no input profile is ever routed to
-- gameplay or to a choice while it owns the modal.
---@return nil
function PhotoCaptureHost:activeUiInput()
  return nil
end

-- No pointer capture exists to drop.
function PhotoCaptureHost:cancelPointerCapture() end

-- Releases the live transaction once for the given reason, retiring
-- the borrowed cover generation while it is still current. A
-- committed exposure stays published. Idempotent.
---@param reason string
---@return string? first cleanup failure
function PhotoCaptureHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "capture cancellation requires a reason")
  local active = self._active
  if active == nil then
    return nil
  end
  self._active = nil
  self._last = { handle = active.handle, result = active.result }
  return self:_releaseActive(active, true)
end

-- Idempotent teardown: releases the live transaction and refuses
-- further opens. Returns the first cleanup failure, if any.
---@return string? first cleanup failure
function PhotoCaptureHost:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  local active = self._active
  if active ~= nil then
    local failure = self:cancel("capture host disposed")
    self._last = nil
    return failure
  end
  self._last = nil
  return nil
end

return PhotoCaptureHost
