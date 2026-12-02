-- Producer-to-consumer contracts for generated facts: raw native ability
-- slots preserve identical pairs (twelve supported records carry them,
-- e.g. WEAVILE/PRESSURE), special item bindings always carry their hold
-- bytes plus Fling power, and the runtime admission rejects payloads
-- missing those required fields. Source: MonCatalogCompiler ability
-- slots, ItemCatalogCompiler held behaviors, BattleRuntime admission.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

-- Identical nonzero ability pairs keep both raw slots while the
-- encounter-normalized list still collapses: the AI guessing draw fires
-- when both native slots are nonzero, even when equal.
function T.raw_ability_slots_preserve_identical_pairs()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local MonAssetSchema = F.requirePresent(
    "libs.assets.src.MonAssetSchema",
    "the mon asset schema owns catalog shapes"
  )
  local ResolvedMonSchema = F.requirePresent(
    "libs.mons.src.ResolvedMonSchema",
    "the resolved mon schema owns runtime shapes"
  )
  local base = {
    baseStats = { hp = 70, attack = 120, defense = 65, speed = 125, specialAttack = 45, specialDefense = 85 },
    types = { "dark", "ice" },
    tmhm = {},
    levelUpMoves = {},
    evolutions = {},
    icon = "WEAVILE/f0",
    portrait = "WEAVILE/f0/male/plain",
    follower = nil,
    performance = {
      power = { base = 3, min = 2, max = 5 },
      skill = { base = 3, min = 2, max = 5 },
      speed = { base = 3, min = 2, max = 5 },
      jump = { base = 3, min = 2, max = 5 },
      stamina = { base = 3, min = 2, max = 5 },
    },
  }
  local function formWith(abilities, abilitySlots)
    local form = {}
    for key, value in pairs(base) do
      form[key] = value
    end
    form.abilities = abilities
    form.abilitySlots = abilitySlots
    return form
  end
  Assert.isTrue(
    MonAssetSchema.isValidForm(formWith({ "PRESSURE" }, { "PRESSURE", "PRESSURE" }), {}),
    "identical pairs keep both raw slots"
  )
  Assert.isFalse(
    MonAssetSchema.isValidForm(formWith({ "PRESSURE" }, { "PRESSURE" }), {}),
    "raw slots always carry both native slots"
  )
  -- The resolved schema accepts the duplicate pair through the same
  -- fixture root every runtime catalog builds on.
  do
    local root = CatalogFixture.buildAssetRoot()
    root.species.CHIKORITA.forms[0].abilities = { "OVERGROW" }
    root.species.CHIKORITA.forms[0].abilitySlots = { "OVERGROW", "OVERGROW" }
    local ok, err = pcall(ResolvedMonSchema.assertCatalog, root)
    Assert.isTrue(ok, "the resolved catalog keeps identical pairs: " .. tostring(err))
  end
  -- The normalized encounter list still collapses identical pairs.
  local catalog = CatalogFixture.makeCatalog()
  local eevee = catalog:form("EEVEE", 0)
  Assert.deepEqual(eevee.abilitySlots, { "RUN_AWAY", "ADAPTABILITY" }, "distinct pairs ride both slots")
  local shedinja = catalog:form("SHEDINJA", 0)
  Assert.deepEqual(shedinja.abilitySlots, { "WONDER_GUARD", "NONE" }, "single slots pad with NONE")
end

-- Runtime admission rejects item payloads missing their required AI
-- facts: a special binding without hold bytes and a Fling record
-- without power both fail at the session boundary, never in scoring.
function T.item_admission_requires_hold_bytes_and_fling_power()
  local contracts = SessionFixture.sessionContracts()
  local Executor = F.sessionOwner()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "EEVEE", 5, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local function scenarioWith(itemFacts)
    return F.trainerScenario(pack, { holder }, { foe }, { "TACKLE" }, { passes = {}, itemFacts = itemFacts })
  end
  local badHold = {
    MEADOW_PLATE = {
      pocket = "items",
      partyUse = F.potionFacts(),
      heldBehavior = { key = "plate", params = { nativeId = 1 } },
    },
  }
  local ok, err = pcall(contracts.Battle.newSession, scenarioWith(badHold), F.trainerContent())
  Assert.isFalse(ok, "a special binding without hold bytes is rejected")

  Assert.isTrue(string.find(tostring(err), "held effect", 1, true) ~= nil, "the rejection names the hold bytes")
  local badFling = {
    POTION = {
      partyUse = F.potionFacts(),
      fling = { effect = 1 },
    },
  }
  local okFling, errFling = pcall(contracts.Battle.newSession, scenarioWith(badFling), F.trainerContent())
  Assert.isFalse(okFling, "a Fling record without power is rejected")
  Assert.isTrue(string.find(tostring(errFling), "fling", 1, true) ~= nil, "the rejection names fling power")
end

-- A plate, Griseous Orb, type booster, and real Fling record reach live
-- scoring together: the session opens and the trainer answers without
-- missing-field failures.
function T.compiler_shaped_special_items_score_without_missing_fields()
  local contracts = SessionFixture.sessionContracts()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  holder.mon.heldItem = "MEADOW_PLATE"
  local foe = F.testMon(41, 41, "EEVEE", 5, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  foe.mon.heldItem = "GRISEOUS_ORB"
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE" }, {
    passes = { "ai_pass_0", "ai_pass_1" },
    itemFacts = {
      MEADOW_PLATE = {
        pocket = "items",
        partyUse = F.potionFacts(),
        heldBehavior = { key = "plate", params = { nativeId = 10, holdEffect = 129, modifier = 20 } },
        fling = { effect = 1, power = 90 },
      },
      GRISEOUS_ORB = {
        pocket = "items",
        partyUse = F.potionFacts(),
        heldBehavior = { key = "griseous_orb", params = { nativeId = 11, holdEffect = 2, modifier = 0 } },
        fling = { effect = 1, power = 90 },
      },
      CHARCOAL = {
        pocket = "items",
        partyUse = F.potionFacts(),
        heldBehavior = { key = "held", params = { nativeId = 12, holdEffect = 73, modifier = 20 } },
        fling = { effect = 1, power = 30 },
      },
    },
  })
  local session = F.waitingSession(contracts, scenario)
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  Assert.isTrue(reply.choices[1].kind == "attack", "the trainer answers with compiled special items")
  session:dispose()
end

return { tests = T }
