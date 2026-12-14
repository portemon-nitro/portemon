-- One walker session over either owner pair: the live field's borrowed mon
-- service, Bag, Dex, and walker state, or a standalone session's private
-- detached owners over one loaded save. Departure, reconciliation, paid
-- activities, reward offers, and receipt share one preparation path per
-- context; only publication differs. Live publication checks every staged
-- preparation current, then publishes them synchronously with the walker
-- bucket and never touches the store, leaving durability to the ordinary
-- field save. Offline publication stages every owner on private copies,
-- verifies the durable baseline, writes the whole candidate record once
-- through the injected store, and adopts the staging only after that write
-- succeeds. No device or store access happens from paint callbacks.

local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local Boxes = require("libs.mons.src.Boxes")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")
local PokewalkerEncounter = require("game.hgss.src.pokewalker.PokewalkerEncounter")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")
local U32 = require("libs.codec.src.U32")

---@class PokewalkerCourse
---@field id integer
---@field name string?
---@field description string?
---@field requiredWatts integer
---@field scene string?
---@field encounters PokewalkerEncounterRecord[]? dense six ordered encounter rows
---@field items { item: string }[]? dense ten offered item rows
---@field advantageTypes string[]? dense three advantage type keys

---@class PokewalkerStepSnapshot
---@field status string
---@field streamId string?
---@field total integer?
---@field sampledAt integer?
---@field dayStart integer?
---@field daySteps integer?
---@field historyGap boolean?
---@field simulated boolean?
---@field pending boolean?
---@field generation integer?
---@field complete boolean?

---@class PokewalkerReceiptContext
---@field catalog MonCatalog
---@field profile { name: string, gender: integer, trainerId: integer }
---@field game string
---@field language string
---@field charmap table<string, unknown>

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
---@field watts integer the stored spendable balance
---@field remainder integer steps past the last whole earned Watt
---@field dayStart integer|false trusted day identity, or false when unknown
---@field dailySteps integer trusted daily count
---@field encounters PokewalkerEncounterRecord[]|false the selected trio, or false while unselected
---@field items string[] retained item keys
---@field catches PokewalkerCatchRecord[] retained catches
---@field activity PokewalkerActivityRecord? the unfinished paid attempt
---@field pendingReward PokewalkerPendingReward? the durable pending reward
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
---@field returnedMon table<string, unknown>?
---@field destination { box: integer, slot: integer }?
---@field steps integer?
---@field watts integer net balance transferred by a receipt, or balance after a paid entry
---@field levelBefore integer?
---@field levelAfter integer?
---@field unlockedCourse integer?
---@field receivedItems integer? number of retained items transferred
---@field receivedCatches integer? number of retained catches transferred
---@field receivedItemKeys string[]? transferred item keys in carry order
---@field receivedCatchMons table[]? transferred catch records in carry order
---@field id integer? paid attempt identity (activity entry)
---@field kind string? activity kind or reward kind
---@field seed integer? paid attempt seed
---@field courseId integer? stroll course (activity entry)
---@field encounters PokewalkerEncounterRecord[]? selected trio (activity entry)
---@field dailySteps integer? trusted day count fixed at entry
---@field lostWatts integer? actual Watts lost by a capped loss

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
---@field bagService HgssBagService? borrowed field Bag owner; required only to receive retained items
---@field dexKnowledge PokedexKnowledge? borrowed field Dex owner; required only to receive retained catches
---@field receiptContext PokewalkerReceiptContext? catch construction context; required only to receive retained catches
---@field dateProvider (fun(): { year: integer, month: integer, day: integer })? receipt date provider; required only to receive retained catches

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
---@field private _bagRevision integer? tracked snapshot of the borrowed Bag revision (live only)
---@field private _dexRevision integer? tracked snapshot of the borrowed Dex revision (live only)
---@field private _bagService HgssBagService? borrowed live Bag, or the adopted private offline Bag after a receipt
---@field private _dexKnowledge PokedexKnowledge? borrowed live Dex, or the adopted private offline Dex after a receipt
---@field private _receiptContext PokewalkerReceiptContext? live catch construction context
---@field private _dateProvider (fun(): { year: integer, month: integer, day: integer })? live receipt date provider
---@field private _sessionActivityId integer? paid attempt owned by this session process; a restored attempt is unowned until this session starts one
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
---@field receiveGifts fun(self: PokewalkerSession, expectedRevision: integer, opts: { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }?): PokewalkerOutcome
---@field beginActivity fun(self: PokewalkerSession, kind: string, expectedRevision: integer): PokewalkerOutcome
---@field applyActivity fun(self: PokewalkerSession, id: integer, operation: table<string, unknown>, expectedRevision: integer): PokewalkerOutcome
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

-- Paid-attempt and catch-receipt seeds derive through the state
-- owner's one U32 mixing step, so a retried offer or receipt rebuilds
-- the identical result from the same stored identity.
local mixU32 = PokewalkerState.mixU32

function PokewalkerSession:_syncTrackedRevisions()
  self._boxRevision = self._monService:boxRevision()
  self._partyRevision = self._monService:partyRevision()
  if self._bagService ~= nil then
    self._bagRevision = self._bagService:revision()
  end
  if self._dexKnowledge ~= nil then
    self._dexRevision = self._dexKnowledge:revision()
  end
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
  local _, remainder = PokewalkerState.derived(active.steps)
  ---@type PokewalkerEncounterRecord[]|false
  local encounters = false
  if active.encounters ~= false then
    encounters = copy(active.encounters)
  end
  return {
    mon = copy(active.mon),
    originalBox = active.originalBox,
    courseId = active.courseId,
    steps = active.steps,
    watts = active.watts,
    remainder = remainder,
    dayStart = active.dayStart,
    dailySteps = active.dailySteps,
    encounters = encounters,
    items = copy(active.items),
    catches = copy(active.catches),
    activity = active.activity ~= nil and copy(active.activity) or nil,
    pendingReward = active.pendingReward ~= nil and copy(active.pendingReward) or nil,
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

---@return boolean tracked owner revisions still match: PC box and party always, borrowed Bag and Dex when present
function PokewalkerSession:_revisionsCurrent()
  if self._monService:boxRevision() ~= self._boxRevision or self._monService:partyRevision() ~= self._partyRevision then
    return false
  end
  if self._bagService ~= nil and self._bagService:revision() ~= self._bagRevision then
    return false
  end
  if self._dexKnowledge ~= nil and self._dexKnowledge:revision() ~= self._dexRevision then
    return false
  end
  return true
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
-- A staged Bag or Dex owner, when supplied, contributes its captured
-- bucket to the same single write; otherwise those record fields ride the
-- baseline copy untouched.
---@param candidateService HgssMonService staged private mon service (or the current one for bucket-only changes)
---@param candidateBucket PokewalkerBucket
---@param candidateBag HgssBagService? staged private Bag service for a receipt
---@param candidateDex PokedexKnowledge? staged private Dex owner for a receipt
---@return PokewalkerOutcome? failure outcome, or nil on adoption
function PokewalkerSession:_commitOffline(candidateService, candidateBucket, candidateBag, candidateDex)
  local store = assert(self._store, "offline walker publication requires the store")
  local saveId = assert(self._saveId, "offline walker publication requires the save identity")
  local baseline = assert(self._baseline, "offline walker publication requires the loaded baseline")
  local candidate = copy(baseline)
  candidate.mons = candidateService:capture()
  candidate.pokewalker = copy(candidateBucket)
  if candidateBag ~= nil then
    candidate.bag = candidateBag:capture()
  end
  if candidateDex ~= nil then
    candidate.pokedex = candidateDex:bucket()
  end

  local loadOk, current = pcall(function()
    return store:load(saveId)
  end)
  if not loadOk or type(current) ~= "table" then
    return self:_failure("stale")
  end
  if not deepEqual(current, baseline) then
    return self:_failure("stale")
  end
  local saveOk, saveResult = pcall(function()
    return store:save(candidate)
  end)
  if not saveOk or saveResult == false then
    return self:_failure("save_error")
  end
  self._baseline = copy(candidate)
  self._monService = candidateService
  if candidateBag ~= nil then
    self._bagService = candidateBag
  end
  if candidateDex ~= nil then
    self._dexKnowledge = candidateDex
  end
  self._state:replace(candidateBucket)
  self._revision = self._revision + 1
  self:_syncTrackedRevisions()
  return nil
end

-- Publishes staged live preparations with no fallible work between the
-- currency checks and the publications: every preparation must still be
-- current before the first one publishes, then all publish synchronously
-- ahead of the bucket adoption.
---@param preparations table[] staged owner preparations, each with isCurrent/publish
---@param candidateBucket PokewalkerBucket prevalidated by the caller
function PokewalkerSession:_commitLive(preparations, candidateBucket)
  for _, preparation in ipairs(preparations) do
    assert(preparation.isCurrent(), "live walker change must be current before adoption")
  end
  for _, preparation in ipairs(preparations) do
    preparation.publish()
  end
  self._state:replace(candidateBucket)
  self._revision = self._revision + 1
  self:_syncTrackedRevisions()
end

-- Publishes a bucket-only change (activity entry, offer, resolution,
-- refresh reconciliation) through the mode's path: in memory live with no
-- owner preparation, or as one offline whole-record write over the
-- current private mon service.
---@param candidateBucket PokewalkerBucket prevalidated by the caller
---@return PokewalkerOutcome? failure outcome, or nil on adoption
function PokewalkerSession:_commitBucketOnly(candidateBucket)
  if self._mode == "live" then
    self._state:replace(candidateBucket)
    self._revision = self._revision + 1
    self:_syncTrackedRevisions()
    return nil
  end
  return self:_commitOffline(self._monService, candidateBucket)
end

-- Builds the offline candidate service by restaging the session's private
-- mons through a new service, mirroring the save-editor private staging.
---@param context table<string, unknown>
---@param record table<string, unknown>
---@return HgssMonService
local function newOfflineService(context, record)
  local catalog = context.monCatalog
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

-- A fresh private Bag service over the session's current bag bucket (the
-- adopted private capture after a receipt, else the loaded baseline), so
-- a failed publication discards the staging untouched. Returns nil when
-- the record carries no bag bucket to stage.
---@return HgssBagService?
function PokewalkerSession:_freshOfflineBagService()
  local context = assert(self._context, "offline staging requires the version context")
  local itemCatalog = context.itemCatalog
  if itemCatalog == nil then
    return nil
  end
  local bucket = nil
  if self._bagService ~= nil then
    bucket = self._bagService:capture()
  else
    local baseline = assert(self._baseline, "offline staging requires the loaded baseline")
    bucket = baseline.bag and copy(baseline.bag --[[@as table<string, unknown>]]) or nil
  end
  if bucket == nil then
    return nil
  end
  return HgssBagService.new({
    catalog = itemCatalog --[[@as table<string, unknown>]],
    bag = bucket --[[@as table<string, unknown>]],
  })
end

-- A fresh private Dex owner restored over the session's current pokedex
-- bucket with the context's dex references. Legacy capability seeds
-- derive from the loaded baseline record (the Pokedex flag and the
-- profile's National Dex scope), mirroring field composition; an
-- existing bucket's own flags stay authoritative inside the restore.
---@return PokedexKnowledge?
function PokewalkerSession:_freshOfflineDexKnowledge()
  local context = assert(self._context, "offline staging requires the version context")
  local dexRefs = context.dexRefs
  if type(dexRefs) ~= "table" then
    return nil
  end
  local baseline = assert(self._baseline, "offline staging requires the loaded baseline")
  local refs = {
    species = dexRefs.species,
    monCatalog = dexRefs.monCatalog,
    pokedexCatalog = dexRefs.pokedexCatalog,
    nativeLanguage = dexRefs.nativeLanguage,
  }
  local world = baseline.world --[[@as table<string, unknown>?]]
  local worldFlags = type(world) == "table" and world.flags or nil --[[@as table<integer, boolean>?]]
  refs.legacyFlags = {
    dexEnabled = type(worldFlags) == "table" and worldFlags[FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX] == true,
    nationalDex = PokewalkerState.nationalDexOf(baseline),
    enabledInternational = false,
    canDetectForms = false,
  }
  local bucket = nil
  if self._dexKnowledge ~= nil then
    bucket = self._dexKnowledge:bucket()
  else
    bucket = baseline.pokedex and copy(baseline.pokedex --[[@as table<string, unknown>]]) or nil
  end
  return PokedexKnowledge.restore(bucket, refs)
end

-- The catch construction context for this session: the borrowed live
-- receipt context, or the offline assembly from the version context and
-- the loaded record's own player profile identity.
---@return PokewalkerReceiptContext?
function PokewalkerSession:_receiptConstructionContext()
  if self._receiptContext ~= nil then
    return self._receiptContext
  end
  if self._mode ~= "offline" then
    return nil
  end
  local context = self._context
  local baseline = self._baseline
  if context == nil or baseline == nil then
    return nil
  end
  local playerData = baseline.playerData --[[@as table<string, unknown>?]]
  local profile = type(playerData) == "table" and playerData.profile or nil --[[@as table<string, unknown>?]]
  if type(profile) ~= "table" then
    return nil
  end
  if context.monCatalog == nil or context.language == nil or context.charmap == nil or baseline.versionId == nil then
    return nil
  end
  return {
    catalog = context.monCatalog --[[@as MonCatalog]],
    profile = {
      name = profile.name --[[@as string]],
      gender = profile.gender --[[@as integer]],
      trainerId = profile.trainerId --[[@as integer]],
    },
    game = baseline.versionId --[[@as string]],
    language = context.language --[[@as string]],
    charmap = context.charmap --[[@as table<string, unknown>]],
  }
end

---@return (fun(): { year: integer, month: integer, day: integer })?
function PokewalkerSession:_receiptDateProvider()
  if self._dateProvider ~= nil then
    return self._dateProvider
  end
  if self._context ~= nil then
    local provider = self._context.dateProvider
    if type(provider) == "function" then
      return provider --[[@as fun(): { year: integer, month: integer, day: integer }]]
    end
  end
  return nil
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
    _sessionActivityId = nil,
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
  if opts.bagService ~= nil then
    assert(
      type(opts.bagService.revision) == "function" and type(opts.bagService.prepareInventoryChanges) == "function",
      "live walker Bag owner must stage inventory changes"
    )
  end
  if opts.dexKnowledge ~= nil then
    assert(
      type(opts.dexKnowledge.revision) == "function"
        and type(opts.dexKnowledge.prepareChanges) == "function"
        and type(opts.dexKnowledge.describe) == "function",
      "live walker Dex owner must stage knowledge changes"
    )
  end
  if opts.receiptContext ~= nil then
    assert(type(opts.receiptContext) == "table", "live walker receipt context must be a record")
  end
  if opts.dateProvider ~= nil then
    assert(type(opts.dateProvider) == "function", "live walker date provider must be callable")
  end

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
    _bagService = opts.bagService,
    _dexKnowledge = opts.dexKnowledge,
    _receiptContext = opts.receiptContext,
    _dateProvider = opts.dateProvider,
    _sessionActivityId = nil,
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

-- Selects a legacy stroll's fixed trio once from its stored seed and
-- the ready course catalog, or nil when the catalog cannot represent
-- the stroll yet. Refresh and paid entry share this one selection so
-- the trio can never be chosen two different ways.
---@param active PokewalkerActiveStroll
---@return PokewalkerEncounterRecord[]?
function PokewalkerSession:_selectTrio(active)
  if not self._coursesReady then
    return nil
  end
  local course = self._courses[active.courseId]
  if type(course) ~= "table" then
    return nil
  end
  local ok, trio =
    pcall(PokewalkerEncounter.choose, course, active.mon, self._monService:catalog(), active.encounterSeed)
  if not ok or type(trio) ~= "table" then
    return nil
  end
  ---@type PokewalkerEncounterRecord[]
  local selected = trio
  return selected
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
  local adjusted = false
  local active = candidate.active
  if active ~= nil then
    -- An unfinished attempt restored from durable state (not owned by
    -- this session process) is abandoned by the first owning refresh,
    -- its fee retained; a pending reward instead survives untouched.
    -- An attempt this session started is never cleared by its refresh.
    if active.activity ~= nil and active.pendingReward == nil and self._sessionActivityId ~= active.activity.id then
      active.activity = nil
      adjusted = true
    end
    -- A legacy stroll's trio selects exactly once, when the catalog is
    -- ready, from the seed stored at migration; the selection rides
    -- this same candidate publication as any reconciliation.
    if active.encounters == false then
      local trio = self:_selectTrio(active)
      if trio ~= nil then
        active.encounters = trio
        adjusted = true
      end
    end
  end
  if not changed and not adjusted then
    return { ok = true, view = self:_makeView() }
  end
  local validated = PokewalkerState.validateBucket(candidate)
  local failed = self:_commitBucketOnly(validated)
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

  -- The new stroll's trio is seeded by the departure observation's own
  -- sampled seconds, the only clock the session boundary carries; the
  -- stored seed makes the selection durable and exact on retry.
  local encounterSeed = (ready.sampledAt or 0) --[[@as integer]] % U32.MOD
  local selectOk, trio = pcall(PokewalkerEncounter.choose, course, mon, self._monService:catalog(), encounterSeed)
  if not selectOk or type(trio) ~= "table" then
    return self:_failure("not_ready")
  end
  local trustedDayStart, trustedDaySteps = PokewalkerState.trustedDay(ready)
  local candidate = copy(bucket)
  candidate.active = {
    mon = copy(mon),
    originalBox = boxIndex,
    courseId = courseIndex,
    steps = 0,
    checkpoint = { streamId = ready.streamId, total = ready.total },
    historyGap = false,
    watts = 0,
    dayStart = trustedDayStart ~= nil and trustedDayStart or false,
    dailySteps = trustedDaySteps ~= nil and trustedDaySteps or 0,
    encounters = trio,
    encounterSeed = encounterSeed,
    nextActivityId = 1,
    items = {},
    catches = {},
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
    self:_commitLive({ preparation }, validated)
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

-- Shared receipt path for receive-only and recall. Both freeze one source
-- observation, reconcile once, reserve PC slots (the settled companion
-- first on recall, then retained catches in carry order), build the real
-- catch records, and stage PC, Bag, and Dex changes together; only the
-- publication differs by mode. Capacity is proven before any owner is
-- staged, and a Bag refusal, a stale preparation, or a failed write
-- publishes nothing at all.
---@param expectedRevision integer
---@param opts { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }?
---@param isRecall boolean true reserves and returns the settled companion; false keeps the stroll away
---@return PokewalkerOutcome
function PokewalkerSession:_receipt(expectedRevision, opts, isRecall)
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
  if bucket.active.activity ~= nil or bucket.active.pendingReward ~= nil then
    return self:_failure("activity_busy")
  end
  -- Receipt settles against its proved frozen observation. Recall alone
  -- may take the explicit last-good recovery past a failed or pending
  -- source; receive-only never falls back automatically.
  local supplied = opts ~= nil and opts.observation or nil
  local allowLastGood = isRecall and opts ~= nil and opts.allowLastGood == true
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
  local active = assert(candidate.active, "receipt reads the away stroll from its candidate")
  local transferredWatts = active.watts
  local carriedItems = copy(active.items)
  local carriedCatches = copy(active.catches)
  local strollSteps = active.steps

  -- Resolve the owning services first: live borrowed owners, or private
  -- staged copies whose publication discards cleanly on any refusal.
  local service = self._monService
  local candidateService = nil --[[@as HgssMonService?]]
  local candidateBag = nil --[[@as HgssBagService?]]
  local candidateDex = nil --[[@as PokedexKnowledge?]]
  local bagOwner = self._bagService --[[@as HgssBagService?]]
  local dexOwner = self._dexKnowledge --[[@as PokedexKnowledge?]]
  if self._mode == "offline" then
    candidateService = self:_freshOfflineService()
    service = candidateService
    if #carriedItems > 0 then
      candidateBag = self:_freshOfflineBagService()
      bagOwner = candidateBag
    end
    if #carriedCatches > 0 then
      local dexOk, dexOrNil = pcall(function()
        return self:_freshOfflineDexKnowledge()
      end)
      candidateDex = dexOk and dexOrNil or nil
      dexOwner = candidateDex
    end
  end
  if #carriedItems > 0 and bagOwner == nil then
    return self:_failure("not_ready")
  end
  if #carriedCatches > 0 and dexOwner == nil then
    return self:_failure("not_ready")
  end

  -- The full ordered free-slot list, wrapping from the original box;
  -- nothing is allocated until every destination is known to fit.
  local boxCount = service:boxCount()
  local freeSlots = {}
  for offset = 0, boxCount - 1 do
    local box = (active.originalBox + offset) % boxCount
    for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
      if service:boxMon(box, slot) == nil then
        freeSlots[#freeSlots + 1] = { box = box, slot = slot }
      end
    end
  end
  local function takeSlot()
    if #freeSlots == 0 then
      return nil
    end
    return table.remove(freeSlots, 1)
  end

  local allocations = {}
  local returnedMon = nil
  local destination = nil
  local levelBefore = nil
  local levelAfter = nil
  if isRecall then
    local slot = takeSlot()
    if slot == nil then
      return self:_failure("storage_full")
    end
    local settled
    settled, levelBefore, levelAfter = PokewalkerState.settleMon(active.mon, active.steps, service:catalog())
    returnedMon = service:validateStoredMon(settled)
    destination = { box = slot.box, slot = slot.slot }
    allocations[#allocations + 1] = { box = slot.box, slot = slot.slot, mon = returnedMon }
  end
  local catchAllocations = {}
  for index = 1, #carriedCatches do
    local slot = takeSlot()
    if slot == nil then
      return self:_failure("storage_full")
    end
    local allocation = { box = slot.box, slot = slot.slot, mon = false }
    catchAllocations[index] = allocation
    allocations[#allocations + 1] = allocation
  end

  -- Real catch records are built only now, after capacity is proven and
  -- before any owner preparation exists, so a construction failure
  -- refuses the receipt with every reward retained.
  local builtCatches = {}
  if #carriedCatches > 0 then
    local construction = self:_receiptConstructionContext()
    local dateProvider = self:_receiptDateProvider()
    if
      construction == nil
      or construction.catalog == nil
      or construction.profile == nil
      or construction.game == nil
      or construction.language == nil
      or construction.charmap == nil
      or dateProvider == nil
    then
      return self:_failure("not_ready")
    end
    local dateOk, date = pcall(dateProvider)
    if not dateOk or type(date) ~= "table" then
      return self:_failure("not_ready")
    end
    for index, catchRecord in ipairs(carriedCatches) do
      local buildOk, built =
        pcall(PokewalkerEncounter.buildCaught, catchRecord, construction, catchRecord.receiptSeed, date)
      if not buildOk then
        return self:_failure("not_ready")
      end
      local validateOk, validatedMon = pcall(function()
        return service:validateStoredMon(built)
      end)
      if not validateOk then
        return self:_failure("not_ready")
      end
      builtCatches[index] = validatedMon
      catchAllocations[index].mon = validatedMon
    end
  end

  candidate.lifetimeWatts = candidate.lifetimeWatts + transferredWatts
  local unlockedCourse = nil
  if self._coursesReady then
    unlockedCourse = PokewalkerState.nextUnlock(candidate, self._courses, self:_hasNationalDex())
  else
    -- Missing semantic metadata is not an authoritative empty catalog:
    -- the earned unlock stays deferred until the catalog is ready
    -- instead of being silently dropped with this receipt.
    candidate.unlockEvaluationPending = true
    candidate.pendingUnlockNationalDex = self:_hasNationalDex()
  end
  if isRecall then
    candidate.active = nil
  else
    active.watts = 0
    active.items = {}
    active.catches = {}
  end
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

  local deltas = {}
  for _, itemKey in ipairs(carriedItems) do
    deltas[#deltas + 1] = { op = "add", item = itemKey, quantity = 1 }
  end

  local function dexPreparation()
    if #builtCatches == 0 then
      return nil, nil
    end
    local dex = assert(dexOwner, "receipt catch registration requires the Dex owner")
    local prepOk, preparation = pcall(function()
      local observations = {}
      for _, mon in ipairs(builtCatches) do
        observations[#observations + 1] = { kind = "caught", specimen = dex:describe(mon) }
      end
      return dex:prepareChanges({ observations = observations })
    end)
    if not prepOk then
      return nil, "not_ready"
    end
    return preparation, nil
  end

  local result = {
    returnedMon = returnedMon ~= nil and copy(returnedMon) or nil,
    destination = destination,
    steps = strollSteps,
    watts = transferredWatts,
    levelBefore = levelBefore,
    levelAfter = levelAfter,
    unlockedCourse = unlockedCourse,
    receivedItems = #carriedItems,
    receivedCatches = #carriedCatches,
    receivedItemKeys = copy(carriedItems),
    receivedCatchMons = copy(builtCatches),
  }

  if self._mode == "live" then
    local bagPreparation = nil
    if #carriedItems > 0 then
      local bag = assert(bagOwner, "receipt item transfer requires the Bag owner")
      local reason = nil
      bagPreparation, reason = bag:prepareInventoryChanges(self._bagRevision, deltas)
      if bagPreparation == nil then
        return self:_failure(reason == "bag_full" and "bag_full" or "stale")
      end
    end
    local dexPrep, dexReason = dexPreparation()
    if dexReason ~= nil then
      return self:_failure(dexReason)
    end
    local pcOk, pcPreparation = pcall(function()
      return service:preparePcChanges(
        { partyRevision = self._partyRevision, boxRevision = self._boxRevision },
        { boxUpdates = allocations }
      )
    end)
    if not pcOk then
      return self:_failure("not_ready")
    end
    if pcPreparation == nil then
      return self:_failure("stale")
    end
    local preparations = { pcPreparation }
    if bagPreparation ~= nil then
      preparations[#preparations + 1] = bagPreparation
    end
    if dexPrep ~= nil then
      preparations[#preparations + 1] = dexPrep
    end
    self:_commitLive(preparations, validated)
    return { ok = true, view = self:_makeView(), result = result }
  end

  local stagedService = assert(candidateService, "offline receipt staging requires the candidate service")
  local bagPreparation = nil
  if #carriedItems > 0 then
    local stagedBag = assert(candidateBag, "receipt item transfer requires the staged Bag")
    local reason = nil
    bagPreparation, reason = stagedBag:prepareInventoryChanges(stagedBag:revision(), deltas)
    if bagPreparation == nil then
      return self:_failure(reason == "bag_full" and "bag_full" or "stale")
    end
  end
  local dexPrep, dexReason = dexPreparation()
  if dexReason ~= nil then
    return self:_failure(dexReason)
  end
  local pcOk, pcPreparation = pcall(function()
    return stagedService:preparePcChanges(
      { partyRevision = stagedService:partyRevision(), boxRevision = stagedService:boxRevision() },
      { boxUpdates = allocations }
    )
  end)
  if not pcOk then
    return self:_failure("not_ready")
  end
  if pcPreparation == nil then
    return self:_failure("stale")
  end
  local preparations = { pcPreparation }
  if bagPreparation ~= nil then
    preparations[#preparations + 1] = bagPreparation
  end
  if dexPrep ~= nil then
    preparations[#preparations + 1] = dexPrep
  end
  for _, preparation in ipairs(preparations) do
    assert(preparation.isCurrent(), "offline receipt staging must be current")
  end
  for _, preparation in ipairs(preparations) do
    preparation.publish()
  end
  local failed = self:_commitOffline(stagedService, validated, candidateBag, candidateDex)
  if failed ~= nil then
    return failed
  end
  return { ok = true, view = self:_makeView(), result = result }
end

---@param expectedRevision integer
---@param opts { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }? the frozen fresh observation, or explicit last-good recovery past a failed/pending source
---@return PokewalkerOutcome
function PokewalkerSession:recall(expectedRevision, opts)
  return self:_receipt(expectedRevision, opts, true)
end

-- Transfers retained items, catches, and the net balance without ending
-- the stroll: the companion, its steps, checkpoint, trio, and activity
-- counter all stay, and the cleared carry is what persists.
---@param expectedRevision integer
---@param opts { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }? the frozen fresh observation this receipt settles against (the last-good flag is recall-only and ignored here)
---@return PokewalkerOutcome
function PokewalkerSession:receiveGifts(expectedRevision, opts)
  return self:_receipt(expectedRevision, opts, false)
end

-- Begins one paid attempt. The fee, the attempt identity and seed, and
-- the entry-fixed daily count commit in one publication before the
-- immutable descriptor is returned; every denial leaves balance, counter,
-- and state exactly as they were.
---@param kind string "dowsing"|"radar"
---@param expectedRevision integer
---@return PokewalkerOutcome success carries the descriptor in `result`
function PokewalkerSession:beginActivity(kind, expectedRevision)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  local active = bucket.active
  if active == nil then
    return self:_failure("no_active")
  end
  if kind ~= "dowsing" and kind ~= "radar" then
    return self:_failure("invalid_action")
  end
  if active.activity ~= nil or active.pendingReward ~= nil then
    return self:_failure("activity_busy")
  end
  local cost = kind == "dowsing" and 3 or 10
  if active.watts < cost then
    return self:_failure("insufficient_watts")
  end
  local candidate = copy(bucket)
  local staged = assert(candidate.active, "paid entry stages on the away stroll")
  if staged.encounters == false then
    local trio = self:_selectTrio(staged)
    if trio == nil then
      return self:_failure("not_ready")
    end
    staged.encounters = trio
  end
  local id = staged.nextActivityId
  local seed = mixU32(staged.encounterSeed, id)
  staged.watts = staged.watts - cost
  staged.nextActivityId = id + 1
  staged.activity = {
    id = id,
    kind = kind,
    seed = seed,
    lossApplied = false,
    dailySteps = staged.dailySteps,
  }
  local validated = PokewalkerState.validateBucket(candidate)
  local failed = self:_commitBucketOnly(validated)
  if failed ~= nil then
    return failed
  end
  self._sessionActivityId = id
  local descriptor = {
    id = id,
    kind = kind,
    seed = seed,
    courseId = staged.courseId,
    encounters = copy(staged.encounters),
    dailySteps = staged.dailySteps,
    watts = staged.watts,
  }
  return { ok = true, view = self:_makeView(), result = descriptor }
end

-- Applies one transition to the paid attempt `id`: the single capped
-- Radar loss, a durable item or catch offer, finish/abandon, or pending
-- reward resolution. Every transition validates against the committed
-- state and persists before it reports success; stale or duplicate
-- callbacks change nothing.
---@param id integer the attempt identity from beginActivity
---@param operation table<string, unknown>
---@param expectedRevision integer
---@return PokewalkerOutcome
function PokewalkerSession:applyActivity(id, operation, expectedRevision)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  local active = bucket.active
  if active == nil then
    return self:_failure("no_active")
  end
  if active.activity == nil or active.activity.id ~= id then
    return self:_failure("stale")
  end
  if type(operation) ~= "table" or type(operation.kind) ~= "string" then
    return self:_failure("invalid_action")
  end
  local candidate = copy(bucket)
  local staged = assert(candidate.active, "activity transitions stage on the away stroll")
  local attempt = assert(staged.activity, "activity transitions stage on the paid attempt")
  local operationKind = operation.kind
  local lossResult = nil

  if operationKind == "lose_watts" then
    if attempt.kind ~= "radar" or attempt.lossApplied or staged.pendingReward ~= nil then
      return self:_failure("invalid_action")
    end
    local amount = operation.amount
    if amount == nil then
      amount = 10
    end
    if not isNonnegativeInteger(amount) then
      return self:_failure("invalid_action")
    end
    local lost = math.min(amount --[[@as integer]], staged.watts, 10)
    attempt.lossApplied = true
    staged.watts = staged.watts - lost
    lossResult = { lostWatts = lost }
  elseif operationKind == "offer_item" then
    if attempt.kind ~= "dowsing" or staged.pendingReward ~= nil then
      return self:_failure("invalid_action")
    end
    local index = operation.index
    if not isNonnegativeInteger(index) or index < 1 or index > 10 then
      return self:_failure("invalid_action")
    end
    local course = self._courses[staged.courseId]
    if type(course) ~= "table" or type(course.items) ~= "table" then
      return self:_failure("not_ready")
    end
    local offered = course.items[
      index --[[@as integer]]
    ]
    if type(offered) ~= "table" or type(offered.item) ~= "string" then
      return self:_failure("not_ready")
    end
    staged.pendingReward = {
      activityId = id,
      kind = "item",
      index = index,
      itemKey = offered.item,
    }
  elseif operationKind == "offer_catch" then
    if attempt.kind ~= "radar" or staged.pendingReward ~= nil then
      return self:_failure("invalid_action")
    end
    local index = operation.index
    if not isNonnegativeInteger(index) or index < 1 or index > 3 then
      return self:_failure("invalid_action")
    end
    if staged.encounters == false then
      return self:_failure("not_ready")
    end
    local descriptor = copy(staged.encounters[
      index --[[@as integer]]
    ])
    local receiptSeed = mixU32(attempt.seed, 12648430 + index --[[@as integer]])
    staged.pendingReward = {
      activityId = id,
      kind = "catch",
      index = index,
      catchDescriptor = descriptor,
      receiptSeed = receiptSeed,
    }
  elseif operationKind == "finish" or operationKind == "abandon" then
    if staged.pendingReward ~= nil then
      return self:_failure("invalid_action")
    end
    staged.activity = nil
  elseif operationKind == "resolve_reward" then
    local pending = staged.pendingReward
    if pending == nil then
      return self:_failure("invalid_action")
    end
    local choice = operation.choice
    if choice ~= "accept" and choice ~= "decline" and choice ~= "replace" then
      return self:_failure("invalid_action")
    end
    local carry
    local payload
    if pending.kind == "item" then
      carry = staged.items
      payload = pending.itemKey
    else
      carry = staged.catches
      payload = copy(pending.catchDescriptor)
      payload.receiptSeed = pending.receiptSeed
    end
    if choice == "accept" then
      if #carry >= PokewalkerState.MAX_CARRY then
        return self:_failure(pending.kind == "item" and "bag_full" or "storage_full")
      end
      carry[#carry + 1] = payload
    elseif choice == "replace" then
      local slot = operation.slot
      if not isNonnegativeInteger(slot) or slot < 1 or slot > PokewalkerState.MAX_CARRY then
        return self:_failure("invalid_action")
      end
      if #carry < PokewalkerState.MAX_CARRY then
        return self:_failure("invalid_action")
      end
      carry[
        slot --[[@as integer]]
      ] = payload
    end
    staged.activity = nil
    staged.pendingReward = nil
  else
    return self:_failure("invalid_action")
  end

  local validated = PokewalkerState.validateBucket(candidate)
  local failed = self:_commitBucketOnly(validated)
  if failed ~= nil then
    return failed
  end
  if staged.activity == nil then
    self._sessionActivityId = nil
  end
  if lossResult ~= nil then
    return { ok = true, view = self:_makeView(), result = lossResult }
  end
  return { ok = true, view = self:_makeView() }
end

function PokewalkerSession:close()
  if self._closed then
    return
  end
  self._closed = true
  -- A live child closing abandons its own unfinished attempt in memory
  -- (never a pending reward); if that adoption cannot validate, the
  -- paid marker stays and the next owning refresh clears it. Offline
  -- close writes nothing: the durable marker is settled by the next
  -- owning refresh, exactly as a process exit would leave it.
  if self._mode == "live" and self._sessionActivityId ~= nil then
    local bucket = self._state:capture()
    local active = bucket.active
    if
      active ~= nil
      and active.activity ~= nil
      and active.activity.id == self._sessionActivityId
      and active.pendingReward == nil
    then
      local candidate = copy(bucket)
      candidate.active.activity = nil
      local ok, validated = pcall(PokewalkerState.validateBucket, candidate)
      if ok then
        self._state:replace(validated)
        self._sessionActivityId = nil
      end
    end
  end
end

return PokewalkerSession
