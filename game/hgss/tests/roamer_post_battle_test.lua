-- Post-battle roamer relocation: a roaming battle relocates active slots on
-- the met route, an ordinary wild battle takes the source 30% gate, and
-- trainer battles never move roamers.

local Assert = require("tests.support.Assert")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")

local T = {}

local function roamerState()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "post-battle relocation reads the roamer owner"
  )
  local refs = EncounterFixture.refs()
  local native = {
    routes = { "R1", "R2" },
    adjacency = { { 1 }, { 0 } },
    slots = {
      { slot = 0, key = "native.zero", species = "EEVEE", level = 20, regionMin = 0, regionCount = 2 },
      { slot = 1, key = "native.one", species = "EEVEE", level = 20, regionMin = 0, regionCount = 2 },
    },
  }
  local mapIdBySymbol = { R1 = 11, R2 = 12 }
  local state = RoamerState.new({
    records = {},
    species = refs.species,
    maps = refs.maps,
    native = native,
    mapIdBySymbol = mapIdBySymbol,
  })
  local function raw(values)
    local i = 0
    return {
      nextRaw = function()
        i = i + 1
        return assert(values[i], "draw " .. i .. " beyond supplied values")
      end,
    }
  end
  state:createNativeSlot(0, function(fact)
    return EncounterFixture.mon(fact.species, fact.level, 10)
  end, raw({ 0 }))
  state:createNativeSlot(1, function(fact)
    return EncounterFixture.mon(fact.species, fact.level, 11)
  end, raw({ 0 }))
  return state
end

local function runtimeWith(state, rngValues)
  local draws = 0
  local rng = {
    nextRaw = function()
      draws = draws + 1
      return assert(rngValues[draws], "world draw " .. draws .. " beyond supplied values")
    end,
  }
  local runtime = setmetatable({
    roamerState = state,
    session = { currentMap = { mapId = 11 } },
    scripts = { worldState = { rng = rng } },
  }, { __index = FieldRuntime })
  return runtime, function()
    return draws
  end
end

function T.roamer_battle_relocates_co_located_slots_without_a_gate()
  local state = roamerState()
  local runtime, draws = runtimeWith(state, { 1, 1 })
  runtime:_relocateRoamersAfterBattle(
    { request = { kind = "wild" } },
    { roamer = { key = "native.zero" } }
  )
  Assert.equal(draws(), 2, "a roamer battle draws once per co-located slot with no gate")
  local captured = state:capture().roamers
  Assert.equal(captured["native.zero"].location, 12)
  Assert.equal(captured["native.one"].location, 12)
end

function T.ordinary_wild_battle_takes_the_thirty_percent_gate()
  local passing = roamerState()
  local passRuntime, passDraws = runtimeWith(passing, { 29, 1, 1 })
  passRuntime:_relocateRoamersAfterBattle({ request = { kind = "wild" } }, {})
  Assert.equal(passDraws(), 3, "a passing gate consumes its own draw plus one per slot")
  Assert.equal(passing:capture().roamers["native.zero"].location, 12)

  local failing = roamerState()
  local failRuntime, failDraws = runtimeWith(failing, { 30 })
  failRuntime:_relocateRoamersAfterBattle({ request = { kind = "wild" } }, {})
  Assert.equal(failDraws(), 1, "a failing gate draws nothing further")
  Assert.equal(failing:capture().roamers["native.zero"].location, 11)
end

function T.trainer_battles_never_relocate()
  local state = roamerState()
  local runtime, draws = runtimeWith(state, {})
  runtime:_relocateRoamersAfterBattle({ request = { kind = "trainer" } }, {})
  Assert.equal(draws(), 0, "trainer battles draw nothing")
  Assert.equal(state:capture().roamers["native.zero"].location, 11)
end

return { tests = T }
