-- Safari encounter generation against the native generator: the slot
-- roll reads the visit's ten fixed-level slots with no level roll, the
-- land-only ability level reseat applies on grass but never on surf,
-- intimidation suppression draws only inside its native level window,
-- and an area whose surf table carries no bonus slots publishes the
-- native fallback table for the water methods instead of its base
-- tables. Expected draw order follows the native safari generation:
-- opportunity, one slot roll (ability coercion ahead of it), the
-- land-only level check, suppression, then generation.

local Assert = require("tests.support.Assert")
local Fixture = require("libs.hgss.tests.encounter_fixture")
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")

local T = {}

---@param values integer[] scripted draw results in consumption order
---@return table stream recording labels and use
local function queueStream(values)
  local stream = { labels = {}, index = 1 }
  local function draw(label)
    Assert.isTrue(type(label) == "string" and label ~= "", "every safari draw carries a non-empty label")
    stream.labels[#stream.labels + 1] = label
    local value = values[stream.index]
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
  return stream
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
  return Service.new({
    catalog = Catalog.new(Fixture.vectorCatalog()),
    wildFactory = WildMonFactory.new({
      catalog = CatalogFixture.makeCatalog(),
      items = ItemFixture.makeCatalog(),
      charmap = CatalogFixture.CHARMAP,
      games = CatalogFixture.GAMES,
      languages = CatalogFixture.LANGUAGES,
      game = "soulsilver",
      language = "english",
    }),
  })
end

-- Ten fixed slots whose first and fifth entries share a species at
-- different levels, so the land level reseat is observable.
---@return table[] slots
local function safariSlots()
  local function slot(species, level)
    return { species = species, level = level, minLevel = level, maxLevel = level }
  end
  return {
    slot("EEVEE", 5),
    slot("CHIKORITA", 6),
    slot("TOTODILE", 7),
    slot("SHEDINJA", 8),
    slot("EEVEE", 9),
    slot("CHIKORITA", 10),
    slot("TOTODILE", 11),
    slot("SHEDINJA", 12),
    slot("EEVEE", 13),
    slot("CHIKORITA", 14),
  }
end

---@param tileMethod string grass or surf
---@param ability string? lead ability
---@param stream table scripted draw stream
---@param mapId integer? fixture map whose table rates the tile method
---@return table result, table host
local function attemptSafari(tileMethod, ability, stream, mapId)
  local host = encounterService()
  Fixture.pastGrace(host)
  local context = Fixture.context({
    method = "safari",
    mapId = mapId or 11,
    lead = Fixture.mon("TOTODILE", 20, 4242),
  })
  context.modifiers = Fixture.modifiers({
    safari = { slots = safariSlots(), tileMethod = tileMethod },
    leadAbility = ability,
  })
  return host:attempt(context, stream), host
end

-- On land the native generation reseats a hustle-class lead's chosen
-- slot to the highest same-species slot on an odd level check, drawing
-- once after the slot roll and never rolling a level.
function T.land_hustle_lead_reseats_the_slot_to_its_highest_sibling()
  local stream = queueStream({ 0, 0, 0, 1, 11, 22, 33, 44, 55 })
  local result = attemptSafari("grass", "hustle", stream)
  Assert.equal(result.kind, "prepared", "the land attempt prepares")
  local mon = assert(result.encounter.mons[1].mon, "the encounter carries its wild mon")
  Assert.equal(mon.species, "EEVEE", "the reseat keeps the rolled species")
  Assert.equal(mon.met.level, 13, "the odd check reseats to the highest same-species slot")
  Assert.deepEqual(stream.labels, {
    "movement",
    "opportunity",
    "slot",
    "slot_level",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  }, "the level check draws once between the slot roll and generation")
end

-- The same lead on surf keeps the rolled slot: the native level reseat
-- is land-only, so no slot_level draw is spent at all. The surf
-- attempt rides the fixture map whose surf table rates encounters.
function T.surf_hustle_lead_never_reseats_the_slot()
  local stream = queueStream({ 0, 0, 0, 1, 11, 22, 33, 44, 55 })
  local result = attemptSafari("surf", "hustle", stream, 15)
  Assert.equal(result.kind, "prepared", "the surf attempt prepares")
  local mon = assert(result.encounter.mons[1].mon, "the encounter carries its wild mon")
  Assert.equal(mon.met.level, 5, "surf keeps the rolled slot level")
  Assert.deepEqual(stream.labels, {
    "movement",
    "opportunity",
    "slot",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  }, "surf spends no level-check draw")
end

-- Intimidation suppression draws inside its window only: a level-20
-- lead over a level-5 slot suppresses on an even check before any
-- generation draw, and admits the encounter on an odd check.
function T.intimidate_suppression_draws_once_inside_its_level_window()
  local suppressedStream = queueStream({ 0, 0, 0, 0 })
  local suppressed = attemptSafari("grass", "intimidate", suppressedStream)
  Assert.equal(suppressed.kind, "none", "an even suppression check ends the attempt")
  Assert.equal(suppressed.reason, "suppressed", "the miss names suppression")
  Assert.deepEqual(
    suppressedStream.labels,
    { "movement", "opportunity", "slot", "suppress" },
    "suppression stops before generation draws"
  )

  local admittedStream = queueStream({ 0, 0, 0, 1, 11, 22, 33, 44, 55 })
  local admitted = attemptSafari("grass", "intimidate", admittedStream)
  Assert.equal(admitted.kind, "prepared", "an odd suppression check admits the encounter")
  Assert.equal(admitted.encounter.mons[1].mon.met.level, 5, "the admitted slot keeps its fixed level")
end

-- An area with no surf bonus slots publishes the native fallback
-- table for every water method (the loader returns its walled-off
-- default row when the surf bonus count is zero), while land keeps
-- the compiled base table.
function T.areas_without_surf_bonus_slots_publish_the_native_fallback_table()
  local function band(species, level)
    local slots = {}
    for index = 1, 10 do
      slots[index] = { species = species, level = level, minLevel = level, maxLevel = level }
    end
    return slots
  end
  local areas = {}
  for areaType = 0, 11 do
    local area = { base = {}, bonus = {} }
    for _, method in ipairs({ "land", "surf", "oldRod", "goodRod", "superRod" }) do
      area.base[method] = { morning = band("CHIKORITA", 10), day = band("CHIKORITA", 10), night = band("CHIKORITA", 10) }
      area.bonus[method] = { morning = {}, day = {}, night = {} }
    end
    area.bonus.land.morning = {
      { species = "SHEDINJA", level = 9, requires = { { objectType = 1, level = 4 } } },
    }
    areas[areaType] = area
  end
  local bucket = SafariZoneSave.initial(0)
  bucket.unlockLevel = 1
  local zone = SafariZone.new({ saved = bucket, encounterData = { areas = areas }, objectData = {}, trainerId = 0 })

  local land = zone:encounterSlots(0, "land", "morning")
  Assert.equal(land[1].species, "CHIKORITA", "land keeps its compiled base table")

  for _, method in ipairs({ "surf", "oldRod", "goodRod", "superRod" }) do
    local slots = zone:encounterSlots(0, method, "morning")
    Assert.equal(#slots, 10, method .. " publishes ten fallback slots")
    for index, entry in ipairs(slots) do
      Assert.equal(entry.species, "MAGIKARP", method .. " slot " .. index .. " is the fallback species")
      Assert.equal(entry.minLevel, 5, method .. " slot " .. index .. " is the fallback minimum")
      Assert.equal(entry.maxLevel, 5, method .. " slot " .. index .. " is the fallback maximum")
    end
  end
end

return { tests = T }
