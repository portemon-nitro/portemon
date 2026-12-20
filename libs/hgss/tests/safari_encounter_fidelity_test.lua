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

---@param tileMethod string grass, surf, or fish
---@param ability string? lead ability
---@param stream table scripted draw stream
---@param mapId integer? fixture map whose table rates the tile method
---@param opts { movement: string?, sweetScent: boolean?, rod: string?, repel: boolean?, repelSteps: integer?, leadEgg: boolean? }? attempt routing facts
---@return table result, table host
local function attemptSafari(tileMethod, ability, stream, mapId, opts)
  opts = opts or {}
  local host = encounterService()
  Fixture.pastGrace(host)
  local context = Fixture.context({
    method = "safari",
    mapId = mapId or 11,
    movement = opts.movement or "step",
    lead = Fixture.mon("TOTODILE", 20, 4242),
  })
  context.modifiers = Fixture.modifiers({
    safari = { slots = safariSlots(), tileMethod = tileMethod },
    leadAbility = ability,
    sweetScent = opts.sweetScent,
    rod = opts.rod,
    repel = opts.repel,
    repelSteps = opts.repelSteps,
  })
  if opts.leadEgg == true then
    context.lead.isEgg = true
  end
  return host:attempt(context, stream), host
end

-- On land the native generation reseats a hustle-class lead's chosen
-- slot to the highest same-species slot on an odd level check, drawing
-- once after the slot roll and never rolling a level.
function T.land_hustle_lead_reseats_the_slot_to_its_highest_sibling()
  local stream = queueStream({ 0, 0, 0, 1, 11, 22, 31, 44, 55 })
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
  local stream = queueStream({ 0, 0, 0, 1, 11, 22, 31, 44, 55 })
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

  local admittedStream = queueStream({ 0, 0, 0, 1, 11, 22, 31, 44, 55 })
  local admitted = attemptSafari("grass", "intimidate", admittedStream)
  Assert.equal(admitted.kind, "prepared", "an odd suppression check admits the encounter")
  Assert.equal(admitted.encounter.mons[1].mon.met.level, 5, "the admitted slot keeps its fixed level")
end

-- Safari generation opts into the native bounded perfect-IV policy
-- on every method: a first candidate without a 31 is redrawn, and
-- the qualifying candidate's identity and IVs are the encounter's.
function T.safari_generation_retries_candidates_until_a_perfect_iv_on_every_method()
  local landStream = queueStream({ 0, 0, 0, 11, 22, 0, 0, 33, 44, 31, 0, 55 })
  local land = attemptSafari("grass", nil, landStream)
  Assert.equal(land.kind, "prepared", "the land attempt prepares")
  local landMon = assert(land.encounter.mons[1].mon, "the land attempt carries its mon")
  Assert.equal(landMon.personality, 2883617, "land keeps the qualifying second candidate")
  Assert.equal(landMon.ivs.hp, 31, "land retains the perfect IV")
  Assert.deepEqual(landStream.labels, {
    "movement",
    "opportunity",
    "slot",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  }, "land redraws one full candidate before the held-item draw")

  local surfStream = queueStream({ 0, 0, 0, 11, 22, 0, 0, 33, 44, 31, 0, 55 })
  local surf = attemptSafari("surf", nil, surfStream, 15)
  Assert.equal(surf.kind, "prepared", "the surf attempt prepares")
  local surfMon = assert(surf.encounter.mons[1].mon, "the surf attempt carries its mon")
  Assert.equal(surfMon.personality, 2883617, "surf keeps the qualifying second candidate")
  Assert.equal(surfMon.ivs.hp, 31, "surf retains the perfect IV")

  local fishStream = queueStream({ 0, 0, 11, 22, 0, 0, 33, 44, 31, 0, 55 })
  local fish = attemptSafari("fish", nil, fishStream, 14, { movement = "fish", rod = "old_rod" })
  Assert.equal(fish.kind, "prepared", "the fishing attempt prepares")
  local fishMon = assert(fish.encounter.mons[1].mon, "the fishing attempt carries its mon")
  Assert.equal(fishMon.personality, 2883617, "fishing keeps the qualifying second candidate")
  Assert.equal(fishMon.ivs.hp, 31, "fishing retains the perfect IV")
  Assert.deepEqual(fishStream.labels, {
    "opportunity",
    "slot",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  }, "fishing redraws one full candidate after its bite roll")
end

-- Forced Sweet Scent grass is still land: the native level reseat
-- applies to the field-move route with no movement or opportunity
-- roll, forced surf never reseats, and a zero raw tile rate refuses
-- before any draw.
function T.sweet_scent_safari_attempts_reseat_on_land_only_and_refuse_zero_rates()
  local oddStream = queueStream({ 0, 1, 11, 22, 31, 44, 55 })
  local odd = attemptSafari("grass", "hustle", oddStream, 11, { movement = "field_move", sweetScent = true })
  Assert.equal(odd.kind, "prepared", "the forced grass attempt prepares")
  local oddMon = assert(odd.encounter.mons[1].mon, "the forced grass attempt carries its mon")
  Assert.equal(oddMon.met.level, 13, "an odd check reseats a forced grass encounter like a walked one")
  Assert.deepEqual(oddStream.labels, {
    "slot",
    "slot_level",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  }, "sweet scent spends no movement or opportunity roll")

  local evenStream = queueStream({ 0, 0, 11, 22, 31, 44, 55 })
  local even = attemptSafari("grass", "hustle", evenStream, 11, { movement = "field_move", sweetScent = true })
  Assert.equal(even.kind, "prepared", "the even forced grass attempt prepares")
  Assert.equal(
    assert(even.encounter.mons[1].mon, "the even forced attempt carries its mon").met.level,
    5,
    "an even check keeps the rolled slot on forced grass"
  )

  local surfStream = queueStream({ 0, 11, 22, 31, 44, 55 })
  local surf = attemptSafari("surf", "hustle", surfStream, 15, { movement = "field_move", sweetScent = true })
  Assert.equal(surf.kind, "prepared", "the forced surf attempt prepares")
  Assert.equal(
    assert(surf.encounter.mons[1].mon, "the forced surf attempt carries its mon").met.level,
    5,
    "forced surf keeps the rolled slot"
  )
  Assert.deepEqual(
    surfStream.labels,
    { "slot", "personality_low", "personality_high", "iv_first", "iv_second", "held_item" },
    "forced surf spends no level-check draw"
  )

  local zeroStream = queueStream({})
  local zero = attemptSafari("grass", "hustle", zeroStream, 12, { movement = "field_move", sweetScent = true })
  Assert.equal(zero.kind, "none", "a zero-rate tile refuses the forced encounter")
  Assert.equal(zero.reason, "no_opportunity", "the zero-rate refusal names the tile opportunity")
  Assert.deepEqual(zeroStream.labels, {}, "a zero-rate tile generates nothing")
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

-- Repel suppression is armed only by the walked land/surf step
-- check: a fishing attempt below the lead level still catches, and
-- an egg lead's stated ability draws no ability stages at all.
function T.repel_never_suppresses_fishing_and_egg_leads_draw_no_ability_stages()
  local fishStream = queueStream({ 0, 0, 11, 22, 31, 0, 55 })
  local fish = attemptSafari("fish", nil, fishStream, 14, {
    movement = "fish",
    rod = "old_rod",
    repel = true,
    repelSteps = 0,
  })
  Assert.equal(fish.kind, "prepared", "repel does not suppress a fishing catch below the lead level")
  Assert.deepEqual(fishStream.labels, {
    "opportunity",
    "slot",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  }, "fishing spends no repel stage")

  local eggStream = queueStream({ 0, 0, 0, 11, 22, 31, 0, 55 })
  local egg = attemptSafari("grass", "hustle", eggStream, 11, { leadEgg = true })
  Assert.equal(egg.kind, "prepared", "an egg lead still encounters")
  Assert.deepEqual(eggStream.labels, {
    "movement",
    "opportunity",
    "slot",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  }, "an egg lead draws no slot coercion or level reseat")
end

return { tests = T }
