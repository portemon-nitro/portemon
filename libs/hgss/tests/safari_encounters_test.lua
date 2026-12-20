-- Safari encounter slots and aging: every area publishes ten fixed-level
-- slots per method and time band, bonus slots replace the leading base
-- slots only when the summed object-type level reaches the source unlock
-- condition, day aging caps at the source byte bound, defers inside a
-- visit and applies on exit, and the encounter service draws one corrected
-- slot with no level roll before generation.

local Assert = require("tests.support.Assert")
local Fixture = require("libs.hgss.tests.encounter_fixture")

local T = {}

local loadZoneOk, SafariZone = pcall(require, "libs.hgss.src.field.SafariZone")
local loadSaveOk, SafariZoneSave = pcall(require, "libs.hgss.src.save.SafariZoneSave")

local function zoneModule()
  Assert.isTrue(
    loadZoneOk and SafariZone ~= nil,
    "a safari zone owner exists at libs.hgss.src.field.SafariZone resolving age, objects and encounter slots"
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

local METHODS = { "land", "surf", "oldRod", "goodRod", "superRod" }
local TIMES = { "morning", "day", "night" }

local function slot(species, level)
  return { species = species, level = level, minLevel = level, maxLevel = level }
end

-- Ten fixed-level base slots per method and band, built from the four
-- fixture species so a wrong table is visible in the first returned slot.
local function band(firstSpecies, firstLevel)
  local species = { firstSpecies, "TOTODILE", "EEVEE", "SHEDINJA" }
  local slots = {}
  for index = 1, 10 do
    slots[index] = slot(species[(index - 1) % 4 + 1], firstLevel + index - 1)
  end
  return slots
end

local function areaData()
  local area = { base = {}, bonus = {} }
  area.base.land = { morning = band("CHIKORITA", 5), day = band("TOTODILE", 6), night = band("EEVEE", 7) }
  area.base.surf = {
    morning = band("CHIKORITA", 10),
    day = band("CHIKORITA", 10),
    night = band("CHIKORITA", 10),
  }
  area.base.oldRod = { morning = band("CHIKORITA", 3), day = band("CHIKORITA", 3), night = band("CHIKORITA", 3) }
  area.base.goodRod = { morning = band("TOTODILE", 8), day = band("TOTODILE", 8), night = band("TOTODILE", 8) }
  area.base.superRod = { morning = band("EEVEE", 13), day = band("EEVEE", 13), night = band("EEVEE", 13) }
  -- One bonus seat for the plains land morning table: a shedinja at level
  -- nine once plains-type objects sum to level four.
  area.bonus.land = {
    morning = { { species = "SHEDINJA", level = 9, requires = { { objectType = 1, level = 4 } } } },
  }
  return area
end

local function encounterData()
  local areas = {}
  for areaType = 0, 11 do
    areas[areaType] = areaData()
  end
  -- The forest tables open on a different species so position and type
  -- selection are distinguishable.
  areas[6].base.land.morning = band("TOTODILE", 6)
  return { areas = areas }
end

local function objectData()
  return {
    [0] = { width = 1, height = 1, objectType = 1, placementRequiresSurf = false, modelKey = "saf_go01" },
    [3] = { width = 2, height = 2, objectType = 2, placementRequiresSurf = false, modelKey = "saf_to01" },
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

local function unlockedBucket()
  local bucket = saveModule().initial(0)
  bucket.unlockLevel = 1
  return bucket
end

local function fieldOf(record, names)
  for _, name in ipairs(names) do
    if type(record) == "table" and record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

local function slotsOf(zone, areaIndex, method, time)
  local raw = zone:encounterSlots(areaIndex, method, time)
  Assert.isTrue(type(raw) == "table", "encounter slots publish as value records")
  local slots = {}
  for index, entry in ipairs(raw) do
    Assert.isTrue(type(entry) == "table", "each encounter slot is a value record")
    slots[index] = {
      species = fieldOf(entry, { "species", "speciesKey" }),
      minLevel = fieldOf(entry, { "minLevel", "lvlmin", "levelMin", "level", "min" }),
      maxLevel = fieldOf(entry, { "maxLevel", "lvlmax", "levelMax", "level", "max" }),
    }
  end
  return slots
end

local function agesOf(zone)
  -- Ages live on the personal set; after exit the active layout
  -- resolves through the saved selector to the second set, so the
  -- personal snapshot is the aging authority here.
  local layout = zone:personalSet()
  local ages = fieldOf(layout, { "ages", "areaLevels", "levels" })
  Assert.isTrue(type(ages) == "table", "the layout publishes ages keyed by area type")
  return ages
end

local function changedAreasOf(result)
  Assert.isTrue(type(result) == "table", "aging publishes a value result")
  local changed = fieldOf(result, { "changedAreas", "areasChanged", "changed" })
  if type(changed) == "table" then
    return changed
  end
  if changed == true or fieldOf(result, { "newPokemon", "encountersChanged" }) == true then
    return { 0 }
  end
  return {}
end

local function queueStream(values)
  local stream = { count = 0, labels = {}, values = values, index = 1 }
  local function draw(label)
    Assert.isTrue(type(label) == "string" and label ~= "", "every safari draw carries a non-empty label")
    stream.count = stream.count + 1
    stream.labels[stream.count] = label
    local value = stream.values[stream.index]
    Assert.isTrue(value ~= nil, "the scripted safari draw stream is not exhausted")
    stream.index = stream.index + 1
    return value
  end
  function stream.nextU16(a, b)
    if a == stream then
      return draw(b)
    end
    return draw(a)
  end
  function stream.draw(label)
    return draw(label)
  end
  return setmetatable(stream, {
    __call = function(_, label)
      return draw(label)
    end,
  })
end

local function encounterService()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local Catalog = Fixture.requirePresent(
    "libs.hgss.src.encounters.HgssEncounterCatalog",
    "validated encounter-table lookup owns ordered slots"
  )
  local Service = Fixture.requirePresent(
    "libs.hgss.src.encounters.HgssEncounterService",
    "encounter opportunity and retained preparation"
  )
  local WildMonFactory =
    Fixture.requirePresent("libs.hgss.src.encounters.WildMonFactory", "source wild identity and held-item generation")
  local monCatalog = CatalogFixture.makeCatalog()
  return Service.new({
    catalog = Catalog.new(Fixture.vectorCatalog()),
    wildFactory = WildMonFactory.new({
      catalog = monCatalog,
      items = ItemFixture.makeCatalog(),
      charmap = CatalogFixture.CHARMAP,
      games = CatalogFixture.GAMES,
      languages = CatalogFixture.LANGUAGES,
      game = "soulsilver",
      language = "english",
    }),
    levelOf = Fixture.levelProvider(monCatalog),
  })
end

-- Every method and band of the plains area carries ten fixed-level slots
-- in source order, and the forest position resolves its own type table.
function T.slots_cover_every_method_and_time_band_with_fixed_levels()
  local zone = newZone(unlockedBucket())
  for _, method in ipairs(METHODS) do
    for _, time in ipairs(TIMES) do
      local slots = slotsOf(zone, 0, method, time)
      Assert.equal(#slots, 10, method .. " at " .. time .. " carries ten safari slots")
      for index, entry in ipairs(slots) do
        Assert.isTrue(type(entry.species) == "string", "each safari slot names its species")
        Assert.equal(entry.minLevel, entry.maxLevel, "safari slot " .. index .. " carries one fixed level")
      end
    end
  end
  local morning = slotsOf(zone, 0, "land", "morning")
  Assert.equal(morning[1].species, "CHIKORITA", "the land morning table opens on its first base slot")
  Assert.equal(morning[1].minLevel, 5, "the first land morning slot carries its fixed level")
  Assert.equal(morning[3].species, "EEVEE", "the third land morning slot keeps source order")
  Assert.equal(morning[3].minLevel, 7, "the third land morning slot carries its fixed level")
  local day = slotsOf(zone, 0, "land", "day")
  Assert.equal(day[1].species, "TOTODILE", "the day band resolves its own slot table")
  Assert.equal(day[1].minLevel, 6, "the day band carries its own fixed level")
  local surf = slotsOf(zone, 0, "surf", "morning")
  Assert.equal(surf[1].minLevel, 10, "the surf table carries its water levels")
  local rod = slotsOf(zone, 0, "superRod", "night")
  Assert.equal(rod[1].species, "EEVEE", "the super rod table resolves through the rod methods")
  Assert.equal(rod[1].minLevel, 13, "the super rod table carries its fixed level")

  local forest = slotsOf(zone, 5, "land", "morning")
  Assert.equal(forest[1].species, "TOTODILE", "the sixth position resolves the forest type table, not the plains table")
end

-- Two plains objects at plains age nine sum to level two (the first
-- boost step is still one per object), below the bonus condition of
-- four; one more day crosses the step at age ten, sums to four, and
-- replaces only the leading slot. With no objects the same aging changes
-- no slot.
function T.object_boost_thresholds_replace_slots_only_when_the_type_level_is_met()
  local bucket = unlockedBucket()
  bucket.sets[1].areas[1].objects[1] = { id = 0, x = 0, y = 0, z = 10 }
  bucket.sets[1].areas[1].objects[2] = { id = 0, x = 1, y = 0, z = 10 }
  bucket.sets[1].ages[0] = 9
  local zone = newZone(bucket)
  local before = slotsOf(zone, 0, "land", "morning")
  Assert.equal(before[1].species, "CHIKORITA", "below the object level condition the base slot stands")

  local result = zone:advanceDays(1)
  Assert.equal(agesOf(zone)[0], 10, "one eligible day ages the plains type by one")
  local after = slotsOf(zone, 0, "land", "morning")
  Assert.equal(after[1].species, "SHEDINJA", "meeting the condition seats the bonus species first")
  Assert.equal(after[1].minLevel, 9, "the bonus slot carries its fixed level")
  Assert.equal(after[2].species, before[2].species, "only the leading slot is replaced by one bonus")
  Assert.equal(after[2].minLevel, before[2].minLevel, "the second slot keeps its base level")
  local changed = changedAreasOf(result)
  local sawPlains = false
  for _, areaType in ipairs(changed) do
    sawPlains = sawPlains or areaType == 0
  end
  Assert.isTrue(sawPlains, "crossing the threshold reports the plains area as changed")

  local bare = newZone(unlockedBucket())
  local bareResult = bare:advanceDays(1)
  Assert.equal(agesOf(bare)[0], 1, "an empty area still ages")
  Assert.deepEqual(changedAreasOf(bareResult), {}, "an empty area reports no encounter change for a bare age step")
  Assert.equal(slotsOf(bare, 0, "land", "morning")[1].species, "CHIKORITA", "an empty area keeps its base slots")
end

-- A placed object whose identity has no catalog facts refuses slot
-- generation instead of silently contributing no boost: the saved
-- bucket validates identities, so an unknown placed object is a
-- programming/data fault, never a zero-boost seat.
function T.placed_objects_without_catalog_facts_refuse_slot_generation()
  local bucket = unlockedBucket()
  bucket.sets[1].areas[1].objects[1] = { id = 5, x = 0, y = 0, z = 10 }
  local ok = pcall(function()
    local zone = newZone(bucket)
    return zone:encounterSlots(0, "land", "morning")
  end)
  Assert.isFalse(ok, "an unknown placed object refuses encounter slot generation")
end

-- Aging caps each type at the source byte bound, does nothing before the
-- object unlock, accumulates behind a live visit instead of aging under
-- it, and applies the deferred days exactly once on exit.
function T.aging_caps_defers_during_a_visit_and_applies_on_finish()
  local cappedBucket = unlockedBucket()
  cappedBucket.sets[1].ages[0] = 250
  local capped = newZone(cappedBucket)
  capped:advanceDays(10)
  Assert.equal(agesOf(capped)[0], 255, "a type age caps at the source bound instead of wrapping")
  Assert.equal(agesOf(capped)[7], 10, "every type present in the personal set ages by the elapsed days")

  local locked = newZone(saveModule().initial(0))
  locked:advanceDays(5)
  Assert.equal(agesOf(locked)[0], 0, "no aging applies while the object unlock level is zero")

  local bucket = unlockedBucket()
  bucket.sets[1].areas[1].objects[1] = { id = 0, x = 0, y = 0, z = 10 }
  bucket.sets[1].areas[1].objects[2] = { id = 0, x = 1, y = 0, z = 10 }
  bucket.sets[1].ages[0] = 9
  local zone = newZone(bucket)
  zone:begin(0)
  local deferred = zone:advanceDays(1)
  Assert.deepEqual(changedAreasOf(deferred), {}, "deferred days report no encounter change yet")
  Assert.equal(agesOf(zone)[0], 9, "ages do not move while a visit is underway")
  Assert.equal(slotsOf(zone, 0, "land", "morning")[1].species, "CHIKORITA", "slots do not change mid-visit")
  local captured = zone:capture()
  Assert.equal(
    fieldOf(captured, { "deferredDays", "pendingDays", "deferredLevel", "level" }),
    1,
    "the elapsed day waits as the deferred level"
  )
  local finishResult = zone:finish()
  Assert.equal(agesOf(zone)[0], 10, "exit applies the deferred day exactly once")
  local changed = changedAreasOf(finishResult)
  local sawPlains = false
  for _, areaType in ipairs(changed) do
    sawPlains = sawPlains or areaType == 0
  end
  Assert.isTrue(sawPlains, "exit reports the areas whose slots changed")
  Assert.equal(zone:safariBalls(), 0, "exit clears the ball counter")
  Assert.equal(zone:capture().activeSet, 1, "exit selects the inactive area set")
  -- Slot reads resolve through the active layout, which after exit
  -- names the second set; a fresh personal visit reads the aged
  -- personal slots again.
  zone:begin(0)
  Assert.equal(
    slotsOf(zone, 0, "land", "morning")[1].species,
    "SHEDINJA",
    "exit applies the threshold the deferred day crossed"
  )
  zone:finish()
end

-- The encounter service consumes the zone slots through its existing
-- attempt boundary: the slot roll indexes the ten fixed slots directly,
-- no level roll follows, repel suppresses below the lead level without
-- generation, and a slotless safari attempt refuses before drawing.
function T.encounter_service_draws_the_safari_slot_and_repel_suppresses()
  local zone = newZone(unlockedBucket())
  local host = encounterService()
  host:noteStep()
  host:noteStep()
  host:noteStep()
  local lead = Fixture.mon("TOTODILE", 10, 11)
  local context = Fixture.context({ method = "safari", lead = lead })
  context.modifiers = Fixture.modifiers({
    safari = { slots = slotsOf(zone, 0, "land", "morning"), tileMethod = "grass" },
  })
  local stream = queueStream({ 0, 0, 2, 11, 22, 31, 44, 55 })
  local result = host:attempt(context, stream)
  Assert.equal(result.kind, "prepared", "a safari attempt with zone slots prepares")
  local mon = assert(result.encounter.mons[1].mon, "the safari attempt carries its wild mon")
  Assert.equal(mon.species, "EEVEE", "a slot roll of two selects the third safari slot")
  Assert.equal(mon.met.level, 7, "the safari slot level is fixed, never rolled")
  Assert.deepEqual(
    stream.labels,
    { "movement", "opportunity", "slot", "personality_low", "personality_high", "iv_first", "iv_second", "held_item" },
    "the safari attempt draws opportunity, one slot roll, then generation"
  )
  local consumed = host:consume(result.attemptId)
  Assert.deepEqual(consumed.mons[1].mon, mon, "consumption transfers the prepared encounter without rerolling")
  Assert.throws(function()
    host:consume(result.attemptId)
  end, "a safari encounter consumes exactly once")

  local repelHost = encounterService()
  repelHost:noteStep()
  repelHost:noteStep()
  repelHost:noteStep()
  local strongLead = Fixture.mon("TOTODILE", 20, 4242)
  local repelContext = Fixture.context({ method = "safari", lead = strongLead })
  repelContext.modifiers = Fixture.modifiers({
    safari = { slots = slotsOf(zone, 0, "land", "morning"), tileMethod = "grass" },
    repel = true,
    repelSteps = 9,
  })
  local repelStream = queueStream({ 0, 0, 2 })
  local repelResult = repelHost:attempt(repelContext, repelStream)
  Assert.equal(repelResult.kind, "none", "repel suppresses a safari slot below the lead level")
  Assert.equal(repelResult.reason, "repel", "the suppression names repel")
  Assert.deepEqual(repelStream.labels, { "movement", "opportunity", "slot" }, "repel stops before generation draws")

  local bare = encounterService()
  bare:noteStep()
  bare:noteStep()
  bare:noteStep()
  local quiet = queueStream({})
  local ok, err = pcall(function()
    local bareContext = Fixture.context({ method = "safari" })
    bareContext.modifiers = Fixture.modifiers()
    return bare:attempt(bareContext, quiet)
  end)
  Assert.isFalse(ok, "a safari attempt without zone slots refuses")
  Assert.isTrue(
    type(err) == "table" and err.code == "ENCOUNTER_MISSING_TABLE",
    "the refusal names the missing safari slots: " .. tostring(type(err) == "table" and err.message or err)
  )
  Assert.deepEqual(quiet.labels, {}, "a slotless safari attempt draws nothing")
end

-- Native MON_DATA_LEVEL derives the current level from stored experience,
-- so a lead met at level 10 and leveled to 30 still suppresses/repels a
-- Safari slot below level 30; met.level is historical and never advances.
function T.safari_suppression_reads_the_lead_current_level_not_met_level()
  local zone = newZone(unlockedBucket())
  local host = encounterService()
  host:noteStep()
  host:noteStep()
  host:noteStep()
  local lead = Fixture.mon("TOTODILE", 30, 11)
  lead.met.level = 10
  local context = Fixture.context({ method = "safari", lead = lead })
  context.modifiers = Fixture.modifiers({
    safari = { slots = slotsOf(zone, 0, "land", "morning"), tileMethod = "grass" },
    repel = true,
    repelSteps = 9,
  })
  -- Roll 7 selects the eighth slot at fixed level 12: above the stale met
  -- level 10 but below the current level 30.
  local stream = queueStream({ 0, 0, 7 })
  local result = host:attempt(context, stream)
  Assert.equal(result.kind, "none", "the leveled lead suppresses the slot")
  Assert.equal(result.reason, "repel", "the suppression names repel")
  Assert.deepEqual(stream.labels, { "movement", "opportunity", "slot" }, "suppression stops before generation")
end

-- Safari modifiers require their terrain stage and reject contradictory
-- movement/method pairs instead of silently staging land behavior.
function T.safari_modifiers_require_a_known_tile_method()
  local zone = newZone(unlockedBucket())
  local slots = slotsOf(zone, 0, "land", "morning")
  local cases = {
    { movement = "step", modifiers = { safari = { slots = slots } }, what = "missing tile method" },
    {
      movement = "step",
      modifiers = { safari = { slots = slots, tileMethod = "lava" } },
      what = "unknown tile method",
    },
    {
      movement = "fish",
      modifiers = { safari = { slots = slots, tileMethod = "grass" } },
      what = "fishing with land method",
    },
    {
      movement = "step",
      modifiers = { safari = { slots = slots, tileMethod = "fish" } },
      what = "stepping with fish method",
    },
  }
  for _, case in ipairs(cases) do
    local host = encounterService()
    local context = Fixture.context({ method = "safari", movement = case.movement })
    context.modifiers = Fixture.modifiers(case.modifiers)
    local ok, err = pcall(function()
      return host:attempt(context, queueStream({ 0, 0, 0 }))
    end)
    Assert.isFalse(ok, "the invalid safari modifier refuses: " .. case.what)
    Assert.isTrue(type(err) == "table" and err.code == "ENCOUNTER_INVALID_INPUT", case.what .. " names invalid input")
  end
end

return { tests = T }
