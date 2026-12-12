-- Eligible aging scans for the Baoba changed-area call: the native
-- comparator reads only the morning encounter records (ordered species
-- and both level bounds, all five methods), an eligible scan is told
-- apart from a locked, zero-day, penalized, or still-deferred pass, and
-- the deferred-day counter carries the native byte width while per-area
-- ages saturate. Expected values come from the native scan in
-- SaveData_SafariZone_CheckAreasWithUpdatedEncounters.

local Assert = require("tests.support.Assert")
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")

local T = {}

local METHODS = { "land", "surf", "oldRod", "goodRod", "superRod" }

local function slot(species, level, maxLevel)
  return { species = species, level = level, minLevel = level, maxLevel = maxLevel or level }
end

local function band(species, level)
  local slots = {}
  for index = 1, 10 do
    slots[index] = slot(species, level)
  end
  return slots
end

---@param bonuses table<integer, table<string, unknown>> per-type bonus entries keyed by "method.band"
---@param landOnly boolean when true only the land tables exist
---@return table<string, unknown>
local function encounterData(bonuses, landOnly)
  local areas = {}
  for areaType = 0, 11 do
    local area = { base = {}, bonus = {} }
    for _, method in ipairs(METHODS) do
      if method == "land" or not landOnly then
        area.base[method] = { morning = band("CHIKORITA", 5), day = band("TOTODILE", 6), night = band("EEVEE", 7) }
      end
    end
    local own = bonuses[areaType] or {}
    for key, entries in pairs(own) do
      local method, bandName = key:match("^(%a+)%.(%a+)$")
      area.bonus[method] = area.bonus[method] or {}
      area.bonus[method][bandName] = entries
    end
    areas[areaType] = area
  end
  return { areas = areas }
end

local function objectData()
  return {
    [0] = { width = 1, height = 1, objectType = 1, placementRequiresSurf = false, modelKey = "saf_go01" },
    [3] = { width = 2, height = 2, objectType = 2, placementRequiresSurf = false, modelKey = "saf_to01" },
    [7] = { width = 2, height = 2, objectType = 3, placementRequiresSurf = false, modelKey = "saf_ro02" },
  }
end

---@param bucket table<string, unknown>
---@param data table<string, unknown>
---@return table zone
local function newZone(bucket, data)
  return SafariZone.new({ saved = bucket, encounterData = data, objectData = objectData(), trainerId = 0 })
end

local function unlockedBucket()
  local bucket = SafariZoneSave.initial(0)
  bucket.unlockLevel = 1
  return bucket
end

-- Two plains objects at plains age nine sum to level two; the day
-- crossing to age ten steps the boost and seats the bonus. Returns the
-- bucket pre-aged at nine with the two objects in the plains slot.
---@return table<string, unknown>
local function plainsBucket()
  local bucket = unlockedBucket()
  bucket.sets[1].areas[1].objects[1] = { id = 0, x = 0, y = 0, z = 10 }
  bucket.sets[1].areas[1].objects[2] = { id = 0, x = 1, y = 0, z = 10 }
  bucket.sets[1].ages[0] = 9
  return bucket
end

local PLAINS_BONUS = { species = "SHEDINJA", level = 9, requires = { { objectType = 1, level = 4 } } }

-- A morning-only slot change is the call's whole trigger: seating the
-- same bonus in the day band only changes gameplay slots but must not
-- report a changed area, while the morning seating reports the type.
function T.morning_changes_flag_the_area_and_day_only_changes_do_not()
  local morning = newZone(plainsBucket(), encounterData({ [0] = { ["land.morning"] = { PLAINS_BONUS } } }))
  local morningResult = morning:advanceDays(1)
  Assert.equal(morningResult.eligibleScan, true, "a positive unlocked scan is eligible")
  Assert.deepEqual(morningResult.changedAreas, { 0 }, "the morning change names the plains type")
  Assert.equal(morningResult.newPokemon, true, "a nonempty morning change raises the new-encounter fact")

  local day = newZone(plainsBucket(), encounterData({ [0] = { ["land.day"] = { PLAINS_BONUS } } }))
  local dayResult = day:advanceDays(1)
  Assert.equal(
    day:encounterSlots(0, "land", "day")[1].species,
    "SHEDINJA",
    "the day bonus still seats for gameplay on its own band"
  )
  Assert.equal(dayResult.eligibleScan, true, "the day-only pass is still an eligible scan")
  Assert.deepEqual(dayResult.changedAreas, {}, "a day-only change never flags the area for the morning call")
  Assert.equal(dayResult.newPokemon, false, "a day-only change raises no new-encounter fact")
end

-- The comparator reads both level bounds: a bonus slot with the same
-- species and minimum as the base slot it replaces, but a higher
-- maximum, is a changed morning record.
function T.both_level_bounds_participate_in_the_morning_comparison()
  local sameFront = {
    species = "CHIKORITA",
    level = 5,
    minLevel = 5,
    maxLevel = 9,
    requires = { { objectType = 1, level = 4 } },
  }
  local zone = newZone(plainsBucket(), encounterData({ [0] = { ["land.morning"] = { sameFront } } }))
  local result = zone:advanceDays(1)
  local seated = zone:encounterSlots(0, "land", "morning")[1]
  Assert.equal(seated.maxLevel, 9, "the seated bonus publishes its own maximum level bound")
  Assert.deepEqual(result.changedAreas, { 0 }, "a maximum-bound-only change flags the area")
end

-- Eligible is not the same as changed: locked days, a zero-day pass,
-- and days still deferred behind a visit never report eligible, an
-- unchanged eligible scan reports eligible with an empty list, and the
-- exit flush applies deferred days exactly once as its own eligible
-- scan (or none when nothing was deferred).
function T.eligible_scans_are_distinct_from_noop_and_deferred_passes()
  local plain = encounterData({})
  local locked = SafariZone.new({
    saved = SafariZoneSave.initial(0),
    encounterData = plain,
    objectData = objectData(),
    trainerId = 0,
  })
  Assert.equal(locked:advanceDays(3).eligibleScan, false, "locked days are not an eligible scan")
  Assert.equal(locked:advanceDays(0).eligibleScan, false, "a zero-day pass is not an eligible scan")

  local bare = newZone(unlockedBucket(), plain)
  local bareResult = bare:advanceDays(2)
  Assert.equal(bareResult.eligibleScan, true, "an unchanged unlocked pass is still eligible")
  Assert.deepEqual(bareResult.changedAreas, {}, "an unchanged eligible scan names no area")
  Assert.equal(bareResult.newPokemon, false, "an unchanged eligible scan raises nothing")

  local deferred = newZone(plainsBucket(), encounterData({ [0] = { ["land.morning"] = { PLAINS_BONUS } } }))
  deferred:begin(0)
  local during = deferred:advanceDays(1)
  Assert.equal(during.eligibleScan, false, "days deferred behind a visit are not an eligible scan yet")
  Assert.deepEqual(during.changedAreas, {}, "deferred days report no change mid-visit")
  local flushed = deferred:finish()
  Assert.equal(flushed.eligibleScan, true, "the deferred flush on exit is the eligible scan")
  Assert.deepEqual(flushed.changedAreas, { 0 }, "the flushed day reports the crossing it applied")

  local quiet = newZone(unlockedBucket(), plain)
  quiet:begin(0)
  Assert.equal(quiet:finish().eligibleScan, false, "an exit with nothing deferred runs no scan")
end

-- Several morning changes report their distinct area types in layout
-- iteration order, and a missing non-land method table does not hide a
-- land morning change: the native loop still reads every method and
-- the area flags once.
function T.changed_areas_are_distinct_types_in_layout_order_across_methods()
  local bucket = plainsBucket()
  -- The forest slot (layout position five, type six) crosses with one
  -- tree when its age steps from nineteen to twenty.
  bucket.sets[1].areas[6].objects[1] = { id = 3, x = 0, y = 0, z = 10 }
  bucket.sets[1].ages[6] = 19
  local forestBonus = { species = "SHEDINJA", level = 9, requires = { { objectType = 2, level = 2 } } }
  local data = encounterData({
    [0] = { ["land.morning"] = { PLAINS_BONUS } },
    [6] = { ["land.morning"] = { forestBonus } },
  }, true)
  local zone = newZone(bucket, data)
  local result = zone:advanceDays(1)
  Assert.equal(result.eligibleScan, true, "the crossing day is an eligible scan")
  Assert.deepEqual(result.changedAreas, { 0, 6 }, "both crossings report their types once, in layout order")
end

-- The deferred counter truncates at the native byte width when days
-- accumulate behind a visit, while the flushed per-area ages saturate
-- at the byte bound instead of wrapping.
function T.deferred_days_truncate_at_the_native_width_and_ages_saturate()
  local bucket = unlockedBucket()
  bucket.sets[1].ages[0] = 250
  local zone = newZone(bucket, encounterData({}))
  zone:begin(0)
  Assert.equal(zone:advanceDays(200).deferredDays, 200, "deferred days accumulate behind the visit")
  Assert.equal(zone:advanceDays(100).deferredDays, 44, "three hundred deferred days truncate at the byte width")
  zone:finish()
  Assert.equal(zone:capture().sets[1].ages[0], 255, "the flushed ages saturate at the bound, never wrap")

  local capped = newZone((function()
    local saturated = unlockedBucket()
    saturated.sets[1].ages[0] = 254
    return saturated
  end)(), encounterData({}))
  local result = capped:advanceDays(5)
  Assert.equal(capped:capture().sets[1].ages[0], 255, "direct aging saturates the area age at the bound")
  Assert.equal(result.eligibleScan, true, "the saturating pass was still an eligible scan")
end

-- Two slots may carry the same terrain type with different
-- objects (native replacement clears only the chosen slot). Aging
-- advances the shared type age exactly once, compares every slot
-- against its own pre-aging signature, and deduplicates the
-- changed-type notification: a plain second slot never false-flags
-- against the first slot's boosted signature, and a crossing in
-- either slot reports the type exactly once.
function T.repeated_type_slots_age_once_and_compare_per_slot()
  local data = encounterData({ [0] = { ["land.morning"] = { PLAINS_BONUS } } })

  local crossingFirst = unlockedBucket()
  crossingFirst.sets[1].areas[1].objects[1] = { id = 0, x = 0, y = 0, z = 10 }
  crossingFirst.sets[1].areas[1].objects[2] = { id = 0, x = 1, y = 0, z = 10 }
  crossingFirst.sets[1].areas[2].areaType = 0
  crossingFirst.sets[1].ages[0] = 9
  local firstZone = newZone(crossingFirst, data)
  local first = firstZone:advanceDays(1)
  Assert.deepEqual(first.changedAreas, { 0 }, "the crossing slot reports the repeated type exactly once")
  Assert.equal(firstZone:capture().sets[1].ages[0], 10, "the repeated type ages exactly once, by the elapsed days")

  local crossingSecond = unlockedBucket()
  crossingSecond.sets[1].areas[2].areaType = 0
  crossingSecond.sets[1].areas[2].objects[1] = { id = 0, x = 0, y = 0, z = 10 }
  crossingSecond.sets[1].areas[2].objects[2] = { id = 0, x = 1, y = 0, z = 10 }
  crossingSecond.sets[1].areas[1].objects[1] = { id = 0, x = 5, y = 0, z = 5 }
  crossingSecond.sets[1].ages[0] = 9
  local secondZone = newZone(crossingSecond, data)
  local second = secondZone:advanceDays(1)
  Assert.deepEqual(second.changedAreas, { 0 }, "a crossing only in the second slot still reports the type once")
  Assert.equal(secondZone:capture().sets[1].ages[0], 10, "the repeated type still ages exactly once")

  local neitherCrosses = unlockedBucket()
  neitherCrosses.sets[1].areas[2].areaType = 0
  neitherCrosses.sets[1].areas[1].objects[1] = { id = 0, x = 5, y = 0, z = 5 }
  neitherCrosses.sets[1].ages[0] = 9
  local calmZone = newZone(neitherCrosses, data)
  local calm = calmZone:advanceDays(1)
  Assert.deepEqual(
    calm.changedAreas,
    {},
    "differing per-slot signatures never false-flag against the sibling slot"
  )
  Assert.equal(calm.newPokemon, false, "no crossing means no new-encounter fact for the repeated type")
end

return { tests = T }
