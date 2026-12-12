-- Safari progression and the Baoba caller: trigger selection follows the
-- native stage gates, the three-hour in-game-time wait and its saturated
-- clock branch, a pending trigger blocks any new selection, day aging
-- raises the new-encounter trigger only when slots actually change, and
-- the area challenge reads caught provenance from the party records.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")

local T = {}

local loadZoneOk, SafariZone = pcall(require, "libs.hgss.src.field.SafariZone")
local loadSaveOk, SafariZoneSave = pcall(require, "libs.hgss.src.save.SafariZoneSave")

local function zoneModule()
  Assert.isTrue(
    loadZoneOk and SafariZone ~= nil,
    "a safari zone owner exists at libs.hgss.src.field.SafariZone answering progression, aging and caller facts"
  )
  return SafariZone
end

local function saveModule()
  Assert.isTrue(
    loadSaveOk and SafariZoneSave ~= nil,
    "a safari save owner exists at libs.hgss.src.save.SafariZoneSave seeding the persisted bucket"
  )
  return SafariZoneSave
end

local function slot(species, level)
  return { species = species, level = level, minLevel = level, maxLevel = level }
end

local function band(firstSpecies, firstLevel)
  local slots = {}
  local species = { firstSpecies, "TOTODILE", "EEVEE", "SHEDINJA" }
  for index = 1, 10 do
    slots[index] = slot(species[(index - 1) % 4 + 1], firstLevel + index - 1)
  end
  return slots
end

local function encounterData()
  local areas = {}
  for areaType = 0, 11 do
    local area = { base = {}, bonus = {} }
    area.base.land = { morning = band("CHIKORITA", 5), day = band("TOTODILE", 6), night = band("EEVEE", 7) }
    area.base.surf = { morning = band("CHIKORITA", 10), day = band("CHIKORITA", 10), night = band("CHIKORITA", 10) }
    area.base.oldRod = { morning = band("CHIKORITA", 3), day = band("CHIKORITA", 3), night = band("CHIKORITA", 3) }
    area.base.goodRod = { morning = band("TOTODILE", 8), day = band("TOTODILE", 8), night = band("TOTODILE", 8) }
    area.base.superRod = { morning = band("EEVEE", 13), day = band("EEVEE", 13), night = band("EEVEE", 13) }
    area.bonus.land = {
      morning = { { species = "SHEDINJA", level = 9, requires = { { objectType = 1, level = 4 } } } },
    }
    areas[areaType] = area
  end
  return { areas = areas }
end

local function objectData()
  return {
    [0] = { width = 1, height = 1, objectType = 1, placementRequiresSurf = false, modelKey = "saf_go01" },
  }
end

---@param bucket table<string, unknown>
---@return table zone restored from the bucket
local function newZone(bucket)
  local Zone = zoneModule()
  saveModule()
  local args = { saved = bucket, encounterData = encounterData(), objectData = objectData(), trainerId = 0 }
  if type(Zone.new) == "function" then
    return Zone.new(args)
  end
  Assert.isTrue(type(Zone.restore) == "function", "the safari zone owner constructs from a saved bucket")
  return Zone.restore(bucket, args)
end

---@param unlockLevel integer
---@param unlockTime integer?
---@return table zone with the given object unlock facts
local function zoneWithUnlock(unlockLevel, unlockTime)
  local bucket = saveModule().initial(0)
  bucket.unlockLevel = unlockLevel
  bucket.unlockTime = unlockTime or 0
  return newZone(bucket)
end

local function fieldOf(record, names)
  for _, name in ipairs(names) do
    if type(record) == "table" and record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

---@param zone table
---@param facts table<string, unknown>
---@return integer? the selected caller trigger slot, if any
local function triggerOf(zone, facts)
  local merged = { nationalDex = true, pending = false, pendingTriggers = {} }
  for key, value in pairs(facts) do
    merged[key] = value
  end
  local raw = zone:baobaTrigger(merged)
  if type(raw) == "table" then
    raw = fieldOf(raw, { "slot", "trigger", "slotId", "triggerSlot" })
  end
  if raw == false then
    return nil
  end
  return raw
end

local function changedAreasOf(result)
  local changed = fieldOf(result, { "changedAreas", "areasChanged" })
  if type(changed) == "table" then
    return changed
  end
  return {}
end

local function newPokemonOf(result)
  if fieldOf(result, { "newPokemon", "encountersChanged", "slotsChanged" }) == true then
    return true
  end
  if type(fieldOf(result, { "changedAreas", "areasChanged" })) == "table" then
    return #changedAreasOf(result) > 0
  end
  return false
end

-- Trigger selection: pending slots block everything, the test stage needs
-- the three-hour wait, later stages additionally need the national dex,
-- the arrangement triggers step by unlock level, and the saturated clock
-- branch splits memory loss from even-more-objects at unlock level three.
function T.baoba_selection_follows_stage_dex_wait_and_saturation_rules()
  local ready = { stage = 3, playTimeMinutes = 180 }
  Assert.equal(triggerOf(zoneWithUnlock(0), ready), 7, "stage three past the wait selects the next-test trigger")
  Assert.isNil(
    triggerOf(zoneWithUnlock(0), { stage = 3, playTimeMinutes = 179 }),
    "stage three inside the three-hour wait stays silent"
  )
  Assert.isNil(
    triggerOf(zoneWithUnlock(0), { stage = 2, playTimeMinutes = 99999 }),
    "a stage below three never selects a trigger"
  )
  Assert.isNil(
    triggerOf(zoneWithUnlock(4), { stage = 6, playTimeMinutes = 9999 }),
    "a completed arrangement at unlock level four never selects a trigger"
  )
  Assert.isNil(
    triggerOf(zoneWithUnlock(0), { stage = 4, playTimeMinutes = 9999 }),
    "the intermediate test stages select nothing"
  )
  Assert.isNil(
    triggerOf(zoneWithUnlock(0), { stage = 6, nationalDex = false, playTimeMinutes = 9999 }),
    "later stages stay silent without the national dex"
  )
  Assert.isNil(
    triggerOf(zoneWithUnlock(3), { stage = 6, playTimeMinutes = 179 }),
    "later stages inside the wait stay silent"
  )

  Assert.equal(
    triggerOf(zoneWithUnlock(0), { stage = 6, playTimeMinutes = 180 }),
    8,
    "unlock level zero past the wait selects the arrangement trigger"
  )
  Assert.equal(
    triggerOf(zoneWithUnlock(1), { stage = 6, playTimeMinutes = 180 }),
    9,
    "unlock level one past the wait selects the more-objects trigger"
  )
  Assert.equal(
    triggerOf(zoneWithUnlock(2), { stage = 6, playTimeMinutes = 180 }),
    9,
    "unlock level two past the wait selects the more-objects trigger"
  )
  Assert.equal(
    triggerOf(zoneWithUnlock(3), { stage = 6, playTimeMinutes = 180 }),
    10,
    "unlock level three past the wait selects the even-more-objects trigger"
  )

  -- Saturated clock: play time at the display limit with the wait not yet
  -- elapsed since the unlock snapshot takes the memory-loss branch.
  Assert.equal(
    triggerOf(zoneWithUnlock(2, 59850), { stage = 6, playTimeMinutes = 59999 }),
    11,
    "a saturated clock below unlock level three selects the memory-loss trigger"
  )
  Assert.equal(
    triggerOf(zoneWithUnlock(3, 59850), { stage = 6, playTimeMinutes = 59999 }),
    10,
    "a saturated clock at unlock level three selects the even-more-objects trigger"
  )
  Assert.equal(
    triggerOf(zoneWithUnlock(0, 59850), { stage = 3, playTimeMinutes = 59999 }),
    7,
    "the next-test stage selects regardless of the saturated branch"
  )

  -- The native wait check reads IGT minutes through a u16: a clock
  -- past the wrap compares at its wrapped value, so 180 elapsed
  -- unwrapped minutes across the wrap are a negative native delta
  -- and select nothing.
  Assert.isNil(
    triggerOf(zoneWithUnlock(0, 65436), { stage = 6, playTimeMinutes = 65616 }),
    "play time wraps at the native u16 width before the wait comparison"
  )
end

-- Selection is a pure read of the facts: repeated ticks return the same
-- trigger, and any pending caller trigger blocks a new selection so no
-- call is ever raised twice.
function T.a_pending_baoba_trigger_blocks_new_selection()
  local zone = zoneWithUnlock(0, 600)
  local facts = { stage = 3, playTimeMinutes = 780 }
  Assert.equal(triggerOf(zone, facts), 7, "the first ready tick selects the next-test trigger")
  Assert.equal(triggerOf(zone, facts), 7, "an identical tick reselects the same trigger without consuming it")
  Assert.isNil(
    triggerOf(zone, { stage = 3, playTimeMinutes = 780, pending = true, pendingTriggers = { 7 } }),
    "a pending trigger blocks the next-test selection"
  )
  Assert.isNil(
    triggerOf(zoneWithUnlock(0, 600), { stage = 6, playTimeMinutes = 780, pending = true, pendingTriggers = { 11 } }),
    "any pending caller trigger blocks every later selection"
  )

  zone:noteUnlockTime(90)
  Assert.equal(zone:capture().unlockTime, 90, "the unlock snapshot stores play time in minutes")
  Assert.equal(
    triggerOf(zone, { stage = 3, playTimeMinutes = 269 }),
    nil,
    "179 minutes after the new snapshot stays inside the wait"
  )
  Assert.equal(triggerOf(zone, { stage = 3, playTimeMinutes = 270 }), 7, "180 minutes after the snapshot passes")
end

-- Day aging raises the new-encounter fact only when an effective slot
-- actually changes: a bare age step, a locked zone and deferred active
-- days stay silent, while crossing an object-boost threshold reports the
-- changed area types on the day it applies.
function T.aging_reports_new_encounters_only_when_slots_actually_change()
  local bucket = saveModule().initial(0)
  bucket.unlockLevel = 1
  bucket.sets[1].areas[1].objects[1] = { id = 0, x = 0, y = 0, z = 10 }
  bucket.sets[1].areas[1].objects[2] = { id = 0, x = 1, y = 0, z = 10 }
  bucket.sets[1].ages[0] = 9
  local zone = newZone(bucket)
  local changed = zone:advanceDays(1)
  Assert.isTrue(newPokemonOf(changed), "crossing the boost threshold reports new encounters")
  Assert.deepEqual(changedAreasOf(changed), { 0 }, "the changed report names the plains type")

  local bare = newZone((function()
    local unlocked = saveModule().initial(0)
    unlocked.unlockLevel = 1
    return unlocked
  end)())
  local bareResult = bare:advanceDays(3)
  Assert.isFalse(newPokemonOf(bareResult), "a bare age increment with unchanged slots raises nothing")
  Assert.deepEqual(changedAreasOf(bareResult), {}, "a bare age increment names no changed area")

  local locked = newZone(saveModule().initial(0))
  Assert.isFalse(newPokemonOf(locked:advanceDays(3)), "a locked zone reports nothing for elapsed days")

  local deferredBucket = saveModule().initial(0)
  deferredBucket.unlockLevel = 1
  deferredBucket.sets[1].areas[1].objects[1] = { id = 0, x = 0, y = 0, z = 10 }
  deferredBucket.sets[1].areas[1].objects[2] = { id = 0, x = 1, y = 0, z = 10 }
  deferredBucket.sets[1].ages[0] = 9
  local deferred = newZone(deferredBucket)
  deferred:begin(0)
  Assert.isFalse(newPokemonOf(deferred:advanceDays(1)), "deferred days raise nothing while the visit runs")
  Assert.isTrue(newPokemonOf(deferred:finish()), "the deferred day reports its change when the visit exits")
end

local function caughtMon(factory, species, overrides)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 9 }))
  mon.species = species
  mon.origin.trainerId = 1234
  mon.egg.location = 0
  mon.met.location = 777
  mon.isEgg = false
  for key, value in pairs(overrides or {}) do
    if key == "otTrainerId" then
      mon.origin.trainerId = value
    elseif key == "eggLocation" then
      mon.egg.location = value
    elseif key == "metLocation" then
      mon.met.location = value
    elseif key == "isEgg" then
      mon.isEgg = value
    end
  end
  return mon
end

local function challengeOf(zone, stage, party)
  local raw = zone:challengeCompleted(stage, { trainerId = 1234, safariMapSection = 777, party = party })
  if type(raw) == "table" then
    return fieldOf(raw, { "completed", "challengeCompleted", "done" }) == true
  end
  return raw == true
end

-- The challenge stages read caught provenance: the right species from the
-- trainer themself, met in the zone and not hatched there. Species
-- possession alone, another trainer's mon, an egg, or the wrong stage all
-- stay incomplete.
function T.challenge_completion_reads_caught_provenance()
  local zone = zoneWithUnlock(1)
  local factory = CatalogFixture.makeFactory(0x5A17, CatalogFixture.makeCatalog())
  local properGeodude = caughtMon(factory, "GEODUDE")
  Assert.isTrue(challengeOf(zone, 0, { properGeodude }), "a self-caught zone geodude completes the first stage")
  Assert.isFalse(
    challengeOf(zone, 0, { caughtMon(factory, "GEODUDE", { otTrainerId = 9999 }) }),
    "another trainer's geodude completes nothing"
  )
  Assert.isFalse(
    challengeOf(zone, 0, { caughtMon(factory, "GEODUDE", { metLocation = 776 }) }),
    "a geodude met outside the zone completes nothing"
  )
  Assert.isFalse(
    challengeOf(zone, 0, { caughtMon(factory, "GEODUDE", { eggLocation = 5 }) }),
    "a geodude hatched in the zone completes nothing"
  )
  Assert.isFalse(challengeOf(zone, 0, { caughtMon(factory, "GEODUDE", { isEgg = true }) }), "an egg completes nothing")
  Assert.isFalse(
    challengeOf(zone, 0, { caughtMon(factory, "SANDSHREW") }),
    "the second species does not complete the first stage"
  )
  Assert.isFalse(challengeOf(zone, 0, {}), "an empty party completes nothing")
  Assert.isFalse(challengeOf(zone, 1, { properGeodude }), "the first species does not complete the second stage")
  Assert.isTrue(
    challengeOf(zone, 1, { properGeodude, caughtMon(factory, "SANDSHREW") }),
    "a self-caught zone sandshrew completes the second stage"
  )
end

return { tests = T }
