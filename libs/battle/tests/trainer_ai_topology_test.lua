-- Explicit doubles topology: screens split 2/3 with two living targets
-- on the target side, adjacent-opponents spread keys the same count,
-- and all-adjacent spread keys every other living battler. No
-- total-population guessing fallback remains. Source: battle_util.c
-- GetMonsHitCount and the CalcMoveDamage screen/spread arms.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

---@param atk table<string, unknown> attacker battler record under the preview
---@param tgt table<string, unknown> target battler record under the preview
---@param opts table? screen/spread/topology overrides
---@return table program state for one calcPreview call
local function previewState(atk, tgt, opts)
  local options = opts or {}
  local TrainerAiProgram = F.requirePresent(
    "libs.battle.src.gen4.TrainerAiProgram",
    "the trainer program owns semantic type identities"
  )
  local TypeEffectiveness = require("libs.battle.src.gen4.TypeEffectiveness")
  local chart = F.nativeChart()
  local reverse = {}
  for key, id in pairs(TrainerAiProgram.TYPE_IDS) do
    reverse[id] = key
  end
  local function pairEffectiveness(moveType, defense)
    local attackKey = reverse[moveType]
    local defendKey = reverse[defense]
    Assert.notNil(attackKey, "preview types resolve")
    Assert.notNil(defendKey, "preview types resolve")
    local resolved = TypeEffectiveness.resolve(chart, attackKey, { defendKey }, {})
    return resolved.numerator, resolved.denominator
  end
  local moveId = options.moveId or 10
  local byId = {
    [moveId] = { effect = 0, power = options.power or 80, moveType = "normal", category = options.category or "physical" },
  }
  if options.range ~= nil then
    byId[moveId].range = options.range
  end
  return {
    facts = {
      atk = 1,
      tgt = 0,
      battlers = { [0] = tgt, [1] = atk },
      moveById = byId,
      moveIdByKey = {},
      chart = chart,
      pairEffectiveness = pairEffectiveness,
      round = 2,
      battleType = 3,
      weatherClass = 0,
      airLock = false,
      trickRoom = false,
      gravity = false,
      mudSport = false,
      waterSport = false,
      reflect = options.reflect or false,
      lightScreen = options.lightScreen or false,
      flowerGiftAtk = false,
      flowerGiftDef = false,
      chargeHit = false,
      fieldWord = 0,
      sideWords = { [0] = 0, [1] = 0 },
      sideLayers = { [0] = { spikes = 0, toxicSpikes = 0 }, [1] = { spikes = 0, toxicSpikes = 0 } },
      targetSideAlive = options.targetSideAlive,
      otherAlive = options.otherAlive,
      heldEffects = {},
      heldMods = {},
    },
  }
end

---@param stats table<string, integer> base battle stats under the preview
---@param t1 integer numeric primary type
---@param t2 integer numeric secondary type
---@return table battler record with neutral stages and no modifiers
local function battler(stats, t1, t2)
  return {
    ability = 0,
    effAbility = 0,
    item = 0,
    effItem = 0,
    stages = { 6, 6, 6, 6, 6, 6, 6, 6 },
    t1 = t1,
    t2 = t2,
    atk = stats.attack,
    def = stats.defense,
    spa = stats.specialAttack,
    spd = stats.specialDefense,
    spe = stats.speed or 50,
    level = 50,
    hp = 100,
    maxHp = 100,
    status = 0,
    status2 = 0,
    moveFlags = 0,
    moves = { 0, 0, 0, 0 },
    pp = {},
    gender = 0,
    weightHg = 0,
    friendship = 0,
    ivs = {},
    lastMove = 0,
    entryMoves = { 0, 0, 0, 0 },
    entryAbility = 0,
    speciesAbilities = { 0, 0 },
    suppressed = false,
    magnetRise = false,
    roosted = false,
    miracleEye = false,
    foresight = false,
    flingPower = 0,
    flashFireActive = false,
    w88neg = false,
    w94 = 0,
    enteredWithItem = false,
  }
end

local function typeIds()
  local TrainerAiProgram = F.requirePresent(
    "libs.battle.src.gen4.TrainerAiProgram",
    "the trainer program owns semantic type identities"
  )
  return TrainerAiProgram.TYPE_IDS --[[@as table<string, integer>]]
end

-- Hand evaluation: atk 100, power 80, level factor 22, def 100, neutral
-- stages: floor(floor(100*80*22/100)/50) = floor(1760/50) = 35.
-- Reflect halves the pre-+2 base: two living targets split 2/3
-- (floor(35*2/3) = 23; +2 = 25); one living target halves
-- (floor(35/2) = 17; +2 = 19).
function T.screens_split_two_thirds_with_two_living_targets()
  local Preview = F.requirePresent(
    "libs.battle.src.gen4.TrainerAiPreview",
    "the trainer preview owns staged damage"
  )
  local ids = typeIds()
  local stats = { attack = 100, defense = 100, specialAttack = 100, specialDefense = 100, speed = 50 }
  local atk = battler(stats, ids.water, ids.water)
  local tgt = battler(stats, ids.normal, ids.normal)
  local ids2 = typeIds()
  local two = Preview.calcPreview(previewState(atk, tgt, { reflect = true, targetSideAlive = 2, otherAlive = 3 }), 10, 80, ids2.normal, 0)
  local one = Preview.calcPreview(previewState(atk, tgt, { reflect = true, targetSideAlive = 1, otherAlive = 2 }), 10, 80, ids2.normal, 0)
  Assert.equal(two, 25, "two living targets split Reflect 2/3")
  Assert.equal(one, 19, "one living target halves Reflect")
end



-- Adjacent-opponents spread keys the target side: with two living
-- targets it quarters the pre-+2 base, with one it leaves it whole.
-- Hand evaluation: base 35 (as above); spread floor(35*3/4) = 26; +2 = 28
-- against two, 35 + 2 = 37 against one.
function T.adjacent_spread_keys_the_target_side_count()
  local Preview = F.requirePresent(
    "libs.battle.src.gen4.TrainerAiPreview",
    "the trainer preview owns staged damage"
  )
  local ids = typeIds()
  local stats = { attack = 100, defense = 100, specialAttack = 100, specialDefense = 100, speed = 50 }
  local atk = battler(stats, ids.water, ids.water)
  local tgt = battler(stats, ids.normal, ids.normal)
  local two = Preview.calcPreview(
    previewState(atk, tgt, { range = 4, targetSideAlive = 2, otherAlive = 3 }),
    10,
    80,
    ids.normal,
    0
  )
  local one = Preview.calcPreview(
    previewState(atk, tgt, { range = 4, targetSideAlive = 1, otherAlive = 2 }),
    10,
    80,
    ids.normal,
    0
  )
  Assert.equal(two, 28, "two living targets spread adjacent-opponents damage")
  Assert.equal(one, 37, "one living target skips the spread")
end

-- All-adjacent spread keys every other living battler: with two others
-- it quarters the pre-+2 base even when the target stands alone, while a
-- lone other leaves it whole. This is the GetMonsHitCount flag-0
-- contract, distinct from the target-side flag-1 contract above.
function T.all_adjacent_spread_keys_other_living_battlers()
  local Preview = F.requirePresent(
    "libs.battle.src.gen4.TrainerAiPreview",
    "the trainer preview owns staged damage"
  )
  local ids = typeIds()
  local stats = { attack = 100, defense = 100, specialAttack = 100, specialDefense = 100, speed = 50 }
  local atk = battler(stats, ids.water, ids.water)
  local tgt = battler(stats, ids.normal, ids.normal)
  local two = Preview.calcPreview(
    previewState(atk, tgt, { range = 8, targetSideAlive = 1, otherAlive = 2 }),
    10,
    80,
    ids.normal,
    0
  )
  local one = Preview.calcPreview(
    previewState(atk, tgt, { range = 8, targetSideAlive = 1, otherAlive = 1 }),
    10,
    80,
    ids.normal,
    0
  )
  Assert.equal(two, 28, "two other battlers spread all-adjacent damage")
  Assert.equal(one, 37, "one other battler skips the spread")
end

-- A real doubles answer traverses the production projection: dropping
-- the side-count field would fail the facts admission instead of
-- silently falling back, so a green answer proves the projection rides
-- the composed path.
function T.real_doubles_answer_rides_the_production_topology()
  local contracts = SessionFixture.sessionContracts()
  local Executor = F.sessionOwner()
  local lead = F.testMon(3, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local mate = F.testMon(4, 24, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foeA = F.testMon(1, 41, "TOTODILE", 5, { ability = "TORRENT", moves = { "TACKLE" } })
  local foeB = F.testMon(2, 42, "TOTODILE", 5, { ability = "TORRENT", moves = { "TACKLE" } })
  local trainer = SessionFixture.participant(2, 2, "trainer:1", { lead, mate })
  trainer.context = { aiPasses = {} }
  local scenario = {
    ruleset = Executor.RULESET,
    format = "double",
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "player", { foeA, foeB }),
      trainer,
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, foeA.id),
      SessionFixture.position(2, 1, { 1 }, foeB.id),
      SessionFixture.position(3, 2, { 2 }, lead.id),
      SessionFixture.position(4, 2, { 2 }, mate.id),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = F.NATIVE_SEED },
    formatState = {},
    moveFacts = F.moveFacts({ "TACKLE" }),
    speciesFacts = F.speciesFacts({ lead, mate, foeA, foeB }),
    itemFacts = {},
  }
  local session = F.waitingSession(contracts, scenario)
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  Assert.equal(#reply.choices, 2, "both trainer actors answer")
  for _, choice in ipairs(reply.choices) do
    Assert.equal(choice.kind, "attack", "the flagless doubles line strikes")
  end
  session:dispose()
end

return { tests = T }
