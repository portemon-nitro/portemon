-- Battle location threading: the field launch map section rides the
-- scenario into the live session (absent in older hand-built scenarios)
-- and survives interruption capture, so location-gated friendship bonuses
-- resolve mid-battle. Without a scenario location the session carries
-- none and bonuses skip the section increment.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

local NATIVE_FORMAT = "test:native-format"
local NATIVE_SEED = 0x12345678

local function executorOwner()
  return SessionFixture.requirePresent(
    "libs.battle.src.gen4.HgssSessionExecutor",
    "the private native lifecycle owns HGSS ruleset sessions"
  )
end

---@return table frozen battle content carrying the native ruleset binding
local function nativeContent()
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
  local Executor = executorOwner()
  local builder = ContentBuilder.new()
  NativeTypeChart.install(builder, "native-session-location-tests")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(
    Executor.RULESET,
    { key = Executor.RULESET, chart = Executor.RULESET },
    "native-session-location-tests"
  )
  behaviors:registerFormat(NATIVE_FORMAT, { key = NATIVE_FORMAT }, "native-session-location-tests")
  return BattleContent.new(builder:freeze(), behaviors:freeze())
end

local function duelScenario(location)
  local Executor = executorOwner()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local alpha = SessionFixture.combatant(1, 11)
  alpha.mon.moves = {}
  local beta = SessionFixture.combatant(2, 23)
  beta.mon.moves = {}
  local moveFacts = {}
  local speciesFacts = {}
  for _, seed in ipairs({ alpha, beta }) do
    local mon = seed.mon --[[@as table<string, unknown>]]
    local species = mon.species --[[@as string]]
    local form = mon.form --[[@as integer]]
    local speciesRecord = catalog:species(species)
    local bucket = speciesFacts[species]
    if bucket == nil then
      bucket = {}
      speciesFacts[species] = bucket
    end
    bucket[form] = {
      baseStats = catalog:form(species, form).baseStats,
      growthCurve = catalog:growthCurve(speciesRecord.growthCurve),
      types = catalog:form(species, form).types,
      abilities = catalog:form(species, form).abilities,
      abilitySlots = { 1 },
      levelUpMoves = catalog:form(species, form).levelUpMoves,
      baseExpYield = speciesRecord.baseExpYield,
      evYield = speciesRecord.evYield,
    }
  end
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = speciesFacts,
  }
  if location ~= nil then
    scenario.location = location
  end
  return scenario
end

local function openSession(location)
  local contracts = SessionFixture.sessionContracts()
  return contracts.Battle.newSession(duelScenario(location), nativeContent())
end

function T.scenario_location_reaches_the_live_session_capture()
  local session = openSession(9)
  local captured = session:capture()
  Assert.equal(captured.location, 9, "the launch map section rides the session capture")
  session:dispose()
end

function T.absent_scenario_location_leaves_no_session_location()
  local session = openSession(nil)
  local captured = session:capture()
  Assert.isNil(captured.location, "older scenarios carry no location")
  session:dispose()
end

return { tests = T }
