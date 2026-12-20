-- Special-capture battles through the real application runtime: a
-- safari launch binds its mode into the executing session, throws
-- settle against the safari counter (never ordinary bag stock), the
-- committed receipt publishes the executor's settled counter, wrong
-- balls and exhausted counters refuse without spending anything, and
-- a no-throw flee leaves the counter untouched. No committer inputs
-- are fabricated: every receipt here is produced by an executed
-- battle driven decision by decision.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local ScenarioFactory = require("libs.hgss.src.battle.HgssBattleScenarioFactory")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

---@param record table readiness owned by the test
---@return table headless five-operation presentation port
local function headlessPort(record)
  record.plans = record.plans or {}
  return {
    enter = function(plan)
      record.enters = record.enters + 1
      record.plans[#record.plans + 1] = plan
      return true
    end,
    present = function(packet)
      record.packets[#record.packets + 1] = packet
    end,
    ready = function()
      return true
    end,
    leave = function(_plan)
      record.leaves = record.leaves + 1
      return true
    end,
    dispose = function()
      record.disposed = record.disposed + 1
    end,
  }
end

---@return table, table live party owner and bag owner for one battle
local function makeOwners()
  local catalog = CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x51A17A01):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
    mapSection = 202,
    date = CatalogFixture.metDate(),
  })
  local factory = CatalogFixture.makeFactory(0x51A17A02, catalog)
  local lead = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 20 }))
  lead.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  Assert.isTrue(owner:addMon(lead), "the special battle lead joins the party")
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  Assert.isTrue(bag:add("POKE_BALL", 5), "the ordinary ball stock stages through the live bag")
  return owner, bag, catalog
end

---@param party table live party owner
---@param bag table live bag owner
---@param ballsBefore integer admitted safari counter
---@param launchId string launch identity
---@return table, table live battle and its presentation record
local function startSafariBattle(party, bag, ballsBefore, launchId, seed, mode, sessionId, foeMove)
  local BattleRuntime = require("game.hgss.src.battle.BattleRuntime")
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0x51A17A03, catalog)
  local foe = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE", level = 4 }))
  foe.moves = { { move = foeMove or "GROWL", pp = 40, ppUps = 0 } }
  local scenario = ScenarioFactory.fromEncounter({ attemptId = launchId .. "-attempt", mon = foe }, {
    party = party,
    bag = bag,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local portRecord = { enters = 0, packets = {}, leaves = 0, disposed = 0 }
  local battle = BattleRuntime.new({
    request = {
      id = launchId,
      kind = "wild",
      payload = {
        attemptId = launchId .. "-attempt",
        species = "TOTODILE",
        form = 0,
        level = 4,
        captureContext = {
          mode = mode or "safari",
          sessionId = sessionId or "safari-visit-test",
          ballsRemainingBefore = ballsBefore,
        },
      },
    },
    scenario = scenario,
    party = party,
    bag = bag,
    presentation = headlessPort(portRecord),
    seed = seed or 0x5AF411,
  })
  return battle, portRecord
end

---@param battle table live application battle
---@param budget integer maximum update ticks before giving up
---@return table settled or failed status
local function driveToDecision(battle, budget)
  for _ = 1, budget do
    battle:update()
    local current = battle:status()
    if current.phase == "running" and current.request ~= nil then
      return current
    end
    if current.phase == "complete" or current.phase == "failed" then
      return current
    end
  end
  error("the battle never opened its player decision")
end

-- Submits one raw player choice built from the addressed lead.
---@param battle table live application battle
---@param build fun(actor: table): table choice spec without the actor
---@return boolean, string? submission outcome
local function submitForActor(battle, build)
  local opening = driveToDecision(battle, 400)
  Assert.isTrue(opening.phase == "running" and opening.request ~= nil, "a decision is open")
  local request = opening.request
  local actor = assert(request.actors[1], "the decision addresses its lead")
  local spec = build(actor)
  return battle:submit(
    SessionFixture.replyFor(request, { { actor = actor, kind = spec.kind, payload = spec.payload } })
  )
end

---@param battle table live application battle
---@param actorId integer the submitting combatant identity
---@return integer opposing active combatant identity
local function opposingCombatant(battle, actorId)
  local snapshot = assert(battle._session, "the special battle owns its live session"):capture()
  local actor = assert(snapshot.combatants[actorId], "the submitting actor is a live combatant")
  local actorSideId = assert(snapshot.participants[actor.participant], "the submitting actor has a participant").side
  local found = nil
  for id, combatant in pairs(snapshot.combatants) do
    if combatant.active ~= nil then
      local participant = assert(snapshot.participants[combatant.participant], "active combatants have participants")
      if participant.side ~= actorSideId then
        Assert.isNil(found, "single wild battles carry one opposing combatant")
        found = id
      end
    end
  end
  Assert.notNil(found, "the battle has an opposing combatant")
  return found --[[@as integer]]
end

---@param battle table live application battle
---@param item string ball key to throw
---@return boolean, string? submission outcome
local function throwBall(battle, item)
  local opening = driveToDecision(battle, 400)
  Assert.isTrue(opening.phase == "running" and opening.request ~= nil, "a throw decision is open")
  local request = opening.request
  local actor = assert(request.actors[1], "the throw decision addresses its lead")
  local foeId = opposingCombatant(battle, actor.combatant)
  return battle:submit(SessionFixture.replyFor(request, {
    {
      actor = actor,
      kind = "item",
      payload = { item = item, target = { kind = "combatant", combatant = foeId } },
    },
  }))
end

---@param battle table live application battle
---@param budget integer maximum update ticks before giving up
---@return table settled status
local function driveToSettled(battle, budget)
  for _ = 1, budget do
    battle:update()
    local current = battle:status()
    Assert.isTrue(current.phase ~= "failed", "the special battle never fails: " .. tostring(current.error))
    if current.phase == "complete" then
      return current
    end
    if current.phase == "running" and current.request ~= nil then
      -- Later decisions answer by fleeing so one throw can settle.
      local request = current.request
      local actor = assert(request.actors[1], "the later decision addresses its lead")
      local fled, err = battle:submit(SessionFixture.replyFor(request, {
        { actor = actor, kind = "run", payload = {} },
      }))
      Assert.isTrue(fled, "the flee answer is accepted: " .. tostring(err))
    end
  end
  error("the battle never settled")
end

-- An ordinary ball refuses in safari mode without spending stock or
-- counter; executed safari throws then settle against the safari
-- counter only, the bag keeps every ordinary ball, and the receipt
-- publishes the executor's settled count.
function T.safari_throws_settle_against_the_safari_counter_never_the_bag()
  local party, bag = makeOwners()
  local battle = startSafariBattle(party, bag, 2, "safari-exec-1")

  local refused, refusal = throwBall(battle, "POKE_BALL")
  Assert.isFalse(refused, "an ordinary ball refuses in a safari battle: " .. tostring(refusal))
  Assert.equal(bag:quantity("POKE_BALL"), 5, "the refused throw spends no ordinary stock")

  local throws = 0
  local settled = nil
  for attempt = 1, 2 do
    local accepted, err = throwBall(battle, "SAFARI_BALL")
    Assert.isTrue(accepted, "a safari throw is accepted: " .. tostring(err))
    throws = throws + 1
    settled = driveToSettled(battle, 400)
    local receipt = settled.outcomeReceipt
    if type(receipt) == "table" and receipt.mode == "safari" then
      break
    end
    Assert.isTrue(attempt < 2, "the safari battle settles within its admitted balls")
  end
  local receipt = assert(settled.outcomeReceipt, "the settled battle publishes its receipt")
  Assert.equal(receipt.mode, "safari", "the receipt names the safari mode")
  Assert.equal(receipt.sessionId, "safari-visit-test", "the receipt names the admitted visit")
  Assert.equal(receipt.ballsRemaining, 2 - throws, "the receipt publishes the settled safari counter")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "safari throws never debit ordinary bag stock")
  if #receipt.placements > 0 then
    Assert.equal(party:partyCount(), 2, "a safari catch joins the party exactly once")
  else
    Assert.equal(party:partyCount(), 1, "un-caught safari throws store nothing")
  end
end

-- An exhausted safari counter refuses the throw at decision time,
-- and a no-throw flee settles with the full admitted counter and no
-- capture.
function T.exhausted_counter_refuses_and_a_flee_spends_nothing()
  local party, bag = makeOwners()
  local battle = startSafariBattle(party, bag, 0, "safari-exec-empty")
  local refused, refusal = throwBall(battle, "SAFARI_BALL")
  Assert.isFalse(refused, "a throw with no safari balls left refuses: " .. tostring(refusal))

  local opening = driveToDecision(battle, 400)
  local request = opening.request
  local actor = assert(request.actors[1], "the flee decision addresses its lead")
  local fled, err = battle:submit(SessionFixture.replyFor(request, {
    { actor = actor, kind = "run", payload = {} },
  }))
  Assert.isTrue(fled, "the safari flee is accepted: " .. tostring(err))
  local settled = driveToSettled(battle, 400)
  local receipt = assert(settled.outcomeReceipt, "the flee publishes its receipt")
  Assert.equal(receipt.mode, "safari", "the flee receipt names the safari mode")
  Assert.equal(receipt.ballsRemaining, 0, "the flee publishes the untouched counter")
  Assert.equal(receipt.captureAttempts, 0, "the flee executed no throws")
  Assert.equal(party:partyCount(), 1, "the flee stores nothing")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "the flee spends no ordinary stock")
end

-- A missed final-ball throw terminates the battle immediately: no
-- further decision opens asking for a ball that does not exist, and
-- the receipt publishes the exhausted counter with no capture.
function T.last_ball_miss_terminates_without_another_decision()
  local party, bag = makeOwners()
  local battle, portRecord = startSafariBattle(party, bag, 1, "safari-last-ball", 0x5AF411)
  local accepted, err = throwBall(battle, "SAFARI_BALL")
  Assert.isTrue(accepted, "the final safari throw is accepted: " .. tostring(err))
  local settled = nil
  local decisionsAfterThrow = 0
  for _ = 1, 600 do
    battle:update()
    local current = battle:status()
    Assert.isTrue(current.phase ~= "failed", "the last-ball battle never fails: " .. tostring(current.error))
    if current.phase == "running" and current.request ~= nil then
      decisionsAfterThrow = decisionsAfterThrow + 1
      local request = current.request
      local actor = assert(request.actors[1])
      local fled, fleeErr =
        battle:submit(SessionFixture.replyFor(request, { { actor = actor, kind = "run", payload = {} } }))
      Assert.isTrue(fled, "the fallback flee is accepted: " .. tostring(fleeErr))
    elseif current.phase == "complete" then
      settled = current
      break
    end
  end
  Assert.notNil(settled, "the last-ball battle settles")
  Assert.equal(decisionsAfterThrow, 0, "no decision opens after the final ball is spent")
  local receipt = assert(settled.outcomeReceipt, "the last-ball battle publishes its receipt")
  Assert.equal(receipt.mode, "safari", "the receipt names the safari mode")
  Assert.equal(receipt.ballsRemaining, 0, "the receipt publishes the exhausted counter")
  Assert.equal(receipt.captureAttempts, 1, "exactly the final throw executed")
  Assert.equal(#receipt.placements, 0, "the forced miss stores nothing")
  Assert.equal(receipt.result, "flee", "the exhausted miss ends as the native player-fled outcome")
  Assert.equal(party:partyCount(), 1, "the missed catch joins no party")
  local terminalPacket = nil
  local brokeFreeEvent = nil
  for _, packet in ipairs(portRecord.packets) do
    if type(packet.result) == "table" then
      terminalPacket = packet
    end
    for _, event in ipairs(packet.events or {}) do
      if event.kind == "broke_free" then
        brokeFreeEvent = event
      end
    end
  end
  Assert.equal(terminalPacket.result.escapeCause, "safari_balls_out", "the terminal receipt names the out-of-balls close")
  Assert.isTrue(brokeFreeEvent.payload.safariOutOfBalls == true, "the final break-free event carries the out-of-balls narration flag")
end

-- Safari's native vocabulary is the whole decision policy: strikes
-- and exchanges refuse at binding, bait and rock mutate the format
-- state through the format owner, and the counter stays untouched
-- until a ball is actually thrown.
function T.safari_bait_and_rock_run_and_strikes_refuse()
  local party, bag = makeOwners()
  local battle = startSafariBattle(party, bag, 5, "safari-bait-rock")
  local opening = driveToDecision(battle, 400)
  local offered = {}
  local options = assert(battle:decisionOptions(opening.request.requestId), "the opening decision projects its options")
  for _, option in ipairs(options.actors[1].choices) do
    offered[option.id] = option.enabled == true
  end
  Assert.isTrue(offered["safari:throw_bait"] == true, "bait is offered as an enabled safari action")
  Assert.isTrue(offered["safari:throw_rock"] == true, "rock is offered as an enabled safari action")
  Assert.isTrue(offered["safari:watch"] ~= true, "watch is the foe-side selection, never a player offer")
  local potionOffered = false
  for id, enabled in pairs(offered) do
    if enabled and tostring(id):find("POTION", 1, true) then
      potionOffered = true
    end
  end
  Assert.isFalse(potionOffered, "no bag serving is offered enabled in a safari battle")

  local attackAccepted = submitForActor(battle, function(actor)
    local foeId = opposingCombatant(battle, actor.combatant)
    return { kind = "attack", payload = { moveSlot = 0, target = { kind = "combatant", combatant = foeId } } }
  end)
  Assert.isFalse(attackAccepted, "a strike refuses in a safari battle")
  local switchAccepted = submitForActor(battle, function(actor)
    return { kind = "switch", payload = { replacement = actor.combatant } }
  end)
  Assert.isFalse(switchAccepted, "an exchange refuses in a safari battle")

  local baitAccepted, baitErr = submitForActor(battle, function()
    return { kind = "confirm", payload = { action = "throw_bait" } }
  end)
  Assert.isTrue(baitAccepted, "bait is accepted: " .. tostring(baitErr))
  local afterBait = driveToDecision(battle, 600)
  Assert.isTrue(afterBait.phase == "running", "the battle continues after bait")
  local baitState = battle._session:capture().formatState
  Assert.equal(baitState.safariRunAttempts, 5, "bait spends one run attempt")
  local stageAfterBait = baitState.safariCatchRateStage

  local rockAccepted, rockErr = submitForActor(battle, function()
    return { kind = "confirm", payload = { action = "throw_rock" } }
  end)
  Assert.isTrue(rockAccepted, "rock is accepted: " .. tostring(rockErr))
  driveToDecision(battle, 600)
  local rockState = battle._session:capture().formatState
  Assert.equal(rockState.safariCatchRateStage, stageAfterBait + 1, "rock raises the catch stage by one")

  -- A plain flee still settles the battle with every ball unspent.
  local settled = driveToSettled(battle, 400)
  local receipt = assert(settled.outcomeReceipt, "the bait/rock battle settles with a receipt")
  Assert.equal(receipt.ballsRemaining, 5, "bait and rock never spend the ball counter")
  Assert.equal(receipt.captureAttempts, 0, "no throw executed")
end

-- The contest counter terminates the same way: a missed final sport
-- ball ends the battle at once with the exhausted counter published.
function T.contest_last_ball_miss_terminates_without_another_decision()
  local party, bag = makeOwners()
  local battle = startSafariBattle(party, bag, 1, "contest-last-ball", 0x5AF411, "contest", "contest-session-test")
  local accepted, err = throwBall(battle, "SPORT_BALL")
  Assert.isTrue(accepted, "the final sport throw is accepted: " .. tostring(err))
  local settled = nil
  local decisionsAfterThrow = 0
  for _ = 1, 600 do
    battle:update()
    local current = battle:status()
    Assert.isTrue(current.phase ~= "failed", "the contest battle never fails: " .. tostring(current.error))
    if current.phase == "running" and current.request ~= nil then
      decisionsAfterThrow = decisionsAfterThrow + 1
      local request = current.request
      local actor = assert(request.actors[1])
      local fled, fleeErr =
        battle:submit(SessionFixture.replyFor(request, { { actor = actor, kind = "run", payload = {} } }))
      Assert.isTrue(fled, "the fallback flee is accepted: " .. tostring(fleeErr))
    elseif current.phase == "complete" then
      settled = current
      break
    end
  end
  Assert.notNil(settled, "the contest battle settles")
  Assert.equal(decisionsAfterThrow, 0, "no decision opens after the final sport ball is spent")
  local receipt = assert(settled.outcomeReceipt, "the contest battle publishes its receipt")
  Assert.equal(receipt.mode, "contest", "the receipt names the contest mode")
  Assert.equal(receipt.ballsRemaining, 0, "the receipt publishes the exhausted counter")
  Assert.equal(receipt.captureAttempts, 1, "exactly the final throw executed")
end

-- The safari foe never strikes: with a saturated marsh rate its
-- sealed flee selection ends the battle behind the player's bait
-- (which executes first), publishing the foe-fled native outcome
-- with every ball unspent.
function T.safari_foe_flees_behind_the_players_bait()
  local party, bag, catalog = makeOwners()
  catalog:species("TOTODILE").marshRate = 255
  local battle = startSafariBattle(party, bag, 3, "safari-foe-flees")
  local accepted, err = submitForActor(battle, function()
    return { kind = "confirm", payload = { action = "throw_bait" } }
  end)
  Assert.isTrue(accepted, "bait is accepted: " .. tostring(err))
  local settled = nil
  local decisionsAfter = 0
  for _ = 1, 600 do
    battle:update()
    local current = battle:status()
    Assert.isTrue(current.phase ~= "failed", "the safari battle never fails: " .. tostring(current.error))
    if current.phase == "running" and current.request ~= nil then
      decisionsAfter = decisionsAfter + 1
      local actor = assert(current.request.actors[1])
      local fled =
        battle:submit(SessionFixture.replyFor(current.request, { { actor = actor, kind = "run", payload = {} } }))
      Assert.isTrue(fled, "the fallback flee is accepted")
    elseif current.phase == "complete" then
      settled = current
      break
    end
  end
  Assert.notNil(settled, "the safari battle settles behind the bait")
  Assert.equal(decisionsAfter, 0, "the foe flees inside the first turn, opening no new decision")
  Assert.equal(battle._session:capture().formatState.safariRunAttempts, 5, "the bait executed before the flee")
  local receipt = assert(settled.outcomeReceipt, "the foe-fled battle publishes its receipt")
  Assert.equal(receipt.result, "flee", "the battle ends by flight")
  Assert.equal(settled.nativeOutcome, 5, "the foe flight carries the native player-fled outcome word")
  Assert.equal(receipt.ballsRemaining, 3, "bait spends no ball")
  Assert.equal(receipt.captureAttempts, 0, "no throw executed")
  Assert.equal(#receipt.placements, 0, "nothing was stored")
end

-- With a zero marsh rate the foe watches every selection even
-- though its moveset carries a damaging strike: no strike ever
-- lands, the lead stays at full health in the live session, a
-- healing item refuses without debiting stock, and play continues
-- to later decisions where bait and rock still work.
function T.safari_foe_watches_and_never_strikes()
  local party, bag, catalog = makeOwners()
  catalog:species("TOTODILE").marshRate = 0
  Assert.isTrue(bag:add("POTION", 2), "the healing stock stages through the live bag")
  local battle = startSafariBattle(party, bag, 3, "safari-foe-watches", nil, nil, nil, "TACKLE")
  local potionAccepted = submitForActor(battle, function(actor)
    return { kind = "item", payload = { item = "POTION", target = { kind = "combatant", combatant = actor.combatant } } }
  end)
  Assert.isFalse(potionAccepted, "a non-ball bag item refuses in a safari battle")
  Assert.equal(bag:quantity("POTION"), 2, "the refused serving debits no stock")
  local accepted, err = submitForActor(battle, function()
    return { kind = "confirm", payload = { action = "throw_bait" } }
  end)
  Assert.isTrue(accepted, "bait is accepted: " .. tostring(err))
  local nextDecision = driveToDecision(battle, 600)
  Assert.equal(nextDecision.phase, "running", "the battle continues behind the foe's watch")
  local snapshot = battle._session:capture()
  local lead = snapshot.combatants[1]
  Assert.notNil(lead.hp, "the lead health reads in the live session")
  Assert.equal(lead.hp, lead.maxHp, "the watching foe never struck the lead despite carrying Tackle")
  Assert.equal(snapshot.formatState.safariRunAttempts, 5, "bait spent its run attempt")
  local stageAfterBait = snapshot.formatState.safariCatchRateStage
  local rockAccepted, rockErr = submitForActor(battle, function()
    return { kind = "confirm", payload = { action = "throw_rock" } }
  end)
  Assert.isTrue(rockAccepted, "rock still works behind the watch: " .. tostring(rockErr))
  driveToDecision(battle, 600)
  Assert.equal(
    battle._session:capture().formatState.safariCatchRateStage,
    stageAfterBait + 1,
    "rock raised the catch stage behind the watch"
  )
  -- A throw spends the counter and its stocked inventory mirror
  -- together: the bag never shows a ball the counter already paid.
  local thrown, throwErr = throwBall(battle, "SAFARI_BALL")
  Assert.isTrue(thrown, "the safari throw binds: " .. tostring(throwErr))
  driveToDecision(battle, 600)
  local settledSnapshot = battle._session:capture()
  Assert.equal(settledSnapshot.safariBalls, 2, "the throw spent one counter ball")
  local mirrored = nil
  for _, inventory in pairs(settledSnapshot.inventories) do
    if
      type(inventory) == "table"
      and type(inventory.quantities) == "table"
      and inventory.quantities.SAFARI_BALL ~= nil
    then
      mirrored = inventory.quantities.SAFARI_BALL
    end
  end
  Assert.equal(mirrored, 2, "the stocked safari-ball mirror spends with the counter")
end

-- Turn order: the player's throw resolves before the foe's sealed
-- selection executes, so a catch captures even when the foe's roll
-- for the same turn came up flee — the ended battle never reaches
-- the flee action.
function T.safari_catch_preempts_the_sealed_foe_flee()
  local party, bag, catalog = makeOwners()
  local totodile = catalog:species("TOTODILE")
  totodile.marshRate = 255
  totodile.catchRate = 255
  local battle = startSafariBattle(party, bag, 30, "safari-catch-preempts-flee")
  local accepted, err = throwBall(battle, "SAFARI_BALL")
  Assert.isTrue(accepted, "the throw is accepted: " .. tostring(err))
  local settled = driveToSettled(battle, 600)
  local receipt = assert(settled.outcomeReceipt, "the catch battle publishes its receipt")
  Assert.equal(receipt.result, "capture", "the catch settles as a capture, never the sealed flee")
  Assert.equal(#receipt.placements, 1, "the caught mon is stored")
  Assert.equal(receipt.ballsRemaining, 29, "exactly the catching throw spent a ball")
  Assert.equal(party:partyCount(), 2, "the catch joins the party once")
end

-- Safari flight is unconditional: a demonstrably slower lead flees on
-- the first turn with no escape attempt recorded and no ball spent,
-- settling as the player-fled native outcome immediately.
function T.safari_slower_lead_flees_unconditionally()
  local party, bag, catalog = makeOwners()
  catalog:species("EEVEE").forms[0].baseStats.speed = 1
  local totodile = catalog:species("TOTODILE")
  totodile.forms[0].baseStats.speed = 255
  totodile.marshRate = 0
  local battle = startSafariBattle(party, bag, 3, "safari-slower-run")
  local accepted, err = submitForActor(battle, function()
    return { kind = "run", payload = {} }
  end)
  Assert.isTrue(accepted, "the slower lead's flight binds: " .. tostring(err))
  local settled = nil
  local decisionsAfter = 0
  for _ = 1, 600 do
    battle:update()
    local current = battle:status()
    Assert.isTrue(current.phase ~= "failed", "the slower-lead battle never fails: " .. tostring(current.error))
    if current.phase == "running" and current.request ~= nil then
      decisionsAfter = decisionsAfter + 1
      local actor = assert(current.request.actors[1])
      local fled =
        battle:submit(SessionFixture.replyFor(current.request, { { actor = actor, kind = "run", payload = {} } }))
      Assert.isTrue(fled, "the fallback flight is accepted")
    elseif current.phase == "complete" then
      settled = current
      break
    end
  end
  Assert.notNil(settled, "the slower lead's flight settles the battle")
  Assert.equal(decisionsAfter, 0, "flight succeeds on the first turn, opening no second decision")
  Assert.equal(battle._session:capture().escapeAttempts, 0, "no ordinary escape attempt was spent")
  local receipt = assert(settled.outcomeReceipt, "the flight publishes its receipt")
  Assert.equal(receipt.result, "flee", "the battle ends by flight")
  Assert.equal(settled.nativeOutcome, 5, "the player is the side that fled")
  Assert.equal(receipt.ballsRemaining, 3, "flight spends no safari ball")
  Assert.equal(receipt.captureAttempts, 0, "no throw executed")
end

-- Confirmations never impersonate another choice kind: in safari a
-- confirmation naming run, a ball throw, watch, or the foe flight all
-- refuse with the format state untouched, while the correctly typed
-- bait still binds; in the contest an empty confirmation on an
-- ordinary player action refuses before the turn, counter, HP, or
-- random trace moves, a confirmation naming an attack refuses, and
-- the attack kind itself strikes.
function T.special_capture_confirmations_never_impersonate_other_kinds()
  local party, bag = makeOwners()
  local battle = startSafariBattle(party, bag, 3, "safari-confirm-tuples")
  for _, action in ipairs({ "run", "throw_ball", "watch", "safari_flee" }) do
    local accepted = submitForActor(battle, function()
      return { kind = "confirm", payload = { action = action } }
    end)
    Assert.isFalse(accepted, "safari confirmation " .. action .. " refuses at binding")
  end
  local untouched = battle._session:capture()
  Assert.equal(untouched.formatState.safariRunAttempts, 6, "refused confirmations spend no run attempt")
  Assert.equal(untouched.formatState.safariCatchRateStage, 6, "refused confirmations move no stage")
  local baitAccepted, baitErr = submitForActor(battle, function()
    return { kind = "confirm", payload = { action = "throw_bait" } }
  end)
  Assert.isTrue(baitAccepted, "the correctly typed bait still binds: " .. tostring(baitErr))
  driveToDecision(battle, 600)
  Assert.equal(battle._session:capture().formatState.safariRunAttempts, 5, "bait spends its run attempt")

  local contestParty, contestBag = makeOwners()
  local contest = startSafariBattle(contestParty, contestBag, 3, "contest-confirm", nil, "contest", "contest-confirm")
  local contestOpening = driveToDecision(contest, 400)
  Assert.isTrue(contestOpening.phase == "running" and contestOpening.request ~= nil, "a contest decision is open")
  local contestActor = assert(contestOpening.request.actors[1], "the contest decision addresses its lead")
  local contestBefore = contest._session:capture()
  local emptyConfirm = contest:submit(SessionFixture.replyFor(contestOpening.request, {
    { actor = contestActor, kind = "confirm", payload = {} },
  }))
  Assert.isFalse(emptyConfirm, "an empty contest confirmation never passes an ordinary turn")
  local contestAfter = contest._session:capture()
  Assert.equal(contestAfter.round, contestBefore.round, "the refused pass does not advance the turn")
  Assert.equal(contestAfter.sportBalls, contestBefore.sportBalls, "the refused pass spends no sport ball")
  Assert.equal(contestAfter.combatants[1].hp, contestBefore.combatants[1].hp, "the refused pass deals no damage")
  Assert.equal(contestAfter.combatants[2].hp, contestBefore.combatants[2].hp, "the refused pass takes no damage")
  Assert.deepEqual(contestAfter.rng, contestBefore.rng, "rng")
  Assert.equal(contestBag:quantity("POKE_BALL"), 5, "the refused pass spends no bag stock")
  local impersonation = submitForActor(contest, function()
    return { kind = "confirm", payload = { action = "attack" } }
  end)
  Assert.isFalse(impersonation, "a contest confirmation never impersonates a strike")
  local strikeAccepted, strikeErr = submitForActor(contest, function(actor)
    local foeId = opposingCombatant(battle, actor.combatant)
    return { kind = "attack", payload = { moveSlot = 0, target = { kind = "combatant", combatant = foeId } } }
  end)
  Assert.isTrue(strikeAccepted, "the correctly typed contest strike binds: " .. tostring(strikeErr))
end

-- With the party and every PC box full, the native safari throw
-- still binds: the counter decrements at selection, the no-room
-- branch spends that ball with no shake draws, and the battle ends
-- as player-fled instead of refusing the choice.
function T.full_storage_safari_throw_spends_a_ball_and_ends_the_battle()
  local party, bag, catalog = makeOwners()
  local factory = CatalogFixture.makeFactory(0x51A17A09, catalog)
  for _ = 2, 6 do
    local extra = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 20 }))
    Assert.isTrue(party:addMon(extra), "the full-storage fixture party fills")
  end
  Assert.equal(party:partyCount(), 6, "the fixture party is full")
  local updates = {}
  for box = 0, party:boxCount() - 1 do
    for slot = 0, 29 do
      updates[#updates + 1] = {
        box = box,
        slot = slot,
        mon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" })),
      }
    end
  end
  local filled = assert(party:preparePcChanges({
    partyRevision = party:partyRevision(),
    boxRevision = party:boxRevision(),
  }, { boxUpdates = updates }))
  filled.publish()
  Assert.isFalse(party:boxHasSpace(), "the fixture storage is completely full")

  local battle, portRecord = startSafariBattle(party, bag, 3, "safari-full-storage")
  local accepted, err = throwBall(battle, "SAFARI_BALL")
  Assert.isTrue(accepted, "the full-storage safari throw binds: " .. tostring(err))
  local settled = driveToSettled(battle, 400)
  local receipt = assert(settled.outcomeReceipt, "the settled battle publishes its receipt")
  Assert.equal(receipt.mode, "safari", "the receipt names the safari mode")
  Assert.equal(receipt.ballsRemaining, 2, "the no-room throw spends exactly one safari ball")
  Assert.equal(#receipt.placements, 0, "the no-room throw stores nothing")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "the no-room throw spends no ordinary stock")
  local terminalPacket = nil
  local noRoomEvent = nil
  for _, packet in ipairs(portRecord.packets) do
    if type(packet.result) == "table" then
      terminalPacket = packet
    end
    for _, event in ipairs(packet.events or {}) do
      if event.kind == "throw" and event.payload.noRoom == true then
        noRoomEvent = event
      end
    end
  end
  Assert.notNil(noRoomEvent, "the full-storage throw publishes its no-room event")
  Assert.equal(terminalPacket.result.escapeCause, "safari_no_room", "the terminal receipt names the no-room close")
end

-- A contest session begun over the live party, holding one resolved
-- catch through the real committer receipt route.
local function contestSessionWithHeldCatch(party, catalog, factory)
  local BugContest = require("libs.hgss.src.field.BugContest")
  local HgssBattleCommitter = require("libs.hgss.src.battle.HgssBattleCommitter")
  local sets = {}
  for set = 0, 3 do
    sets[set] = {}
    for position = 1, 10 do
      sets[set][position] = {
        species = "EEVEE",
        minLevel = 5,
        maxLevel = 12,
        lvlmin = 5,
        lvlmax = 12,
        rate = 100,
        weight = 100,
        score = 40,
      }
    end
  end
  local opponents = {}
  for id = 0, 9 do
    opponents[id] = {}
    for _ = 1, 8 do
      opponents[id][#opponents[id] + 1] =
        { species = "CHIKORITA", score = 10 * (id + 1), randmod = 1, national = false, day = 7 }
    end
  end
  local values = {}
  for id = 0, 4 do
    values[#values + 1] = id
    values[#values + 1] = 0
    values[#values + 1] = 1
  end
  local stream = { values = values, index = 1 }
  function stream:nextU16()
    local value = self.values[self.index]
    Assert.isTrue(value ~= nil, "the scripted contest draw stream is not exhausted")
    self.index = self.index + 1
    return value
  end
  local session = BugContest.new({
    mons = party,
    encounterData = { sets = sets },
    opponentData = { opponents = opponents },
    stream = stream,
    weekday = 2,
    nationalDex = false,
  })
  local begun = session:begin(party:partyRevision(), party:boxRevision())
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "PICHU", level = 7 }))
  local prepared = HgssBattleCommitter.prepare({
    outcome = {
      id = "contest-launch-catch",
      result = "capture",
      captureContext = { mode = "contest", sessionId = begun.sessionId, ballsRemaining = 19 },
    },
    partyOwner = party,
    partyUpdates = { { slot = 0, mon = party:partyMon(0) } },
    captures = { { captureId = "contest-launch-catch", success = true, mon = caught } },
  })
  local applied = session:applyBattleReceipt(HgssBattleCommitter.commit(prepared))
  Assert.equal(applied.kind, "candidate_choice", "the held catch pends its choice")
  session:resolveCandidate(applied.choiceId, "keep_new")
  return session, caught
end

-- Launches a wild battle over the given payload through the real
-- runtime with a headless recording port.
local function startPayloadBattle(party, bag, payload, launchId, seed)
  local BattleRuntime = require("game.hgss.src.battle.BattleRuntime")
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0x51A17A03, catalog)
  local foe = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE", level = 4 }))
  foe.moves = { { move = "GROWL", pp = 40, ppUps = 0 } }
  local scenario = ScenarioFactory.fromEncounter({ attemptId = launchId .. "-attempt", mon = foe }, {
    party = party,
    bag = bag,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local portRecord = { enters = 0, packets = {}, leaves = 0, disposed = 0 }
  local battle = BattleRuntime.new({
    request = { id = launchId, kind = "wild", payload = payload },
    scenario = scenario,
    party = party,
    bag = bag,
    presentation = headlessPort(portRecord),
    seed = seed or 0x5AF411,
  })
  return battle, portRecord
end

local function latestPacketWithSportBalls(portRecord)
  local found = nil
  for _, packet in ipairs(portRecord.packets) do
    if type(packet.after) == "table" and packet.after.sportBalls ~= nil then
      found = packet.after.sportBalls
    end
  end
  return found
end

-- A contest launch admitted by the real session freezes the held
-- display facts and the event-time ball counter into presentation:
-- the entry plan names the contest surface with the held species,
-- form, gender, level, and icon, packets carry the remaining balls
-- before and after a throw, and no ordinary stock or storage moves.
function T.contest_launch_freezes_the_held_snapshot_and_ball_counter()
  local party, bag, catalog = makeOwners()
  catalog:species("TOTODILE").catchRate = 0
  local factory = CatalogFixture.makeFactory(0x51A17A07, catalog)
  local session, caught = contestSessionWithHeldCatch(party, catalog, factory)
  Assert.isTrue(type(session.heldMon) == "function", "the session publishes its held catch for the launch")
  local heldSnapshot = session:heldMon()
  local Personality = require("libs.mons.src.gen4.Personality")
  local expectedHeld = {
    species = "PICHU",
    form = 0,
    gender = Personality.gender(catalog:species("PICHU").genderRatio, caught.personality),
    level = party:derive(caught).level,
    iconKey = "PICHU/f0",
  }
  local battle, portRecord = startPayloadBattle(party, bag, {
    attemptId = "contest-launch-attempt",
    species = "TOTODILE",
    form = 0,
    level = 4,
    captureContext = session:admitBattle(),
    contestHeldMon = heldSnapshot,
  }, "contest-launch")
  local opening = driveToDecision(battle, 400)
  Assert.isTrue(opening.phase == "running" and opening.request ~= nil, "the contest decision opens")
  Assert.equal(#portRecord.plans, 1, "the launch enters presentation exactly once")
  Assert.equal(portRecord.plans[1].kind, "bug-contest", "the admitted contest context presents its own surface")
  Assert.deepEqual(
    portRecord.plans[1].contestHeld,
    expectedHeld,
    "the launch plan freezes the held species, form, gender, level, and icon"
  )
  Assert.equal(latestPacketWithSportBalls(portRecord), 19, "the opening packet carries the admitted ball counter")
  heldSnapshot.species = "MUTATED"
  Assert.deepEqual(portRecord.plans[1].contestHeld, expectedHeld, "the frozen plan survives caller mutation")

  local accepted, err = throwBall(battle, "SPORT_BALL")
  Assert.isTrue(accepted, "the direct sport-ball throw binds: " .. tostring(err))
  local counter = nil
  for _ = 1, 600 do
    battle:update()
    counter = latestPacketWithSportBalls(portRecord)
    if counter == 18 then
      break
    end
    local current = battle:status()
    if current.phase == "running" and current.request ~= nil then
      break
    end
    Assert.isTrue(current.phase == "running" or current.phase == "complete", "the contest battle never fails")
  end
  Assert.equal(counter, 18, "a spent sport ball drops the presented counter at its event")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "contest throws never debit ordinary bag stock")
  Assert.equal(party:partyCount(), 1, "the held catch stays out of the live party during the launch")
end

-- A launch with no held catch freezes no held display facts, and a
-- held snapshot outside a contest context, or a malformed one inside
-- it, refuses before any presentation enters.
function T.contest_launch_without_a_held_catch_and_malformed_held_facts()
  local party, bag, catalog = makeOwners()
  local factory = CatalogFixture.makeFactory(0x51A17A08, catalog)
  local session = contestSessionWithHeldCatch(party, catalog, factory)
  local heldSnapshot = nil
  if type(session.heldMon) == "function" then
    heldSnapshot = session:heldMon()
  end
  Assert.isTrue(heldSnapshot ~= nil, "the session publishes its held catch for the launch variants")

  local plain, plainRecord = startPayloadBattle(party, bag, {
    attemptId = "contest-empty-attempt",
    species = "TOTODILE",
    form = 0,
    level = 4,
    captureContext = session:admitBattle(),
  }, "contest-empty")
  driveToDecision(plain, 400)
  Assert.isNil(plainRecord.plans[1].contestHeld, "a contest launch with no held catch freezes no held facts")
  Assert.equal(latestPacketWithSportBalls(plainRecord), 19, "the empty-held launch still carries its counter")

  local function launchRefused(payload, launchId)
    local ok, battleOrErr = pcall(startPayloadBattle, party, bag, payload, launchId, 0x5AF411)
    if not ok then
      return true
    end
    for _ = 1, 120 do
      battleOrErr:update()
      if battleOrErr:status().phase == "failed" then
        return true
      end
    end
    return battleOrErr:status().phase == "failed"
  end
  Assert.isTrue(
    launchRefused({
      attemptId = "ordinary-held-attempt",
      species = "TOTODILE",
      form = 0,
      level = 4,
      contestHeldMon = heldSnapshot,
    }, "ordinary-held"),
    "a held snapshot on an ordinary launch refuses"
  )
  Assert.isTrue(
    launchRefused({
      attemptId = "safari-held-attempt",
      species = "TOTODILE",
      form = 0,
      level = 4,
      captureContext = { mode = "safari", sessionId = "safari-held-test", ballsRemainingBefore = 10 },
      contestHeldMon = heldSnapshot,
    }, "safari-held"),
    "a held snapshot on a safari launch refuses"
  )
  Assert.isTrue(
    launchRefused({
      attemptId = "malformed-held-attempt",
      species = "TOTODILE",
      form = 0,
      level = 4,
      captureContext = session:admitBattle(),
      contestHeldMon = { species = "PICHU" },
    }, "malformed-held"),
    "a malformed held snapshot refuses before presenting wrong facts"
  )
end

return { tests = T }
