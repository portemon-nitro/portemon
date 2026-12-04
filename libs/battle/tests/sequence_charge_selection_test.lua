-- Semi-invulnerable charge selection: a completed Fly charge locks the
-- user into its release. The second turn offers only the forced move in
-- the decision options, rejects any other submitted slot, is answered
-- with the forced move by the trainer policy, and stays visible to
-- controllers through the perspective view. Source: LockMoveChoice in
-- subscript_0013_ChargedTurnVanish plus FightInput auto-selecting
-- moveNoLockedInto while Battler_CanSelectAction is false
-- (src/battle/battle_controller_player.c).

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

local HOLDER = 11
local FOE = 41

---@param moves string[] move keys for the holder
---@return table holder combatant seed
local function holderWith(moves)
  return F.testMon(HOLDER, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = moves })
end

---@param contracts table session owners under test driving
---@return table live native session waiting on its opening decisions
local function flyScenario(contracts)
  local holder = holderWith({ "FLY", "GROWL" })
  local foe = F.testMon(FOE, 41, "TOTODILE", 20, { ability = "TORRENT", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE", "GROWL", "FLY" }, {
    passes = {},
    itemFacts = {},
  })
  return F.waitingSession(contracts, scenario)
end

---@param request table open decision request under inspection
---@param combatant integer actor combatant identity
---@return table? the actor entry for the combatant
local function actorFor(request, combatant)
  for _, actor in ipairs(request.actors) do
    if actor.combatant == combatant then
      return actor
    end
  end
  return nil
end

---@param session table live native session under inspection
---@param controller string controller owning the request
---@return table the open request for the controller
local function openFor(session, controller)
  return F.openRequest(session, controller)
end

---@param request table open decision request under choice
---@param combatant integer actor combatant identity
---@param moveSlot integer zero-based move slot under submission
---@param targetPosition integer battle position under submission
---@return table attack choice payload
local function attackAt(request, combatant, moveSlot, targetPosition)
  local actor = actorFor(request, combatant)
  Assert.notNil(actor, "the actor addresses the charging holder")
  return {
    actor = { combatant = actor.combatant, activation = actor.activation },
    kind = "attack",
    payload = {
      moveSlot = moveSlot,
      target = { kind = "position", position = targetPosition },
    },
  }
end

---@param contracts table session owners under test driving
---@return table live native session waiting on the release-turn batch
local function chargeFly(contracts)
  local session = flyScenario(contracts)
  local first = openFor(session, "trainer:1")
  local ok, err = session:submit(SessionFixture.replyFor(first, { attackAt(first, HOLDER, 0, 1) }))
  Assert.isTrue(ok, "the opening Fly submits: " .. tostring(err))
  local foeReq = openFor(session, "player")
  local foeActor = actorFor(foeReq, FOE)
  local okFoe, foeErr = session:submit(SessionFixture.replyFor(foeReq, { attackAt(foeReq, FOE, 0, 2) }))
  Assert.isTrue(okFoe, "the foe reply submits: " .. tostring(foeErr))
  local _ = foeActor
  SessionFixture.driveUntilSettled(session)
  return session
end

---@param session table live native session under inspection
---@param request table open decision request under inspection
---@return table<string, table<string, unknown>> move options by choice id
local function moveOptions(session, request, combatant)
  local options = session:decisionOptions(request.requestId)
  Assert.notNil(options, "the open batch projects its options")
  for _, entry in ipairs(options.actors) do
    if entry.combatant == combatant then
      local found = {}
      for _, option in ipairs(entry.choices) do
        if type(option) == "table" and option.role == "move" then
          found[option.id] = option
        end
      end
      return found
    end
  end
  error("decision options address the charging holder")
end

function T.charge_turn_arms_the_forced_release()
  local contracts = SessionFixture.sessionContracts()
  local session = chargeFly(contracts)
  local live = session:_live()
  local SequenceMoveState = require("libs.battle.src.gen4.SequenceMoveState")
  Assert.equal(SequenceMoveState.forcedMove(live, HOLDER), "FLY", "the charge arms the forced release")
  session:dispose()
end

function T.release_turn_enables_only_the_forced_move()
  local contracts = SessionFixture.sessionContracts()
  local session = chargeFly(contracts)
  local second = openFor(session, "trainer:1")
  local moves = moveOptions(session, second, HOLDER)
  Assert.isTrue(moves["move:0"].enabled == true, "the forced Fly slot stays enabled")
  Assert.isTrue(moves["move:1"].enabled ~= true, "any other slot is disabled while charging")
  Assert.equal(moves["move:1"].reason, "forced-move", "the disabled slot names the sequence lock")
  session:dispose()
end

function T.release_turn_rejects_other_moves_and_accepts_the_forced_move()
  local contracts = SessionFixture.sessionContracts()
  local session = chargeFly(contracts)
  local second = openFor(session, "trainer:1")
  local stored, err = session:submit(SessionFixture.replyFor(second, { attackAt(second, HOLDER, 1, 1) }))
  Assert.isFalse(stored, "a different move never seals while charging")
  Assert.equal(
    err ~= nil and err.context ~= nil and err.context.reason or nil,
    "forced-move",
    "the rejection names the sequence lock"
  )
  local accepted, acceptErr = session:submit(SessionFixture.replyFor(second, { attackAt(second, HOLDER, 0, 1) }))
  Assert.isTrue(accepted, "the forced Fly seals: " .. tostring(acceptErr))
  session:dispose()
end

function T.trainer_answer_returns_the_forced_move()
  local contracts = SessionFixture.sessionContracts()
  local session = chargeFly(contracts)
  local second = openFor(session, "trainer:1")
  local reply = session:answerTrainer(second)
  Assert.equal(#reply.choices, 1, "the trainer answers its one actor")
  Assert.equal(reply.choices[1].kind, "attack", "the forced answer stays an attack")
  Assert.equal(reply.choices[1].payload.moveSlot, 0, "the trainer answers the forced Fly slot")
  session:dispose()
end

function T.controller_view_carries_the_forced_move()
  local contracts = SessionFixture.sessionContracts()
  local session = chargeFly(contracts)
  local view = session:view("trainer:1")
  local forced = nil
  for _, entry in ipairs(view.combatants) do
    if entry.combatant == HOLDER then
      forced = entry.forcedMove
    end
  end
  Assert.equal(forced, "FLY", "the perspective view carries the own forced release")
  session:dispose()
end

function T.empty_forced_slot_stays_submittable_without_power_points()
  -- A one-PP charge spends its last point on the way up; the release
  -- still binds its forced slot with no points left, exactly like the
  -- native no-PP-check release, instead of stranding the turn with no
  -- acceptable reply.
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "FLY", "GROWL" })
  holder.mon.moves[1].pp = 1
  local foe = F.testMon(FOE, 41, "TOTODILE", 20, { ability = "TORRENT", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE", "GROWL", "FLY" }, {
    passes = {},
    itemFacts = {},
  })
  local session = F.waitingSession(contracts, scenario)
  local first = openFor(session, "trainer:1")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(first, { attackAt(first, HOLDER, 0, 1) })),
    "the single-PP charge submits"
  )
  local foeReq = openFor(session, "player")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(foeReq, { attackAt(foeReq, FOE, 0, 2) })),
    "the foe reply submits"
  )
  SessionFixture.driveUntilSettled(session)
  local live = session:_live()
  Assert.equal(
    (live.combatants[HOLDER].mon.moves[1] --[[@as table<string, unknown>]]).pp,
    0,
    "the charge spends the last point"
  )
  local second = openFor(session, "trainer:1")
  local moves = moveOptions(session, second, HOLDER)
  Assert.isTrue(moves["move:0"].enabled == true, "the empty forced slot stays enabled")
  Assert.isTrue(moves["move:1"].enabled ~= true, "any other slot stays disabled while charging")
  local accepted, acceptErr = session:submit(SessionFixture.replyFor(second, { attackAt(second, HOLDER, 0, 1) }))
  Assert.isTrue(accepted, "the empty forced slot seals: " .. tostring(acceptErr))
  local foeSecond = openFor(session, "player")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(foeSecond, { attackAt(foeSecond, FOE, 0, 2) })),
    "the foe second reply submits"
  )
  local settled = SessionFixture.driveUntilSettled(session)
  Assert.equal(settled.status, "waiting", "the empty release settles the turn")
  session:dispose()
end

function T.wild_controller_returns_the_forced_slot()
  local Opponents = require("libs.hgss.src.battle.HgssOpponentControllers")
  local request = { requestId = 7, epoch = 3, controller = "wild", actors = { { combatant = 5 } } }
  local view = {
    combatants = {
      {
        combatant = 5,
        forcedMove = "FLY",
        mon = { moves = { { move = "FLY", pp = 10 }, { move = "GROWL", pp = 10 } } },
      },
    },
    opponents = { { position = 2 } },
  }
  local drawn = {}
  local rng = {
    nextU16 = function(_, label)
      drawn[#drawn + 1] = label
      return 3
    end,
  }
  local reply = Opponents.wild(request, view, rng)
  Assert.equal(reply.choices[1].payload.moveSlot, 0, "the wild fighter answers the forced Fly slot")
  Assert.equal(#drawn, 0, "the forced answer draws nothing from the battle stream")
end

return { tests = T }
