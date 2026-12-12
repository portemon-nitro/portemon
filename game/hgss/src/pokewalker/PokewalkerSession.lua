-- One walker session over either owner pair: the live field's borrowed mon
-- service and walker state, or a standalone session's private detached
-- owners over one loaded save. Departure, reconciliation, and recall share
-- one preparation path through the mon service; only publication differs.
-- Live publication adopts the prepared box change and the walker bucket
-- together in memory and never touches the store, leaving durability to
-- the ordinary field save. Offline publication stages both on private
-- owners, verifies the durable baseline, writes the whole candidate record
-- once through the injected store, and adopts the staging only after that
-- write succeeds. No device or store access happens from paint callbacks.

local Boxes = require("libs.mons.src.Boxes")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")

---@class PokewalkerCourse
---@field id integer
---@field name string?
---@field description string?
---@field requiredWatts integer
---@field scene string?

---@class PokewalkerStepSnapshot
---@field status string
---@field streamId string?
---@field total integer?
---@field sampledAt integer?
---@field historyGap boolean?
---@field simulated boolean?
---@field pending boolean?
---@field generation integer?
---@field complete boolean?

---@class PokewalkerStepSource
---@field snapshot fun(self: PokewalkerStepSource): PokewalkerStepSnapshot
---@field refresh (fun(self: PokewalkerStepSource): boolean?)?
---@field requestCommitBoundary (fun(self: PokewalkerStepSource): table<string, unknown>)?
---@field cancelCommitBoundary (fun(self: PokewalkerStepSource))?
---@field requestPermission (fun(self: PokewalkerStepSource): string?)?
---@field cancelQuery (fun(self: PokewalkerStepSource): boolean?)?

---@class PokewalkerActiveView
---@field mon table<string, unknown>
---@field originalBox integer
---@field courseId integer
---@field steps integer
---@field watts integer
---@field remainder integer
---@field checkpoint PokewalkerCheckpoint
---@field historyGap boolean

---@class PokewalkerView
---@field catalogRevision integer bumped on every semantic catalog adoption
---@field coursesReady boolean false while the semantic course catalog is unavailable (recovery-only opening)
---@field mode string "live" or "offline"
---@field eligible boolean
---@field active PokewalkerActiveView?
---@field lifetimeSteps integer
---@field lifetimeWatts integer
---@field revision integer
---@field sourceStatus string
---@field sourcePending boolean
---@field courses table<integer, PokewalkerCourse>
---@field unlockedCourses integer[]
---@field boxRevision integer
---@field partyRevision integer
---@field saveId string?
---@field versionId string?
---@field boxes PokewalkerBoxView[] detached per-box slot occupants, slot order

---@class PokewalkerBoxOccupant
---@field species string
---@field nickname string?
---@field form integer
---@field isEgg boolean

---@class PokewalkerBoxView
---@field slots (PokewalkerBoxOccupant|false)[] one-based slot summaries, false when empty

---@class PokewalkerRecallResult
---@field returnedMon table<string, unknown>
---@field destination { box: integer, slot: integer }
---@field steps integer
---@field watts integer
---@field levelBefore integer
---@field levelAfter integer
---@field unlockedCourse integer?

---@class PokewalkerOutcome
---@field ok boolean
---@field reason string?
---@field view PokewalkerView
---@field result PokewalkerRecallResult?

---@class PokewalkerSaveStore
---@field load fun(self: PokewalkerSaveStore, saveId: string): table<string, unknown>|nil, Errors.Error?
---@field save fun(self: PokewalkerSaveStore, record: table<string, unknown>): boolean
---@field publishFirst fun(self: PokewalkerSaveStore, record: table<string, unknown>): boolean

---@class PokewalkerOfflineOptions
---@field store PokewalkerSaveStore
---@field saveId string
---@field context table<string, unknown>
---@field stepSource PokewalkerStepSource
---@field courses table<integer, PokewalkerCourse>
---@field coursesReady boolean? false when courses is an unavailable placeholder, not an authoritative empty catalog

---@class PokewalkerLiveOptions
---@field monService HgssMonService
---@field pokewalkerState PokewalkerState
---@field stepSource PokewalkerStepSource
---@field courses table<integer, PokewalkerCourse>
---@field coursesReady boolean? false when courses is an unavailable placeholder, not an authoritative empty catalog
---@field saveId string
---@field versionId string
---@field storyEligible fun(): boolean
---@field nationalDex fun(): boolean

---@class PokewalkerSession
---@field private _mode string
---@field private _monService HgssMonService
---@field private _state PokewalkerState
---@field private _stepSource PokewalkerStepSource
---@field private _courses table<integer, PokewalkerCourse>
---@field private _catalogRevision integer
---@field private _coursesReady boolean
---@field private _revision integer
---@field private _closed boolean
---@field private _boxRevision integer tracked picker snapshot of the live/private box revision
---@field private _partyRevision integer tracked picker snapshot of the live/private party revision
---@field private _store PokewalkerSaveStore?
---@field private _saveId string?
---@field private _versionId string?
---@field private _baseline table<string, unknown>?
---@field private _context table<string, unknown>?
---@field private _storyEligible (fun(): boolean)?
---@field private _nationalDex (fun(): boolean)?
---@field private _boxesCache PokewalkerBoxView[]?
---@field private _boxesCacheKey string?
---@field coursesReady fun(self: PokewalkerSession): boolean
---@field hasPendingUnlock fun(self: PokewalkerSession): boolean
---@field adoptPendingUnlock fun(self: PokewalkerSession): PokewalkerOutcome?
---@field setCourses fun(self: PokewalkerSession, courses: table<integer, PokewalkerCourse>): PokewalkerOutcome?
---@field view fun(self: PokewalkerSession): PokewalkerView
---@field refresh fun(self: PokewalkerSession): PokewalkerOutcome
---@field depart fun(self: PokewalkerSession, box: unknown, slot: unknown, courseId: unknown, expectedRevision: integer, opts: { observation: PokewalkerStepSnapshot }?): PokewalkerOutcome
---@field recall fun(self: PokewalkerSession, expectedRevision: integer, opts: { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }?): PokewalkerOutcome
---@field close fun(self: PokewalkerSession)

local PokewalkerSession = {}
PokewalkerSession.__index = PokewalkerSession

local copy = PokewalkerState.copy
local deepEqual = PokewalkerState.deepEqual

---@param value unknown
---@return boolean
local function isNonnegativeInteger(value)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
    and value % 1 == 0
    and value >= 0
end

function PokewalkerSession:_syncTrackedRevisions()
  self._boxRevision = self._monService:boxRevision()
  self._partyRevision = self._monService:partyRevision()
end

-- The validated bucket with a deferred earned unlock evaluated
-- against the now-ready catalog, or nil when no evaluation is due.
---@param bucket PokewalkerBucket
---@return PokewalkerBucket?
function PokewalkerSession:_pendingUnlockCandidate(bucket)
  if bucket.unlockEvaluationPending ~= true or not self._coursesReady then
    return nil
  end
  local candidate = copy(bucket)
  candidate.unlockEvaluationPending = nil
  candidate.pendingUnlockNationalDex = nil
  -- Deferred evaluation reproduces the recall's own entitlement: the
  -- National Dex scope retained in the bucket at recall time, never
  -- the scope the player happens to hold when the catalog arrives.
  local unlockedCourse = PokewalkerState.nextUnlock(candidate, self._courses, bucket.pendingUnlockNationalDex == true)
  if unlockedCourse ~= nil then
    local unlocked = {}
    for _, courseId in ipairs(candidate.unlockedCourses) do
      unlocked[#unlocked + 1] = courseId
    end
    unlocked[#unlocked + 1] = unlockedCourse
    table.sort(unlocked)
    candidate.unlockedCourses = unlocked
  end
  return PokewalkerState.validateBucket(candidate)
end

-- Evaluates a deferred unlock at live open in memory only: live
-- adoption rides the ordinary field save, so no publication is due
-- here. Offline opening writes nothing durably either; the pending
-- flag stays in the baseline until the first owning update publishes
-- it through _evaluatePendingUnlock exactly once.
function PokewalkerSession:_adoptPendingUnlockInMemory()
  local validated = self:_pendingUnlockCandidate(self._state:capture())
  if validated ~= nil then
    self._state:replace(validated)
  end
end

-- Evaluates a deferred unlock through the mode's publication path.
-- A failed offline commit leaves the durable flag in place for the
-- next refresh/depart/recall to retry exactly once.
---@return PokewalkerOutcome? failure outcome, or nil when nothing is due or adoption succeeded
function PokewalkerSession:_evaluatePendingUnlock()
  local validated = self:_pendingUnlockCandidate(self._state:capture())
  if validated == nil then
    return nil
  end
  if self._mode == "live" then
    self._state:replace(validated)
    self._revision = self._revision + 1
    self:_syncTrackedRevisions()
    return nil
  end
  return self:_commitOffline(self._monService, validated)
end

---@return boolean
function PokewalkerSession:coursesReady()
  return self._coursesReady
end

-- Whether a deferred earned unlock still awaits durable adoption:
-- the pending flag survives in the bucket until its publication
-- succeeds, so this stays true across failed writes and reopens.
---@return boolean
function PokewalkerSession:hasPendingUnlock()
  return self._state:capture().unlockEvaluationPending == true and self._coursesReady
end

-- Publishes a deferred earned unlock through the ordinary commit
-- path, independently of any source observation. Returns the failure
-- outcome when the write refuses (the durable flag stays for a
-- bounded retry by the catalog owner), nil on success or when no
-- evaluation is due.
---@return PokewalkerOutcome? failure outcome, or nil when nothing is due or adoption succeeded
function PokewalkerSession:adoptPendingUnlock()
  if self._closed then
    return self:_failure("stale")
  end
  return self:_evaluatePendingUnlock()
end

-- Adopts the semantic course catalog once it becomes available to a
-- recovery-only opening, evaluating any deferred earned unlock.
-- The catalog itself is ready the moment it is adopted here; a
-- refused reward write is returned for the caller's bounded retry
-- and never marks the catalog unready.
---@param courses table<integer, PokewalkerCourse>
---@return PokewalkerOutcome? failure outcome, or nil when nothing is due or adoption succeeded
function PokewalkerSession:setCourses(courses)
  assert(type(courses) == "table", "adopting companion courses requires the catalog")
  self._courses = courses
  self._coursesReady = true
  self._catalogRevision = self._catalogRevision + 1
  return self:_evaluatePendingUnlock()
end

---@return boolean
function PokewalkerSession:_isStoryEligible()
  local callback = self._storyEligible
  if callback ~= nil then
    return callback() == true
  end
  local baseline = self._baseline
  if baseline == nil then
    return false
  end
  return PokewalkerState.storyEligible(baseline)
end

---@return boolean
function PokewalkerSession:_hasNationalDex()
  local callback = self._nationalDex
  if callback ~= nil then
    return callback() == true
  end
  local baseline = self._baseline
  if baseline == nil then
    return false
  end
  return PokewalkerState.nationalDexOf(baseline)
end

-- The latest published sample. Reading it never starts native work:
-- the step source owns its own periodic refresh cadence, and requesting
-- a fresh observation is the screen's explicit commit boundary
-- (requestCommitBoundary), never a side effect of reconciliation.
---@return PokewalkerStepSnapshot?
function PokewalkerSession:_publishedSnapshot()
  local ok, snapshot = pcall(function()
    return self._stepSource:snapshot()
  end)
  if not ok or type(snapshot) ~= "table" then
    return nil
  end
  return snapshot --[[@as PokewalkerStepSnapshot]]
end

---@param bucket PokewalkerBucket
---@return PokewalkerActiveView?
local function activeView(bucket)
  local active = bucket.active
  if active == nil then
    return nil
  end
  local watts, remainder = PokewalkerState.derived(active.steps)
  return {
    mon = copy(active.mon),
    originalBox = active.originalBox,
    courseId = active.courseId,
    steps = active.steps,
    watts = watts,
    remainder = remainder,
    checkpoint = { streamId = active.checkpoint.streamId, total = active.checkpoint.total },
    historyGap = active.historyGap == true,
  }
end

---@return PokewalkerView
function PokewalkerSession:_makeView()
  local bucket = self._state:capture()
  local snapshot = nil
  local ok, sampled = pcall(function()
    return self._stepSource:snapshot()
  end)
  if ok and type(sampled) == "table" then
    snapshot = sampled --[[@as PokewalkerStepSnapshot]]
  end
  local courses = {}
  for courseId, course in pairs(self._courses) do
    courses[courseId] = copy(course)
  end
  local unlocked = {}
  for index, courseId in ipairs(bucket.unlockedCourses) do
    unlocked[index] = courseId
  end
  -- The detached box walk is cached under the mon service identity plus
  -- its box revision: repeated view reads between commits (the screen
  -- publishes per tick) never re-walk every PC box, a box change on the
  -- same service rebuilds it exactly once, and a step-only progress
  -- revision never invalidates it.
  local boxesKey = tostring(self._monService) .. "|" .. tostring(self._monService:boxRevision())
  local boxes = self._boxesCache
  if boxes == nil or self._boxesCacheKey ~= boxesKey then
    boxes = {}
    for box = 0, self._monService:boxCount() - 1 do
      local slots = {}
      for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
        local mon = self._monService:boxMon(box, slot)
        if type(mon) == "table" and type(mon.species) == "string" then
          slots[slot + 1] = {
            species = mon.species,
            nickname = type(mon.nickname) == "string" and mon.nickname or nil,
            form = type(mon.form) == "number" and mon.form or 0,
            isEgg = mon.isEgg == true,
          }
        else
          slots[slot + 1] = false
        end
      end
      boxes[box + 1] = { slots = slots }
    end
    self._boxesCache = boxes
    self._boxesCacheKey = boxesKey
  end
  return {
    catalogRevision = self._catalogRevision,
    coursesReady = self._coursesReady,
    mode = self._mode,
    eligible = bucket.active ~= nil or self:_isStoryEligible(),
    active = activeView(bucket),
    lifetimeSteps = bucket.lifetimeSteps,
    lifetimeWatts = bucket.lifetimeWatts,
    revision = self._revision,
    sourceStatus = snapshot ~= nil and snapshot.status or "unavailable",
    sourcePending = snapshot ~= nil and snapshot.pending == true,
    courses = courses,
    unlockedCourses = unlocked,
    boxRevision = self._monService:boxRevision(),
    partyRevision = self._monService:partyRevision(),
    saveId = self._saveId,
    versionId = self._versionId,
    boxes = boxes,
  }
end

---@param reason string
---@return PokewalkerOutcome
function PokewalkerSession:_failure(reason)
  return { ok = false, reason = reason, view = self:_makeView() }
end

---@return boolean box and party revisions still match the tracked picker snapshot
function PokewalkerSession:_revisionsCurrent()
  return self._monService:boxRevision() == self._boxRevision and self._monService:partyRevision() == self._partyRevision
end

---@param expectedRevision unknown
---@return PokewalkerOutcome? failure outcome, or nil when the caller may proceed
function PokewalkerSession:_staleGate(expectedRevision)
  if self._closed then
    return self:_failure("stale")
  end
  if expectedRevision ~= self._revision then
    return self:_failure("stale")
  end
  if not self:_revisionsCurrent() then
    return self:_failure("stale")
  end
  return nil
end

-- Publishes one staged offline candidate: the durable baseline must still
-- match the loaded record, the whole candidate writes exactly once through
-- the store, and only that success adopts the staged owners and revision.
---@param candidateService HgssMonService staged private mon service (or the current one for bucket-only changes)
---@param candidateBucket PokewalkerBucket
---@return PokewalkerOutcome? failure outcome, or nil on adoption
function PokewalkerSession:_commitOffline(candidateService, candidateBucket)
  local store = assert(self._store, "offline walker publication requires the store")
  local saveId = assert(self._saveId, "offline walker publication requires the save identity")
  local baseline = assert(self._baseline, "offline walker publication requires the loaded baseline")
  local candidate = copy(baseline)
  candidate.mons = candidateService:capture()
  candidate.pokewalker = copy(candidateBucket)

  local loadOk, current = pcall(function()
    return store:load(saveId)
  end)
  if not loadOk or type(current) ~= "table" then
    return self:_failure("stale")
  end
  if not deepEqual(current, baseline) then
    return self:_failure("stale")
  end
  local saveOk = pcall(function()
    return store:save(candidate)
  end)
  if not saveOk then
    return self:_failure("save_error")
  end
  self._baseline = copy(candidate)
  self._monService = candidateService
  self._state:replace(candidateBucket)
  self._revision = self._revision + 1
  self:_syncTrackedRevisions()
  return nil
end

-- Publishes one staged live candidate with no fallible work between the
-- box publication and the bucket adoption.
---@param preparation PartyPreparation
---@param candidateBucket PokewalkerBucket prevalidated by the caller
function PokewalkerSession:_commitLive(preparation, candidateBucket)
  assert(preparation.isCurrent(), "live walker box change must be current before adoption")
  preparation.publish()
  self._state:replace(candidateBucket)
  self._revision = self._revision + 1
  self:_syncTrackedRevisions()
end

-- Builds the offline candidate service by restaging the session's private
-- mons through a new service, mirroring the save-editor private staging.
---@param context table<string, unknown>
---@param record table<string, unknown>
---@return HgssMonService
local function newOfflineService(context, record)
  local catalog = context.monCatalog or context.catalog
  assert(catalog ~= nil, "offline walker session requires the version mon catalog in its context")
  local playerData = assert(record.playerData, "offline walker record requires player data") --[[@as table<string, unknown>]]
  local profile = assert(playerData.profile, "offline walker record requires a player profile") --[[@as table<string, unknown>]]
  return HgssMonService.new({
    catalog = catalog,
    bucket = copy(assert(record.mons, "offline walker record requires the mons bucket")) --[[@as MonsSave.Bucket]],
    profile = {
      name = profile.name --[[@as string]],
      gender = profile.gender --[[@as integer]],
      trainerId = profile.trainerId --[[@as integer]],
    },
    game = assert(record.versionId, "offline walker record requires its version identity"),
    language = assert(context.language, "offline walker context requires the version language"),
    charmap = assert(context.charmap, "offline walker context requires the version charmap"),
  })
end

---@return HgssMonService a fresh private service over the session's current mons, so a failed publication discards the staging untouched
function PokewalkerSession:_freshOfflineService()
  local baseline = assert(self._baseline, "offline staging requires the loaded baseline")
  local context = assert(self._context, "offline staging requires the version context")
  local record = copy(baseline)
  record.mons = self._monService:capture()
  return newOfflineService(context, record)
end

---@param opts PokewalkerOfflineOptions
---@return PokewalkerSession
function PokewalkerSession.openOffline(opts)
  assert(type(opts) == "table", "offline walker session requires its options record")
  local store = assert(opts.store, "offline walker session requires the injected store")
  assert(type(store.load) == "function", "offline walker store must load")
  assert(type(store.save) == "function", "offline walker store must save")
  assert(type(opts.saveId) == "string" and opts.saveId ~= "", "offline walker session requires the save identity")
  assert(type(opts.context) == "table", "offline walker session requires the version context")
  assert(
    type(opts.stepSource) == "table" and type(opts.stepSource.snapshot) == "function",
    "offline walker session requires the step source"
  )
  assert(type(opts.courses) == "table", "offline walker session requires the course catalog")

  local loaded, err = store:load(opts.saveId)
  if type(loaded) ~= "table" then
    if err ~= nil then
      error(err, 0)
    end
    error("offline walker load returned no record", 0)
  end
  local record = loaded --[[@as table<string, unknown>]]
  local contextVersion = opts.context.versionId
  if type(contextVersion) == "string" and contextVersion ~= "" and record.versionId ~= contextVersion then
    error("offline walker context version does not match the save version", 0)
  end
  local service = newOfflineService(opts.context, record)
  local state = PokewalkerState.restore(record.pokewalker)
  local active = state:active()
  if active ~= nil then
    service:validateStoredMon(active.mon)
  end

  local self = setmetatable({
    _mode = "offline",
    _monService = service,
    _state = state,
    _stepSource = opts.stepSource,
    _courses = opts.courses,
    _catalogRevision = opts.coursesReady ~= false and 1 or 0,
    _coursesReady = opts.coursesReady ~= false,
    _revision = 0,
    _closed = false,
    _store = store,
    _saveId = opts.saveId,
    _versionId = record.versionId --[[@as string]],
    _baseline = copy(record),
    _context = opts.context,
  }, PokewalkerSession)
  self:_syncTrackedRevisions()
  -- Offline opening is read-only: a deferred unlock stays pending in
  -- the durable baseline until the first owning update (refresh)
  -- publishes it exactly once. Evaluating it only in memory here
  -- would show an unlock no later close could persist.
  return self
end

---@param opts PokewalkerLiveOptions
---@return PokewalkerSession
function PokewalkerSession.openLive(opts)
  assert(type(opts) == "table", "live walker session requires its options record")
  assert(type(opts.monService) == "table", "live walker session requires the field mon service")
  assert(type(opts.pokewalkerState) == "table", "live walker session requires the field walker state")
  assert(type(opts.pokewalkerState.capture) == "function", "live walker state must capture its bucket")
  assert(type(opts.pokewalkerState.replace) == "function", "live walker state must adopt a validated bucket")
  assert(
    type(opts.stepSource) == "table" and type(opts.stepSource.snapshot) == "function",
    "live walker session requires the step source"
  )
  assert(type(opts.courses) == "table", "live walker session requires the course catalog")
  assert(type(opts.saveId) == "string" and opts.saveId ~= "", "live walker session requires its save identity")
  assert(type(opts.versionId) == "string" and opts.versionId ~= "", "live walker session requires its version")
  assert(type(opts.storyEligible) == "function", "live walker session requires the story observation")
  assert(type(opts.nationalDex) == "function", "live walker session requires the National Dex observation")

  local self = setmetatable({
    _mode = "live",
    _monService = opts.monService,
    _state = opts.pokewalkerState,
    _stepSource = opts.stepSource,
    _courses = opts.courses,
    _catalogRevision = opts.coursesReady ~= false and 1 or 0,
    _coursesReady = opts.coursesReady ~= false,
    _revision = 0,
    _closed = false,
    _saveId = opts.saveId,
    _versionId = opts.versionId,
    _storyEligible = opts.storyEligible,
    _nationalDex = opts.nationalDex,
  }, PokewalkerSession)
  self:_syncTrackedRevisions()
  self:_adoptPendingUnlockInMemory()
  return self
end

---@return PokewalkerView
function PokewalkerSession:view()
  -- Reading a view never re-baselines the tracked revisions: they sync only
  -- at open and after a successful commit, so an external box change made
  -- after open still trips the stale gate at the next depart or recall.
  return self:_makeView()
end

---@return PokewalkerOutcome
function PokewalkerSession:refresh()
  if self._closed then
    return self:_failure("stale")
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  local candidate, changed = PokewalkerState.reconcile(bucket, self:_publishedSnapshot())
  if not changed then
    return { ok = true, view = self:_makeView() }
  end
  local validated = PokewalkerState.validateBucket(candidate)
  if self._mode == "live" then
    self._state:replace(validated)
    self._revision = self._revision + 1
    self:_syncTrackedRevisions()
    return { ok = true, view = self:_makeView() }
  end
  local failed = self:_commitOffline(self._monService, validated)
  if failed ~= nil then
    return failed
  end
  return { ok = true, view = self:_makeView() }
end

---@param box unknown
---@param slot unknown
---@param courseId unknown
---@param expectedRevision integer
---@param opts { observation: PokewalkerStepSnapshot }? the frozen fresh observation the caller proved against its commit boundary; absent or incomplete observations refuse
---@return PokewalkerOutcome
function PokewalkerSession:depart(box, slot, courseId, expectedRevision, opts)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  if bucket.active ~= nil then
    return self:_failure("already_active")
  end
  if not self:_isStoryEligible() then
    return self:_failure("not_eligible")
  end
  if not isNonnegativeInteger(box) or not isNonnegativeInteger(slot) then
    return self:_failure("invalid_selection")
  end
  local boxIndex = box --[[@as integer]]
  local slotIndex = slot --[[@as integer]]
  local ok, mon = pcall(function()
    return self._monService:boxMon(boxIndex, slotIndex)
  end)
  if not ok or type(mon) ~= "table" then
    return self:_failure("invalid_selection")
  end
  if mon.isEgg == true then
    return self:_failure("invalid_selection")
  end
  if not isNonnegativeInteger(courseId) then
    return self:_failure("locked_course")
  end
  local courseIndex = courseId --[[@as integer]]
  local course = self._courses[courseIndex]
  if type(course) ~= "table" or not PokewalkerState.isUnlocked(bucket, courseIndex) then
    return self:_failure("locked_course")
  end
  -- Departure settles only against the frozen observation its commit
  -- boundary proved fresh. There is no unsupplied fallback to whatever
  -- the source happens to publish now: a caller without a proved
  -- observation has not earned a departure, and a malformed boundary
  -- is a diagnosed refusal, never permission to consume a stale sample.
  local supplied = opts ~= nil and opts.observation or nil
  if supplied == nil then
    return self:_failure("source_incomplete")
  end
  local snapshot = supplied
  if snapshot.pending == true then
    return self:_failure("source_pending")
  end
  local ready = PokewalkerState.usableSnapshot(snapshot)
  if snapshot.status ~= "ready" or ready == nil then
    return self:_failure("source_unavailable")
  end
  if ready.complete ~= true then
    return self:_failure("source_incomplete")
  end

  local candidate = copy(bucket)
  candidate.active = {
    mon = copy(mon),
    originalBox = boxIndex,
    courseId = courseIndex,
    steps = 0,
    checkpoint = { streamId = ready.streamId, total = ready.total },
    historyGap = false,
  }
  local validated = PokewalkerState.validateBucket(candidate)

  if self._mode == "live" then
    local preparation = self._monService:preparePcChanges(
      { partyRevision = self._partyRevision, boxRevision = self._boxRevision },
      { boxUpdates = { { box = boxIndex, slot = slotIndex, mon = false } } }
    )
    if preparation == nil then
      return self:_failure("stale")
    end
    self:_commitLive(preparation, validated)
    return { ok = true, view = self:_makeView() }
  end

  local candidateService = self:_freshOfflineService()
  local preparation = candidateService:preparePcChanges(
    { partyRevision = candidateService:partyRevision(), boxRevision = candidateService:boxRevision() },
    { boxUpdates = { { box = boxIndex, slot = slotIndex, mon = false } } }
  )
  if preparation == nil then
    return self:_failure("stale")
  end
  assert(preparation.isCurrent(), "offline departure staging must be current")
  preparation.publish()
  local failed = self:_commitOffline(candidateService, validated)
  if failed ~= nil then
    return failed
  end
  return { ok = true, view = self:_makeView() }
end

---@param expectedRevision integer
---@param opts { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }? the frozen fresh observation, or explicit last-good recovery past a failed/pending source
---@return PokewalkerOutcome
function PokewalkerSession:recall(expectedRevision, opts)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  if bucket.active == nil then
    return self:_failure("no_active")
  end
  -- Recall settles against its proved frozen observation; the only
  -- unsupplied route is the explicit last-good recovery, which reads
  -- the last durable published sample (see _settleFailedCommit).
  local supplied = opts ~= nil and opts.observation or nil
  local allowLastGood = opts ~= nil and opts.allowLastGood == true
  if supplied == nil and not allowLastGood then
    return self:_failure("source_incomplete")
  end
  local published = supplied ~= nil and supplied or self:_publishedSnapshot()
  if published ~= nil and published.pending == true and not allowLastGood then
    return self:_failure("source_pending")
  end
  if supplied ~= nil and supplied.complete ~= true and not allowLastGood then
    return self:_failure("source_incomplete")
  end

  local candidate, _ = PokewalkerState.reconcile(bucket, published)
  local active = assert(candidate.active, "recall reads the away stroll from its candidate")
  local boxCount = self._monService:boxCount()
  local destinationBox, destinationSlot = nil, nil
  for offset = 0, boxCount - 1 do
    local box = (active.originalBox + offset) % boxCount
    local found = false
    for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
      if self._monService:boxMon(box, slot) == nil then
        destinationBox, destinationSlot = box, slot
        found = true
        break
      end
    end
    if found then
      break
    end
  end
  if destinationBox == nil or destinationSlot == nil then
    return self:_failure("storage_full")
  end

  local settled, levelBefore, levelAfter =
    PokewalkerState.settleMon(active.mon, active.steps, self._monService:catalog())
  local returnedMon = self._monService:validateStoredMon(settled)
  local watts = PokewalkerState.derived(active.steps)
  candidate.lifetimeWatts = candidate.lifetimeWatts + watts
  local unlockedCourse = nil
  if self._coursesReady then
    unlockedCourse = PokewalkerState.nextUnlock(candidate, self._courses, self:_hasNationalDex())
  else
    -- Missing semantic metadata is not an authoritative empty catalog:
    -- the earned unlock stays deferred until the catalog is ready
    -- instead of being silently dropped with this recall. The Dex
    -- scope at this recall rides along so deferred evaluation
    -- reproduces exactly this recall's entitlement.
    candidate.unlockEvaluationPending = true
    candidate.pendingUnlockNationalDex = self:_hasNationalDex()
  end
  candidate.active = nil
  if unlockedCourse ~= nil then
    local unlocked = {}
    for _, courseId in ipairs(candidate.unlockedCourses) do
      unlocked[#unlocked + 1] = courseId
    end
    unlocked[#unlocked + 1] = unlockedCourse
    table.sort(unlocked)
    candidate.unlockedCourses = unlocked
  end
  local validated = PokewalkerState.validateBucket(candidate)

  local result = {
    returnedMon = copy(returnedMon),
    destination = { box = destinationBox, slot = destinationSlot },
    steps = active.steps,
    watts = watts,
    levelBefore = levelBefore,
    levelAfter = levelAfter,
    unlockedCourse = unlockedCourse,
  }

  if self._mode == "live" then
    local preparation = self._monService:preparePcChanges(
      { partyRevision = self._partyRevision, boxRevision = self._boxRevision },
      { boxUpdates = { { box = destinationBox, slot = destinationSlot, mon = returnedMon } } }
    )
    if preparation == nil then
      return self:_failure("stale")
    end
    self:_commitLive(preparation, validated)
    return { ok = true, view = self:_makeView(), result = result }
  end

  local candidateService = self:_freshOfflineService()
  local preparation = candidateService:preparePcChanges(
    { partyRevision = candidateService:partyRevision(), boxRevision = candidateService:boxRevision() },
    { boxUpdates = { { box = destinationBox, slot = destinationSlot, mon = returnedMon } } }
  )
  if preparation == nil then
    return self:_failure("stale")
  end
  assert(preparation.isCurrent(), "offline recall staging must be current")
  preparation.publish()
  local failed = self:_commitOffline(candidateService, validated)
  if failed ~= nil then
    return failed
  end
  return { ok = true, view = self:_makeView(), result = result }
end

function PokewalkerSession:close()
  self._closed = true
end

return PokewalkerSession
