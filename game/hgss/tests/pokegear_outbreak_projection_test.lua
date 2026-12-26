-- Authoritative daily outbreak projection: the field runtime builds its
-- immutable map choices once from compiled map bindings, the supplied
-- source order, and the encounter catalog's actual game-specific
-- replacement facts, indexes the full source order by the shared daily
-- seed exactly like the retail swarm table, resolves the selected
-- entry's species, filters methods to the selected family, projects
-- nothing on days whose selected entry admits no method, reports
-- malformed compiled bindings, and admits only the selected map,
-- member and method in field encounter paths.

local Assert = require("tests.support.Assert")
local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local HgssEncounterCatalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")

local T = {
  metadata = {
    tags = { "pokegear", "encounter" },
  },
  tests = {},
}

local function world()
  local records = {
    { id = 60, symbol = "MAP_FIRST", mapSectionNativeId = 10 },
    { id = 61, symbol = "MAP_SECOND", mapSectionNativeId = 11 },
    { id = 62, symbol = "MAP_SPECIAL", mapSectionNativeId = 12 },
    { id = 63, symbol = "MAP_THIRD", mapSectionNativeId = 13 },
    { id = 65, symbol = "MAP_SHARED_MEMBER", mapSectionNativeId = 15 },
  }
  return {
    maps = records,
    byId = { [60] = 1, [61] = 2, [62] = 3, [63] = 4, [65] = 5 },
    bySymbol = {
      MAP_FIRST = 60,
      MAP_SECOND = 61,
      MAP_SPECIAL = 62,
      MAP_THIRD = 63,
      MAP_SHARED_MEMBER = 65,
    },
  }
end

-- Compiled bindings stay sorted by map id, while the supplied source order
-- is deliberately not sorted so selection can prove it follows the
-- authoritative order rather than the binding list.
local function catalog()
  return {
    outbreakMaps = {
      { mapId = 60, mapSymbol = "MAP_FIRST", memberId = 11, sectionEntry = 10 },
      { mapId = 61, mapSymbol = "MAP_SECOND", memberId = 14, sectionEntry = 11 },
      { mapId = 62, mapSymbol = "MAP_SPECIAL", memberId = 12, sectionEntry = 12 },
      { mapId = 63, mapSymbol = "MAP_THIRD", memberId = 15, sectionEntry = 13 },
      { mapId = 65, mapSymbol = "MAP_SHARED_MEMBER", memberId = 11, sectionEntry = 15 },
    },
    outbreakOrder = {
      { mapId = 61, method = "fish" },
      { mapId = 62, method = "land" },
      { mapId = 63, method = "surf" },
      { mapId = 65, method = "land" },
      { mapId = 60, method = "land" },
    },
  }
end

local function compiledEncounters()
  local compiled = EncounterFixture.vectorCatalog()
  compiled.tables[14].rates.goodRod = 20
  compiled.tables[14].rates.superRod = 30
  return compiled
end

local function harness(opts)
  opts = opts or {}
  local active = { value = opts.active ~= false }
  local seed = { value = opts.seed or 0 }
  local calls = { swarmOptions = 0, readIdentity = 0, isSwarmActive = 0 }
  local encounters = HgssEncounterCatalog.new(compiledEncounters())
  local realOptions = encounters.swarmOptions
  function encounters:swarmOptions(memberId, game)
    calls.swarmOptions = calls.swarmOptions + 1
    return realOptions(self, memberId, game)
  end
  local map = opts.currentMap or { mapId = 61, fieldData = { wildEncounterMemberId = 14 } }
  local runtime = setmetatable({
    versionId = opts.versionId or "soulsilver",
    pokegearCatalog = opts.catalog or catalog(),
    _encounterCatalog = encounters,
    mapLoader = { world = opts.world or world() },
    roamerState = {
      isSwarmActive = function()
        calls.isSwarmActive = calls.isSwarmActive + 1
        return active.value
      end,
    },
    pokegearState = {
      readDailyIdentity = function()
        calls.readIdentity = calls.readIdentity + 1
        return { outbreakSeed = seed.value }
      end,
    },
    session = { currentMap = map },
  }, FieldRuntime)
  return { runtime = runtime, calls = calls, active = active, seed = seed, map = map, encounters = encounters }
end

function T.tests.current_outbreak_selects_one_actual_eligible_event_and_caches_options()
  local h = harness({ seed = 0 })
  local selected = assert(h.runtime:currentOutbreak(), "an active swarm selects an eligible event")
  Assert.equal(selected.seed, 0, "the event carries the shared daily seed")
  Assert.equal(selected.mapId, 61, "seed zero selects the first source-ordered eligible map, not the lowest map id")
  Assert.equal(selected.mapSymbol, "MAP_SECOND", "the selected map names its catalog symbol")
  Assert.equal(selected.sectionEntry, 11, "the selected event carries its map section entry")
  Assert.equal(selected.memberId, 14, "the selected event carries its encounter member")
  Assert.equal(selected.species, "SHEDINJA", "the selected event resolves its family species for the seed")
  Assert.deepEqual(selected.methods, {
    { method = "old_rod", species = "SHEDINJA" },
    { method = "good_rod", species = "SHEDINJA" },
    { method = "super_rod", species = "SHEDINJA" },
  }, "a fish event exposes its applicable rod records with agreeing species")
  Assert.equal(h.calls.swarmOptions, 4, "eligible choices query each ordered member once")

  h.runtime:currentOutbreak()
  Assert.equal(h.calls.swarmOptions, 4, "repeated projections reuse the immutable precomputed options")
  selected.methods[1].species = "MUTATED"
  Assert.equal(h.runtime:currentOutbreak().methods[1].species, "SHEDINJA", "the projection returns detached methods")

  -- Seed one indexes the second source-order entry, whose member admits
  -- no replacement: the full source index is kept, so that day projects
  -- no event instead of sliding to the next eligible entry.
  h.seed.value = 1
  Assert.isNil(h.runtime:currentOutbreak(), "a seed landing on an ineligible entry projects no event")

  h.seed.value = 2
  local nextEvent = assert(h.runtime:currentOutbreak(), "a seed change selects another event")
  Assert.equal(nextEvent.mapId, 63, "the next daily identity follows the next source-ordered entry")
  Assert.equal(nextEvent.species, "TOTODILE", "a surf entry resolves its surf species")
  Assert.deepEqual(
    nextEvent.methods,
    { { method = "surf", species = "TOTODILE" } },
    "land and surf replacements filter to the selected family only"
  )

  h.seed.value = 3
  Assert.equal(
    assert(h.runtime:currentOutbreak()).mapId,
    65,
    "a shared member on another map stays a distinct candidate"
  )
  h.seed.value = 4
  Assert.equal(assert(h.runtime:currentOutbreak()).mapId, 60, "the final ordered candidate selects on its own seed")
  h.seed.value = 5
  Assert.equal(assert(h.runtime:currentOutbreak()).mapId, 61, "selection wraps across the full source order")

  h.active.value = false
  Assert.isNil(h.runtime:currentOutbreak(), "an inactive field owner projects no event")
  h.active.value = true
  Assert.equal(assert(h.runtime:currentOutbreak()).mapId, 61, "reactivation uses the same daily identity")
end

function T.tests.empty_special_foreign_and_malformed_bindings_behave_distinctly()
  local empty = harness({
    catalog = {
      outbreakMaps = {
        { mapId = 62, mapSymbol = "MAP_SPECIAL", memberId = 12, sectionEntry = 12 },
      },
      outbreakOrder = { { mapId = 62, method = "land" } },
      talkMaps = {},
    },
  })
  Assert.isNil(empty.runtime:currentOutbreak(), "no applicable replacement yields no event")

  local noMaps = harness({ catalog = { outbreakMaps = {}, outbreakOrder = {} } })
  Assert.isNil(noMaps.runtime:currentOutbreak(), "an empty eligible catalog yields no event")

  local foreign = harness({ versionId = "heartgold" })
  Assert.isNil(foreign.runtime:currentOutbreak(), "a foreign game variant exposes no eligible replacement")

  local missingWorld = harness({ world = { maps = {}, byId = {}, bySymbol = {} } })
  local worldOk, worldErr = pcall(function()
    missingWorld.runtime:currentOutbreak()
  end)
  Assert.isFalse(worldOk, "a compiled binding for a map missing from the world catalog fails")
  Assert.equal(assert(worldErr).code, "OUTBREAK_PROJECTION_INVALID", "the malformed binding carries its attribution")

  local wrongSymbol = harness()
  wrongSymbol.runtime.pokegearCatalog = {
    outbreakMaps = {
      { mapId = 60, mapSymbol = "MAP_WRONG", memberId = 11, sectionEntry = 10 },
    },
    outbreakOrder = { { mapId = 60, method = "land" } },
    talkMaps = {},
  }
  local symbolOk, symbolErr = pcall(function()
    wrongSymbol.runtime:currentOutbreak()
  end)
  Assert.isFalse(symbolOk, "a binding whose symbol disagrees with the world catalog fails")
  Assert.equal(assert(symbolErr).code, "OUTBREAK_PROJECTION_INVALID", "the symbol mismatch carries its attribution")

  local malformedOrder = harness({
    catalog = {
      outbreakMaps = catalog().outbreakMaps,
      outbreakOrder = { { mapId = 999, method = "land" } },
      talkMaps = {},
    },
  })
  local orderOk, orderErr = pcall(function()
    malformedOrder.runtime:currentOutbreak()
  end)
  Assert.isFalse(orderOk, "an order entry referencing no binding fails")
  Assert.equal(assert(orderErr).code, "OUTBREAK_PROJECTION_INVALID", "the malformed order carries its attribution")
end

function T.tests.swarm_admission_is_limited_to_the_selected_map_member_and_method()
  local h = harness({ seed = 0 })
  Assert.isTrue(h.runtime:_stepSwarmActive("old_rod"), "the selected fishing map admits an eligible rod")
  Assert.isTrue(h.runtime:_stepSwarmActive("good_rod"), "every applicable rod record admits its method")
  Assert.isFalse(h.runtime:_stepSwarmActive("land"), "the selected fishing family never admits land")
  Assert.isFalse(h.runtime:_stepSwarmActive("surf"), "the selected fishing family never admits surf")
  h.map.fieldData = { wildEncounterMemberId = 11 }
  Assert.isFalse(h.runtime:_stepSwarmActive("old_rod"), "a different member on the same map does not admit the swarm")
  h.map.fieldData = { wildEncounterMemberId = 14 }
  h.map.mapId = 60
  Assert.isFalse(h.runtime:_stepSwarmActive("old_rod"), "the same member on an unselected map does not admit the swarm")

  h.map.mapId = 63
  h.map.fieldData = { wildEncounterMemberId = 15 }
  h.seed.value = 2
  Assert.isTrue(h.runtime:_stepSwarmActive("surf"), "the selected surf event admits surf")
  Assert.isFalse(h.runtime:_stepSwarmActive("land"), "the same map does not admit land when surf was selected")
  Assert.isFalse(
    h.runtime:_stepSwarmActive("old_rod"),
    "the same map does not admit rod methods when surf was selected"
  )

  h.seed.value = 3
  h.map.mapId = 60
  h.map.fieldData = { wildEncounterMemberId = 11 }
  Assert.isFalse(
    h.runtime:_stepSwarmActive("land"),
    "a shared member on an unselected map never inherits the selected map's land replacement"
  )
  h.map.mapId = 65
  Assert.isTrue(h.runtime:_stepSwarmActive("land"), "the selected shared-member map admits its land replacement")

  h.map.mapId = 61
  h.map.fieldData = { wildEncounterMemberId = 14 }
  h.active.value = false
  Assert.isFalse(h.runtime:_stepSwarmActive("old_rod"), "inactive outbreaks never admit the swarm")
  Assert.equal(h.calls.swarmOptions, 4, "step admission reads the cached options without rescanning")
end

return T
