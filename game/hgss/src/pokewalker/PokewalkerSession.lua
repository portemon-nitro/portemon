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
local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local MonCache = require("libs.assets.src.MonCache")
local MonCatalog = require("libs.mons.src.MonCatalog")
local PokedexCache = require("libs.assets.src.PokedexCache")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local ScriptSave = require("libs.script.src.ScriptSave")
local PokewalkerEncounter = require("game.hgss.src.pokewalker.PokewalkerEncounter")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")

---@class PokewalkerBonusItem
---@field item string
---@field minimumSteps integer
---@field chance integer
---@field receipt integer

---@class PokewalkerBonusPokemon
---@field encounter PokewalkerEncounterRecord
---@field minimumSteps integer
---@field chance integer
---@field receipt integer

---@class PokewalkerBonusCourse
---@field item PokewalkerBonusItem?
---@field pokemon PokewalkerBonusPokemon?

---@class PokewalkerCourse
---@field id integer
---@field name string?
---@field description string?
---@field requiredWatts integer
---@field scene string?
---@field encounters PokewalkerEncounterRecord[]? dense six ordered encounter rows
---@field items { item: string }[]? dense ten offered item rows
---@field advantageTypes string[]? dense three advantage type keys
---@field bonus PokewalkerBonusCourse? download-defined event bonus payload, absent from static data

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
---@field dailyFresh boolean the count rests on today's trusted complete sample (derived per view, never persisted)
---@field encounters PokewalkerEncounterRecord[] the selected trio, chosen at departure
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
---@field party (PokewalkerBoxOccupant|false)[] detached party slot occupants, slot order
---@field retained PokewalkerRetainedGifts? gifts left on the device by a send-mon-back
---@field eventItem string? event-course item waiting on the device
---@field eventCatch PokewalkerCatchRecord? event-course catch waiting on the device
---@field eventLog PokewalkerEventEntry[] chronological walker event log
---@field hourSteps integer steps credited inside the current wall-clock hour
---@field socialElapsedSeconds integer seconds since the last accepted social offer, capped at one hour
---@field pokemonMinutes integer minutes on the companionship clock, capped at the retail maximum
---@field bonusReceipts integer[] event-course receipt ids already granted, sorted

---@class PokewalkerBoxOccupant
---@field species string
---@field nickname string?
---@field form integer
---@field isEgg boolean

---@class PokewalkerBoxView
---@field slots (PokewalkerBoxOccupant|false)[] one-based slot summaries, false when empty
---@field name string? the box's custom name; nil shows its default label
---@field wallpaperId integer the box wallpaper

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
---@field dexKnowledge PokedexKnowledge? borrowed field Dex owner; required to receive retained catches or recall the companion
---@field receiptContext PokewalkerReceiptContext? catch construction context; required only to receive retained catches
---@field dateProvider (fun(): { year: integer, month: integer, day: integer })? receipt date provider; required only to receive retained catches
---@field onLiveCommit (fun())? notified after each live owner publication so the field can persist the transfer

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
---@field private _partyCache table<integer, table<string, unknown>|false>?
---@field private _partyCacheKey string?
---@field private _onLiveCommit (fun())? notified after each live owner publication (field durability hook)
---@field coursesReady fun(self: PokewalkerSession): boolean
---@field hasPendingUnlock fun(self: PokewalkerSession): boolean
---@field adoptPendingUnlock fun(self: PokewalkerSession): PokewalkerOutcome?
---@field hasPendingCatalogWork fun(self: PokewalkerSession): boolean
---@field adoptPendingCatalogWork fun(self: PokewalkerSession): PokewalkerOutcome?
---@field setCourses fun(self: PokewalkerSession, courses: table<integer, PokewalkerCourse>): PokewalkerOutcome?
---@field view fun(self: PokewalkerSession): PokewalkerView
---@field refresh fun(self: PokewalkerSession): PokewalkerOutcome
---@field depart fun(self: PokewalkerSession, box: unknown, slot: unknown, courseId: unknown, expectedRevision: integer, opts: { observation: PokewalkerStepSnapshot }?): PokewalkerOutcome
---@field departParty fun(self: PokewalkerSession, slot: unknown, courseId: unknown, expectedRevision: integer, opts: { observation: PokewalkerStepSnapshot }?): PokewalkerOutcome
---@field sendMonBack fun(self: PokewalkerSession, expectedRevision: integer, opts: { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }?): PokewalkerOutcome
---@field eraseRecords fun(self: PokewalkerSession, expectedRevision: integer): PokewalkerOutcome
---@field recall fun(self: PokewalkerSession, expectedRevision: integer, opts: { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }?): PokewalkerOutcome
---@field receiveGifts fun(self: PokewalkerSession, expectedRevision: integer, opts: { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }?): PokewalkerOutcome
---@field beginActivity fun(self: PokewalkerSession, kind: string, expectedRevision: integer): PokewalkerOutcome
---@field applyActivity fun(self: PokewalkerSession, id: integer, operation: table<string, unknown>, expectedRevision: integer): PokewalkerOutcome
---@field socialOffer fun(self: PokewalkerSession): PokewalkerSocialOffer?
---@field acceptSocialOffer fun(self: PokewalkerSession, kind: string, expectedRevision: integer): PokewalkerOutcome
---@field grantEventCourse fun(self: PokewalkerSession, courseId: unknown, expectedRevision: integer): PokewalkerOutcome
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
-- The accepted Watts and boredom sequences pick one of three cartridge
-- message variants deterministically from the acceptance instant.
local SOCIAL_VARIANT_SEED = 0x534f4349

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
    self:_commitLive({}, validated)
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

-- Whether catalog-dependent durable work still awaits adoption: a
-- deferred earned unlock evaluated at recall while the catalog was
-- unavailable. It depends on catalog readiness, never on a new step
-- observation, so the catalog owner retries it on its own cadence.
---@return boolean
function PokewalkerSession:hasPendingCatalogWork()
  return self:hasPendingUnlock()
end

-- Adopts all pending catalog work (the deferred earned unlock)
-- through the ordinary commit path, independently of any source
-- observation. Returns the failure outcome when a write refuses
-- (the durable pending state stays for a bounded retry by the
-- catalog owner), nil on success or when nothing is due.
---@return PokewalkerOutcome? failure outcome, or nil when nothing is due or adoption succeeded
function PokewalkerSession:adoptPendingCatalogWork()
  if self._closed then
    return self:_failure("stale")
  end
  return self:_evaluatePendingUnlock()
end

-- Adopts the semantic course catalog once it becomes available to a
-- recovery-only opening, evaluating any deferred earned unlock.
-- Asset readiness is its own invalidation dimension: evaluation
-- runs here regardless of whether the step source ever publishes
-- again. The catalog itself is ready the moment it is adopted
-- here; a refused write is returned for the caller's bounded retry
-- and never marks the catalog unready.
---@param courses table<integer, PokewalkerCourse>
---@return PokewalkerOutcome? failure outcome, or nil when nothing is due or adoption succeeded
function PokewalkerSession:setCourses(courses)
  assert(type(courses) == "table", "adopting companion courses requires the catalog")
  for courseId, course in pairs(courses) do
    assert(isNonnegativeInteger(courseId), "adopted courses are keyed by nonnegative integer id")
    assert(type(course) == "table", "adopted course records are complete")
    assert(isNonnegativeInteger(course.requiredWatts), "adopted course records carry their required Watts")
    assert(
      type(course.items) == "table" and type(course.encounters) == "table",
      "adopted course records carry their item and encounter rows"
    )
  end
  self._courses = courses
  self._coursesReady = true
  self._catalogRevision = self._catalogRevision + 1
  return self:adoptPendingCatalogWork()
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
---@param sampledAt integer?
---@return integer seconds since the last accepted social offer, capped at one hour
local function socialElapsedSeconds(bucket, sampledAt)
  if bucket.lastSocialAt == 0 then
    return 3600
  end
  if sampledAt == nil then
    return 0
  end
  return math.max(0, math.min(3600, sampledAt - bucket.lastSocialAt))
end

---@param bucket PokewalkerBucket
---@param sampledAt integer?
---@return integer minutes on the companionship clock
local function pokemonMinutes(bucket, sampledAt)
  if bucket.companionSince == 0 or sampledAt == nil then
    return 0
  end
  return math.max(0, math.min(65535, math.floor((sampledAt - bucket.companionSince) / 60)))
end

---@param bucket PokewalkerBucket
---@param dailyFresh boolean whether the daily count rests on today's trusted sample
---@return PokewalkerActiveView?
local function activeView(bucket, dailyFresh)
  local active = bucket.active
  if active == nil then
    return nil
  end
  local _, remainder = PokewalkerState.derived(active.checkpoint.total)
  local encounters = copy(active.encounters)
  return {
    mon = copy(active.mon),
    originalBox = active.originalBox,
    courseId = active.courseId,
    steps = active.steps,
    watts = active.watts,
    remainder = remainder,
    dayStart = active.dayStart,
    dailySteps = active.dailySteps,
    dailyFresh = dailyFresh,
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
  local sampledAt = snapshot ~= nil and type(snapshot.sampledAt) == "number" and snapshot.sampledAt or nil
  -- Daily freshness is derived, never persisted: the trusted count is
  -- today's only when the latest published sample is a trusted
  -- complete observation of the current UTC day carrying this same
  -- day identity. A historical or untrusted count keeps its ledger
  -- and eligibility behavior, but the view must not claim it as today.
  local dailyFresh = false
  local bucketActive = bucket.active
  if bucketActive ~= nil and bucketActive.dayStart ~= false then
    local sample = PokewalkerState.usableSnapshot(snapshot)
    if sample ~= nil then
      local trustedDay = PokewalkerState.trustedDay(sample)
      local nowSeconds = os.time() or 0
      dailyFresh = trustedDay ~= nil
        and trustedDay == bucketActive.dayStart
        and trustedDay == math.floor(nowSeconds / 86400) * 86400
    end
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
      local metadata = self._monService:boxMetadata(box)
      boxes[box + 1] = { slots = slots, name = metadata.name, wallpaperId = metadata.wallpaperId }
    end
    self._boxesCache = boxes
    self._boxesCacheKey = boxesKey
  end
  -- Party summaries (the selector's party page) cache under the
  -- party revision the same way boxes cache under theirs.
  local partyKey = tostring(self._monService) .. "|" .. tostring(self._monService:partyRevision())
  local party = self._partyCache
  if party == nil or self._partyCacheKey ~= partyKey then
    party = {}
    for slot0 = 0, self._monService:partyCount() - 1 do
      local mon = self._monService:partyMon(slot0)
      if type(mon) == "table" and type(mon.species) == "string" then
        party[#party + 1] = {
          species = mon.species,
          nickname = type(mon.nickname) == "string" and mon.nickname or nil,
          form = type(mon.form) == "number" and mon.form or 0,
          isEgg = mon.isEgg == true,
        }
      else
        party[#party + 1] = false
      end
    end
    self._partyCache = party
    self._partyCacheKey = partyKey
  end
  return {
    catalogRevision = self._catalogRevision,
    coursesReady = self._coursesReady,
    mode = self._mode,
    eligible = bucket.active ~= nil or self:_isStoryEligible(),
    active = activeView(bucket, dailyFresh),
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
    party = party,
    hourSteps = bucket.hourSteps,
    socialElapsedSeconds = socialElapsedSeconds(bucket, sampledAt),
    pokemonMinutes = pokemonMinutes(bucket, sampledAt),
    bonusReceipts = copy(bucket.bonusReceipts),
    retained = bucket.retained ~= nil and copy(bucket.retained) or nil,
    eventItem = bucket.eventItem,
    eventCatch = bucket.eventCatch ~= nil and copy(bucket.eventCatch) or nil,
    eventLog = copy(bucket.eventLog),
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
  if self._onLiveCommit ~= nil then
    self._onLiveCommit()
  end
end

-- Publishes a bucket-only change (activity entry, offer, resolution,
-- refresh reconciliation) through the mode's path: in memory live with no
-- owner preparation, or as one offline whole-record write over the
-- current private mon service.
---@param candidateBucket PokewalkerBucket prevalidated by the caller
---@return PokewalkerOutcome? failure outcome, or nil on adoption
function PokewalkerSession:_commitBucketOnly(candidateBucket)
  if self._mode == "live" then
    self:_commitLive({}, candidateBucket)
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

-- The offline session context for one version's generated view: the mon
-- and item catalogs, the optional Dex receipt facts, and the receipt
-- date provider `openOffline` stages its private owners from. The Dex
-- catalog is a receipt dependency only: its absence leaves dexRefs unset
-- so a catch receipt diagnoses not-ready while recovery still opens.
---@param cacheFs table<string, unknown>
---@return table<string, unknown> the offline session context for one version
function PokewalkerSession.offlineContext(cacheFs)
  local monRoot = MonCache.loadCatalog(cacheFs)
  local itemCatalog = ItemCatalog.new(ItemCache.loadCatalog(cacheFs))
  local catalog = MonCatalog.new(monRoot, itemCatalog)
  local speciesRefs = {}
  for key in pairs(assert(monRoot.species, "the mon root carries its species")) do
    speciesRefs[key] = true
  end
  local dexRefs = nil
  local pokedexOk, pokedexCatalog = pcall(PokedexCache.loadCatalog, cacheFs)
  if pokedexOk and type(pokedexCatalog) == "table" then
    dexRefs = {
      species = speciesRefs,
      monCatalog = catalog,
      pokedexCatalog = pokedexCatalog,
      nativeLanguage = monRoot.version.language,
    }
  end
  local function dateProvider()
    local now = os.date("*t")
    assert(type(now) == "table", "the host clock provides the receipt date")
    return { year = now.year, month = now.month, day = now.day }
  end
  return {
    versionId = type(cacheFs.versionId) == "string" and cacheFs.versionId or nil,
    language = monRoot.version.language,
    charmap = FieldFontLoader.load(cacheFs).charmap,
    monCatalog = catalog,
    itemCatalog = itemCatalog,
    dexRefs = dexRefs,
    dateProvider = dateProvider,
  }
end

-- The walker course catalog for one generated view, or nil while it is
-- not staged: callers retry on their own cadence and adopt the result
-- through the session/screen owners when it lands.
---@param cacheFs table<string, unknown>
---@return table<string, unknown>? catalog
function PokewalkerSession.loadWalkerCatalog(cacheFs)
  local ok, catalog = pcall(PokewalkerCache.loadCatalog, cacheFs)
  if ok and type(catalog) == "table" then
    return catalog --[[@as table<string, unknown>]]
  end
  return nil
end

-- Whether a saved script bucket is at a stable point for the offline
-- session to assume: the same quiescence predicate offline opening
-- enforces, exposed for save enumeration.
---@param bucket unknown
---@return boolean
function PokewalkerSession.isSaveQuiescent(bucket)
  return ScriptSave.isQuiescent(bucket)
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
    -- Adopt the canonical stored-mon copy (offline parity with the
    -- field boot path): a half-valid away record fails at open,
    -- never on a later settlement assert.
    local validatedMon = service:validateStoredMon(active.mon)
    local candidate = state:capture()
    assert(candidate.active, "open adopts the away stroll it just read")
    candidate.active.mon = validatedMon
    state:replace(PokewalkerState.validateBucket(candidate))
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
    _socialOfferKind = nil,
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
  if opts.onLiveCommit ~= nil then
    assert(type(opts.onLiveCommit) == "function", "live walker commit hook must be callable")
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
    _onLiveCommit = opts.onLiveCommit,
    _sessionActivityId = nil,
    _socialOfferKind = nil,
  }, PokewalkerSession)
  self:_syncTrackedRevisions()
  -- Adopt the canonical stored-mon copy at open when the service
  -- offers validation (offline parity): a half-valid away record
  -- fails here, never on a later settlement assert.
  if type(opts.monService.validateStoredMon) == "function" then
    local liveActive = self._state:active()
    if liveActive ~= nil then
      local validatedMon = opts.monService:validateStoredMon(liveActive.mon)
      local candidate = self._state:capture()
      assert(candidate.active, "live open adopts the away stroll it just read")
      candidate.active.mon = validatedMon
      self._state:replace(PokewalkerState.validateBucket(candidate))
    end
  end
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
  end
  if not changed and not adjusted then
    return { ok = true, view = self:_makeView() }
  end
  -- Idle hour accounting is volatile device state (the firmware's
  -- hourSteps lives in RAM): with nobody away, hour-only changes
  -- adopt in memory for the offer gates without writing the save.
  -- The next real commit persists them with its own candidate.
  if active == nil and not adjusted then
    local durableBucket = copy(bucket)
    local durableCandidate = copy(candidate)
    for _, field in ipairs({ "hourStart", "hourSteps", "hourStreamId", "hourStreamTotal" }) do
      durableBucket[field] = nil
      durableCandidate[field] = nil
    end
    if PokewalkerState.deepEqual(durableBucket, durableCandidate) then
      self._state:replace(PokewalkerState.validateBucket(candidate))
      return { ok = true, view = self:_makeView() }
    end
  end
  local validated = PokewalkerState.validateBucket(candidate)
  local failed = self:_commitBucketOnly(validated)
  if failed ~= nil then
    return failed
  end
  return { ok = true, view = self:_makeView() }
end

-- The shared departure gate: revision currency, no stroll away,
-- and story eligibility, in the order every departure origin has
-- always applied them.
---@param expectedRevision integer
---@return PokewalkerOutcome? failure outcome, or nil when the gate passes
---@return PokewalkerBucket? captured bucket when the gate passes
function PokewalkerSession:_departGate(expectedRevision)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale, nil
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure, nil
  end
  local bucket = self._state:capture()
  if bucket.active ~= nil then
    return self:_failure("already_active"), nil
  end
  if not self:_isStoryEligible() then
    return self:_failure("not_eligible"), nil
  end
  if self._monService:pcEmptySpace() < 5 then
    return self:_failure("storage_full"), nil
  end
  if self._monService:storedMonCount() == 0 then
    return self:_failure("not_eligible"), nil
  end
  return nil, bucket
end

-- Builds the staged party-roster removal for a party-origin
-- departure: every remaining party mon and its custody row ride
-- the one PC preparation, exactly like a PC party deposit.
---@param service HgssMonService
---@param partyRevision integer
---@param boxRevision integer
---@param removeSlot integer
---@param extraBoxUpdates table[]?
---@return table<string, unknown>?
local function partyRemovalPreparation(service, partyRevision, boxRevision, removeSlot, extraBoxUpdates)
  local roster, rows = {}, {}
  for slot0 = 0, service:partyCount() - 1 do
    if slot0 ~= removeSlot then
      roster[#roster + 1] = assert(service:partyMon(slot0), "party removal reads every remaining party mon")
      rows[#rows + 1] = service:partyAprijuice(slot0)
    end
  end
  return service:preparePcChanges(
    { partyRevision = partyRevision, boxRevision = boxRevision },
    { party = roster, partyAprijuice = rows, boxUpdates = extraBoxUpdates or {} }
  )
end

-- The shared departure core once the origin mon is in hand: course
-- and observation contracts, trio selection, candidate staging
-- (including the stroll-start event), and mode publication through
-- the caller's origin preparation builder.
---@param bucket PokewalkerBucket
---@param mon table<string, unknown>
---@param originalBox integer
---@param courseId unknown
---@param opts { observation: PokewalkerStepSnapshot }?
---@param makePreparation fun(service: HgssMonService, partyRevision: integer, boxRevision: integer, extraBoxUpdates: table[]): table<string, unknown>?
---@param vacated { box: integer, slot: integer }? departure slot that becomes free before gifts are received
---@return PokewalkerOutcome
function PokewalkerSession:_departCore(bucket, mon, originalBox, courseId, opts, makePreparation, vacated)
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
  local sampledSeconds = ready.sampledAt or 0
  local encounterSeed = sampledSeconds --[[@as integer]] % 86400
  local selectOk, trio = pcall(PokewalkerEncounter.choose, course, mon, self._monService:catalog(), encounterSeed)
  if not selectOk or type(trio) ~= "table" then
    return self:_failure("not_ready")
  end
  local trustedDayStart, trustedDaySteps = PokewalkerState.trustedDay(ready)
  local candidate = copy(bucket)
  candidate.uploadedEncounters = copy(trio)
  PokewalkerState.recordEvent(candidate, { kind = "stroll_start", courseId = courseIndex })
  candidate.active = {
    mon = copy(mon),
    originalBox = originalBox,
    courseId = courseIndex,
    steps = 0,
    checkpoint = { streamId = ready.streamId, total = ready.total },
    historyGap = false,
    watts = 0,
    dayStart = trustedDayStart ~= nil and trustedDayStart or false,
    dailySteps = trustedDaySteps ~= nil and math.min(PokewalkerState.DAILY_STEPS_CAP, trustedDaySteps) or 0,
    encounters = trio,
    encounterSeed = encounterSeed,
    nextActivityId = 1,
    items = {},
    catches = {},
  }
  -- A new walk restarts the device's hourly and companionship
  -- clocks (WalkStartCommit), seeded from the departure sample.
  candidate.hourStart = math.floor(sampledSeconds / 3600) * 3600
  candidate.hourSteps = 0
  candidate.hourStreamId = ready.streamId
  candidate.hourStreamTotal = ready.total
  candidate.companionSince = sampledSeconds
  local retained = bucket.retained
  local collectedItems = {}
  local collectedCatches = {}
  if retained ~= nil then
    -- StartStroll_Enter collects the previous stroll's returned gifts
    -- into the console owners before a new companion is uploaded, so
    -- retained and active carry never coexist.
    candidate.retained = nil
    candidate.lifetimeWatts = math.min(PokewalkerState.LIFETIME_WATTS_CAP, candidate.lifetimeWatts + retained.watts)
    collectedItems = copy(retained.items)
    collectedCatches = copy(retained.catches)
  end
  if bucket.eventItem ~= nil then
    collectedItems[#collectedItems + 1] = bucket.eventItem
  end
  if bucket.eventCatch ~= nil then
    collectedCatches[#collectedCatches + 1] = copy(bucket.eventCatch)
  end
  candidate.eventItem = nil
  candidate.eventCatch = nil
  local validated = PokewalkerState.validateBucket(candidate)

  ---@param service HgssMonService
  ---@param bagOwner HgssBagService?
  ---@param dexOwner PokedexKnowledge?
  ---@param isLive boolean
  ---@param preparations table[]
  ---@param extraBoxUpdates table[]
  ---@return string? failureReason
  local function collectRetained(service, bagOwner, dexOwner, isLive, preparations, extraBoxUpdates)
    if #collectedItems == 0 and #collectedCatches == 0 then
      return nil
    end
    if #collectedItems > 0 and bagOwner == nil then
      return "not_ready"
    end
    if #collectedCatches > 0 and dexOwner == nil then
      return "not_ready"
    end
    local builtCatches = {}
    if #collectedCatches > 0 then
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
        return "not_ready"
      end
      local dateOk, date = pcall(dateProvider)
      if not dateOk or type(date) ~= "table" then
        return "not_ready"
      end
      for index, catchRecord in ipairs(collectedCatches) do
        local buildOk, built =
          pcall(PokewalkerEncounter.buildCaught, catchRecord, construction, catchRecord.receiptSeed, date)
        if not buildOk then
          return "not_ready"
        end
        local validateOk, validatedMon = pcall(function()
          return service:validateStoredMon(built)
        end)
        if not validateOk then
          return "not_ready"
        end
        builtCatches[index] = validatedMon
      end
      local boxCount = service:boxCount()
      local freeSlots = {}
      for box = 0, boxCount - 1 do
        for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
          local occupied = service:boxMon(box, slot)
          if occupied == nil or (vacated ~= nil and vacated.box == box and vacated.slot == slot) then
            freeSlots[#freeSlots + 1] = { box = box, slot = slot }
          end
        end
      end
      if #freeSlots < #builtCatches then
        return "storage_full"
      end
      for index, built in ipairs(builtCatches) do
        local destination = freeSlots[index]
        extraBoxUpdates[#extraBoxUpdates + 1] = { box = destination.box, slot = destination.slot, mon = built }
      end
    end
    if #collectedItems > 0 then
      local bag = assert(bagOwner, "a collected item requires its bag owner")
      local deltas = {}
      for _, itemKey in ipairs(collectedItems) do
        deltas[#deltas + 1] = { op = "add", item = itemKey, quantity = 1 }
      end
      local bagOk, bagPreparation, reason = pcall(function()
        return bag:prepareInventoryChanges(isLive and self._bagRevision or bag:revision(), deltas)
      end)
      if not bagOk then
        return "not_ready"
      end
      if bagPreparation == nil then
        return reason == "bag_full" and "bag_full" or "stale"
      end
      preparations[#preparations + 1] = bagPreparation
    end
    if #builtCatches > 0 then
      local dex = assert(dexOwner, "a collected catch requires its dex owner")
      local dexOk, dexPreparation = pcall(function()
        local observations = {}
        for _, built in ipairs(builtCatches) do
          observations[#observations + 1] = { kind = "caught", specimen = dex:describe(built) }
        end
        return dex:prepareChanges({ observations = observations })
      end)
      if not dexOk or dexPreparation == nil then
        return "not_ready"
      end
      preparations[#preparations + 1] = dexPreparation
    end
    return nil
  end

  if self._mode == "live" then
    local preparations = {}
    local extraBoxUpdates = {}
    local failure =
      collectRetained(self._monService, self._bagService, self._dexKnowledge, true, preparations, extraBoxUpdates)
    if failure ~= nil then
      return self:_failure(failure)
    end
    local preparation = makePreparation(self._monService, self._partyRevision, self._boxRevision, extraBoxUpdates)
    if preparation == nil then
      return self:_failure("stale")
    end
    table.insert(preparations, 1, preparation)
    self:_commitLive(preparations, validated)
    return { ok = true, view = self:_makeView() }
  end

  local candidateService = self:_freshOfflineService()
  local candidateBag = nil
  if #collectedItems > 0 then
    candidateBag = self:_freshOfflineBagService()
    if candidateBag == nil then
      return self:_failure("not_ready")
    end
  end
  local candidateDex = nil
  if #collectedCatches > 0 then
    local dexOk, dexOrNil = pcall(function()
      return self:_freshOfflineDexKnowledge()
    end)
    candidateDex = dexOk and dexOrNil or nil
    if candidateDex == nil then
      return self:_failure("not_ready")
    end
  end
  local preparations = {}
  local extraBoxUpdates = {}
  local failure = collectRetained(candidateService, candidateBag, candidateDex, false, preparations, extraBoxUpdates)
  if failure ~= nil then
    return self:_failure(failure)
  end
  local preparation =
    makePreparation(candidateService, candidateService:partyRevision(), candidateService:boxRevision(), extraBoxUpdates)
  if preparation == nil then
    return self:_failure("stale")
  end
  table.insert(preparations, 1, preparation)
  for _, staged in ipairs(preparations) do
    assert(staged.isCurrent(), "offline departure staging must be current")
  end
  for _, staged in ipairs(preparations) do
    staged:publish()
  end
  local failed = self:_commitOffline(candidateService, validated, candidateBag, candidateDex)
  if failed ~= nil then
    return failed
  end
  return { ok = true, view = self:_makeView() }
end

---@param box unknown
---@param slot unknown
---@param courseId unknown
---@param expectedRevision integer
---@param opts { observation: PokewalkerStepSnapshot }?
---@return PokewalkerOutcome
function PokewalkerSession:depart(box, slot, courseId, expectedRevision, opts)
  local failure, bucket = self:_departGate(expectedRevision)
  if failure ~= nil then
    return failure
  end
  bucket = assert(bucket, "departure gate supplies a bucket when it passes")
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
  return self:_departCore(
    bucket,
    mon,
    boxIndex,
    courseId,
    opts,
    function(service, partyRevision, boxRevision, extraBoxUpdates)
      local updates = {}
      local replaced = false
      for _, update in ipairs(extraBoxUpdates or {}) do
        if update.box == boxIndex and update.slot == slotIndex then
          replaced = true
        end
      end
      if not replaced then
        updates[#updates + 1] = { box = boxIndex, slot = slotIndex, mon = false }
      end
      for _, update in ipairs(extraBoxUpdates or {}) do
        updates[#updates + 1] = update
      end
      return service:preparePcChanges(
        { partyRevision = partyRevision, boxRevision = boxRevision },
        { boxUpdates = updates }
      )
    end,
    { box = boxIndex, slot = slotIndex }
  )
end

-- Departs a party mon: the retail selector's party page (page 18).
-- The mon leaves the party roster entirely and returns through the
-- PC boxes on recall; the last party mon cannot depart (the party
-- is never empty).
---@param slot unknown
---@param courseId unknown
---@param expectedRevision integer
---@param opts { observation: PokewalkerStepSnapshot }?
---@return PokewalkerOutcome
function PokewalkerSession:departParty(slot, courseId, expectedRevision, opts)
  local failure, bucket = self:_departGate(expectedRevision)
  if failure ~= nil then
    return failure
  end
  bucket = assert(bucket, "departure gate supplies a bucket when it passes")
  if not isNonnegativeInteger(slot) then
    return self:_failure("invalid_selection")
  end
  local slotIndex = slot --[[@as integer]]
  if self._monService:partyCount() < 2 then
    return self:_failure("invalid_selection")
  end
  local ok, mon = pcall(function()
    return self._monService:partyMon(slotIndex)
  end)
  if not ok or type(mon) ~= "table" then
    return self:_failure("invalid_selection")
  end
  if mon.isEgg == true then
    return self:_failure("invalid_selection")
  end
  return self:_departCore(
    bucket,
    mon,
    PokewalkerState.PARTY_PAGE,
    courseId,
    opts,
    function(service, partyRevision, boxRevision, extraBoxUpdates)
      return partyRemovalPreparation(service, partyRevision, boxRevision, slotIndex, extraBoxUpdates)
    end
  )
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
  -- A receive-only receipt with no companion away collects the gifts
  -- left on the device by an earlier send-mon-back (retail stroll
  -- state 1: mon home, gifts still on the device).
  local retainedOnly = not isRecall
    and bucket.active == nil
    and (bucket.retained ~= nil or bucket.eventItem ~= nil or bucket.eventCatch ~= nil)
  if bucket.active == nil and not retainedOnly then
    return self:_failure("no_active")
  end
  if bucket.active ~= nil and (bucket.active.activity ~= nil or bucket.active.pendingReward ~= nil) then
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

  local candidate
  local active = nil
  local transferredWatts = 0
  local carriedItems = {}
  local carriedCatches = {}
  local strollSteps = 0
  if retainedOnly then
    candidate = copy(bucket)
    local retained = bucket.retained
    transferredWatts = retained ~= nil and retained.watts or 0
    carriedItems = retained ~= nil and copy(retained.items) or {}
    carriedCatches = retained ~= nil and copy(retained.catches) or {}
  else
    candidate = PokewalkerState.reconcile(bucket, published)
    active = assert(candidate.active, "receipt reads the away stroll from its candidate")
    transferredWatts = active.watts
    carriedItems = copy(active.items)
    carriedCatches = copy(active.catches)
    strollSteps = active.steps
    if bucket.retained ~= nil then
      transferredWatts = math.min(PokewalkerState.WATT_CAP, transferredWatts + bucket.retained.watts)
      for _, itemKey in ipairs(bucket.retained.items) do
        carriedItems[#carriedItems + 1] = itemKey
      end
      for _, catchRecord in ipairs(bucket.retained.catches) do
        carriedCatches[#carriedCatches + 1] = copy(catchRecord)
      end
    end
  end
  if bucket.eventItem ~= nil then
    carriedItems[#carriedItems + 1] = bucket.eventItem
  end
  if bucket.eventCatch ~= nil then
    carriedCatches[#carriedCatches + 1] = copy(bucket.eventCatch)
  end

  -- Resolve the owning services first: live borrowed owners, or private
  -- staged copies whose publication discards cleanly on any refusal.
  local service = self._monService
  local candidateService = nil --[[@as HgssMonService?]]
  local candidateBag = nil --[[@as HgssBagService?]]
  local candidateDex = nil --[[@as PokedexKnowledge?]]
  local bagOwner = self._bagService --[[@as HgssBagService?]]
  local dexOwner = self._dexKnowledge --[[@as PokedexKnowledge?]]
  -- A recall also registers the returning companion as caught (retail
  -- PokewalkerApp_ReturnStrollMon), so both retained catches and recalls
  -- need the Dex owner; the companion sent away is never an egg.
  local requiresDex = #carriedCatches > 0 or isRecall
  if self._mode == "offline" then
    candidateService = self:_freshOfflineService()
    service = candidateService
    if #carriedItems > 0 then
      candidateBag = self:_freshOfflineBagService()
      bagOwner = candidateBag
    end
    if requiresDex then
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
  if requiresDex and dexOwner == nil then
    return self:_failure("not_ready")
  end

  -- The full ordered free-slot list: a recall returns the companion
  -- through its original (walker) box, while receive-only gift
  -- catches scan from box 0 (retail ReceiveMons useWalkerBox);
  -- nothing is allocated until every destination is known to fit.
  local boxCount = service:boxCount()
  local scanStartBox = isRecall and assert(active, "recall scans from the companion's walker box").originalBox or 0
  local freeSlots = {}
  for offset = 0, boxCount - 1 do
    local box = (scanStartBox + offset) % boxCount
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
    local recallActive = assert(active, "recall settles the away companion")
    settled, levelBefore, levelAfter =
      PokewalkerState.settleMon(recallActive.mon, recallActive.steps, service:catalog())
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

  -- Cumulative Watts saturate at the retail cap (Pokewalker_SetSteps-
  -- AddWatts), never overflow past bucket validation.
  candidate.lifetimeWatts = math.min(PokewalkerState.LIFETIME_WATTS_CAP, candidate.lifetimeWatts + transferredWatts)
  if isRecall then
    local away = assert(active, "recall records the stroll end of the away companion")
    PokewalkerState.recordEvent(candidate, {
      kind = "stroll_end",
      courseId = away.courseId,
      steps = strollSteps,
      species = away.mon.species,
      form = away.mon.form,
      gender = type(away.mon.gender) == "string" and away.mon.gender or nil,
    })
  end
  -- Gifts merged from the retained carry are collected by this
  -- receipt in every mode; leaving them behind would credit the same
  -- items, catches, and Watts again on the next receipt.
  if isRecall or bucket.retained ~= nil then
    candidate.retained = nil
  end
  candidate.eventItem = nil
  candidate.eventCatch = nil
  -- Retail evaluates the next course unlock only on the
  -- return-from-stroll link; a receive-only receipt banks its Watts
  -- and leaves any earned unlock to the recall (including a
  -- previously deferred evaluation, which stays pending untouched).
  local unlockedCourse = nil
  if isRecall then
    if self._coursesReady then
      unlockedCourse = PokewalkerState.nextUnlock(candidate, self._courses, self:_hasNationalDex())
      -- The evaluation happens now, so any deferred evaluation from
      -- an earlier catalog-missing receipt is discharged by it.
      candidate.unlockEvaluationPending = nil
      candidate.pendingUnlockNationalDex = nil
    else
      -- Missing semantic metadata is not an authoritative empty catalog:
      -- the earned unlock stays deferred until the catalog is ready
      -- instead of being silently dropped with this receipt.
      candidate.unlockEvaluationPending = true
      candidate.pendingUnlockNationalDex = self:_hasNationalDex()
    end
  end
  if isRecall then
    candidate.active = nil
  elseif active ~= nil then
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
    local registered = {}
    for _, mon in ipairs(builtCatches) do
      registered[#registered + 1] = mon
    end
    if isRecall and returnedMon ~= nil and returnedMon.isEgg ~= true then
      registered[#registered + 1] = returnedMon
    end
    if #registered == 0 then
      return nil, nil
    end
    local dex = assert(dexOwner, "receipt catch registration requires the Dex owner")
    local prepOk, preparation = pcall(function()
      local observations = {}
      for _, mon in ipairs(registered) do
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

  -- One preparation batch for both publication contexts: the owners
  -- above already resolved to the live borrowed services (tracked
  -- revisions) or the private staged copies (their own revisions),
  -- so only the expected revisions and the final publication step
  -- differ. Every refusal above leaves all owners untouched.
  local isLive = self._mode == "live"
  local bagPreparation = nil
  if #carriedItems > 0 then
    local bag = assert(bagOwner, "receipt item transfer requires the Bag owner")
    local bagOk, preparation, reason = pcall(function()
      return bag:prepareInventoryChanges(isLive and self._bagRevision or bag:revision(), deltas)
    end)
    if not bagOk then
      return self:_failure("not_ready")
    end
    bagPreparation = preparation
    if bagPreparation == nil then
      return self:_failure(reason == "bag_full" and "bag_full" or "stale")
    end
  end
  local dexPrep, dexReason = dexPreparation()
  if dexReason ~= nil then
    return self:_failure(dexReason)
  end
  local partyRevision = isLive and self._partyRevision or service:partyRevision()
  local boxRevision = isLive and self._boxRevision or service:boxRevision()
  local pcOk, pcPreparation = pcall(function()
    return service:preparePcChanges(
      { partyRevision = partyRevision, boxRevision = boxRevision },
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
  if isLive then
    self:_commitLive(preparations, validated)
    return { ok = true, view = self:_makeView(), result = result }
  end
  local stagedService = assert(candidateService, "offline receipt staging requires the candidate service")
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

-- Publishes a validated bucket whose only owner change is one staged
-- PC preparation built by the caller-supplied builder: live through
-- the borrowed owners, offline through a fresh staged service and
-- one whole-record write. Returns the failure outcome, or nil.
---@param validated PokewalkerBucket
---@param makePreparation fun(service: HgssMonService, partyRevision: integer, boxRevision: integer): table<string, unknown>?
---@param dexMon table<string, unknown>? returned companion that must register as caught
---@return PokewalkerOutcome? failure outcome, or nil on adoption
function PokewalkerSession:_publishWithPcPreparation(validated, makePreparation, dexMon)
  local function prepareDex(dex)
    local ok, preparation = pcall(function()
      return dex:prepareChanges({
        observations = { { kind = "caught", specimen = dex:describe(dexMon) } },
      })
    end)
    if not ok then
      return nil
    end
    return preparation
  end
  if self._mode == "live" then
    local preparation = makePreparation(self._monService, self._partyRevision, self._boxRevision)
    if preparation == nil then
      return self:_failure("stale")
    end
    local preparations = { preparation }
    if dexMon ~= nil then
      if self._dexKnowledge == nil then
        return self:_failure("not_ready")
      end
      local dexPreparation = prepareDex(self._dexKnowledge)
      if dexPreparation == nil then
        return self:_failure("not_ready")
      end
      preparations[#preparations + 1] = dexPreparation
    end
    self:_commitLive(preparations, validated)
    return nil
  end
  local candidateService = self:_freshOfflineService()
  local candidateDex = nil
  if dexMon ~= nil then
    local dexOk, dexOrNil = pcall(function()
      return self:_freshOfflineDexKnowledge()
    end)
    candidateDex = dexOk and dexOrNil or nil
    if candidateDex == nil then
      return self:_failure("not_ready")
    end
  end
  local preparation =
    makePreparation(candidateService, candidateService:partyRevision(), candidateService:boxRevision())
  if preparation == nil then
    return self:_failure("stale")
  end
  assert(preparation.isCurrent(), "offline companion staging must be current")
  local preparations = { preparation }
  if candidateDex ~= nil then
    local dexPreparation = prepareDex(candidateDex)
    if dexPreparation == nil then
      return self:_failure("not_ready")
    end
    preparations[#preparations + 1] = dexPreparation
  end
  for _, stagedPreparation in ipairs(preparations) do
    assert(stagedPreparation.isCurrent(), "offline companion staging must be current")
  end
  for _, stagedPreparation in ipairs(preparations) do
    stagedPreparation.publish()
  end
  return self:_commitOffline(candidateService, validated, nil, candidateDex)
end

-- Finds the first empty PC slot scanning forward from a stroll
-- origin box (the party page wraps to box 0), or nil when full.
---@param service HgssMonService
---@param originalBox integer
---@return integer? box
---@return integer? slot
local function firstEmptySlotFrom(service, originalBox)
  local boxCount = service:boxCount()
  local seed = originalBox % boxCount
  for offset = 0, boxCount - 1 do
    local box = (seed + offset) % boxCount
    for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
      if service:boxMon(box, slot) == nil then
        return box, slot
      end
    end
  end
  return nil, nil
end

-- Sends the companion home without its gifts (retail
-- POKEWALKER_LINK_SEND_MON_BACK): the mon is settled exactly like a
-- recall and stored, but its items, catches, and balance stay on
-- the device as retained gifts, no course unlock is evaluated, and
-- lifetime Watts are not credited until a later receipt collects
-- them. The stroll-end event is still recorded.
---@param expectedRevision integer
---@param opts { allowLastGood: boolean?, observation: PokewalkerStepSnapshot? }?
---@return PokewalkerOutcome
function PokewalkerSession:sendMonBack(expectedRevision, opts)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  local away = bucket.active
  if away == nil then
    return self:_failure("no_active")
  end
  if away.activity ~= nil or away.pendingReward ~= nil then
    return self:_failure("activity_busy")
  end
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

  local service = self._mode == "live" and self._monService or self:_freshOfflineService()
  local candidate = PokewalkerState.reconcile(bucket, published)
  local active = assert(candidate.active, "send-back reads the away stroll from its candidate")
  -- Gifts retained from an earlier send-back are still on the device;
  -- this stroll's carry joins them instead of overwriting them. A
  -- combined carry past the device slots refuses the send-back (the
  -- player collects the gifts first), so nothing is silently lost.
  local mergedItems = candidate.retained ~= nil and copy(candidate.retained.items) or {}
  local mergedCatches = candidate.retained ~= nil and copy(candidate.retained.catches) or {}
  for _, itemKey in ipairs(active.items) do
    mergedItems[#mergedItems + 1] = itemKey
  end
  for _, catchRecord in ipairs(active.catches) do
    mergedCatches[#mergedCatches + 1] = copy(catchRecord)
  end
  if #mergedItems > PokewalkerState.MAX_CARRY or #mergedCatches > PokewalkerState.MAX_CARRY then
    return self:_failure("storage_full")
  end
  local mergedWatts =
    math.min(PokewalkerState.WATT_CAP, (candidate.retained ~= nil and candidate.retained.watts or 0) + active.watts)
  local box, slot = firstEmptySlotFrom(service, active.originalBox)
  if box == nil then
    return self:_failure("storage_full")
  end
  -- Retail zeroes the stroll steps for a send-mon-back return
  -- (Link_EndSendBackMenu), so the companion gains no stroll
  -- experience or friendship settlement.
  local settled, levelBefore, levelAfter = PokewalkerState.settleMon(active.mon, 0, service:catalog())
  local returnedMon = service:validateStoredMon(settled)
  if #mergedItems > 0 or #mergedCatches > 0 or mergedWatts > 0 then
    candidate.retained = { items = mergedItems, catches = mergedCatches, watts = mergedWatts }
  else
    candidate.retained = nil
  end
  PokewalkerState.recordEvent(candidate, {
    kind = "stroll_end",
    courseId = active.courseId,
    steps = active.steps,
    species = active.mon.species,
    form = active.mon.form,
    gender = type(active.mon.gender) == "string" and active.mon.gender or nil,
  })
  local resultSteps = active.steps
  local resultWatts = active.watts
  candidate.active = nil
  local validated = PokewalkerState.validateBucket(candidate)
  local failed = self:_publishWithPcPreparation(validated, function(pcService, partyRevision, boxRevision)
    return pcService:preparePcChanges(
      { partyRevision = partyRevision, boxRevision = boxRevision },
      { boxUpdates = { { box = box, slot = slot, mon = returnedMon } } }
    )
  end, returnedMon)
  if failed ~= nil then
    return failed
  end
  return {
    ok = true,
    view = self:_makeView(),
    result = {
      returnedMon = copy(returnedMon),
      destination = { box = box, slot = slot },
      steps = resultSteps,
      watts = resultWatts,
      levelBefore = levelBefore,
      levelAfter = levelAfter,
    },
  }
end

-- Erases the walker's records (retail POKEWALKER_APP_MODE_ERASE_RECORDS):
-- the away companion, if any, comes home exactly as stored (no stroll
-- settlement: the device records, steps, and balance are wiped), the
-- lifetime counters and event log reset, retained gifts are lost with
-- the device erase, and unlocked courses are preserved.
---@param expectedRevision integer
---@return PokewalkerOutcome
function PokewalkerSession:eraseRecords(expectedRevision)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  local away = bucket.active
  if away ~= nil and (away.activity ~= nil or away.pendingReward ~= nil) then
    return self:_failure("activity_busy")
  end
  local returnedMon = nil
  local destination = nil
  local destinationBox, destinationSlot = nil, nil
  if away ~= nil then
    local service = self._mode == "live" and self._monService or self:_freshOfflineService()
    destinationBox, destinationSlot = firstEmptySlotFrom(service, away.originalBox)
    if destinationBox == nil then
      return self:_failure("storage_full")
    end
    local validateOk, validatedMon = pcall(function()
      return service:validateStoredMon(copy(away.mon))
    end)
    if not validateOk then
      return self:_failure("not_ready")
    end
    returnedMon = validatedMon
    destination = { box = destinationBox, slot = destinationSlot }
  end
  local candidate = copy(bucket)
  candidate.lifetimeSteps = 0
  candidate.lifetimeWatts = 0
  candidate.active = nil
  candidate.retained = nil
  candidate.eventItem = nil
  candidate.eventCatch = nil
  candidate.eventLog = {}
  candidate.hourStart = 0
  candidate.hourSteps = 0
  candidate.hourStreamId = false
  candidate.hourStreamTotal = 0
  candidate.lastSocialAt = 0
  candidate.companionSince = 0
  candidate.unlockEvaluationPending = nil
  candidate.pendingUnlockNationalDex = nil
  local validated = PokewalkerState.validateBucket(candidate)
  if returnedMon ~= nil then
    local failed = self:_publishWithPcPreparation(validated, function(pcService, partyRevision, boxRevision)
      return pcService:preparePcChanges(
        { partyRevision = partyRevision, boxRevision = boxRevision },
        { boxUpdates = { { box = destinationBox, slot = destinationSlot, mon = returnedMon } } }
      )
    end)
    if failed ~= nil then
      return failed
    end
  else
    local failed = self:_commitBucketOnly(validated)
    if failed ~= nil then
      return failed
    end
  end
  return {
    ok = true,
    view = self:_makeView(),
    result = { returnedMon = returnedMon ~= nil and copy(returnedMon) or nil, destination = destination },
  }
end

---@class PokewalkerSocialOffer
---@field kind string? the offered event kind, nil when the consumed check offers nothing

-- The uploaded course of the most recent recorded event: the
-- persistent course a generated companion walks, recovered from the
-- diary even after older entries such as stroll_start have cycled out.
---@param bucket PokewalkerBucket
---@return integer?
local function lastStrollCourse(bucket)
  for index = #bucket.eventLog, 1, -1 do
    local entry = bucket.eventLog[index]
    if type(entry.courseId) == "number" then
      return entry.courseId
    end
  end
  return nil
end

-- The firmware's social eligibility chain (SocialOfferCheck): with
-- no companion, 300 hourly steps offer a generated mon; otherwise
-- one hour must pass since the last accepted event, then item,
-- Watts tiers, and boredom test in order.
---@param bucket PokewalkerBucket
---@param now integer sampled-at second
---@return string? eligible event kind
function PokewalkerSession:_socialEligible(bucket, now)
  local active = bucket.active
  if active == nil then
    local courseId = lastStrollCourse(bucket)
    if
      bucket.hourSteps >= 300
      and courseId ~= nil
      and type(self._courses[courseId]) == "table"
      and self:_receiptConstructionContext() ~= nil
    then
      return "new_pokemon"
    end
    return nil
  end
  if active.activity ~= nil or active.pendingReward ~= nil then
    return nil
  end
  if socialElapsedSeconds(bucket, now) < 3600 then
    return nil
  end
  local friendship = active.mon.friendship
  assert(type(friendship) == "number", "social eligibility reads the companion friendship")
  if #active.items < PokewalkerState.MAX_CARRY and friendship >= 90 and bucket.hourSteps >= 500 then
    local course = self._courses[active.courseId]
    if type(course) == "table" and type(course.items) == "table" then
      return "item"
    end
  end
  if friendship >= 80 and bucket.hourSteps >= 250 then
    return "watts_50"
  end
  if bucket.hourSteps >= 200 then
    return "watts_20"
  end
  if bucket.hourSteps >= 100 then
    return "watts_10"
  end
  if pokemonMinutes(bucket, now) >= 60 and bucket.hourSteps <= 50 then
    return "bored"
  end
  return nil
end

-- Consumes one home-wake offer check. Returns nil while no complete
-- sample can decide it (the caller retries on a later wake tick);
-- once decided, an empty kind field means the check offered
-- nothing this wake.
---@return PokewalkerSocialOffer?
function PokewalkerSession:socialOffer()
  if self._socialOfferKind ~= nil then
    return { kind = self._socialOfferKind }
  end
  local published = self:_publishedSnapshot()
  local sample = PokewalkerState.usableSnapshot(published)
  if sample == nil or sample.complete ~= true or sample.sampledAt == nil then
    return nil
  end
  local candidate = PokewalkerState.reconcile(self._state:capture(), published)
  if mixU32(sample.sampledAt, candidate.lifetimeSteps) % 100 >= 40 then
    return { kind = nil }
  end
  local kind = self:_socialEligible(candidate, sample.sampledAt)
  if kind ~= nil then
    self._socialOfferKind = kind
  end
  return { kind = kind }
end

-- Accepts one offered social event: eligibility is re-derived
-- against the reconciled candidate, the reward credits exactly
-- once, the one-hour interval restarts, and the diary records it.
---@param kind string "item"|"watts_50"|"watts_20"|"watts_10"|"bored"|"new_pokemon"
---@param expectedRevision integer
---@return PokewalkerOutcome success carries the credited reward in `result`
function PokewalkerSession:acceptSocialOffer(kind, expectedRevision)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local published = self:_publishedSnapshot()
  local sample = PokewalkerState.usableSnapshot(published)
  if sample == nil or sample.complete ~= true or sample.sampledAt == nil then
    return self:_failure("source_unavailable")
  end
  local now = assert(sample.sampledAt, "an accepted social offer reads its sample instant")
  if self._socialOfferKind ~= kind then
    return self:_failure("invalid_action")
  end
  local candidate = PokewalkerState.reconcile(self._state:capture(), published)
  if kind == "new_pokemon" then
    if candidate.active ~= nil then
      return self:_failure("invalid_action")
    end
  elseif candidate.active == nil or candidate.active.activity ~= nil or candidate.active.pendingReward ~= nil then
    return self:_failure("invalid_action")
  end
  local result = { kind = kind }
  if kind == "watts_50" or kind == "watts_20" or kind == "watts_10" or kind == "bored" then
    result.messageVariant = mixU32(now, SOCIAL_VARIANT_SEED) % 3
  end
  if kind == "new_pokemon" then
    local courseId = assert(lastStrollCourse(candidate), "generation reads the uploaded course")
    local course = self._courses[courseId]
    local construction = self:_receiptConstructionContext()
    local dateProvider = self:_receiptDateProvider()
    if
      type(course) ~= "table"
      or construction == nil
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
    local uploaded = candidate.uploadedEncounters
    if type(uploaded) ~= "table" or #uploaded ~= 3 then
      return self:_failure("not_ready")
    end
    local encounter = copy(uploaded[3])
    local seed = mixU32(now, 224466889)
    encounter.receiptSeed = seed
    local service = self._mode == "live" and self._monService or self:_freshOfflineService()
    local buildOk, built = pcall(PokewalkerEncounter.buildCaught, encounter, construction, seed, date)
    if not buildOk then
      return self:_failure("not_ready")
    end
    built.friendship = 70
    local validateOk, mon = pcall(function()
      return service:validateStoredMon(built)
    end)
    if not validateOk then
      return self:_failure("not_ready")
    end
    local encounterSeed = now % 86400
    local trio = copy(uploaded)
    local trustedDayStart, trustedDaySteps = PokewalkerState.trustedDay(sample)
    candidate.eventLog = {}
    candidate.active = {
      mon = mon,
      originalBox = 0,
      courseId = courseId,
      steps = 0,
      checkpoint = { streamId = sample.streamId, total = sample.total },
      historyGap = false,
      watts = 0,
      dayStart = trustedDayStart ~= nil and trustedDayStart or false,
      dailySteps = trustedDaySteps ~= nil and math.min(PokewalkerState.DAILY_STEPS_CAP, trustedDaySteps) or 0,
      encounters = trio,
      encounterSeed = encounterSeed,
      nextActivityId = 1,
      items = {},
      catches = {},
    }
    candidate.hourSteps = 0
    candidate.companionSince = now
    PokewalkerState.recordEvent(candidate, {
      kind = "social_new_pokemon",
      courseId = courseId,
      species = mon.species,
      form = mon.form,
    })
    result.species = mon.species
    result.form = mon.form
  elseif kind == "item" then
    local active = assert(candidate.active, "a social item needs the away companion")
    local course = self._courses[active.courseId]
    assert(type(course) == "table" and type(course.items) == "table", "a social item reads its course table")
    local rowIndex = candidate.hourSteps >= 4500 and 1 or 10 - math.floor(candidate.hourSteps / 500)
    local itemKey = course.items[rowIndex].item
    if #active.items < PokewalkerState.MAX_CARRY then
      active.items[#active.items + 1] = itemKey
    end
    PokewalkerState.recordEvent(candidate, {
      kind = "social_item",
      courseId = active.courseId,
      itemKey = itemKey,
    })
    result.itemKey = itemKey
  elseif kind == "bored" then
    local active = assert(candidate.active, "boredom needs the away companion")
    PokewalkerState.recordEvent(candidate, { kind = "social_bored", courseId = active.courseId })
  else
    local amount = ({ watts_50 = 50, watts_20 = 20, watts_10 = 10 })[kind]
    if amount == nil then
      return self:_failure("invalid_action")
    end
    local active = assert(candidate.active, "a social award needs the away companion")
    active.watts = math.min(PokewalkerState.WATT_CAP, active.watts + amount)
    PokewalkerState.recordEvent(candidate, {
      kind = "social_watts",
      courseId = active.courseId,
      watts = amount,
    })
    result.watts = amount
  end
  candidate.lastSocialAt = now
  local validated = PokewalkerState.validateBucket(candidate)
  local failed = self:_commitBucketOnly(validated)
  if failed ~= nil then
    return failed
  end
  self._socialOfferKind = nil
  return { ok = true, view = self:_makeView(), result = result }
end

-- Grants one catalog course (ids 0..26) out of band:
-- the retail triggers (Jirachi registration, foreign GTS trade,
-- Mystery Gift download) write through here once their systems
-- exist. Ordinary courses refuse; a repeated grant is a no-op.
---@param courseId unknown
---@param expectedRevision integer
---@return PokewalkerOutcome
function PokewalkerSession:grantEventCourse(courseId, expectedRevision)
  local stale = self:_staleGate(expectedRevision)
  if stale ~= nil then
    return stale
  end
  local unlockFailure = self:_evaluatePendingUnlock()
  if unlockFailure ~= nil then
    return unlockFailure
  end
  local bucket = self._state:capture()
  local granted = PokewalkerState.grantCourse(bucket, courseId --[[@as integer]])
  if granted == nil then
    return self:_failure("invalid_action")
  end
  if
    PokewalkerState.isUnlocked(bucket, courseId --[[@as integer]])
  then
    return { ok = true, view = self:_makeView() }
  end
  local validated = PokewalkerState.validateBucket(granted)
  local failed = self:_commitBucketOnly(validated)
  if failed ~= nil then
    return failed
  end
  return { ok = true, view = self:_makeView() }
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
  local cost = PokewalkerState.ACTIVITY_WATTS[kind]
  if active.watts < cost then
    return self:_failure("insufficient_watts")
  end
  local candidate = copy(bucket)
  local staged = assert(candidate.active, "paid entry stages on the away stroll")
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
  -- Event-course bonus payloads ride the descriptor only while
  -- their receipt is unmarked: once stored, the bonus stops being
  -- offered (the firmware's received-stamp semantics).
  local course = self._courses[staged.courseId]
  local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
  if bonus ~= nil then
    local function received(receipt)
      for _, owned in ipairs(candidate.bonusReceipts) do
        if owned == receipt then
          return true
        end
      end
      return false
    end
    if type(bonus.item) == "table" and not received(bonus.item.receipt) and candidate.eventItem == nil then
      descriptor.bonusItem = {
        itemKey = bonus.item.item,
        minimumSteps = bonus.item.minimumSteps,
        chance = bonus.item.chance,
        receipt = bonus.item.receipt,
      }
    end
    if type(bonus.pokemon) == "table" and not received(bonus.pokemon.receipt) and candidate.eventCatch == nil then
      descriptor.bonusEncounter = {
        encounter = copy(bonus.pokemon.encounter),
        minimumSteps = bonus.pokemon.minimumSteps,
        chance = bonus.pokemon.chance,
        receipt = bonus.pokemon.receipt,
      }
    end
  end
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
  local function addBonusReceipt(receipt)
    local receipts = {}
    for _, owned in ipairs(candidate.bonusReceipts) do
      receipts[#receipts + 1] = owned
    end
    receipts[#receipts + 1] = receipt
    table.sort(receipts)
    candidate.bonusReceipts = receipts
  end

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
    PokewalkerState.recordEvent(candidate, { kind = "radar_lost", courseId = staged.courseId })
    lossResult = { lostWatts = lost }
  elseif operationKind == "offer_bonus_item" then
    if attempt.kind ~= "dowsing" or staged.pendingReward ~= nil or candidate.eventItem ~= nil then
      return self:_failure("invalid_action")
    end
    local course = self._courses[staged.courseId]
    local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
    local bonusItem = bonus ~= nil and type(bonus.item) == "table" and bonus.item or nil
    if bonusItem == nil then
      return self:_failure("invalid_action")
    end
    for _, owned in ipairs(candidate.bonusReceipts) do
      if owned == bonusItem.receipt then
        return self:_failure("invalid_action")
      end
    end
    candidate.eventItem = bonusItem.item
    addBonusReceipt(bonusItem.receipt)
    PokewalkerState.recordEvent(candidate, {
      kind = "dowsing_bonus_item",
      courseId = staged.courseId,
      itemKey = bonusItem.item,
    })
    staged.activity = nil
  elseif operationKind == "bonus_watts" then
    if attempt.kind ~= "dowsing" or staged.pendingReward ~= nil then
      return self:_failure("invalid_action")
    end
    local amount = operation.amount
    if not isNonnegativeInteger(amount) or amount < 1 or amount > 10 then
      return self:_failure("invalid_action")
    end
    staged.watts = math.min(PokewalkerState.WATT_CAP, staged.watts + amount)
    staged.activity = nil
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
    if not isNonnegativeInteger(index) or index < 1 or index > 4 then
      return self:_failure("invalid_action")
    end
    if index == 4 then
      if candidate.eventCatch ~= nil then
        return self:_failure("invalid_action")
      end
      local course = self._courses[staged.courseId]
      local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
      local bonusPokemon = bonus ~= nil and type(bonus.pokemon) == "table" and bonus.pokemon or nil
      if bonusPokemon == nil or type(bonusPokemon.encounter) ~= "table" then
        return self:_failure("invalid_action")
      end
      for _, owned in ipairs(candidate.bonusReceipts) do
        if owned == bonusPokemon.receipt then
          return self:_failure("invalid_action")
        end
      end
      local payload = copy(bonusPokemon.encounter)
      payload.receiptSeed = mixU32(attempt.seed, 12648430 + 4)
      candidate.eventCatch = payload
      addBonusReceipt(bonusPokemon.receipt)
      PokewalkerState.recordEvent(candidate, {
        kind = "radar_caught_event",
        courseId = staged.courseId,
        species = payload.species,
        form = payload.form,
        gender = payload.gender,
      })
      staged.activity = nil
    else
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
    end
  elseif operationKind == "finish" or operationKind == "abandon" then
    if staged.pendingReward ~= nil then
      return self:_failure("invalid_action")
    end
    if operationKind == "finish" and attempt.kind == "radar" and operation.reason == "fled" then
      PokewalkerState.recordEvent(candidate, { kind = "radar_fled", courseId = staged.courseId })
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
    -- The diary logs a found reward only once it is actually stored:
    -- accepting into a free slot or replacing an occupied one writes
    -- the entry; declining writes nothing.
    if choice == "accept" then
      if #carry >= PokewalkerState.MAX_CARRY then
        return self:_failure(pending.kind == "item" and "bag_full" or "storage_full")
      end
      carry[#carry + 1] = payload
      if pending.kind == "item" then
        PokewalkerState.recordEvent(candidate, {
          kind = "dowsing_item",
          courseId = staged.courseId,
          itemKey = pending.itemKey,
        })
      else
        PokewalkerState.recordEvent(candidate, {
          kind = "radar_caught",
          courseId = staged.courseId,
          species = pending.catchDescriptor.species,
          form = pending.catchDescriptor.form,
          gender = pending.catchDescriptor.gender,
        })
      end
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
      if pending.kind == "item" then
        PokewalkerState.recordEvent(candidate, {
          kind = "dowsing_item",
          courseId = staged.courseId,
          itemKey = pending.itemKey,
        })
      else
        PokewalkerState.recordEvent(candidate, {
          kind = "radar_caught",
          courseId = staged.courseId,
          species = pending.catchDescriptor.species,
          form = pending.catchDescriptor.form,
          gender = pending.catchDescriptor.gender,
        })
      end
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
        self:_commitLive({}, validated)
        self._sessionActivityId = nil
      end
    end
  end
end

return PokewalkerSession
