-- Typed owner of the per-save walker bucket: the away companion's complete
-- mon record, its stream checkpoint, lifetime counters, and unlocked
-- courses. The bucket is an additive field of the normal game-save record;
-- an absent bucket in a pre-feature save is the empty stroll, while a
-- present malformed bucket fails instead of erasing the companion. Pure
-- domain module: no device access, no save-store writes, no rendering.

local Errors = require("libs.errors.src.Errors")
local Experience = require("libs.mons.src.gen4.Experience")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local Friendship = require("libs.mons.src.gen4.Friendship")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

---@class PokewalkerCheckpoint
---@field streamId string
---@field total integer

---@class PokewalkerActiveStroll
---@field mon table<string, unknown>
---@field originalBox integer
---@field courseId integer
---@field steps integer
---@field checkpoint PokewalkerCheckpoint
---@field historyGap boolean

---@class PokewalkerBucket
---@field version integer
---@field unlockedCourses integer[]
---@field lifetimeSteps integer
---@field lifetimeWatts integer
---@field unlockEvaluationPending boolean? a recall settled while the course catalog was unavailable; the earned unlock is evaluated once the catalog is ready
---@field pendingUnlockNationalDex boolean? National Dex scope held at that recall, retained so deferred evaluation reproduces the original entitlement; present exactly while unlockEvaluationPending is true
---@field active PokewalkerActiveStroll?

---@class PokewalkerState
---@field private _bucket PokewalkerBucket
---@field capture fun(self: PokewalkerState): PokewalkerBucket
---@field replace fun(self: PokewalkerState, candidate: PokewalkerBucket)
---@field active fun(self: PokewalkerState): PokewalkerActiveStroll?

local PokewalkerState = {}
PokewalkerState.__index = PokewalkerState

PokewalkerState.VERSION = 1
PokewalkerState.STEPS_PER_WATT = 20
PokewalkerState.FRIENDSHIP_STEP_THRESHOLD = 5000
PokewalkerState.COURSES_WITHOUT_DEX = 8
PokewalkerState.COURSES_WITH_DEX = 20
PokewalkerState.INITIAL_COURSES = { 0, 1 }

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

---@param bucket unknown
---@return PokewalkerBucket detached validated copy
function PokewalkerState.validateBucket(bucket)
  if type(bucket) ~= "table" then
    fail("walker bucket must be a record", {})
  end
  assert(type(bucket) == "table", "walker validation reads the bucket")
  if bucket.version ~= PokewalkerState.VERSION then
    fail("walker bucket version is unsupported", { version = tostring(bucket.version) })
  end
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
    previous = courseId
  end
  if not isNonnegativeInteger(bucket.lifetimeSteps) then
    fail("walker lifetime steps must be a nonnegative integer", { lifetimeSteps = tostring(bucket.lifetimeSteps) })
  end
  if not isNonnegativeInteger(bucket.lifetimeWatts) then
    fail("walker lifetime Watts must be a nonnegative integer", { lifetimeWatts = tostring(bucket.lifetimeWatts) })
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
  local active = bucket.active
  if active ~= nil then
    if type(active) ~= "table" then
      fail("walker active stroll must be a record", {})
    end
    assert(type(active) == "table", "walker active validation reads the stroll")
    if type(active.mon) ~= "table" or next(active.mon) == nil then
      fail("walker active stroll requires the complete away mon record", {})
    end
    if not isNonnegativeInteger(active.originalBox) then
      fail("walker active stroll original box must be a nonnegative integer", {
        originalBox = tostring(active.originalBox),
      })
    end
    if not isNonnegativeInteger(active.courseId) then
      fail("walker active stroll course must be a nonnegative integer", { courseId = tostring(active.courseId) })
    end
    if not isNonnegativeInteger(active.steps) then
      fail("walker active stroll steps must be a nonnegative integer", { steps = tostring(active.steps) })
    end
    local checkpoint = active.checkpoint
    if type(checkpoint) ~= "table" then
      fail("walker active stroll requires a stream checkpoint", {})
    end
    assert(type(checkpoint) == "table", "walker checkpoint validation reads the record")
    if type(checkpoint.streamId) ~= "string" or checkpoint.streamId == "" then
      fail("walker checkpoint stream identity must be text", {})
    end
    if not isNonnegativeInteger(checkpoint.total) then
      fail("walker checkpoint total must be a nonnegative integer", { total = tostring(checkpoint.total) })
    end
    if active.historyGap ~= nil and type(active.historyGap) ~= "boolean" then
      fail("walker active stroll history-gap flag must be boolean", {})
    end
  end
  local copy = copyTable(bucket)
  if copy.active ~= nil and copy.active.historyGap == nil then
    copy.active.historyGap = false
  end
  return copy --[[@as PokewalkerBucket]]
end

---@return PokewalkerBucket
local function emptyBucket()
  return {
    version = PokewalkerState.VERSION,
    unlockedCourses = { PokewalkerState.INITIAL_COURSES[1], PokewalkerState.INITIAL_COURSES[2] },
    lifetimeSteps = 0,
    lifetimeWatts = 0,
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

---@param snapshot unknown
---@return { streamId: string, total: integer, historyGap: boolean, complete: boolean }?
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
  }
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
-- once; a foreign stream rebases the checkpoint with no credit and a
-- history gap; an absent or regressing sample changes nothing.
---@param bucket PokewalkerBucket
---@param snapshot unknown
---@return PokewalkerBucket candidate, boolean changed
function PokewalkerState.reconcile(bucket, snapshot)
  local candidate = copyTable(bucket)
  local changed = false
  local active = candidate.active
  if active == nil then
    return candidate, false
  end
  local sample = PokewalkerState.usableSnapshot(snapshot)
  if sample == nil then
    return candidate, false
  end
  if sample.streamId ~= active.checkpoint.streamId then
    active.checkpoint = { streamId = sample.streamId, total = sample.total }
    active.historyGap = true
    return candidate, true
  end
  if sample.historyGap == true and active.historyGap ~= true then
    active.historyGap = true
    changed = true
  end
  if sample.total > active.checkpoint.total then
    local delta = sample.total - active.checkpoint.total
    active.steps = active.steps + delta
    candidate.lifetimeSteps = candidate.lifetimeSteps + delta
    active.checkpoint = { streamId = sample.streamId, total = sample.total }
    changed = true
  end
  return candidate, changed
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
      if type(course) == "table" and isNonnegativeInteger(course.requiredWatts) then
        if course.requiredWatts <= bucket.lifetimeWatts then
          return courseId
        end
      end
    end
  end
  return nil
end

-- Retail stroll settlement for the returning mon: one experience point per
-- stroll step capped at the next level (level 100 never moves, never more
-- than one level), the ordinary level-up friendship modifier once when a
-- level is crossed, and one extra friendship point at 5000+ steps, clamped
-- to the existing limits. Identity, moves, and every other field ride
-- untouched; no moves are learned and no evolution runs.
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
    local origin = settled.origin
    local egg = settled.egg
    friendship = Friendship.applyEvent({
      friendship = friendship,
      ball = type(origin) == "table" and origin.ball or nil,
      eggLocation = type(egg) == "table" and egg.location or nil,
      heldBoost = settled.heldItem == Friendship.SOOTHE_BELL,
      isEgg = settled.isEgg == true,
    }, Friendship.EVENT.GROW_LEVEL, nil)
  end
  if steps >= PokewalkerState.FRIENDSHIP_STEP_THRESHOLD then
    friendship = math.min(Friendship.MAX, friendship + 1)
  end
  settled.friendship = friendship
  return settled, levelBefore, levelAfter
end

return PokewalkerState
