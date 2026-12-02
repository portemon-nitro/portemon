-- Shared builders for trainer-AI acceptance scenarios: deterministic mons
-- (neutral nature, zero IV/EV), hand-rolled species/move/item facts, live
-- native sessions, and direct post-KO invocation. Hand-evaluated
-- expectations live in the test files, never here.

local Assert = require("tests.support.Assert")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local SessionFixture = require("libs.battle.tests.session_fixture")

local F = {}

F.NATIVE_SEED = 0x1BADB002

---@param name string module path under test
---@param behavior string observable behavior the module owns
---@return table the loaded module
function F.requirePresent(name, behavior)
  local ok, loaded = pcall(require, name)
  Assert.isTrue(ok, "missing battle behavior: " .. behavior .. " (" .. name .. ")")
  assert(loaded ~= nil, "the battle module loads")
  return loaded --[[@as table]]
end

function F.sessionOwner()
  return SessionFixture.requirePresent(
    "libs.battle.src.gen4.HgssSessionExecutor",
    "the private native lifecycle owns HGSS ruleset sessions"
  )
end

function F.trainerPolicy()
  return F.requirePresent("libs.battle.src.gen4.TrainerAi", "the native session owns trainer decisions")
end

---@return table frozen battle content carrying the native ruleset binding
function F.trainerContent()
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
  local Executor = F.sessionOwner()
  local builder = ContentBuilder.new()
  NativeTypeChart.install(builder, "native-trainer-tests")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(
    Executor.RULESET,
    { key = Executor.RULESET, chart = Executor.RULESET },
    "native-trainer-tests"
  )
  behaviors:registerFormat("single", { key = "single" }, "native-trainer-tests")
  behaviors:registerFormat("double", { key = "double" }, "native-trainer-tests")
  return BattleContent.new(builder:freeze(), behaviors:freeze())
end

---@return table session chart resolving directed pairs through the native matrix
function F.nativeChart()
  return F.trainerContent():typeChart(F.sessionOwner().RULESET)
end

---@param base integer species base stat under the hand evaluation
---@param level integer battle level under the hand evaluation
---@return integer exact Gen-IV stat with zero IV/EV and a neutral nature
function F.stat(base, level)
  return math.floor((2 * base * level) / 100) + 5
end

---@param id integer combatant identity
---@param seed integer factory seed
---@param species string catalog species key
---@param level integer battle level
---@param opts table? ability/heldItem/moves/burn overrides
---@return table combatant seed with deterministic zero-IV/EV neutral stats
function F.testMon(id, seed, species, level, opts)
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level }))
  mon.personality = 0
  mon.ivs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 }
  mon.evs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 }
  local options = opts or {}
  if options.ability ~= nil then
    mon.ability = options.ability
  end
  if options.heldItem ~= nil then
    mon.heldItem = options.heldItem
  end
  if options.moves ~= nil then
    local moves = {}
    for _, key in ipairs(options.moves) do
      moves[#moves + 1] = { move = key, pp = 35, ppUps = 0 }
    end
    mon.moves = moves
  end
  if options.burn == true then
    mon.condition.effects = { { key = "burn", version = 1, state = {} } }
  end
  return { id = id, mon = mon }
end

---@param formRecord table<string, unknown> catalog form record carrying its semantic types
---@return string[] detached semantic types for the form
local function copyFormTypes(formRecord)
  local types = {} ---@type string[]
  for _, key in
    ipairs(formRecord.types --[[@as string[] ]])
  do
    types[#types + 1] = key --[[@as string]]
  end
  return types
end

---@param formRecord table<string, unknown> catalog form record carrying its ability slots
---@return string[] detached ability slots in catalog order
local function copyAbilities(formRecord)
  local abilities = {} ---@type string[]
  local slots = formRecord.abilities --[[@as string[] ]]
  if type(slots) == "table" then
    for _, key in ipairs(slots) do
      if type(key) == "string" and key ~= "" then
        abilities[#abilities + 1] = key
      end
    end
  end
  if #abilities == 0 then
    abilities[1] = "NONE"
  end
  return abilities
end

---@param formRecord table<string, unknown> catalog form record carrying raw native ability slots
---@return string[] detached raw native slots (NONE for zero), duplicates preserved
local function copyAbilitySlots(formRecord)
  local raw = formRecord.abilitySlots --[[@as string[] ]]
  if type(raw) == "table" and #raw == 2 then
    local valid = true
    for _, key in ipairs(raw) do
      if type(key) ~= "string" or key == "" then
        valid = false
      end
    end
    if valid then
      return { raw[1], raw[2] }
    end
  end
  local abilities = copyAbilities(formRecord)
  return { abilities[1], abilities[2] or "NONE" }
end

---@param seeds table<integer, table<string, unknown>> combatant seeds under fact resolution
---@return table<string, table<integer, table<string, unknown>>> static species facts
function F.speciesFacts(seeds)
  local catalog = CatalogFixture.makeCatalog()
  local facts = {}
  for _, seed in ipairs(seeds) do
    local mon = seed.mon --[[@as table<string, unknown>]]
    local species = mon.species --[[@as string]]
    local form = mon.form --[[@as integer]]
    local speciesRecord = catalog:species(species)
    local bucket = facts[species]
    if bucket == nil then
      bucket = {}
      facts[species] = bucket
    end
    bucket[form] = {
      baseStats = catalog:form(species, form).baseStats,
      growthCurve = catalog:growthCurve(speciesRecord.growthCurve --[[@as string]]),
      types = copyFormTypes(catalog:form(species, form)),
      abilities = copyAbilities(catalog:form(species, form)),
      abilitySlots = copyAbilitySlots(catalog:form(species, form)),
      levelUpMoves = catalog:form(species, form).levelUpMoves,
      baseExpYield = speciesRecord.baseExpYield,
      evYield = speciesRecord.evYield,
    }
  end
  return facts
end

---@param keys string[]? move identities under fact resolution
---@return table<string, table<string, unknown>> immutable move facts for the keys
function F.moveFacts(keys)
  local catalog = CatalogFixture.makeCatalog()
  local facts = {}
  for _, key in ipairs(keys or { "TACKLE" }) do
    if key ~= "STRUGGLE" then
      facts[key] = catalog:move(key)
    end
  end
  if facts.TACKLE ~= nil then
    facts.TACKLE.accuracy = 100
  end
  facts.STRUGGLE = { power = 50, accuracy = 100, category = "physical", moveType = "normal", priority = 0 }
  return facts
end

---@return table<string, table<string, unknown>> generated-style medicine facts
function F.potionFacts()
  return {
    kind = "medicine",
    restore = { kind = "fixed", amount = 20 },
    cures = { sleep = false, poison = false, burn = false, freeze = false, paralysis = false },
    revive = "none",
    mood = 0,
  }
end

---@return table<string, table<string, unknown>> generated-style X-attack facts
function F.xAttackFacts()
  return {
    partyUse = { kind = "deferred", reason = "battle_only" },
    battleUse = {
      cures = { confusion = false, infatuation = false },
      guardSpec = false,
      stages = {
        attack = 1,
        defense = 0,
        specialAttack = 0,
        specialDefense = 0,
        speed = 0,
        accuracy = 0,
        critical = 0,
      },
    },
  }
end

---@param pack table battle inventory seed for the trainer side
---@param trainerMons table[] trainer combatant seeds in scenario order
---@param foeMons table[] opposing combatant seeds in scenario order
---@param moveKeys string[] move identities under fact resolution
---@param opts table? pass and fact overrides for the trainer side
---@return table detached native battle setup carrying the trainer stock
function F.trainerScenario(pack, trainerMons, foeMons, moveKeys, opts)
  local Executor = F.sessionOwner()
  local options = opts or {}
  local trainer = SessionFixture.participant(2, 2, "trainer:1", trainerMons)
  trainer.inventoryId = (pack --[[@as table<string, unknown>]]).id
  trainer.context = { aiPasses = options.passes or { "ai_pass_0", "ai_pass_1" } }
  if options.trainerItems ~= nil then
    local ordered = {}
    for _, key in
      ipairs(options.trainerItems --[[@as string[] ]])
    do
      ordered[#ordered + 1] = key
    end
    trainer.context.trainerItems = ordered
  end
  local seeds = {}
  for _, seed in ipairs(trainerMons) do
    seeds[#seeds + 1] = seed
  end
  for _, seed in ipairs(foeMons) do
    seeds[#seeds + 1] = seed
  end
  return {
    ruleset = Executor.RULESET,
    format = options.format or "single",
    sides = {
      SessionFixture.side(1, { 1 }),
      SessionFixture.side(2, { 2 }),
    },
    participants = {
      SessionFixture.participant(1, 1, "player", foeMons),
      trainer,
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, foeMons[1].id --[[@as integer]]),
      SessionFixture.position(2, 2, { 2 }, trainerMons[1].id --[[@as integer]]),
    },
    inventories = { pack },
    environment = { weather = options.weather or "none" },
    random = { seed = options.seed or F.NATIVE_SEED },
    formatState = {},
    moveFacts = F.moveFacts(moveKeys),
    speciesFacts = F.speciesFacts(seeds),
    itemFacts = options.itemFacts or {},
  }
end

---@param contracts table session owners under test driving
---@param scenario table detached native battle setup under test driving
---@return table live native session waiting on its opening decisions
function F.waitingSession(contracts, scenario)
  local session = contracts.Battle.newSession(scenario, F.trainerContent())
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the trainer duel opens its decision batch")
  return session
end

---@param session table live native session under inspection
---@param controller string controller owning the request
---@return table the open request for the controller
function F.openRequest(session, controller)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the batch stays open while requests wait")
  for _, request in ipairs(frame.request.requests) do
    if request.controller == controller then
      return request
    end
  end
  error("no open request for " .. controller)
  return nil --[[@as table]]
end

---@param state table<string, unknown> live battle state under color-change setup
---@param combatantId integer combatant receiving the override
function F.applyColorChange(state, combatantId)
  local BattleContext = require("libs.battle.src.BattleContext")
  local NativeEffectHandlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
  local BattleState = require("libs.battle.src.BattleState")
  local combatant = BattleState.combatant(state, combatantId)
  local active = combatant.active --[[@as table<string, unknown>]]
  BattleContext.wrap(state):addBattleEffect(
    NativeEffectHandlers.definitionFor("colorchange"),
    { kind = "active", combatant = combatantId, activation = active.activation },
    { kind = "test" },
    { version = 1, type = "ground" }
  )
end

return F
