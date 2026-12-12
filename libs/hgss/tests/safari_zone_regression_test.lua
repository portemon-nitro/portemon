-- Safari zone regressions beyond the acceptance scenarios: the per-type
-- boost steps differ by object type, a two-part bonus condition needs
-- both parts met, a visit on the second local set reads that set's
-- layout, a receipt without the admitted counter is refused, and locked
-- days never accumulate behind a visit.

local Assert = require("tests.support.Assert")
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")

local T = {}

local function slot(species, level)
  return { species = species, level = level, minLevel = level, maxLevel = level }
end

local function band(species, level)
  local slots = {}
  for index = 1, 10 do
    slots[index] = slot(species, level)
  end
  return slots
end

local function encounterData()
  local areas = {}
  for areaType = 0, 11 do
    local area = { base = {}, bonus = {} }
    for _, method in ipairs({ "land", "surf", "oldRod", "goodRod", "superRod" }) do
      area.base[method] = { morning = band("CHIKORITA", 5), day = band("CHIKORITA", 5), night = band("CHIKORITA", 5) }
    end
    area.bonus.land = {
      morning = {
        {
          species = "SHEDINJA",
          level = 9,
          requires = { { objectType = 2, level = 2 }, { objectType = 3, level = 2 } },
        },
      },
    }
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
---@return table zone
local function newZone(bucket)
  return SafariZone.new({ saved = bucket, encounterData = encounterData(), objectData = objectData(), trainerId = 0 })
end

local function unlockedBucket()
  local bucket = SafariZoneSave.initial(0)
  bucket.unlockLevel = 1
  return bucket
end

-- Forest objects step later than plains objects: at area level one a
-- forest object still boosts by one, at area level two by two, while a
-- peak object at area level two still boosts by one.
function T.object_boost_steps_differ_by_object_type()
  local bucket = unlockedBucket()
  -- Area index 5 is forest in the default layout; place one tree there.
  bucket.sets[1].areas[6].objects[1] = { id = 3, x = 0, y = 0, z = 10 }
  bucket.sets[1].ages[6] = 19
  local data = encounterData()
  data.areas[6].bonus.land.morning = {
    { species = "SHEDINJA", level = 9, requires = { { objectType = 2, level = 2 } } },
  }
  local zone = SafariZone.new({ saved = bucket, encounterData = data, objectData = objectData(), trainerId = 0 })
  Assert.equal(
    zone:encounterSlots(5, "land", "morning")[1].species,
    "CHIKORITA",
    "one forest object at area level one boosts by one, below the condition"
  )
  zone:advanceDays(1)
  Assert.equal(zone:capture().sets[1].ages[6], 20, "the forest age crosses into area level two")
  Assert.equal(
    zone:encounterSlots(5, "land", "morning")[1].species,
    "SHEDINJA",
    "at area level two the same object boosts by two and seats the bonus"
  )
end

-- Both halves of a two-part bonus condition must be met: a qualifying
-- forest sum with no peak objects seats nothing, and adding a peak object
-- past its own step seats the bonus at the front only.
function T.two_part_bonus_conditions_need_every_part()
  local bucket = unlockedBucket()
  bucket.sets[1].areas[6].objects[1] = { id = 3, x = 0, y = 0, z = 10 }
  bucket.sets[1].ages[6] = 29
  local zone = newZone(bucket)
  Assert.equal(
    zone:encounterSlots(5, "land", "morning")[1].species,
    "CHIKORITA",
    "a met forest half with no peak level seats no bonus"
  )
  bucket.sets[1].areas[6].objects[2] = { id = 7, x = 4, y = 0, z = 10 }
  zone = newZone(bucket)
  Assert.equal(
    zone:encounterSlots(5, "land", "morning")[1].species,
    "CHIKORITA",
    "one peak object at area level two still sums to one"
  )
  zone:advanceDays(1)
  Assert.equal(
    zone:encounterSlots(5, "land", "morning")[1].species,
    "SHEDINJA",
    "both halves past their steps seat the bonus first"
  )
  Assert.equal(zone:encounterSlots(5, "land", "morning")[2].species, "CHIKORITA", "only the leading slot is replaced")
end

-- A visit started on the second local set reads that set's zeroed
-- layout (a fresh save clears both sets and defaults only the
-- personal one), a counterless receipt is refused without spending a
-- ball, and locked days never defer behind a visit.
function T.second_set_visit_and_counterless_receipts()
  local zone = newZone(unlockedBucket())
  local begun = zone:begin(1)
  Assert.notNil(begun.visitId, "the second-set visit publishes its identity")
  local layout = zone:activeLayout()
  Assert.equal(layout.setId, 1, "the live layout reads the second local set")
  local types = {}
  for index, area in ipairs(layout.areas) do
    types[index] = area.areaType
  end
  Assert.deepEqual(types, { 0, 0, 0, 0, 0, 0 }, "the second set opens zeroed on a fresh save")
  Assert.throws(function()
    return zone:acceptBattleReceipt({
      outcomeId = "regression-launch",
      visitId = begun.visitId,
      mode = "safari",
      result = "fled",
      placements = {},
    })
  end, "a counterless receipt is refused")
  Assert.equal(zone:safariBalls(), 30, "the refused counterless receipt spends no ball")
  zone:finish()
  Assert.equal(zone:capture().activeSet, 1, "exit selects the inactive set")
  local inactiveTypes = {}
  for index, area in ipairs(zone:activeLayout().areas) do
    inactiveTypes[index] = area.areaType
  end
  Assert.deepEqual(
    inactiveTypes,
    { 0, 0, 0, 0, 0, 0 },
    "the inactive layout resolves through the saved selector to the second set"
  )

  local locked = SafariZone.new({
    saved = SafariZoneSave.initial(0),
    encounterData = encounterData(),
    objectData = objectData(),
    trainerId = 0,
  })
  locked:begin(0)
  locked:advanceDays(3)
  Assert.equal(locked:capture().deferredDays, 0, "locked days never accumulate behind a visit")
  locked:finish()
  Assert.equal(locked:capture().sets[1].ages[0], 0, "locked exit applies no aging")
end

return { tests = T }
