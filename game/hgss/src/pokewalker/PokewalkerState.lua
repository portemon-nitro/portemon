-- Typed owner of the per-save walker bucket: the away companion's complete
-- mon record, its stream checkpoint, lifetime counters, unlocked courses,
-- and the stroll economy (spendable balance, trusted day, selected
-- encounter trio, paid activity, pending reward, and retained carry).
-- The bucket is an additive field of the normal game-save record; an
-- absent bucket in a pre-feature save is the empty stroll, while a present
-- malformed bucket fails instead of erasing the companion. There is
-- exactly one bucket version: the feature has never shipped a bucket,
-- so no migration or legacy shape exists. Pure domain module: no device access,
-- no save-store writes, no rendering.

local Errors = require("libs.errors.src.Errors")
local Experience = require("libs.mons.src.gen4.Experience")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local Friendship = require("libs.mons.src.gen4.Friendship")
local MonStats = require("libs.mons.src.gen4.MonStats")
local StorageConfig = require("libs.mons.src.gen4.StorageConfig")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")
local U32 = require("libs.codec.src.U32")

---@class PokewalkerCheckpoint
---@field streamId string
---@field total integer

---@class PokewalkerEncounterRecord
---@field species string
---@field level integer
---@field form integer
---@field gender string "male"|"female"|"genderless"
---@field heldItem string|false
---@field moves (string|false)[] dense four slots, false for empty
---@field minimumSteps integer
---@field chance integer
---@field fixedFacing boolean

---@class PokewalkerCatchRecord
---@field species string
---@field level integer
---@field form integer
---@field gender string "male"|"female"|"genderless"
---@field heldItem string|false
---@field moves (string|false)[] dense four slots, false for empty
---@field minimumSteps integer
---@field chance integer
---@field fixedFacing boolean
---@field receiptSeed integer u32 seed of the retained catch

---@class PokewalkerActivityRecord
---@field id integer positive attempt identity, unique within the stroll
---@field kind string "dowsing"|"radar"
---@field seed integer u32 attempt seed
---@field lossApplied boolean whether the one capped Watts loss was taken
---@field dailySteps integer trusted day count fixed at entry

---@class PokewalkerPendingReward
---@field activityId integer the paid attempt that produced the reward
---@field kind string "item"|"catch"
---@field index integer course-table index that was offered
---@field itemKey string? offered semantic item key (item rewards)
---@field catchDescriptor PokewalkerEncounterRecord? offered encounter copy (catch rewards)
---@field receiptSeed integer? stable receipt seed (catch rewards)
---@field bonusReceipt integer? event-course receipt id this reward grants when stored (index 11 items, index 4 catches)

---@class PokewalkerActiveStroll
---@field mon table<string, unknown>
---@field originalBox integer
---@field courseId integer
---@field steps integer
---@field checkpoint PokewalkerCheckpoint
---@field historyGap boolean
---@field watts integer stored spendable balance, capped at the retail Watt cap
---@field dayStart integer|false UTC day start of the trusted daily count, or false when unknown
---@field dailySteps integer trusted daily step count
---@field encounters PokewalkerEncounterRecord[] dense selected trio, chosen at departure
---@field encounterSeed integer u32 seed the trio was (or will be) selected from
---@field nextActivityId integer next paid attempt identity to assign
---@field items string[] dense retained item keys, at most three
---@field catches PokewalkerCatchRecord[] dense retained catches, at most three
---@field activity PokewalkerActivityRecord? the one unfinished paid attempt
---@field pendingReward PokewalkerPendingReward? the one durable unacknowledged reward

---@class PokewalkerRetainedGifts
---@field items string[] dense retained item keys, at most three
---@field catches PokewalkerCatchRecord[] dense retained catches, at most three
---@field watts integer retained spendable balance

---@class PokewalkerEventEntry
---@field kind string one of PokewalkerState.EVENT_KINDS
---@field courseId integer? course the event happened on
---@field steps integer? stroll steps for stroll-end entries
---@field watts integer? awarded Watts for social Watts entries
---@field itemKey string? offered item key (dowsing finds)
---@field species string? involved species key (radar and stroll-end entries)
---@field form integer? involved form
---@field gender string? involved semantic gender

---@class PokewalkerBucket
---@field version integer
---@field unlockedCourses integer[]
---@field lifetimeSteps integer
---@field lifetimeWatts integer
---@field unlockEvaluationPending boolean? a recall settled while the course catalog was unavailable; the earned unlock is evaluated once the catalog is ready
---@field pendingUnlockNationalDex boolean? National Dex scope held at that recall, retained so deferred evaluation reproduces the original entitlement; present exactly while unlockEvaluationPending is true
---@field active PokewalkerActiveStroll?
---@field eventLog PokewalkerEventEntry[] dense chronological event log, at most 24 entries (the retail record count)
---@field retained PokewalkerRetainedGifts? gifts left on the device after the companion was sent back alone
---@field eventItem string? event-course item waiting on the device
---@field eventCatch PokewalkerCatchRecord? event-course catch waiting on the device
---@field uploadedEncounters PokewalkerEncounterRecord[]? dense selected trio captured when the stroll departed
---@field hourStart integer wall-clock hour open second the hour-step count belongs to; 0 when unset
---@field hourSteps integer steps credited inside hourStart, capped at the retail hourly cap
---@field hourStreamId string|false stream the hour count accrues from; false when unset
---@field hourStreamTotal integer last stream total the hour count accrued through
---@field lastSocialAt integer sampled-at second of the last accepted social offer; 0 when never
---@field companionSince integer sampled-at second the current companionship clock started; 0 when unset
---@field bonusReceipts integer[] sorted event-course receipt ids already granted

---@class PokewalkerState
---@field private _bucket PokewalkerBucket
---@field capture fun(self: PokewalkerState): PokewalkerBucket
---@field replace fun(self: PokewalkerState, candidate: PokewalkerBucket)
---@field active fun(self: PokewalkerState): PokewalkerActiveStroll?

local PokewalkerState = {}
PokewalkerState.__index = PokewalkerState

PokewalkerState.VERSION = 4
-- The retail box selector addresses the party as page 18 (one past
-- the 18 PC boxes); a stroll departing from the party records that
-- page as its origin and returns through the PC boxes from box 0.
PokewalkerState.PARTY_PAGE = StorageConfig.BOX_COUNT
PokewalkerState.MAX_EVENT_LOG = 24
PokewalkerState.EVENT_KINDS = {
  stroll_start = true,
  stroll_end = true,
  dowsing_item = true,
  radar_caught = true,
  radar_fled = true,
  radar_lost = true,
  social_item = true,
  social_watts = true,
  social_bored = true,
  social_new_pokemon = true,
  dowsing_bonus_item = true,
  radar_caught_event = true,
}
PokewalkerState.STEPS_PER_WATT = 20
PokewalkerState.WATT_CAP = 9999
PokewalkerState.MAX_CARRY = 3
-- Watt fee of each paid activity.
PokewalkerState.ACTIVITY_WATTS = { dowsing = 3, radar = 10 }
PokewalkerState.FRIENDSHIP_STEP_THRESHOLD = 5000
PokewalkerState.COURSES_WITHOUT_DEX = 8
PokewalkerState.COURSES_WITH_DEX = 20
PokewalkerState.INITIAL_COURSES = { 0, 1 }
-- Retail economy bounds: the firmware saturates its total/daily step
-- counters and its Watt balance (tmp/pw save.h), the HGSS save caps
-- cumulative Watts (pokewalker.c Pokewalker_SetStepsAddWatts), and
-- course ids address the 27-record retail catalog (0..26).
local LIFETIME_WATTS_CAP = 9999999
local STROLL_STEPS_CAP = 9999999
local DAILY_STEPS_CAP = 99999
local COURSE_ID_MAX = 26
PokewalkerState.LIFETIME_WATTS_CAP = LIFETIME_WATTS_CAP
PokewalkerState.STROLL_STEPS_CAP = STROLL_STEPS_CAP
PokewalkerState.DAILY_STEPS_CAP = DAILY_STEPS_CAP

---@param message string
---@param context Errors.Context?
local function fail(message, context)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, context or {})
end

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

---@param value unknown
---@return boolean
local function isU32(value)
  return isNonnegativeInteger(value) and value <= U32.MAX
end

---@param value unknown
---@return boolean
local function isPositiveInteger(value)
  return isNonnegativeInteger(value) and value >= 1
end

---@param a integer unsigned 16-bit
---@param b integer unsigned 16-bit
---@return integer
local function xor16(a, b)
  local value = 0
  local place = 1
  for _ = 1, 16 do
    local abit = math.floor(a / place) % 2
    local bbit = math.floor(b / place) % 2
    if abit ~= bbit then
      value = value + place
    end
    place = place * 2
  end
  return value
end

---@param a integer u32
---@param b integer u32
---@return integer
local function xor32(a, b)
  local aHi = math.floor(a / U32.HALF_BASE)
  local aLo = a % U32.HALF_BASE
  local bHi = math.floor(b / U32.HALF_BASE)
  local bLo = b % U32.HALF_BASE
  return xor16(aHi, bHi) * U32.HALF_BASE + xor16(aLo, bLo)
end

-- One deterministic U32 mixing step (murmur-style finalizer over an
-- add/multiply fold), built only from the exact U32 add/mul primitives.
-- Equal inputs always yield the stored seed; distinct identities spread
-- across the u32 range. Used wherever a durable seed must be derived
-- from stable persisted identity (the session's paid-attempt and
-- receipt seeds), so the derivation has
-- exactly one implementation.
---@param seed integer u32
---@param value integer u32
---@return integer u32
local function mixU32(seed, value)
  local mixed = U32.add(U32.mul(U32.add(seed, value), 2654435761), 2246822519)
  mixed = xor32(mixed, math.floor(mixed / U32.HALF_BASE))
  mixed = U32.mul(mixed, 3266489917)
  mixed = xor32(mixed, math.floor(mixed / U32.HALF_BASE))
  return mixed
end

PokewalkerState.mixU32 = mixU32

---@param value unknown
---@return table<string, unknown>
local function copyTable(value)
  assert(type(value) == "table", "walker copy requires a table")
  local result = {}
  for key, item in pairs(value) do
    if type(item) == "table" then
      result[key] = copyTable(item)
    else
      result[key] = item
    end
  end
  return result
end

PokewalkerState.copy = copyTable

-- Strict current-schema key sets: a record carrying a field its
-- version does not define is malformed, never preserved through
-- capture for a later version to resurrect.
local BUCKET_KEYS = {
  version = true,
  unlockedCourses = true,
  lifetimeSteps = true,
  lifetimeWatts = true,
  unlockEvaluationPending = true,
  pendingUnlockNationalDex = true,
  active = true,
  eventLog = true,
  retained = true,
  eventItem = true,
  eventCatch = true,
  uploadedEncounters = true,
  hourStart = true,
  hourSteps = true,
  hourStreamId = true,
  hourStreamTotal = true,
  lastSocialAt = true,
  companionSince = true,
  bonusReceipts = true,
}
local ACTIVE_KEYS = {
  mon = true,
  originalBox = true,
  courseId = true,
  steps = true,
  checkpoint = true,
  historyGap = true,
  watts = true,
  dayStart = true,
  dailySteps = true,
  encounters = true,
  encounterSeed = true,
  nextActivityId = true,
  items = true,
  catches = true,
  activity = true,
  pendingReward = true,
}
local CHECKPOINT_KEYS = { streamId = true, total = true }
local ACTIVITY_KEYS = { id = true, kind = true, seed = true, lossApplied = true, dailySteps = true }
local PENDING_KEYS = {
  activityId = true,
  kind = true,
  index = true,
  itemKey = true,
  catchDescriptor = true,
  receiptSeed = true,
}
local ENCOUNTER_KEYS = {
  species = true,
  level = true,
  form = true,
  gender = true,
  heldItem = true,
  moves = true,
  minimumSteps = true,
  chance = true,
  fixedFacing = true,
}
local CATCH_KEYS = {
  species = true,
  level = true,
  form = true,
  gender = true,
  heldItem = true,
  moves = true,
  minimumSteps = true,
  chance = true,
  fixedFacing = true,
  receiptSeed = true,
}
local RETAINED_KEYS = { items = true, catches = true, watts = true }
local EVENT_SHAPES = {
  stroll_start = {
    required = { courseId = true },
    allowed = { kind = true, courseId = true },
  },
  stroll_end = {
    required = { courseId = true, steps = true, species = true },
    allowed = { kind = true, courseId = true, steps = true, species = true, form = true, gender = true },
  },
  dowsing_item = {
    required = { courseId = true, itemKey = true },
    allowed = { kind = true, courseId = true, itemKey = true },
  },
  radar_caught = {
    required = { courseId = true, species = true, form = true, gender = true },
    allowed = { kind = true, courseId = true, species = true, form = true, gender = true },
  },
  radar_fled = {
    required = { courseId = true },
    allowed = { kind = true, courseId = true },
  },
  radar_lost = {
    required = { courseId = true },
    allowed = { kind = true, courseId = true },
  },
  social_item = {
    required = { courseId = true, itemKey = true },
    allowed = { kind = true, courseId = true, itemKey = true },
  },
  social_watts = {
    required = { courseId = true, watts = true },
    allowed = { kind = true, courseId = true, watts = true },
  },
  social_bored = {
    required = { courseId = true },
    allowed = { kind = true, courseId = true },
  },
  social_new_pokemon = {
    required = { courseId = true, species = true, form = true },
    allowed = { kind = true, courseId = true, species = true, form = true },
  },
  dowsing_bonus_item = {
    required = { courseId = true, itemKey = true },
    allowed = { kind = true, courseId = true, itemKey = true },
  },
  radar_caught_event = {
    required = { courseId = true, species = true, form = true, gender = true },
    allowed = { kind = true, courseId = true, species = true, form = true, gender = true },
  },
}

---@param record table<string, unknown>
---@param allowed table<string, boolean>
---@param what string
local function checkKeys(record, allowed, what)
  for key in pairs(record) do
    if allowed[key] ~= true then
      fail("walker " .. what .. " carries an unknown field", { field = tostring(key) })
    end
  end
end

---@param left unknown
---@param right unknown
---@return boolean
local function deepEqual(left, right)
  if left == right then
    return true
  end
  if type(left) ~= type(right) or type(left) ~= "table" then
    return false
  end
  for key, item in pairs(left) do
    if not deepEqual(item, right[key]) then
      return false
    end
  end
  for key in pairs(right) do
    if left[key] == nil then
      return false
    end
  end
  return true
end

PokewalkerState.deepEqual = deepEqual

---@param steps integer
---@return integer watts, integer remainder
function PokewalkerState.derived(steps)
  assert(isNonnegativeInteger(steps), "walker Watts derive from a nonnegative step count")
  return math.floor(steps / PokewalkerState.STEPS_PER_WATT), steps % PokewalkerState.STEPS_PER_WATT
end

---@param value unknown
---@param what string
---@return integer count
local function denseCount(value, what)
  if type(value) ~= "table" then
    fail("walker " .. what .. " must be an array", {})
  end
  assert(type(value) == "table", "walker array validation reads the record")
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 then
      fail("walker " .. what .. " must be a dense array", {})
    end
    count = count + 1
  end
  if count ~= #value then
    fail("walker " .. what .. " must be a dense array", {})
  end
  return count
end

---@param record unknown
---@param what string
---@param isCatch boolean whether the record is a retained catch (requires its receipt seed)
local function validateEncounterRecord(record, what, isCatch)
  if type(record) ~= "table" then
    fail("walker " .. what .. " must be a record", {})
  end
  assert(type(record) == "table", "walker encounter validation reads the record")
  checkKeys(record, isCatch and CATCH_KEYS or ENCOUNTER_KEYS, what)
  if type(record.species) ~= "string" or record.species == "" then
    fail("walker " .. what .. " species must be text", {})
  end
  if not isNonnegativeInteger(record.level) or record.level < 1 or record.level > 100 then
    fail("walker " .. what .. " level must be in 1..100", {})
  end
  if not isNonnegativeInteger(record.form) then
    fail("walker " .. what .. " form must be a nonnegative integer", {})
  end
  if record.gender ~= "male" and record.gender ~= "female" and record.gender ~= "genderless" then
    fail("walker " .. what .. " gender must be a semantic gender", {})
  end
  if record.heldItem ~= false and (type(record.heldItem) ~= "string" or record.heldItem == "") then
    fail("walker " .. what .. " held item must be false or an item key", {})
  end
  if denseCount(record.moves, what .. " moves") ~= 4 then
    fail("walker " .. what .. " moves must carry four slots", {})
  end
  local moves = record.moves --[[@as table<integer, unknown>]]
  for index = 1, 4 do
    local move = moves[index]
    if move ~= false and (type(move) ~= "string" or move == "") then
      fail("walker " .. what .. " move slots must be false or move keys", {})
    end
  end
  if not isNonnegativeInteger(record.minimumSteps) then
    fail("walker " .. what .. " minimum steps must be a nonnegative integer", {})
  end
  if not isNonnegativeInteger(record.chance) or record.chance > 100 then
    fail("walker " .. what .. " chance must be in 0..100", {})
  end
  if type(record.fixedFacing) ~= "boolean" then
    fail("walker " .. what .. " fixed-facing flag must be boolean", {})
  end
  if isCatch and not isU32(record.receiptSeed) then
    fail("walker retained catch requires its u32 receipt seed", {})
  end
end

---@param bucket table<string, unknown>
local function checkBucketScalars(bucket)
  local unlocked = bucket.unlockedCourses
  if type(unlocked) ~= "table" then
    fail("walker unlocked courses must be an array", {})
  end
  local count = 0
  for key in pairs(unlocked) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 then
      fail("walker unlocked courses must be a dense array", {})
    end
    count = count + 1
  end
  if count ~= #unlocked then
    fail("walker unlocked courses must be a dense array", {})
  end
  if count == 0 then
    fail("walker unlocked courses must name at least the opening course", {})
  end
  local previous = -1
  for index = 1, #unlocked do
    local rawCourseId = unlocked[index]
    if not isNonnegativeInteger(rawCourseId) then
      fail("walker unlocked course ids must be nonnegative integers", { courseId = tostring(rawCourseId) })
    end
    local courseId = rawCourseId --[[@as integer]]
    if courseId <= previous then
      fail("walker unlocked courses must be sorted and unique", { courseId = tostring(courseId) })
    end
    if courseId > COURSE_ID_MAX then
      fail("walker unlocked course ids must address the retail course catalog", { courseId = tostring(courseId) })
    end
    previous = courseId
  end
  if not isNonnegativeInteger(bucket.lifetimeSteps) then
    fail("walker lifetime steps must be a nonnegative integer", { lifetimeSteps = tostring(bucket.lifetimeSteps) })
  end
  if bucket.lifetimeSteps > STROLL_STEPS_CAP then
    fail("walker lifetime steps exceed the retail step cap", { lifetimeSteps = tostring(bucket.lifetimeSteps) })
  end
  if not isNonnegativeInteger(bucket.lifetimeWatts) then
    fail("walker lifetime Watts must be a nonnegative integer", { lifetimeWatts = tostring(bucket.lifetimeWatts) })
  end
  if not isNonnegativeInteger(bucket.hourStart) then
    fail("walker hour start must be a nonnegative integer", { hourStart = tostring(bucket.hourStart) })
  end
  if
    not isNonnegativeInteger(bucket.hourSteps)
    or bucket.hourSteps --[[@as integer]]
      > 9999
  then
    fail("walker hour steps must not exceed the retail hourly cap", { hourSteps = tostring(bucket.hourSteps) })
  end
  if bucket.hourStreamId ~= false and (type(bucket.hourStreamId) ~= "string" or bucket.hourStreamId == "") then
    fail("walker hour stream must name its stream or be unset", { hourStreamId = tostring(bucket.hourStreamId) })
  end
  if not isU32(bucket.hourStreamTotal) then
    fail("walker hour stream total must be a u32 stream total", { hourStreamTotal = tostring(bucket.hourStreamTotal) })
  end
  if not isNonnegativeInteger(bucket.lastSocialAt) then
    fail("walker last social instant must be a nonnegative integer", { lastSocialAt = tostring(bucket.lastSocialAt) })
  end
  if not isNonnegativeInteger(bucket.companionSince) then
    fail("walker companion instant must be a nonnegative integer", { companionSince = tostring(bucket.companionSince) })
  end
  local receipts = bucket.bonusReceipts
  if type(receipts) ~= "table" then
    fail("walker bonus receipts must be an array", {})
  end
  local receiptCount = denseCount(receipts, "bonus receipts")
  local previousReceipt = -1
  for index = 1, receiptCount do
    local receipt = receipts[index]
    if
      not isNonnegativeInteger(receipt)
      or receipt --[[@as integer]]
        > 255
      or receipt --[[@as integer]]
        <= previousReceipt
    then
      fail("walker bonus receipts must be sorted unique byte ids", { index = index })
    end
    previousReceipt = receipt --[[@as integer]]
  end
  if
    bucket.lifetimeWatts --[[@as integer]]
    > LIFETIME_WATTS_CAP
  then
    fail("walker lifetime Watts exceed the retail cumulative cap", {
      lifetimeWatts = tostring(bucket.lifetimeWatts),
    })
  end
  if bucket.unlockEvaluationPending ~= nil and type(bucket.unlockEvaluationPending) ~= "boolean" then
    fail("walker pending-unlock flag must be boolean", { pending = tostring(bucket.unlockEvaluationPending) })
  end
  if bucket.unlockEvaluationPending == true then
    if type(bucket.pendingUnlockNationalDex) ~= "boolean" then
      fail(
        "walker pending unlock must retain its National Dex scope",
        { pending = tostring(bucket.unlockEvaluationPending) }
      )
    end
  elseif bucket.pendingUnlockNationalDex ~= nil then
    fail(
      "walker pending-unlock scope requires a pending evaluation",
      { pending = tostring(bucket.pendingUnlockNationalDex) }
    )
  end
end

---@param active table<string, unknown>
local function checkActiveIdentity(active)
  checkKeys(active, ACTIVE_KEYS, "active stroll")
  if type(active.mon) ~= "table" or next(active.mon) == nil then
    fail("walker active stroll requires the complete away mon record", {})
  end
  if not isNonnegativeInteger(active.originalBox) then
    fail("walker active stroll original box must be a nonnegative integer", {
      originalBox = tostring(active.originalBox),
    })
  end
  if
    active.originalBox --[[@as integer]]
    > StorageConfig.BOX_COUNT
  then
    fail("walker active stroll original box must address a storage box or the party page", {
      originalBox = tostring(active.originalBox),
    })
  end
  if not isNonnegativeInteger(active.courseId) then
    fail("walker active stroll course must be a nonnegative integer", { courseId = tostring(active.courseId) })
  end
  if
    active.courseId --[[@as integer]]
    > COURSE_ID_MAX
  then
    fail("walker active stroll course must address the retail course catalog", {
      courseId = tostring(active.courseId),
    })
  end
  if not isNonnegativeInteger(active.steps) then
    fail("walker active stroll steps must be a nonnegative integer", { steps = tostring(active.steps) })
  end
  if
    active.steps --[[@as integer]]
    > STROLL_STEPS_CAP
  then
    fail("walker active stroll steps exceed the retail step cap", { steps = tostring(active.steps) })
  end
  local checkpoint = active.checkpoint
  if type(checkpoint) ~= "table" then
    fail("walker active stroll requires a stream checkpoint", {})
  end
  assert(type(checkpoint) == "table", "walker checkpoint validation reads the record")
  checkKeys(checkpoint, CHECKPOINT_KEYS, "checkpoint")
  if type(checkpoint.streamId) ~= "string" or checkpoint.streamId == "" then
    fail("walker checkpoint stream identity must be text", {})
  end
  if not isU32(checkpoint.total) then
    fail("walker checkpoint total must be a u32 stream total", { total = tostring(checkpoint.total) })
  end
  if type(active.historyGap) ~= "boolean" then
    fail("walker active stroll history-gap flag must be boolean", {})
  end
end

---@param eventLog unknown
local function validateEventLog(eventLog)
  if denseCount(eventLog, "event log") > PokewalkerState.MAX_EVENT_LOG then
    fail("walker event log exceeds the retail 24-entry record", {})
  end
  local entries = eventLog --[[@as table<integer, unknown>]]
  for index = 1, #entries do
    local entry = entries[index]
    if type(entry) ~= "table" then
      fail("walker event log entries must be records", { index = index })
    end
    local record = entry --[[@as table<string, unknown>]]
    local shape = type(record.kind) == "string" and EVENT_SHAPES[record.kind] or nil
    if shape == nil or PokewalkerState.EVENT_KINDS[record.kind] ~= true then
      fail("walker event log entry kind is unknown", { kind = tostring(record.kind) })
    end
    assert(shape ~= nil, "an accepted event log entry kind carries its shape")
    checkKeys(record, shape.allowed, "event log entry")
    for required in pairs(shape.required) do
      if record[required] == nil then
        fail("walker event log entry is missing a kind-required field", { index = index, field = required })
      end
    end
    if
      record.courseId ~= nil
      and (
        not isNonnegativeInteger(record.courseId)
        or record.courseId --[[@as integer]]
          > COURSE_ID_MAX
      )
    then
      fail("walker event log course must address the retail catalog", { index = index })
    end
    if record.steps ~= nil and not isNonnegativeInteger(record.steps) then
      fail("walker event log steps must be a nonnegative integer", { index = index })
    end
    if record.watts ~= nil and not isNonnegativeInteger(record.watts) then
      fail("walker event log Watts must be a nonnegative integer", { index = index })
    end
    if record.itemKey ~= nil and (type(record.itemKey) ~= "string" or record.itemKey == "") then
      fail("walker event log item must be an item key", { index = index })
    end
    if record.species ~= nil and (type(record.species) ~= "string" or record.species == "") then
      fail("walker event log species must be text", { index = index })
    end
    if record.form ~= nil and not isNonnegativeInteger(record.form) then
      fail("walker event log form must be a nonnegative integer", { index = index })
    end
    if
      record.gender ~= nil
      and record.gender ~= "male"
      and record.gender ~= "female"
      and record.gender ~= "genderless"
    then
      fail("walker event log gender must be a semantic gender", { index = index })
    end
  end
end

---@param retained unknown
local function validateRetained(retained)
  if retained == nil then
    return
  end
  if type(retained) ~= "table" then
    fail("walker retained gifts must be a record", {})
  end
  local record = retained --[[@as table<string, unknown>]]
  checkKeys(record, RETAINED_KEYS, "retained gifts")
  if denseCount(record.items, "retained items") > PokewalkerState.MAX_CARRY then
    fail("walker retained gifts hold at most three items", {})
  end
  local items = record.items --[[@as table<integer, unknown>]]
  for index = 1, #items do
    if type(items[index]) ~= "string" or items[index] == "" then
      fail("walker retained items must be item keys", { index = index })
    end
  end
  if denseCount(record.catches, "retained catches") > PokewalkerState.MAX_CARRY then
    fail("walker retained gifts hold at most three catches", {})
  end
  local catches = record.catches --[[@as table<integer, unknown>]]
  for index = 1, #catches do
    validateEncounterRecord(catches[index], "retained catch", true)
  end
  if not isNonnegativeInteger(record.watts) then
    fail("walker retained balance must be a nonnegative integer", { watts = tostring(record.watts) })
  end
  if record.watts > PokewalkerState.WATT_CAP then
    fail("walker retained balance must not exceed the Watt cap", { watts = tostring(record.watts) })
  end
end

-- Validates the one current-version bucket shape. The feature has
-- never shipped a bucket, so there is exactly one version to
-- validate: no migration, no legacy shapes, no grandfathered state.
---@param bucket table<string, unknown>
---@return PokewalkerBucket detached validated copy
local function validateCurrentBucket(bucket)
  if bucket.version ~= PokewalkerState.VERSION then
    fail("walker bucket version is unsupported", { version = tostring(bucket.version) })
  end
  checkKeys(bucket, BUCKET_KEYS, "bucket")
  checkBucketScalars(bucket)
  validateEventLog(bucket.eventLog)
  validateRetained(bucket.retained)
  if bucket.eventItem ~= nil and (type(bucket.eventItem) ~= "string" or bucket.eventItem == "") then
    fail("walker event item slot must be an item key or absent", {})
  end
  if bucket.eventCatch ~= nil then
    validateEncounterRecord(bucket.eventCatch, "event catch", true)
  end
  if bucket.uploadedEncounters ~= nil then
    if denseCount(bucket.uploadedEncounters, "uploaded encounters") ~= 3 then
      fail("walker uploaded encounters must be exactly three records", {})
    end
    local uploaded = bucket.uploadedEncounters --[[@as table<integer, unknown>]]
    for index = 1, 3 do
      validateEncounterRecord(uploaded[index], "uploaded encounter", false)
    end
  end
  local active = bucket.active
  if active ~= nil and bucket.retained ~= nil then
    fail("walker bucket cannot hold both an away stroll and retained gifts", {})
  end
  if active ~= nil then
    if type(active) ~= "table" then
      fail("walker active stroll must be a record", {})
    end
    local record = active --[[@as table<string, unknown>]]
    checkActiveIdentity(record)
    if not isNonnegativeInteger(record.watts) then
      fail("walker active stroll balance must be a nonnegative integer", { watts = tostring(record.watts) })
    end
    if
      record.watts --[[@as integer]]
      > PokewalkerState.WATT_CAP
    then
      fail("walker active stroll balance exceeds the retail Watt cap", { watts = tostring(record.watts) })
    end
    if record.dayStart ~= false then
      if
        not isNonnegativeInteger(record.dayStart) or record.dayStart --[[@as integer]]
          % 86400 ~= 0
      then
        fail("walker active stroll day start must be false or a UTC day boundary", {
          dayStart = tostring(record.dayStart),
        })
      end
    end
    if not isNonnegativeInteger(record.dailySteps) then
      fail("walker active stroll daily steps must be a nonnegative integer", {
        dailySteps = tostring(record.dailySteps),
      })
    end
    if
      record.dailySteps --[[@as integer]]
      > DAILY_STEPS_CAP
    then
      fail("walker active stroll daily steps exceed the retail daily cap", {
        dailySteps = tostring(record.dailySteps),
      })
    end
    if denseCount(record.encounters, "active encounters") ~= 3 then
      fail("walker selected encounters must be exactly three records", {})
    end
    local encounters = record.encounters --[[@as table<integer, unknown>]]
    for index = 1, 3 do
      validateEncounterRecord(encounters[index], "selected encounter", false)
    end
    if not isU32(record.encounterSeed) then
      fail("walker encounter seed must be a u32", { encounterSeed = tostring(record.encounterSeed) })
    end
    if not isPositiveInteger(record.nextActivityId) then
      fail("walker next activity id must be a positive integer", {
        nextActivityId = tostring(record.nextActivityId),
      })
    end
    if denseCount(record.items, "carried items") > PokewalkerState.MAX_CARRY then
      fail("walker carry holds at most three items", {})
    end
    local items = record.items --[[@as table<integer, unknown>]]
    for index = 1, #items do
      if type(items[index]) ~= "string" or items[index] == "" then
        fail("walker carried items must be item keys", {})
      end
    end
    if denseCount(record.catches, "retained catches") > PokewalkerState.MAX_CARRY then
      fail("walker carry holds at most three catches", {})
    end
    local catches = record.catches --[[@as table<integer, unknown>]]
    for index = 1, #catches do
      validateEncounterRecord(catches[index], "retained catch", true)
    end
    local activity = record.activity
    if activity ~= nil then
      if type(activity) ~= "table" then
        fail("walker paid activity must be a record", {})
      end
      local attempt = activity --[[@as table<string, unknown>]]
      checkKeys(attempt, ACTIVITY_KEYS, "paid activity")
      if not isPositiveInteger(attempt.id) then
        fail("walker paid activity id must be a positive integer", {})
      end
      if
        attempt.id >= record.nextActivityId --[[@as integer]]
      then
        fail("walker paid activity id must precede the next activity id", {})
      end
      if attempt.kind ~= "dowsing" and attempt.kind ~= "radar" then
        fail("walker paid activity kind must be dowsing or radar", {})
      end
      if not isU32(attempt.seed) then
        fail("walker paid activity seed must be a u32", {})
      end
      if type(attempt.lossApplied) ~= "boolean" then
        fail("walker paid activity loss flag must be boolean", {})
      end
      if not isNonnegativeInteger(attempt.dailySteps) then
        fail("walker paid activity daily steps must be a nonnegative integer", {})
      end
      if
        attempt.dailySteps --[[@as integer]]
        > DAILY_STEPS_CAP
      then
        fail("walker paid activity daily steps exceed the retail daily cap", {})
      end
    end
    local pending = record.pendingReward
    if pending ~= nil then
      if type(pending) ~= "table" then
        fail("walker pending reward must be a record", {})
      end
      local reward = pending --[[@as table<string, unknown>]]
      checkKeys(reward, PENDING_KEYS, "pending reward")
      if not isPositiveInteger(reward.activityId) then
        fail("walker pending reward must name its paid attempt", {})
      end
      if
        activity == nil or (activity --[[@as table<string, unknown>]]).id ~= reward.activityId
      then
        fail("walker pending reward must belong to the current paid attempt", {})
      end
      local ownerKind = type(activity) == "table" and activity.kind or nil
      if reward.kind == "item" then
        if ownerKind ~= "dowsing" then
          fail("walker item reward requires a dowsing attempt", {})
        end
        if not isNonnegativeInteger(reward.index) or reward.index < 1 or reward.index > 10 then
          fail("walker pending item reward index must be in 1..10", {})
        end
        if type(reward.itemKey) ~= "string" or reward.itemKey == "" then
          fail("walker pending item reward requires its offered key", {})
        end
        if reward.catchDescriptor ~= nil or reward.receiptSeed ~= nil then
          fail("walker pending item reward cannot carry catch payload", {})
        end
      elseif reward.kind == "catch" then
        if ownerKind ~= "radar" then
          fail("walker catch reward requires a radar attempt", {})
        end
        if not isNonnegativeInteger(reward.index) or reward.index < 1 or reward.index > 3 then
          fail("walker pending catch reward index must be in 1..3", {})
        end
        validateEncounterRecord(reward.catchDescriptor, "pending catch", false)
        if not isU32(reward.receiptSeed) then
          fail("walker pending catch reward requires its u32 receipt seed", {})
        end
        if reward.itemKey ~= nil then
          fail("walker pending catch reward cannot carry an item key", {})
        end
      else
        fail("walker pending reward kind must be item or catch", {})
      end
    end
  end
  local copy = copyTable(bucket)
  return copy --[[@as PokewalkerBucket]]
end

---@param bucket unknown
---@return PokewalkerBucket detached validated copy
function PokewalkerState.validateBucket(bucket)
  if type(bucket) ~= "table" then
    fail("walker bucket must be a record", {})
  end
  assert(type(bucket) == "table", "walker validation reads the bucket")
  return validateCurrentBucket(bucket --[[@as table<string, unknown>]])
end

-- Appends one event to a detached candidate bucket's log, dropping
-- the oldest entries beyond the retail 24-record device log.
---@param bucket table<string, unknown>
---@param entry PokewalkerEventEntry
function PokewalkerState.recordEvent(bucket, entry)
  assert(PokewalkerState.EVENT_KINDS[entry.kind] == true, "walker event kind is known")
  local log = assert(bucket.eventLog, "event recording reads the bucket log") --[[@as table<integer, table<string, unknown>>]]
  log[#log + 1] = entry
  while #log > PokewalkerState.MAX_EVENT_LOG do
    table.remove(log, 1)
  end
end

---@return PokewalkerBucket
local function emptyBucket()
  return {
    version = PokewalkerState.VERSION,
    unlockedCourses = { PokewalkerState.INITIAL_COURSES[1], PokewalkerState.INITIAL_COURSES[2] },
    lifetimeSteps = 0,
    lifetimeWatts = 0,
    eventLog = {},
    hourStart = 0,
    hourSteps = 0,
    hourStreamId = false,
    hourStreamTotal = 0,
    lastSocialAt = 0,
    companionSince = 0,
    bonusReceipts = {},
  }
end

---@param bucket unknown
---@return PokewalkerState
function PokewalkerState.restore(bucket)
  if bucket == nil then
    return setmetatable({ _bucket = emptyBucket() }, PokewalkerState)
  end
  return setmetatable({ _bucket = PokewalkerState.validateBucket(bucket) }, PokewalkerState)
end

---@param candidate PokewalkerBucket a bucket already validated by the caller that stages it
function PokewalkerState:replace(candidate)
  -- Validation belongs to candidate preparation, so adoption only detaches
  -- the validated candidate and has no validation failure path of its own.
  self._bucket = copyTable(candidate) --[[@as PokewalkerBucket]]
end

---@return PokewalkerBucket detached copy
function PokewalkerState:capture()
  return copyTable(self._bucket) --[[@as PokewalkerBucket]]
end

---@return PokewalkerActiveStroll? detached copy of the away stroll
function PokewalkerState:active()
  local active = self._bucket.active
  if active == nil then
    return nil
  end
  return copyTable(active) --[[@as PokewalkerActiveStroll]]
end

---@param bucket PokewalkerBucket
---@param courseId integer
---@return boolean
function PokewalkerState.isUnlocked(bucket, courseId)
  for _, unlocked in ipairs(bucket.unlockedCourses) do
    if unlocked == courseId then
      return true
    end
  end
  return false
end

-- Story gate for a new departure, read from the record's existing symbolic
-- flags and variables: the Pokedex flag plus the Elm-lab scene at or past
-- the Mystery Egg delivery.
---@param record table<string, unknown>
---@return boolean
function PokewalkerState.storyEligible(record)
  if type(record) ~= "table" or type(record.world) ~= "table" then
    return false
  end
  local world = record.world --[[@as table<string, unknown>]]
  local flags = world.flags --[[@as table<integer, boolean>]]
  local variables = world.variables --[[@as table<integer, integer>]]
  if type(flags) ~= "table" or type(variables) ~= "table" then
    return false
  end
  if flags[FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX] ~= true then
    return false
  end
  local scene = variables[FieldScriptSymbols.variablesByName.VAR_SCENE_ELMS_LAB]
  return type(scene) == "number" and scene >= 4
end

---@param record table<string, unknown>
---@return boolean
function PokewalkerState.nationalDexOf(record)
  if type(record) ~= "table" or type(record.playerData) ~= "table" then
    return false
  end
  local playerData = record.playerData --[[@as table<string, unknown>]]
  local profile = playerData.profile --[[@as table<string, unknown>?]]
  return type(profile) == "table" and profile.nationalDex == true
end

---@class PokewalkerUsableSnapshot
---@field streamId string
---@field total integer
---@field historyGap boolean
---@field complete boolean
---@field sampledAt integer?
---@field dayStart integer?
---@field daySteps integer?

---@param snapshot unknown
---@return PokewalkerUsableSnapshot?
function PokewalkerState.usableSnapshot(snapshot)
  if type(snapshot) ~= "table" then
    return nil
  end
  assert(type(snapshot) == "table", "walker snapshot reads the sample record")
  if type(snapshot.streamId) ~= "string" or snapshot.streamId == "" then
    return nil
  end
  if not isNonnegativeInteger(snapshot.total) then
    return nil
  end
  return {
    streamId = snapshot.streamId,
    total = snapshot.total,
    historyGap = snapshot.historyGap == true,
    -- Completeness is proved, never assumed: an observation that does
    -- not carry complete=true cannot satisfy a transfer boundary.
    complete = snapshot.complete == true,
    sampledAt = isNonnegativeInteger(snapshot.sampledAt) and snapshot.sampledAt or nil,
    dayStart = snapshot.dayStart,
    daySteps = snapshot.daySteps,
  }
end

-- The trusted daily projection of one usable sample: only a complete
-- sample whose same-ledger day fields are well formed (a UTC day
-- boundary at or before its own observation instant, with a
-- nonnegative count) may move the stroll's day. Anything else leaves
-- the trusted day untouched rather than fabricating a rollover.
---@param sample PokewalkerUsableSnapshot
---@return integer? dayStart, integer? daySteps
function PokewalkerState.trustedDay(sample)
  if sample.complete ~= true then
    return nil, nil
  end
  if not isNonnegativeInteger(sample.sampledAt) then
    return nil, nil
  end
  if
    not isNonnegativeInteger(sample.dayStart) or sample.dayStart --[[@as integer]]
      % 86400 ~= 0
  then
    return nil, nil
  end
  if not isNonnegativeInteger(sample.daySteps) then
    return nil, nil
  end
  if
    sample.dayStart --[[@as integer]]
    > sample.sampledAt --[[@as integer]]
  then
    return nil, nil
  end
  return sample.dayStart, sample.daySteps
end

-- The one entry predicate both entry surfaces (standalone picker and
-- live PC terminal) derive from: a supported, recoverable source admits
-- a story-eligible save even while its permission is undecided, denied,
-- or faulted, because the screen itself owns the retry route back to a
-- ready sample and actual departure stays gated on that ready sample.
-- Only a wholly unavailable source (no pedometer on this host) closes
-- idle entry; an away companion is admitted by the callers regardless.
---@param snapshot unknown
---@return boolean
function PokewalkerState.sourceAdmitsEntry(snapshot)
  if type(snapshot) ~= "table" then
    return false
  end
  local status = snapshot.status
  if type(status) ~= "string" or status == "unavailable" then
    return false
  end
  return status == "ready"
    or status == "pending"
    or status == "permission_required"
    or status == "denied"
    or status == "error"
end

-- Folds one durable stream sample into a candidate bucket. A same-stream
-- sample credits only the delta since this save's checkpoint, exactly
-- once, and the spendable balance gains the earned-Watt quotient
-- difference (capped at the retail cap); the trusted day takes the
-- sample's same-ledger daily
-- high-water on the same day and only its own count on a forward
-- rollover. A foreign stream rebases the checkpoint with no credit and
-- a history gap, adopting the new source's valid day projection whole.
-- An absent or regressing sample changes nothing.
---@param bucket PokewalkerBucket
---@param snapshot unknown
---@return PokewalkerBucket candidate, boolean changed
function PokewalkerState.reconcile(bucket, snapshot)
  local candidate = copyTable(bucket)
  local changed = false
  local sample = PokewalkerState.usableSnapshot(snapshot)
  if sample == nil then
    return candidate, false
  end
  -- Hourly steps accrue from the stream delta inside the sample's
  -- wall-clock hour and reset at the boundary, with or without a
  -- companion away: the no-companion social gate reads them. A
  -- foreign stream rebases the hour count with no credit.
  if sample.sampledAt ~= nil then
    local hourStart = math.floor(sample.sampledAt --[[@as integer]] / 3600) * 3600
    if candidate.hourStart ~= hourStart then
      candidate.hourStart = hourStart
      candidate.hourSteps = 0
      changed = true
    end
    if candidate.hourStreamId ~= sample.streamId then
      candidate.hourStreamId = sample.streamId
      candidate.hourStreamTotal = sample.total
      changed = true
    elseif sample.total > candidate.hourStreamTotal then
      candidate.hourSteps = math.min(9999, candidate.hourSteps + (sample.total - candidate.hourStreamTotal))
      candidate.hourStreamTotal = sample.total
      changed = true
    end
  end
  local active = candidate.active
  if active == nil then
    return candidate, changed
  end
  local trustedDayStart, trustedDaySteps = PokewalkerState.trustedDay(sample)
  if trustedDaySteps ~= nil then
    -- The firmware saturates its daily counter at the retail cap; a
    -- provider projection past the cap adopts the cap, never a value
    -- bucket validation would reject on the same candidate.
    trustedDaySteps = math.min(DAILY_STEPS_CAP, trustedDaySteps)
  end
  if sample.streamId ~= active.checkpoint.streamId then
    active.checkpoint = { streamId = sample.streamId, total = sample.total }
    active.historyGap = true
    if trustedDayStart ~= nil then
      active.dayStart = trustedDayStart
      active.dailySteps = trustedDaySteps
    end
    return candidate, true
  end
  if sample.historyGap == true and active.historyGap ~= true then
    active.historyGap = true
    changed = true
  end
  if sample.total > active.checkpoint.total then
    local delta = sample.total - active.checkpoint.total
    -- Device Watts derive from the absolute stream total boundaries,
    -- matching the device's persistent stepsTowardNextWatt counter
    -- rather than this save's credited delta. Stroll and lifetime
    -- steps saturate at the retail cap instead of overflowing past
    -- validation.
    local earnedBefore = PokewalkerState.derived(active.checkpoint.total)
    active.steps = math.min(STROLL_STEPS_CAP, active.steps + delta)
    local earnedAfter = PokewalkerState.derived(sample.total)
    if active.watts < PokewalkerState.WATT_CAP then
      local credited = math.min(PokewalkerState.WATT_CAP, active.watts + (earnedAfter - earnedBefore))
      if credited ~= active.watts then
        active.watts = credited
        changed = true
      end
    end
    candidate.lifetimeSteps = math.min(STROLL_STEPS_CAP, candidate.lifetimeSteps + delta)
    active.checkpoint = { streamId = sample.streamId, total = sample.total }
    changed = true
  end
  if trustedDayStart ~= nil then
    if
      active.dayStart == false or trustedDayStart > active.dayStart --[[@as integer]]
    then
      if active.dayStart ~= trustedDayStart or active.dailySteps ~= trustedDaySteps then
        active.dayStart = trustedDayStart
        active.dailySteps = trustedDaySteps
        changed = true
      end
    elseif
      trustedDayStart == active.dayStart
      and trustedDaySteps --[[@as integer]]
        > active.dailySteps
    then
      active.dailySteps = trustedDaySteps
      changed = true
    end
  end
  return candidate, changed
end

-- Grants one catalog course (ids 0..26) out of band: the retail
-- Mystery Gift distribution writes this entitlement directly, never
-- the earned-Watt scan. A repeated grant changes nothing.
---@param bucket PokewalkerBucket detached candidate is built, never mutated
---@param courseId integer
---@return PokewalkerBucket? candidate with the course unlocked, nil when not grantable
function PokewalkerState.grantCourse(bucket, courseId)
  if not isNonnegativeInteger(courseId) or courseId > COURSE_ID_MAX then
    return nil
  end
  local candidate = copyTable(bucket)
  if PokewalkerState.isUnlocked(candidate, courseId) then
    return candidate
  end
  local unlocked = {}
  for _, existing in ipairs(candidate.unlockedCourses) do
    unlocked[#unlocked + 1] = existing
  end
  unlocked[#unlocked + 1] = courseId
  table.sort(unlocked)
  candidate.unlockedCourses = unlocked
  return candidate
end

-- The first locked ordinary course whose threshold the received-Watt
-- lifetime now meets, scanning the allowed regular IDs in source order:
-- the first eight without the National Dex, all twenty with it. At most
-- one course is ever named per recall.
---@param bucket PokewalkerBucket bucket whose lifetimeWatts already includes the returning stroll
---@param courses table<integer, { requiredWatts: integer }>
---@param nationalDex boolean
---@return integer?
function PokewalkerState.nextUnlock(bucket, courses, nationalDex)
  local scope = nationalDex and PokewalkerState.COURSES_WITH_DEX or PokewalkerState.COURSES_WITHOUT_DEX
  local ids = {}
  for courseId in pairs(courses) do
    if type(courseId) == "number" and courseId >= 0 and courseId < scope then
      ids[#ids + 1] = courseId
    end
  end
  table.sort(ids)
  for _, courseId in ipairs(ids) do
    if not PokewalkerState.isUnlocked(bucket, courseId) then
      local course = courses[courseId]
      assert(
        type(course) == "table" and isNonnegativeInteger(course.requiredWatts),
        "the course unlock scan requires complete course records"
      )
      if course.requiredWatts <= bucket.lifetimeWatts then
        return courseId
      end
    end
  end
  return nil
end

-- Retail stroll settlement for the returning mon: one experience point per
-- stroll step capped at the next level (level 100 never moves, never more
-- than one level), the ordinary level-up friendship modifier once when a
-- level is crossed, and one extra friendship point at 5000+ steps, clamped
-- to the existing limits, and current health follows the retail
-- CalcMonStats tail across a raised maximum (a living mon gains the
-- maximum delta, a fainted mon stays at zero). Identity, moves, and
-- every other field ride untouched; no moves are learned and no
-- evolution runs.
---@param mon table<string, unknown>
---@param steps integer
---@param catalog MonCatalog
---@return table<string, unknown> settled detached copy
---@return integer levelBefore
---@return integer levelAfter
function PokewalkerState.settleMon(mon, steps, catalog)
  assert(type(mon) == "table", "stroll settlement requires the complete mon record")
  assert(isNonnegativeInteger(steps), "stroll settlement requires a nonnegative step count")
  assert(catalog ~= nil, "stroll settlement requires the mon catalog")
  local species = catalog:species(mon.species --[[@as string]])
  local curve = catalog:growthCurve(species.growthCurve)
  local experienceBefore = mon.experience --[[@as integer]]
  assert(type(experienceBefore) == "number", "stroll settlement reads the stored experience")
  local levelBefore = Experience.level(curve, experienceBefore)
  local settled = copyTable(mon)
  local experienceAfter = experienceBefore
  if levelBefore < 100 then
    local cap = Experience.expFor(curve, levelBefore + 1)
    experienceAfter = math.min(experienceBefore + steps, cap)
  end
  settled.experience = experienceAfter
  local levelAfter = Experience.level(curve, experienceAfter)
  local friendship = settled.friendship --[[@as integer]]
  assert(type(friendship) == "number", "stroll settlement reads the stored friendship")
  if levelAfter > levelBefore then
    local condition = settled.condition
    assert(type(condition) == "table", "stroll settlement reads the stored health")
    local currentHp = condition.currentHp --[[@as integer]]
    condition.currentHp = MonStats.adjustHpForMaxChange(
      MonStats.derive(mon, catalog).maxHp,
      MonStats.derive(settled, catalog).maxHp,
      currentHp
    )
    local origin = settled.origin
    local egg = settled.egg
    -- Retail resolves the level-up modifier against map section 8
    -- (MonApplyFriendshipMod(mon, 0, 8) in AddStrollExp).
    friendship = Friendship.applyEvent({
      friendship = friendship,
      ball = type(origin) == "table" and origin.ball or nil,
      eggLocation = type(egg) == "table" and egg.location or nil,
      heldBoost = settled.heldItem == Friendship.SOOTHE_BELL,
      isEgg = settled.isEgg == true,
    }, Friendship.EVENT.GROW_LEVEL, 8)
  end
  if steps >= PokewalkerState.FRIENDSHIP_STEP_THRESHOLD then
    friendship = math.min(Friendship.MAX, friendship + 1)
  end
  settled.friendship = friendship
  return settled, levelBefore, levelAfter
end

return PokewalkerState
