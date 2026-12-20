-- Solo Safari saved areas, visit session and source encounter-slot rules:
-- the personal area set with its placed objects, per-type aging with the
-- object-level boosts that seat bonus encounter slots, placement legality,
-- the challenge and caller progression facts, and the thirty-ball visit
-- counter admitted through battle receipts exactly once. Battle probability
-- and presentation stay with the battle owners, map resolution with the
-- world loader, and caller delivery with the phone owners; this leaf owns
-- only the saved state and its source transitions. Pure domain module.

local Errors = require("libs.errors.src.Errors")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")

local BALLS_AT_ENTRY = 30
local MAX_OBJECTS_PER_AREA = 30
local MAX_AGE = 255
local WAIT_MINUTES = 180
local SATURATED_MINUTES = 59999
local AREA_CELLS = 32

local METHODS = { land = true, surf = true, oldRod = true, goodRod = true, superRod = true }
local TIMES = { morning = true, day = true, night = true }
local METHOD_ORDER = { "land", "surf", "oldRod", "goodRod", "superRod" }

-- Per-object-type level boost steps over the area level (age divided by
-- ten), in source order: the first step the area level still falls below
-- fixes the boost, with the two saturating steps beyond the table.
local BOOST_THRESHOLDS = {
  [1] = { 1, 5, 10, 15, 20 },
  [2] = { 2, 6, 11, 16, 21 },
  [3] = { 3, 7, 12, 17, 22 },
  [4] = { 4, 8, 13, 18, 23 },
}

local CHALLENGE_SPECIES = { [0] = "GEODUDE", [1] = "SANDSHREW" }

local SafariObjectCatalog = require("libs.assets.src.SafariObjectCatalog")

local NEXT_VISIT_ID = 0

---@class SafariZone
---@field _saved table<string, unknown> read by the in-file candidate owner
---@field private _encounterData table<string, unknown>
---@field private _objectData table<integer, table<string, unknown>>
---@field private _trainerId integer
---@field private _active boolean
---@field _visitId string? read by the in-file candidate owner
---@field private _visitSet integer
---@field private _balls integer
---@field private _steps integer native visit step counter, no fictitious limit
---@field private _consumed table<string, boolean>
---@field _revision integer personal-set mutation counter behind candidate currency; read by the in-file candidate owner
local SafariZone = {}
SafariZone.__index = SafariZone

---@param code string
---@param message string
---@param context table<string, unknown>?
local function fail(code, message, context)
  Errors.raise(code, message, context or {})
end

---@generic T
---@param value T
---@return T
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

---@param areaLevel integer
---@param objectType integer
---@return integer
local function objectBoost(areaLevel, objectType)
  if objectType == 0 then
    return 0
  end
  local thresholds = BOOST_THRESHOLDS[objectType]
  assert(type(thresholds) == "table", "object boost steps cover every typed object")
  for index, threshold in ipairs(thresholds) do
    if areaLevel < threshold then
      return index
    end
  end
  if areaLevel < 25 then
    return 6
  end
  return 7
end

-- The required object-unlock level for water placement by trainer digit:
-- digits in the first group need the last unlock step, the next group the
-- one below, and the final group the first step.
---@param trainerId integer
---@param unlockLevel integer
---@return boolean
local function waterUnlocked(trainerId, unlockLevel)
  local digit = trainerId % 10
  local value
  if digit < 6 then
    value = math.floor(digit / 3)
  else
    value = math.floor((digit - 6) / 2) + 2
  end
  value = 3 - value
  return unlockLevel >= value + 1
end

---@param args { saved: table<string, unknown>, encounterData: table<string, unknown>?, objectData: table<integer, table<string, unknown>>?, trainerId: integer? }
---@return SafariZone
function SafariZone.new(args)
  assert(type(args) == "table", "a safari zone requires its saved bucket")
  local saved = SafariZoneSave.validate(args.saved)
  local trainerId = args.trainerId
  if trainerId == nil then
    trainerId = 0
  end
  assert(isInteger(trainerId) and trainerId >= 0, "a safari zone requires a trainer identity")
  local encounterData = args.encounterData
  if encounterData == nil then
    encounterData = { areas = {} }
  end
  assert(type(encounterData) == "table", "safari encounters arrive as a compiled record")
  local objectData = args.objectData
  if objectData == nil then
    objectData = {}
  end
  assert(type(objectData) == "table", "safari objects arrive as a compiled record")
  return setmetatable({
    _saved = saved,
    _encounterData = copyValue(encounterData),
    _objectData = copyValue(objectData),
    _trainerId = trainerId,
    _active = false,
    _visitId = nil,
    _visitSet = 0,
    _balls = 0,
    _steps = 0,
    _revision = 0,
    _consumed = {},
  }, SafariZone)
end

---@return table<string, unknown>
function SafariZone:_layoutSet()
  local saved = self._saved
  assert(type(saved) == "table")
  local sets = saved.sets --[[@as table<integer, table<string, unknown>>]]
  if self._active then
    return sets[self._visitSet + 1]
  end
  -- Inactive resolution follows the saved selector (native
  -- SafariZone_GetAreaSet through the active-set sentinel): exit
  -- parks the selector on the second set, so the inactive layout
  -- reads that set until the next entry selects another.
  return sets[saved.activeSet + 1]
end

---@return table<string, unknown> detached canonical bucket
function SafariZone:capture()
  return SafariZoneSave.validate(self._saved)
end

-- The detached personal set an editor edits outside a visit: the six
-- area records and every type-keyed age, deep-copied so no alias into
-- the live bucket escapes. The second set and the selector never ride
-- along; committing is the only way back in.
---@return { areas: table<string, unknown>[], ages: table<integer, integer> }
function SafariZone:personalSet()
  local saved = self._saved
  assert(type(saved) == "table")
  local sets = saved.sets --[[@as table<integer, table<string, unknown>>]]
  local personal = sets[1]
  return {
    areas = copyValue(personal.areas),
    ages = copyValue(personal.ages),
  }
end

-- Validates one detached personal-set candidate against the live
-- bucket through the save owner and returns the validated detached
-- set. The second set, the active selector, and the unlock facts
-- always survive from the current bucket; nothing installs here, so
-- a malformed candidate (unknown types, missing ages, unbounded
-- objects) leaves every live record untouched.
---@param zone SafariZone
---@param set table<string, unknown>
---@return table<string, unknown> validated detached personal set
local function validatePersonalSet(zone, set)
  local candidate = SafariZoneSave.validate(zone._saved)
  local candidateSets = candidate.sets --[[@as table<integer, table<string, unknown>>]]
  candidateSets[1] = copyValue(set)
  local validated = SafariZoneSave.validate(candidate)
  local validatedSets = validated.sets --[[@as table<integer, table<string, unknown>>]]
  return validatedSets[1]
end

-- Installs one validated personal set into the live bucket and moves
-- the candidate revision exactly once.
---@param zone SafariZone
---@param validatedSet table<string, unknown>
local function installPersonalSet(zone, validatedSet)
  local saved = zone._saved
  assert(type(saved) == "table")
  local sets = saved.sets --[[@as table<integer, table<string, unknown>>]]
  sets[1] = validatedSet
  zone._revision = zone._revision + 1
end

-- Replaces the personal set wholesale with one validated detached
-- candidate: the whole bucket is validated through the save owner
-- before anything publishes, so a malformed candidate leaves every
-- live record untouched. No commit lands while a visit runs.
---@param set table<string, unknown>
---@return { areas: table<string, unknown>[], ages: table<integer, integer> } the committed detached set
function SafariZone:commitPersonalSet(set)
  if self._active then
    fail("SAFARI_ZONE_INVALID", "the personal safari set cannot change during a visit", {})
  end
  if type(set) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "a committed safari personal set arrives as a record", {})
  end
  local ok, validatedOrErr = pcall(validatePersonalSet, self, set)
  if not ok then
    fail("SAFARI_ZONE_INVALID", "a committed safari personal set must validate", {
      cause = Errors.format(validatedOrErr),
    })
  end
  installPersonalSet(self, validatedOrErr --[[@as table<string, unknown>]])
  return self:personalSet()
end

---@return boolean true while a visit runs
function SafariZone:isActive()
  return self._active
end

---@return integer safari balls remaining in the live visit
function SafariZone:safariBalls()
  return self._balls
end

---@return table<string, unknown> detached active layout: the visit set while a visit runs, otherwise the set the saved selector names
function SafariZone:activeLayout()
  local set = self:_layoutSet()
  local saved = self._saved
  assert(type(saved) == "table")
  return {
    setId = self._active and self._visitSet or saved.activeSet,
    areas = copyValue(set.areas),
    ages = copyValue(set.ages),
    activeSet = saved.activeSet,
  }
end

-- Starts one visit on the named local set: the selector becomes that set,
-- thirty balls are counted, and any deferred days stay pending until exit.
-- A second start over the live visit is an unconditional reset like the
-- native entry command: the same visit re-arms its counters (receipts
-- already consumed stay consumed, so the exactly-once layer never
-- replays a settled battle).
---@param setId integer
---@return table<string, unknown>
function SafariZone:begin(setId)
  if not isInteger(setId) or setId < 0 or setId > 1 then
    fail("SAFARI_ZONE_INVALID", "a safari visit starts on a local set", { setId = setId })
  end
  if not self._active then
    NEXT_VISIT_ID = NEXT_VISIT_ID + 1
    self._visitId = "safari-visit#" .. NEXT_VISIT_ID
    self._consumed = {}
  end
  self._visitSet = setId --[[@as integer]]
  self._saved.activeSet = setId
  self._balls = BALLS_AT_ENTRY
  self._steps = 0
  self._active = true
  return {
    visitId = self._visitId,
    sessionId = self._visitId,
    setId = setId,
    safariBalls = self._balls,
    ballsRemaining = self._balls,
    steps = self._steps,
  }
end

-- Notes processed field steps inside the live visit. The native visit
-- step counter has no step limit of its own; balls and warp rules own
-- visit termination, never this count.
---@param count integer
---@return integer the visit step counter
function SafariZone:noteSteps(count)
  if not self._active then
    fail("SAFARI_ZONE_INVALID", "safari steps count only inside a live visit", {})
  end
  if not isInteger(count) or count < 0 then
    fail("SAFARI_ZONE_INVALID", "safari steps advance by a whole count", { count = count })
  end
  -- The native counter is a u16 word: it wraps at width.
  self._steps = (self._steps + count) % 65536
  return self._steps
end

---@return integer the live visit step counter
function SafariZone:visitSteps()
  return self._steps
end

-- The layout position whose area cell contains one world coordinate
-- (native SafariZone_GetAreaIndexAt): 32-cell areas across a 3-by-2
-- grid offset from (32, 32). The native form linearizes truncating
-- division over both axes and clamps only the linear result, so a
-- coordinate past the east edge wraps into the next row and one just
-- west of the origin truncates into column zero.
---@param x integer world column
---@param z integer world row
---@return integer zero-based layout position
function SafariZone:areaIndexAt(x, z)
  if not isInteger(x) or not isInteger(z) then
    fail("SAFARI_ZONE_INVALID", "safari areas resolve from whole world coordinates", { x = x, z = z })
  end
  local function truncDiv32(value)
    if value >= 0 then
      return math.floor(value / 32)
    end
    return math.ceil(value / 32)
  end
  local area = truncDiv32(x - 32) + truncDiv32(z - 32) * 3
  if area < 0 or area > 5 then
    return 0
  end
  return area
end

-- Effective encounter slots for one area record: the ten base slots with
-- qualifying bonus slots seated from the front in source order.
---@param set table<string, unknown>
---@param area table<string, unknown>
---@param method string
---@param time string
---@return table<string, unknown>[]|nil slots or nil when the compiled tables carry no such area
function SafariZone:_slotsForArea(set, area, method, time)
  local data = self._encounterData
  assert(type(data) == "table")
  local areas = data.areas
  if type(areas) ~= "table" then
    return nil
  end
  local areaType = area.areaType --[[@as integer]]
  local compiled = areas[areaType]
  if type(compiled) ~= "table" then
    return nil
  end
  assert(type(compiled) == "table")
  local base = compiled.base
  if type(base) ~= "table" then
    return nil
  end
  assert(type(base) == "table")
  local byMethod = base[method]
  if type(byMethod) ~= "table" then
    return nil
  end
  assert(type(byMethod) == "table")
  local source = byMethod[time]
  if type(source) ~= "table" or #source ~= 10 then
    return nil
  end
  assert(type(source) == "table")
  -- The native loader publishes its fallback row for every water
  -- method when the surf table carries no bonus slots at all
  -- ((SafariZoneAreaSet_LoadAreaEncounters): the surf bonus count
  -- gates the whole arc load), ignoring the compiled base tables.
  -- Land keeps the compiled table; a missing bonus record carries no
  -- count and keeps the compiled behaviour.
  local compiledBonus = compiled.bonus
  if
    method ~= "land"
    and type(compiledBonus) == "table"
    and type(compiledBonus.surf) == "table"
    and type(compiledBonus.surf.morning) == "table"
    and #compiledBonus.surf.morning == 0
  then
    local fallback = {}
    for index = 1, 10 do
      fallback[index] = { species = "MAGIKARP", level = 5, minLevel = 5, maxLevel = 5 }
    end
    return fallback
  end
  local result = {}
  for index, slot in ipairs(source) do
    if type(slot) ~= "table" then
      fail("SAFARI_ZONE_INVALID", "safari encounter slots read as records", {})
    end
    assert(type(slot) == "table")
    local record = slot --[[@as table<string, unknown>]]
    local species = record.species
    local level = record.level
    if level == nil then
      level = record.minLevel
    end
    if type(species) ~= "string" or species == "" or not isInteger(level) or level < 0 or level > 255 then
      fail("SAFARI_ZONE_INVALID", "safari encounter slots carry a species and level", { areaType = areaType })
    end
    local fixed = level --[[@as integer]]
    local minLevel = record.minLevel
    if minLevel == nil then
      minLevel = fixed
    end
    local maxLevel = record.maxLevel
    if maxLevel == nil then
      maxLevel = fixed
    end
    if
      not isInteger(minLevel)
      or minLevel < 0
      or minLevel > 255
      or not isInteger(maxLevel)
      or maxLevel < 0
      or maxLevel > 255
    then
      fail("SAFARI_ZONE_INVALID", "safari encounter slots carry bounded levels", { areaType = areaType })
    end
    result[index] = {
      species = species,
      level = fixed,
      minLevel = minLevel --[[@as integer]],
      maxLevel = maxLevel --[[@as integer]],
    }
  end
  -- Summed object levels by native object type for this area.
  local ages = set.ages --[[@as table<integer, integer>]]
  local areaLevel = math.floor(ages[areaType] / 10)
  local levels = { [1] = 0, [2] = 0, [3] = 0, [4] = 0 }
  local objects = area.objects --[[@as table<integer, table<string, unknown>>]]
  for _, object in ipairs(objects) do
    -- Placed identities resolve through the raising catalog lookup:
    -- an object without facts is a data fault, never a silent zero
    -- boost (saved buckets already bound identities to 0..23).
    local config = self:_objectConfig(object.id)
    local objectType = config.objectType --[[@as integer]]
    if objectType >= 1 and objectType <= 4 then
      levels[objectType] = math.min(255, levels[objectType] + objectBoost(areaLevel, objectType))
    end
  end
  local bonus = compiled.bonus
  if type(bonus) == "table" then
    assert(type(bonus) == "table")
    local bonusByMethod = bonus[method]
    if type(bonusByMethod) == "table" then
      assert(type(bonusByMethod) == "table")
      local entries = bonusByMethod[time]
      if type(entries) == "table" then
        assert(type(entries) == "table")
        local placed = 0
        for _, entry in ipairs(entries) do
          if placed >= 10 then
            break
          end
          if type(entry) ~= "table" then
            fail("SAFARI_ZONE_INVALID", "safari bonus slots read as records", {})
          end
          assert(type(entry) == "table")
          local record = entry --[[@as table<string, unknown>]]
          local qualifies = true
          local requires = record.requires
          if type(requires) == "table" then
            assert(type(requires) == "table")
            for _, requirement in ipairs(requires) do
              if type(requirement) == "table" then
                assert(type(requirement) == "table")
                local req = requirement --[[@as table<string, unknown>]]
                local objectType = req.objectType
                local needed = req.level
                if isInteger(objectType) and objectType ~= 0 then
                  if not isInteger(needed) or levels[objectType] < needed then
                    qualifies = false
                  end
                end
              end
            end
          end
          if qualifies then
            local species = record.species
            local level = record.level
            if type(species) ~= "string" or species == "" or not isInteger(level) then
              fail("SAFARI_ZONE_INVALID", "safari bonus slots carry a species and level", {})
            end
            local fixed = level --[[@as integer]]
            local bonusMin = record.minLevel
            if bonusMin == nil then
              bonusMin = fixed
            end
            local bonusMax = record.maxLevel
            if bonusMax == nil then
              bonusMax = fixed
            end
            if
              not isInteger(bonusMin)
              or bonusMin < 0
              or bonusMin > 255
              or not isInteger(bonusMax)
              or bonusMax < 0
              or bonusMax > 255
            then
              fail("SAFARI_ZONE_INVALID", "safari bonus slots carry bounded levels", {})
            end
            placed = placed + 1
            result[placed] = {
              species = species,
              level = fixed,
              minLevel = bonusMin --[[@as integer]],
              maxLevel = bonusMax --[[@as integer]],
            }
          end
        end
      end
    end
  end
  return result
end

---@param areaIndex integer zero-based position in the layout set
---@param method string land|surf|oldRod|goodRod|superRod
---@param time string morning|day|night
---@return table<string, unknown>[] detached ten slots in source order
function SafariZone:encounterSlots(areaIndex, method, time)
  if not isInteger(areaIndex) or areaIndex < 0 or areaIndex > 5 then
    fail("SAFARI_ZONE_INVALID", "safari encounter slots name a layout position", { areaIndex = areaIndex })
  end
  if METHODS[method] ~= true then
    fail("SAFARI_ZONE_INVALID", "safari encounter slots name a source method", { method = method })
  end
  if TIMES[time] ~= true then
    fail("SAFARI_ZONE_INVALID", "safari encounter slots name a source time band", { time = time })
  end
  local set = self:_layoutSet()
  local areas = set.areas --[[@as table<integer, table<string, unknown>>]]
  local area = areas[areaIndex + 1]
  if type(area) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "safari encounter slots name a layout position", { areaIndex = areaIndex })
  end
  assert(type(area) == "table")
  local slots = self:_slotsForArea(set, area, method, time)
  if slots == nil then
    fail("SAFARI_ZONE_INVALID", "safari encounters carry no compiled slots for this area", {
      areaType = area.areaType,
      method = method,
      time = time,
    })
  end
  assert(type(slots) == "table")
  return slots
end

-- The changed-area comparator reads the morning encounter records
-- only (ordered species and both level bounds, every method), exactly
-- like SaveData_SafariZone_CheckAreasWithUpdatedEncounters; day and
-- night movements seat gameplay slots without raising the call.
---@param set table<string, unknown>
---@param area table<string, unknown>
---@return string?
local function morningSignature(self, set, area)
  local parts = {}
  local any = false
  for _, method in ipairs(METHOD_ORDER) do
    local slots = self:_slotsForArea(set, area, method, "morning")
    if slots ~= nil then
      any = true
      for _, slot in ipairs(slots) do
        parts[#parts + 1] = tostring(slot.species) .. ":" .. tostring(slot.minLevel) .. ":" .. tostring(slot.maxLevel)
      end
      parts[#parts + 1] = "|"
    end
  end
  if not any then
    return nil
  end
  return table.concat(parts)
end

-- Ages every type present in the personal set by the elapsed days, capped
-- at the source bound, and reports the types whose effective slots moved.
-- Ages advance once per represented type, but encounter signatures are
-- per-slot facts: two slots may carry the same type with different
-- objects, so each slot snapshots and compares against its own signature
-- while the changed-type notification deduplicates in source order.
---@param days integer
---@return table<string, unknown>
function SafariZone:_applyAging(days)
  local saved = self._saved
  assert(type(saved) == "table")
  local sets = saved.sets --[[@as table<integer, table<string, unknown>>]]
  local personal = sets[1]
  local areas = personal.areas --[[@as table<integer, table<string, unknown>>]]
  local beforeBySlot = {}
  local order = {}
  local seen = {}
  for slotIndex, area in ipairs(areas) do
    beforeBySlot[slotIndex] = morningSignature(self, personal, area)
    local areaType = area.areaType --[[@as integer]]
    if seen[areaType] ~= true then
      seen[areaType] = true
      order[#order + 1] = areaType
    end
  end
  local ages = personal.ages --[[@as table<integer, integer>]]
  for _, areaType in ipairs(order) do
    ages[areaType] = math.min(MAX_AGE, ages[areaType] + days)
  end
  local changed = {}
  local changedSeen = {}
  for slotIndex, area in ipairs(areas) do
    local areaType = area.areaType --[[@as integer]]
    if changedSeen[areaType] ~= true and morningSignature(self, personal, area) ~= beforeBySlot[slotIndex] then
      changedSeen[areaType] = true
      changed[#changed + 1] = areaType
    end
  end
  return { eligibleScan = true, changedAreas = changed, newPokemon = #changed > 0 }
end

-- Advances area ages by whole eligible days. Before the object unlock the
-- days pass with no aging, and inside a live visit they wait as the
-- deferred counter until exit applies them once.
---@param days integer
---@return table<string, unknown>
function SafariZone:advanceDays(days)
  if not isInteger(days) or days < 0 then
    fail("SAFARI_ZONE_INVALID", "safari aging advances by whole days", { days = days })
  end
  local saved = self._saved
  assert(type(saved) == "table")
  if saved.unlockLevel == 0 or days == 0 then
    return { eligibleScan = false, changedAreas = {}, newPokemon = false, deferredDays = saved.deferredDays }
  end
  if self._active then
    -- The native deferred counter is the u8 zone level passed to
    -- SafariZone_SetLevel(zoneLevel + daysElapsed): it truncates at
    -- byte width instead of saturating like the per-area ages.
    local deferred = saved.deferredDays --[[@as integer]]
    saved.deferredDays = (
      deferred + days --[[@as integer]]
    ) % 256
    return { eligibleScan = false, changedAreas = {}, newPokemon = false, deferredDays = saved.deferredDays }
  end
  local result = self:_applyAging(days --[[@as integer]])
  result.deferredDays = saved.deferredDays
  return result
end

-- Ends the live visit: the counter clears, the inactive selector takes
-- over, and deferred days apply exactly once as the exit aging. A
-- finish without a live visit re-applies the same exit state like the
-- native exit command (deferred days cannot be pending while
-- inactive, so the flush stays empty).
---@return table<string, unknown>
function SafariZone:finish()
  local saved = self._saved
  assert(type(saved) == "table")
  local deferred = saved.deferredDays --[[@as integer]]
  saved.deferredDays = 0
  saved.activeSet = 1
  local visitSteps = self._steps
  self._steps = 0
  self._balls = 0
  self._active = false
  self._visitId = nil
  self._consumed = {}
  local result = { eligibleScan = false, changedAreas = {}, newPokemon = false }
  if deferred > 0 and saved.unlockLevel ~= 0 then
    result = self:_applyAging(deferred)
  end
  result.kind = "finished"
  result.steps = visitSteps
  result.safariBalls = 0
  result.ballsRemaining = 0
  result.deferredDays = 0
  return result
end

-- Clears the transient live-visit state when the native safari system
-- flag drops outside the exit script (an ordinary warp clears only the
-- flag, leaving deferred aging and the selected set untouched). The
-- saved bucket keeps deferred days until the next admitted exit, while
-- the live counters and visit identity end so gameplay gates observe
-- the cleared system flag.
---@return table<string, unknown> detached cleared-visit facts
function SafariZone:abortVisit()
  local visitSteps = self._steps
  self._steps = 0
  self._balls = 0
  self._active = false
  self._visitId = nil
  self._consumed = {}
  return {
    kind = "aborted",
    steps = visitSteps,
    safariBalls = 0,
    ballsRemaining = 0,
    deferredDays = self._saved.deferredDays,
  }
end

-- Swaps two personal-set positions (native SwapAreasInSet): whole area
-- records move with their objects, ages stay keyed by type, and nothing
-- changes while a visit runs.
---@param first integer zero-based layout position
---@param second integer zero-based layout position
---@return table<string, unknown> the new personal layout
function SafariZone:swapAreas(first, second)
  if self._active then
    fail("SAFARI_ZONE_INVALID", "the safari layout cannot change during a visit", {})
  end
  if not isInteger(first) or not isInteger(second) or first < 0 or first > 5 or second < 0 or second > 5 then
    fail("SAFARI_ZONE_INVALID", "a safari area swap names two layout positions", { first = first, second = second })
  end
  local saved = self._saved
  assert(type(saved) == "table")
  local sets = saved.sets --[[@as table<integer, table<string, unknown>>]]
  local personal = sets[1]
  local areas = personal.areas --[[@as table<integer, table<string, unknown>>]]
  areas[first + 1], areas[second + 1] = areas[second + 1], areas[first + 1]
  self._revision = self._revision + 1
  -- The return names the personal layout just changed, never the
  -- selector-resolved layout (inactive, that is the parked set).
  return {
    setId = 0,
    areas = copyValue(personal.areas),
    ages = copyValue(personal.ages),
    activeSet = saved.activeSet,
  }
end

-- The normalized footprint facts for one known object identity.
---@param objectId integer
---@return table<string, unknown> normalized object facts
function SafariZone:objectConfig(objectId)
  return self:_objectConfig(objectId)
end

---@param objectId integer
---@return table<string, unknown> normalized object facts
function SafariZone:_objectConfig(objectId)
  if not isInteger(objectId) then
    fail("SAFARI_ZONE_INVALID", "safari objects name their source identity", { objectId = objectId })
  end
  local config = self._objectData[objectId]
  if type(config) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "safari objects name a known source object", { objectId = objectId })
  end
  assert(type(config) == "table")
  local record = config --[[@as table<string, unknown>]]
  local width = record.width
  local height = record.height
  local objectType = record.objectType
  if
    not isInteger(width)
    or not isInteger(height)
    or width < 1
    or width > AREA_CELLS
    or height < 1
    or height > AREA_CELLS
    or not isInteger(objectType)
    or objectType < 0
    or objectType > 4
  then
    fail("SAFARI_ZONE_INVALID", "safari objects carry their source footprint and type", { objectId = objectId })
  end
  local placementRequiresSurf = record.placementRequiresSurf
  local modelKey = record.modelKey
  local femaleModelKey = record.femaleModelKey
  if
    placementRequiresSurf ~= true and placementRequiresSurf ~= false
    or type(modelKey) ~= "string"
    or modelKey == ""
    or (
      femaleModelKey ~= nil and (type(femaleModelKey) ~= "string" or femaleModelKey == "" or femaleModelKey == modelKey)
    )
  then
    fail("SAFARI_ZONE_INVALID", "safari objects carry their placement bit and model identity", { objectId = objectId })
  end
  return {
    width = width,
    height = height,
    objectType = objectType,
    placementRequiresSurf = placementRequiresSurf,
    modelKey = modelKey,
    femaleModelKey = femaleModelKey,
  }
end

-- The objects this trainer may arrange now: the union of the first
-- unlock-level groups in the trainer digit's source order, enumerated
-- ascending by native identity. Level zero offers nothing.
---@return integer[] available object identities ascending
function SafariZone:availableObjectIds()
  local saved = self._saved
  assert(type(saved) == "table")
  local level = saved.unlockLevel
  assert(isInteger(level) and level >= 0 and level <= 4, "safari object unlock level is a source step")
  if level == 0 then
    return {}
  end
  local order = SafariObjectCatalog.TRAINER_OBJECT_GROUPS[self._trainerId % 10]
  assert(type(order) == "table", "every trainer digit names its group order")
  local seen, available = {}, {}
  for groupPosition = 1, level do
    for _, objectId in ipairs(SafariObjectCatalog.OBJECT_GROUPS[order[groupPosition] + 1]) do
      if not seen[objectId] then
        seen[objectId] = true
      end
    end
  end
  for objectId = 0, 23 do
    if seen[objectId] then
      available[#available + 1] = objectId
    end
  end
  return available
end

---@param objectId integer
---@return boolean available whether the object is unlocked for this trainer now
function SafariZone:_objectAvailable(objectId)
  for _, availableId in ipairs(self:availableObjectIds()) do
    if availableId == objectId then
      return true
    end
  end
  return false
end

-- Native placement result codes: 0 placeable, 1 the area is full, 2 water
-- placement is not unlocked, 3 no room on the named cell.
---@param context { areaIndex: integer, x: integer, z: integer, terrain: string?, surfing: boolean?, elevationMatches: boolean?, fits: boolean?, trainerId: integer? }
---@param objectId integer
---@param set table<string, unknown>? detached personal set to judge against instead of the live one
---@return integer
function SafariZone:placementDecision(context, objectId, set)
  if type(context) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "safari placement reads its facing-cell facts", {})
  end
  assert(type(context) == "table")
  local facts = context --[[@as table<string, unknown>]]
  local areaIndex = facts.areaIndex
  local x = facts.x
  local z = facts.z
  if not isInteger(areaIndex) or areaIndex < 0 or areaIndex > 5 or not isInteger(x) or not isInteger(z) then
    fail("SAFARI_ZONE_INVALID", "safari placement names its area and cell", {})
  end
  -- Stored anchors are area-local modulo cells (the native record
  -- stores spot % 32), so an anchor outside 32x32 names no record.
  if x < 0 or x > AREA_CELLS - 1 or z < 0 or z > AREA_CELLS - 1 then
    return 3
  end
  local config = self:_objectConfig(objectId)
  local saved = self._saved
  assert(type(saved) == "table")
  local areas
  if set ~= nil then
    areas = set.areas --[[@as table<integer, table<string, unknown>>]]
  else
    local sets = saved.sets --[[@as table<integer, table<string, unknown>>]]
    local personal = sets[1]
    areas = personal.areas --[[@as table<integer, table<string, unknown>>]]
  end
  local area = areas[areaIndex + 1]
  assert(type(area) == "table")
  local objects = area.objects --[[@as table<integer, table<string, unknown>>]]
  if #objects >= MAX_OBJECTS_PER_AREA then
    return 1
  end
  local surfing = facts.surfing == true
  local trainerId = facts.trainerId
  if trainerId == nil then
    trainerId = self._trainerId
  end
  assert(isInteger(trainerId) and trainerId >= 0, "safari placement reads its trainer identity")
  if
    surfing and not waterUnlocked(trainerId --[[@as integer]], saved.unlockLevel)
  then
    return 2
  end
  -- The native placement bit, independent of encounter affinity:
  -- surf placement matches a surfing player, land placement matches a
  -- player on foot. The per-object test reads only this class and the
  -- resolved spot verdict; terrain and elevation belong to the field
  -- interaction gate before the arrangement opens.
  local requiresSurf = config.placementRequiresSurf == true
  if requiresSurf ~= surfing then
    return 3
  end
  -- The field geometry owner's spot verdict (the native FindSpot
  -- result): an explicit refusal is authoritative even when the
  -- rectangle itself is free.
  if facts.fits == false then
    return 3
  end
  local width = config.width --[[@as integer]]
  local height = config.height --[[@as integer]]
  local xInt = x --[[@as integer]]
  local zInt = z --[[@as integer]]
  local left = xInt
  local right = xInt + width - 1
  local bottom = zInt - height + 1
  local top = zInt
  -- A wrapped edge anchor stores with its footprint spilling past
  -- the area boundary, exactly like the native spot % 32 record: no
  -- footprint-bounds ruling exists at the append seam. One-cell
  -- objects stack freely (their spot is unconditional and the
  -- append checks capacity only); larger footprints keep the
  -- occupied-cell refusal the spot searches already enforced.
  if width == 1 and height == 1 then
    return 0
  end
  for _, object in ipairs(objects) do
    if not isInteger(object.x) or not isInteger(object.z) then
      fail("SAFARI_ZONE_INVALID", "placed safari objects carry their anchor cell", {})
    end
    local existingObjectId = object.id
    local existing = isInteger(existingObjectId) and self._objectData[existingObjectId] or nil
    local eWidth = 1
    local eHeight = 1
    if type(existing) == "table" then
      assert(type(existing) == "table")
      if isInteger(existing.width) and existing.width >= 1 then
        eWidth = existing.width
      end
      if isInteger(existing.height) and existing.height >= 1 then
        eHeight = existing.height
      end
    end
    local eLeft = object.x --[[@as integer]]
    local eRight = eLeft + eWidth - 1
    local eBottom = object.z --[[@as integer]] - eHeight + 1
    local eTop = object.z --[[@as integer]]
    if left <= eRight and eLeft <= right and bottom <= eTop and eBottom <= top then
      return 3
    end
  end
  return 0
end

-- Admission facts common to placing and removing: a live personal
-- (set zero) visit on a safari map with the safari system flag
-- active. Every fact is explicit: an absent fact is never
-- permission, and no live personal-set visit means no decoration
-- at all.
---@param context table<string, unknown> facing-cell facts from the field geometry owner
local function checkVisitAdmission(self, context)
  assert(type(self._saved) == "table")
  if type(context) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "safari decoration reads its facing-cell facts", {})
  end
  assert(type(context) == "table")
  if not self._active or self._visitSet ~= 0 then
    fail("SAFARI_ZONE_INVALID", "safari objects decorate only during a personal-set visit", {
      active = self._active == true,
      setId = self._visitSet,
    })
  end
  local facts = context --[[@as table<string, unknown>]]
  if facts.onSafariMap ~= true or facts.systemActive ~= true then
    fail(
      "SAFARI_ZONE_INVALID",
      "safari objects decorate only on a safari map with the system active",
      { onSafariMap = facts.onSafariMap, systemActive = facts.systemActive }
    )
  end
end

-- Native field placement prerequisites
-- (FieldSystem_CanPlaceSafariObject): the common visit admission,
-- objects unlocked, and the facing cell at the player's elevation.
-- Removal never runs these two placement-only checks: its native
-- branch admits on the system flag, the personal set, and the faced
-- placed object alone.
---@param context table<string, unknown> facing-cell facts from the field geometry owner
local function checkPlacementAdmission(self, context)
  checkVisitAdmission(self, context)
  local saved = self._saved
  assert(type(saved) == "table")
  if saved.unlockLevel == 0 then
    fail("SAFARI_ZONE_INVALID", "safari objects place only after the object unlock", {})
  end
  local facts = context --[[@as table<string, unknown>]]
  if facts.elevationMatches ~= true then
    fail("SAFARI_ZONE_INVALID", "safari placement needs the facing cell elevation fact", {})
  end
end

-- One detached placement or removal candidate: a validated personal
-- set snapshot plus the revision and visit it was judged against.
-- Publishing is single-use and refuses once the live set or the visit
-- has moved, so a staged world can never commit over newer records.
---@class SafariZone.Candidate
---@field set table<string, unknown> detached candidate personal set
---@field private _zone SafariZone
---@field private _revision integer
---@field private _visitId string?
---@field private _published boolean
---@field private _result table<string, unknown>
---@field private _snapshot table<string, unknown> private publish copy, immune to caller edits of set
local SafariZoneCandidate = {}
SafariZoneCandidate.__index = SafariZoneCandidate

-- Whether this candidate still judges against the live records.
---@return boolean
function SafariZoneCandidate:isCurrent()
  if self._published then
    return false
  end
  local zone = self._zone
  return zone._revision == self._revision and zone._visitId == self._visitId and zone:isActive()
end

-- Publishes the candidate set through the save owner exactly once.
-- The whole bucket validates before anything installs, so a malformed
-- candidate leaves every live record untouched.
---@return table<string, unknown> the published operation result
function SafariZoneCandidate:publish()
  if self._published then
    fail("SAFARI_ZONE_INVALID", "a safari object candidate publishes exactly once", {})
  end
  if not self:isCurrent() then
    fail("SAFARI_ZONE_INVALID", "a stale safari object candidate cannot publish", {})
  end
  local zone = self._zone
  installPersonalSet(zone, validatePersonalSet(zone, self._snapshot))
  self._published = true
  return copyValue(self._result)
end

---@param zone SafariZone
---@param set table<string, unknown>
---@param result table<string, unknown>
---@return SafariZone.Candidate
local function newCandidate(zone, set, result)
  local snapshot = copyValue(set)
  -- The candidate validates at preparation, before any caller stages
  -- it against the live coverage: publication after staging then
  -- revalidates the same snapshot and cannot strand a bound layout
  -- over a refused record.
  validatePersonalSet(zone, snapshot)
  return setmetatable({
    set = set,
    _snapshot = snapshot,
    _zone = zone,
    _revision = zone._revision,
    _visitId = zone._visitId,
    _published = false,
    _result = result,
  }, SafariZoneCandidate)
end

-- Prepares one placement against a detached copy of the personal set:
-- admission, availability, the exact source height, and the native
-- decision all judge the candidate before anything publishes. A
-- refused placement prepares nothing.
---@param context { areaIndex: integer, x: integer, z: integer, y: integer, terrain: string?, surfing: boolean?, elevationMatches: boolean?, fits: boolean?, onSafariMap: boolean?, systemActive: boolean?, trainerId: integer? } resolved-anchor facts in the standing area
---@param objectId integer
---@return SafariZone.Candidate
function SafariZone:preparePlacement(context, objectId)
  assert(type(context) == "table", "safari placement reads its resolved-anchor facts")
  checkPlacementAdmission(self, context)
  -- Unknown and unavailable identities refuse before any ruling.
  self:_objectConfig(objectId)
  if not self:_objectAvailable(objectId) then
    fail(
      "SAFARI_ZONE_INVALID",
      "safari placement refuses an object this trainer has not unlocked",
      { objectId = objectId }
    )
  end
  local facts = context --[[@as table<string, unknown>]]
  local y = facts.y
  if not isInteger(y) then
    fail("SAFARI_ZONE_INVALID", "safari placement carries its exact source height", { objectId = objectId })
  end
  local set = self:personalSet()
  local decision = self:placementDecision(context, objectId, set)
  if decision ~= 0 then
    fail("SAFARI_ZONE_INVALID", "safari placement is refused for this cell", { decision = decision })
  end
  local areas = set.areas --[[@as table<integer, table<string, unknown>>]]
  local areaIndex = facts.areaIndex --[[@as integer]]
  local area = areas[areaIndex + 1]
  assert(type(area) == "table")
  local objects = area.objects --[[@as table<integer, table<string, unknown>>]]
  objects[#objects + 1] = { id = objectId, x = facts.x, y = y, z = facts.z }
  return newCandidate(self, set, { ok = true, id = objectId, x = facts.x, z = facts.z })
end

-- Places one object on the personal set after every legality fact passes;
-- a refused placement stores nothing. Routes through the same
-- candidate validation as a staged placement.
---@param context { areaIndex: integer, x: integer, z: integer, y: integer, terrain: string?, surfing: boolean?, elevationMatches: boolean?, fits: boolean?, onSafariMap: boolean?, systemActive: boolean?, trainerId: integer? }
---@param objectId integer
---@return table<string, unknown>
function SafariZone:place(context, objectId)
  return self:preparePlacement(context, objectId):publish()
end

-- Finds the stored object covering one facing cell (native
-- FieldSystem_GetFacingSafariObject): the cell lies inside the
-- object's footprint rectangle, width extending right from its
-- anchor and height extending back from its anchor row. Returns the
-- object id and its stored index, or nil identity (0xFF) when the
-- facing cell holds no object.
---@param areaIndex integer zero-based layout position
---@param x integer facing cell column inside the area, 0..31
---@param z integer facing cell row inside the area, 0..31
---@return integer objectId or 255 when no object faces the player
---@return integer? stored index when an object is found
function SafariZone:facingObject(areaIndex, x, z)
  if not isInteger(areaIndex) or areaIndex < 0 or areaIndex > 5 then
    fail("SAFARI_ZONE_INVALID", "the facing safari object names a layout position", { areaIndex = areaIndex })
  end
  if not isInteger(x) or x < 0 or x > AREA_CELLS - 1 or not isInteger(z) or z < 0 or z > AREA_CELLS - 1 then
    fail("SAFARI_ZONE_INVALID", "the facing safari object names its cell inside the area", { x = x, z = z })
  end
  local saved = self._saved
  assert(type(saved) == "table")
  local sets = saved.sets --[[@as table<integer, table<string, unknown>>]]
  local personal = sets[1]
  local areas = personal.areas --[[@as table<integer, table<string, unknown>>]]
  local area = areas[areaIndex + 1]
  assert(type(area) == "table")
  local objects = area.objects --[[@as table<integer, table<string, unknown>>]]
  local xInt = x --[[@as integer]]
  local zInt = z --[[@as integer]]
  for index, object in ipairs(objects) do
    local config = isInteger(object.id) and self._objectData[object.id] or nil
    local width = 1
    local height = 1
    if type(config) == "table" then
      if isInteger(config.width) and config.width >= 1 then
        width = config.width --[[@as integer]]
      end
      if isInteger(config.height) and config.height >= 1 then
        height = config.height --[[@as integer]]
      end
    end
    if xInt >= object.x and zInt <= object.z and xInt < object.x + width and zInt > object.z - height then
      return object.id, --[[@as integer]]
        index - 1
    end
  end
  return 255, nil
end

-- Prepares one removal against a detached copy of the personal set:
-- the named stored record leaves and the survivors compact in stored
-- order, exactly as the source removal does. Removal runs under the
-- common visit admission only -- no unlock or elevation requirement
-- attaches to taking an object back.
---@param context table<string, unknown> facing-cell facts naming areaIndex
---@param objectIndex integer zero-based stored position
---@return SafariZone.Candidate
function SafariZone:prepareRemoval(context, objectIndex)
  assert(type(context) == "table", "safari removal reads its facing-cell facts")
  checkVisitAdmission(self, context)
  local areaIndex = context.areaIndex
  if not isInteger(areaIndex) or areaIndex < 0 or areaIndex > 5 then
    fail("SAFARI_ZONE_INVALID", "safari removal names a layout position", { areaIndex = areaIndex })
  end
  local set = self:personalSet()
  local areas = set.areas --[[@as table<integer, table<string, unknown>>]]
  local area = areas[areaIndex + 1]
  assert(type(area) == "table")
  local objects = area.objects --[[@as table<integer, table<string, unknown>>]]
  if not isInteger(objectIndex) or objectIndex < 0 or objectIndex >= #objects then
    fail("SAFARI_ZONE_INVALID", "safari removal names a stored object", { objectIndex = objectIndex })
  end
  local removed = objects[objectIndex + 1]
  table.remove(objects, objectIndex + 1)
  return newCandidate(self, set, { ok = true, id = removed.id })
end

-- Removes one stored object through the candidate path.
---@param areaIndex integer zero-based layout position
---@param objectIndex integer zero-based stored position
---@param context table<string, unknown> facing-cell facts from the field geometry owner
---@return table<string, unknown>
function SafariZone:remove(areaIndex, objectIndex, context)
  assert(type(context) == "table", "safari removal reads its facing-cell facts")
  local facts = {}
  for key, value in pairs(context) do
    facts[key] = value
  end
  facts.areaIndex = areaIndex
  return self:prepareRemoval(facts, objectIndex):publish()
end

-- The area challenge reads caught provenance from the party records: the
-- stage species, caught by this trainer, met in the zone, and not hatched.
---@param stage integer
---@param facts { trainerId: integer, safariMapSection: integer, party: table<string, unknown>[] }
---@return boolean
function SafariZone:challengeCompleted(stage, facts)
  local species = CHALLENGE_SPECIES[stage]
  if species == nil then
    fail("SAFARI_ZONE_INVALID", "safari challenges name a source stage", { stage = stage })
  end
  if type(facts) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "safari challenges read their party facts", {})
  end
  assert(type(facts) == "table")
  local record = facts --[[@as table<string, unknown>]]
  local party = record.party
  if type(party) ~= "table" then
    return false
  end
  assert(type(party) == "table")
  for _, mon in ipairs(party) do
    if type(mon) == "table" and mon.species == species and mon.isEgg ~= true then
      assert(type(mon) == "table")
      local origin = mon.origin
      local egg = mon.egg
      local met = mon.met
      if
        type(origin) == "table"
        and type(egg) == "table"
        and type(met) == "table"
        and origin.trainerId == record.trainerId
        and egg.location == 0
        and met.location == record.safariMapSection
      then
        return true
      end
    end
  end
  return false
end

-- Raises the object-unlock level by a whole amount, saturating at
-- the native cap of four (the Baoba call progression increments it
-- from the phone scripts; see PhoneCall_GetScriptId_Baoba).
---@param amount integer whole unlock steps to add
---@return integer the new unlock level
function SafariZone:addUnlockLevel(amount)
  if not isInteger(amount) then
    fail("SAFARI_ZONE_INVALID", "the safari unlock level raises by a whole count", { amount = amount })
  end
  local saved = self._saved
  assert(type(saved) == "table")
  local unlockLevel = saved.unlockLevel --[[@as integer]]
  -- The native increment casts through u8 before the cap applies, so
  -- a negative amount wraps to a large byte and saturates at four.
  unlockLevel = math.min(4, (unlockLevel + amount) % 256)
  saved.unlockLevel = unlockLevel
  return unlockLevel
end

-- Snapshots the object-unlock moment in elapsed play-time minutes.
---@param totalMinutes integer
---@return integer
function SafariZone:noteUnlockTime(totalMinutes)
  if not isInteger(totalMinutes) or totalMinutes < 0 or totalMinutes > 65535 then
    fail("SAFARI_ZONE_INVALID", "the safari unlock snapshot reads play-time minutes", { minutes = totalMinutes })
  end
  self._saved.unlockTime = totalMinutes
  return totalMinutes --[[@as integer]]
end

-- Selects the next caller trigger from the source stage gates: a pending
-- caller slot blocks every selection, the test stage needs the three-hour
-- wait, later stages additionally need the national dex, and the saturated
-- clock splits at the third unlock level.
---@param facts { stage: integer, nationalDex: boolean?, playTimeMinutes: integer, pending: boolean?, pendingTriggers: table[]? }
---@return integer? trigger slot 7..11, or nil when no call is due
function SafariZone:baobaTrigger(facts)
  if type(facts) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "caller selection reads its stage facts", {})
  end
  assert(type(facts) == "table")
  local record = facts --[[@as table<string, unknown>]]
  local stage = record.stage
  local playTime = record.playTimeMinutes
  if not isInteger(stage) or not isInteger(playTime) or playTime < 0 then
    fail("SAFARI_ZONE_INVALID", "caller selection reads its stage and play time", {})
  end
  if record.pending == true then
    return nil
  end
  local pendingTriggers = record.pendingTriggers
  if type(pendingTriggers) == "table" then
    assert(type(pendingTriggers) == "table")
    for key, value in pairs(pendingTriggers) do
      if isInteger(key) and key >= 7 and key <= 11 and value == true then
        return nil
      end
      if isInteger(value) and value >= 7 and value <= 11 then
        return nil
      end
    end
  end
  local saved = self._saved
  assert(type(saved) == "table")
  local unlockLevel = saved.unlockLevel --[[@as integer]]
  if unlockLevel >= 4 then
    return nil
  end
  local stageInt = stage --[[@as integer]]
  if stageInt < 3 then
    return nil
  end
  local unlockTime = saved.unlockTime --[[@as integer]]
  -- Native SafariZone_CheckUnlockWaitPassed reads IGT minutes through
  -- a u16, so the live clock wraps at 65536 exactly like the snapshot.
  local minutes = playTime % 65536
  local delta = minutes - unlockTime
  local waitResult = 0
  if delta >= WAIT_MINUTES then
    waitResult = 1
  elseif minutes >= SATURATED_MINUTES then
    waitResult = 2
  end
  if stageInt == 3 then
    if waitResult == 0 then
      return nil
    end
    return 7
  end
  if stageInt < 6 then
    return nil
  end
  if record.nationalDex ~= true then
    return nil
  end
  if waitResult == 0 then
    return nil
  end
  if waitResult > 1 then
    if unlockLevel < 3 then
      return 11
    end
    return 10
  end
  if unlockLevel == 0 then
    return 8
  end
  if unlockLevel == 3 then
    return 10
  end
  return 9
end

-- The special-capture context a safari battle launch must carry:
-- admission proves a live visit with balls remaining before the
-- battle starts, and the context names that visit and its counter.
-- A launch without it, or with a stale visit or counter, refuses
-- before any irreversible battle effect.
---@return table<string, unknown> admitted safari capture context
function SafariZone:admitBattle()
  if not self._active then
    fail("SAFARI_ZONE_STALE", "safari battle launches admit only inside a live visit", {})
  end
  if self._balls < 1 then
    fail("SAFARI_ZONE_INVALID", "safari battle launches need a remaining safari ball", { balls = self._balls })
  end
  return { mode = "safari", sessionId = self._visitId, ballsRemainingBefore = self._balls }
end

-- Admits one battle receipt into the live visit exactly once: the visit
-- identity and safari mode must name this run, the published ball counter
-- lands once, and the continuation follows the source terminal branches
-- (balls-out return, warp to the entrance, or storage-out) by outcome.
---@param receipt table<string, unknown>
---@return table<string, unknown> continuation decision
function SafariZone:acceptBattleReceipt(receipt)
  if not self._active then
    fail("SAFARI_ZONE_STALE", "battle receipts land only inside a live safari visit", {})
  end
  if type(receipt) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "battle receipts arrive as records", {})
  end
  assert(type(receipt) == "table")
  local record = receipt --[[@as table<string, unknown>]]
  if record.sessionId == nil or tostring(record.sessionId) ~= tostring(self._visitId) then
    fail("SAFARI_ZONE_STALE", "battle receipts name another safari visit", {})
  end
  if record.mode ~= "safari" then
    fail("SAFARI_ZONE_INVALID", "battle receipts carry the safari capture mode", { mode = record.mode })
  end
  local outcomeId = record.outcomeId
  if outcomeId == nil or tostring(outcomeId) == "" then
    fail("SAFARI_ZONE_INVALID", "battle receipts carry their launch identity", {})
  end
  local key = tostring(outcomeId)
  if self._consumed[key] == true then
    fail("SAFARI_ZONE_STALE", "battle receipt was already admitted to this visit", { outcomeId = outcomeId })
  end
  local remaining = record.ballsRemaining
  if not isInteger(remaining) or remaining < 0 or remaining > self._balls then
    fail("SAFARI_ZONE_INVALID", "battle receipts carry the published safari ball counter", {
      ballsRemaining = remaining,
    })
  end
  local remainingInt = remaining --[[@as integer]]
  -- A retained catch is exactly a committer placement; a flee or a miss
  -- publishes none.
  if type(record.placements) ~= "table" then
    fail("SAFARI_ZONE_INVALID", "battle receipts carry their storage placements", {})
  end
  assert(type(record.placements) == "table", "battle receipts read their placements")
  local caught = #record.placements > 0
  self._consumed[key] = true
  self._balls = remainingInt
  local decision = {
    visitId = self._visitId,
    outcomeId = outcomeId,
    caught = caught,
    ballsRemaining = remainingInt,
    safariBallsRemaining = remainingInt,
  }
  if caught and remainingInt == 0 then
    decision.kind = "return"
    decision.script = "safari_balls_out"
  elseif not caught and remainingInt == 0 then
    decision.kind = "warp"
    decision.script = "safari_enter"
  elseif record.storageFull == true then
    -- Native priority after settlement: with balls remaining, a
    -- party and PC left completely full exits through the
    -- storage-out script, whatever the outcome was.
    decision.kind = "return"
    decision.script = "safari_storage_out"
    decision.storageFull = true
  else
    decision.kind = "return"
  end
  return decision
end

return SafariZone
