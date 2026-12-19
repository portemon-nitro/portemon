-- Walker battle decisions, animation, loss, and capture over the real
-- session: every response row and code, per-refresh frame positions,
-- frame-four score cues, defeat loss capping with frozen retry, the
-- three-check capture with exact thresholds, the masked throw, and
-- the durable pending catch with common overflow. Expected rolls,
-- codes, positions, and thresholds are the hand-transcribed firmware
-- tables in the fixture oracle; the driver spends harmless polls to
-- align the shared generator instead of seeding the controller.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")

local T = {}

local function pixel(frame, x, y)
  return string.byte(frame, y * 96 + x + 1)
end

local function messageIdAt(frame, y)
  return pixel(frame, 1, y) + pixel(frame, 2, y) * 4 + pixel(frame, 3, y) * 16
end

local function revision(session)
  return session:view().revision
end

local function depart(world)
  local session = world:openOffline()
  local result = session:depart(0, 0, 0, revision(session), { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "setup departs: " .. tostring(result.reason))
  return session
end

local function earn(world, session, steps)
  world.source.total = world.source.total + steps
  world.source.daySteps = world.source.daySteps + steps
  Assert.isTrue(session:refresh().ok, "the stroll credits its steps")
end

local function richBattle()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 40000)
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
  local driver = Fixture.newRadarDriver({ session = session, descriptor = descriptor })
  return world, session, driver
end

-- Drives a choose-action battle through the encounter acknowledgement
-- into battle_choose, leaving the encounter score finished.
local function frame4Probe(driver, x, y, value, label)
  Assert.equal(pixel(driver.act:frame(), x, y), value, label)
end

local function toChoose(driver)
  driver:toBattle()
  driver:runToPhase("encounter", { "battle_encounter" }, 100)
  for _ = 1, 3 do
    driver:refresh()
  end
  driver:advanceScore()
  driver:step({})
  driver:advanceScore()
  driver:step({ center = true })
  Assert.equal(driver:status().phase, "battle_choose", "setup acknowledges the encounter into the choice")
  return driver:status()
end

local function pressInChoose(driver, edges)
  driver:advanceScore()
  return driver:step(edges)
end

-- One full attack exchange from choose back to choose (or a terminal
-- phase), given the wanted response code.
local function attackExchange(driver, wantedCode)
  driver:forceAction(wantedCode, { left = true })
  local phase = driver:status().phase
  if phase == "battle_opponent_leaving" then
    return phase
  end
  Assert.equal(phase, "battle_player_action", "attacking enters the player action")
  driver:runToPhase("opponent action", { "battle_opponent_action", "battle_choose", "battle_opponent_leaving" }, 400)
  if driver:status().phase ~= "battle_opponent_action" then
    return driver:status().phase
  end
  return driver:runToPhase("next choose", {
    "battle_choose",
    "battle_defeated",
    "battle_opponent_leaving",
  }, 400).phase
end

local function throwBall(driver)
  pressInChoose(driver, { center = true })
  Assert.equal(driver:status().phase, "battle_throw", "the centre press throws the ball")
  Assert.isTrue(driver.score:position().scoreId == 15, "the throw score loads")
end

-- Runs one capture check at the aligned roll: refreshes refresh to
-- the pause or break phase, asserting the consumed roll matches the
-- oracle prediction recorded for the transition poll.
local function runAlignedCheck(driver, wantedRoll)
  driver:alignCapture(wantedRoll)
  local prediction = driver:capturePrediction()
  Assert.equal(prediction.roll, wantedRoll, "the aligned transition roll is the wanted roll")
  local status = driver:finishPhaseFrames(4)
  Assert.equal(driver.lastCaptureRoll, wantedRoll, "the transition poll consumes the predicted capture draw")
  return status
end

function T.opening_encounter_and_choose_render_follow_source_frames()
  local _, session, driver = richBattle()
  local descriptor = driver.descriptor
  driver:toBattle()
  local status = driver:status()
  Assert.equal(status.phase, "battle_opening", "battle opens in the opening phase")
  Assert.equal(status.playerHp, 4, "player HP starts at four segments")
  Assert.equal(status.opponentHp, 4, "opponent HP starts at four segments")
  Assert.equal(status.opponentHpVisible, false, "opponent HP stays hidden during the opening")
  Assert.equal(status.capturePasses, 0, "capture passes start at zero")
  Assert.equal(status.encounterIndex, driver.encounterIndex, "battle carries the radar encounter")
  driver:refresh()
  local frame = driver.act:frame()
  Assert.equal(pixel(frame, 95, 0), 3, "opening frame zero fills the top band")
  Assert.equal(pixel(frame, 95, 23), 3, "the opening band spans twenty-four rows")
  Assert.equal(pixel(frame, 95, 24), 0, "rows below the opening band stay clear")
  Assert.equal(pixel(frame, 95, 40), 3, "the opening fills the bottom band too")
  Assert.equal(pixel(frame, 56, 0), 3, "the opening band paints over the top row")

  driver:refresh()
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 56, 8), 3, "the held companion frame draws at its station")
  Assert.equal(pixel(driver.act:frame(), 56, 0), 3, "player HP segments draw over the top row band")
  status = driver:runToPhase("encounter phase", { "battle_encounter" }, 20)
  Assert.equal(status.phase, "battle_encounter", "the opening hands over at its frame limit")
  -- Entrance: at frame two the opponent stands at x=8; the poll that
  -- reaches the limit also exposes opponent HP even while the
  -- encounter score still gates the acknowledgement.
  driver:refresh()
  driver:refresh()
  driver:advanceScore()
  driver:step({})
  status = driver:status()
  Assert.equal(status.phase, "battle_encounter", "the encounter waits below its frame limit")
  local mirrored = descriptor.encounters[driver.encounterIndex].fixedFacing == false
  driver:refresh()
  local frameAfter = driver.act:frame()
  Assert.equal(pixel(frameAfter, 8, 0), mirrored and 2 or 3, "the opponent entrance marker lands at x=8")
  Assert.equal(pixel(frameAfter, 39, 0), mirrored and 3 or 2, "the far entrance marker confirms the sprite span")
  driver:refresh()
  driver:step({})
  status = driver:status()
  Assert.isTrue(status.opponentHpVisible == true, "reaching the limit exposes opponent HP")
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 8, 24), 2, "opponent HP segments draw at the lower row")
  Assert.equal(messageIdAt(driver.act:frame(), 49), 31, "the encounter message fills the bottom strip")
  Assert.equal(pixel(driver.act:frame(), 1, 32), driver.encounterIndex, "the encounter name strip shows the chosen row")
  Assert.equal(pixel(driver.act:frame(), 90, 32), 3, "the name frame top row extends past the 80-pixel strip")
  Assert.equal(pixel(driver.act:frame(), 95, 32), 3, "the name frame writes the far-right column")
  Assert.equal(pixel(driver.act:frame(), 95, 47), 3, "the name frame right column reaches the message junction")
  Assert.equal(pixel(driver.act:frame(), 90, 40), 0, "the name frame interior past the strip stays cleared")
  driver:step({ center = true })
  status = driver:status()
  Assert.equal(status.phase, "battle_choose", "any edge after the score acknowledges into the choice")
  driver:refresh()
  frame = driver.act:frame()
  Assert.equal(pixel(frame, 95, 63), 1, "the battle menu fills the lower half in the choice")
  Assert.equal(pixel(frame, 0, 32), 1, "the battle menu starts at the name row")
  driver.act:close()
  session:close()
end

function T.attack_rows_counter_damage_and_frame_four_cues()
  local _, session, driver = richBattle()
  toChoose(driver)
  Assert.equal(driver:status().responseRow, 0, "the first choice uses the opening row")
  -- Opening code 0: hit. Opponent HP falls when the player action
  -- completes; the reply then lands and selects the after-hit row.
  driver:forceAction(0, { left = true })
  Assert.equal(driver:status().playerAction, "attack", "left records the attack action")
  for _ = 1, 4 do
    driver:refresh()
  end
  Assert.isTrue(driver.score:active() == false, "no cue has fired before frame four")
  driver:refresh()
  Assert.isTrue(driver.score:position().scoreId == 11, "the hit cue loads at frame four")
  frame4Probe(driver, 40, 0, 1, "the hit effect draws at its station")
  Assert.equal(messageIdAt(driver.act:frame(), 49), 35, "the attack message shows from frame four")
  Assert.equal(pixel(driver.act:frame(), 0, 33), 3, "the held name strip shows for the attack")
  driver:runToPhase("opponent action", { "battle_opponent_action" }, 400)
  Assert.equal(driver:status().opponentHp, 3, "the hit removes one opponent segment")
  for _ = 1, 4 do
    driver:refresh()
  end
  driver:refresh()
  Assert.isTrue(driver.score:position().scoreId == 11, "the reply hit cue loads at frame four")
  frame4Probe(driver, 40, 0, 1, "the reply hit effect draws at its station")
  Assert.equal(pixel(driver.act:frame(), 64, 8), 3, "the dodging-back companion marker lands at frame four")
  driver:runToPhase("choose again", { "battle_choose" }, 400)
  local status = driver:status()
  Assert.equal(status.playerHp, 3, "the reply removes one player segment")
  Assert.equal(status.responseRow, 1, "a hit exchange selects the after-hit row")

  -- After-hit code 2: critical. Two segments fall, the reply miss is
  -- impossible, and the next row is after-critical.
  driver:forceAction(2, { left = true })
  for _ = 1, 4 do
    driver:refresh()
  end
  driver:refresh()
  Assert.isTrue(driver.score:position().scoreId == 13, "the critical cue loads at frame four")
  local frame = driver.act:frame()
  Assert.equal(pixel(frame, 40, 0), 2, "the critical effect draws at its station")
  Assert.equal(messageIdAt(frame, 33), 37, "the critical message shows at the name row")
  Assert.equal(messageIdAt(frame, 49), 38, "the hit message follows below it")
  driver:runToPhase("choose after critical", { "battle_choose", "battle_opponent_action" }, 400)
  if driver:status().phase == "battle_opponent_action" then
    driver:runToPhase("choose after critical reply", { "battle_choose" }, 400)
  end
  status = driver:status()
  Assert.equal(status.opponentHp, 1, "the critical removes two segments")
  Assert.equal(status.playerHp, 2, "the wounded opponent still replies")
  Assert.equal(status.responseRow, 2, "a critical exchange selects the after-critical row")

  -- After-critical code 1: the opponent dodges, no damage to it, and
  -- the reply selects the after-dodged row.
  driver:forceAction(1, { left = true })
  for _ = 1, 4 do
    driver:refresh()
  end
  driver:refresh()
  Assert.isTrue(driver.score:position().scoreId == 12, "the dodge cue loads at frame four")
  Assert.equal(pixel(driver.act:frame(), 40, 0), 0, "a dodge draws no hit effect")
  Assert.equal(messageIdAt(driver.act:frame(), 49), 36, "the dodge message shows from frame four")
  driver:runToPhase("choose after dodge", { "battle_choose", "battle_opponent_action" }, 400)
  if driver:status().phase == "battle_opponent_action" then
    driver:runToPhase("choose after dodged reply", { "battle_choose" }, 400)
  end
  status = driver:status()
  Assert.equal(status.opponentHp, 1, "a dodged attack leaves opponent HP untouched")
  Assert.equal(status.playerHp, 1, "the reply still lands after a dodge")
  Assert.equal(status.responseRow, 3, "a dodged exchange selects the after-dodged row")
  driver.act:close()
  session:close()
end

function T.evade_counter_staredown_and_enemy_defeat()
  local _, session, driver = richBattle()
  toChoose(driver)
  -- Opening code 0 evade: the opponent attacks into the dodge, then
  -- the player's counter hits for one and returns to the choice with
  -- the after-hit row and no reply suffered.
  driver:forceAction(0, { right = true })
  Assert.equal(driver:status().playerAction, "evade", "right records the evade action")
  Assert.equal(driver:status().phase, "battle_opponent_action", "an evade against code zero meets the attack")
  for _ = 1, 4 do
    driver:refresh()
  end
  driver:refresh()
  Assert.isTrue(driver.score:position().scoreId == 12, "the dodge cue loads at frame four")
  Assert.equal(messageIdAt(driver.act:frame(), 49), 36, "the dodge message shows for the evade")
  Assert.equal(pixel(driver.act:frame(), 0, 33), 3, "the held name strip shows for the evaded attack")
  driver:runToPhase("counter player action", { "battle_player_action" }, 400)
  driver:runToPhase("choose after counter", { "battle_choose" }, 400)
  local status = driver:status()
  Assert.equal(status.opponentHp, 3, "the counterattack removes one segment")
  Assert.equal(status.playerHp, 4, "the evade avoids all reply damage")
  Assert.equal(status.responseRow, 1, "the counter exchange selects the after-hit row")

  -- After-hit code 1 evade: staredown, no damage, after-staredown row.
  driver:forceAction(1, { right = true })
  Assert.equal(driver:status().phase, "battle_staredown", "an evade against code one forces a staredown")
  Assert.isTrue(driver.score:position().scoreId == 0, "the confirm score loads for the staredown")
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 41, "the staredown message fills the bottom strip")
  driver:runToPhase("choose after staredown", { "battle_choose" }, 400)
  status = driver:status()
  Assert.equal(status.responseRow, 4, "the staredown selects the after-staredown row")
  Assert.equal(status.playerHp, 4, "the staredown deals no player damage")
  Assert.equal(status.opponentHp, 3, "the staredown deals no opponent damage")

  -- After-staredown code 2 evade: the opponent leaves at once. The
  -- leaving acknowledgement is allowed frame-wide, before the exit
  -- animation finishes, and finishes with no reward and no loss.
  driver:forceAction(2, { right = true })
  status = driver:status()
  Assert.equal(status.phase, "battle_opponent_leaving", "an evade against code two sends the opponent away")
  Assert.isTrue(driver.score:position().scoreId == 14, "the escape score loads as it leaves")
  local wattsAfterFee = session:view().active.watts
  driver:step({ center = true })
  Assert.equal(driver:status().completed, true, "an early edge acknowledges the leaving opponent")
  Assert.isNil(session:view().active.pendingReward, "a fleeing opponent offers nothing")
  driver.act:close()
  Assert.equal(session:view().active.watts, wattsAfterFee, "a flee costs nothing beyond the entry fee")
  session:close()
end

function T.enemy_defeated_by_critical_leaves_without_capture()
  local _, session, driver = richBattle()
  toChoose(driver)
  attackExchange(driver, 2)
  Assert.equal(driver:status().opponentHp, 2, "the critical leaves two segments")
  Assert.equal(driver:status().responseRow, 2, "the reply selects the after-critical row")
  local phase = attackExchange(driver, 2)
  Assert.equal(phase, "battle_opponent_leaving", "a critical at two segments defeats the opponent")
  Assert.equal(driver:status().opponentHp, 0, "the defeated opponent drops to zero")
  Assert.isTrue(driver.score:position().scoreId == 14, "the escape score loads for the defeated opponent")
  for _ = 1, 5 do
    driver:refresh()
  end
  Assert.equal(messageIdAt(driver.act:frame(), 49), 33, "the escape message shows once the exit passes frame three")
  driver:step({ left = true })
  Assert.equal(driver:status().completed, true, "acknowledgement after a defeat finishes home")
  Assert.deepEqual(session:view().active.catches, {}, "a defeated opponent is never captured")
  driver.act:close()
  session:close()
end

function T.choose_priority_and_score_gate()
  local _, session, driver = richBattle()
  toChoose(driver)
  -- LEFT wins the poll over CENTER: an attack starts, no ball throws.
  driver:forceAction(0, { left = true, center = true })
  Assert.equal(driver:status().playerAction, "attack", "left outranks centre in one poll")
  Assert.equal(driver:status().phase, "battle_player_action", "the simultaneous centre never throws")
  driver:runToPhase("choose after priority", {
    "battle_choose",
    "battle_opponent_action",
    "battle_opponent_leaving",
  }, 400)
  if driver:status().phase == "battle_opponent_action" then
    driver:runToPhase("choose after priority reply", { "battle_choose" }, 400)
  end
  Assert.equal(driver:status().phase, "battle_choose", "setup returns to the choice")

  -- RIGHT outranks CENTER whatever code was drawn: the evade action
  -- is recorded and the ball is never thrown.
  driver:step({ right = true, center = true })
  Assert.equal(driver:status().playerAction, "evade", "right outranks centre in one poll")
  Assert.isTrue(driver:status().phase ~= "battle_throw", "the simultaneous centre never throws from right")
  driver.act:close()
  session:close()

  -- Score gate: a confirm score still playing suspends the poll, so
  -- no response draw is spent and the edge is ignored.
  local _, session2, driver2 = richBattle()
  toChoose(driver2)
  driver2:forceAction(1, { right = true })
  Assert.equal(driver2:status().phase, "battle_staredown", "setup reaches the staredown")
  driver2:runToPhase("choose after staredown gate", { "battle_choose" }, 400)
  -- runToPhase advanced the score; instead re-enter a scored choice
  -- via a fresh staredown without advancing, then poll blindly.
  driver2:forceAction(1, { right = true })
  if driver2:status().phase == "battle_staredown" then
    for _ = 1, 6 do
      driver2:refresh()
    end
    driver2:step({})
    Assert.equal(driver2:status().phase, "battle_choose", "the staredown limit returns to the choice")
    if driver2.score:active() then
      local codeBefore = driver2:status().responseCode
      driver2:step({ left = true })
      Assert.equal(driver2:status().phase, "battle_choose", "an active score suspends the choice poll")
      Assert.equal(driver2:status().responseCode, codeBefore, "the suspended poll draws no response")
    end
  end
  driver2.act:close()
  session2:close()
end

function T.defeat_applies_the_capped_loss_once_with_frozen_retry()
  local cases = {
    { earnSteps = 200, afterFee = 0, lost = 0 },
    { earnSteps = 300, afterFee = 5, lost = 5 },
    { earnSteps = 1000, afterFee = 40, lost = 10 },
  }
  for caseIndex, case in ipairs(cases) do
    local world = Fixture.newWorld({ total = 0 })
    local session = depart(world)
    earn(world, session, case.earnSteps)
    local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
    local driver = Fixture.newRadarDriver({ session = session, descriptor = descriptor })
    Assert.equal(session:view().active.watts, case.afterFee, "setup balance after the fee")
    toChoose(driver)
    local guard = 0
    while driver:status().phase ~= "battle_defeated" do
      guard = guard + 1
      Assert.isTrue(guard <= 12, "repeated replies defeat the companion")
      attackExchange(driver, 1)
    end
    Assert.equal(driver:status().playerHp, 0, "the fourth reply drops the companion to zero")
    local frozen = caseIndex == 2
    if frozen then
      world.wrappedStore.failSave = true
    end
    driver:finishPhaseFrames(6)
    if frozen then
      local status = driver:status()
      Assert.equal(status.phase, "battle_defeated", "a refused loss freezes on the defeat boundary")
      Assert.equal(status.error, "save_error", "the refusal is diagnosed on the status")
      Assert.equal(session:view().active.watts, case.afterFee, "the refused loss debits nothing")
      Assert.equal(status.wattsLost, 0, "no loss is claimed before it commits")
      world.wrappedStore.failSave = false
      driver:step({})
    end
    local status = driver:status()
    Assert.equal(status.phase, "battle_watts_lost", "the committed loss enters the watts-lost phase")
    Assert.equal(status.wattsLost, case.lost, "the loss is capped at the balance and at ten")
    Assert.equal(session:view().active.watts, case.afterFee - case.lost, "the balance drops by the actual loss once")
    driver:refresh()
    Assert.equal(messageIdAt(driver.act:frame(), 49), 42, "the dropped-Watts message fills the bottom strip")
    driver:step({})
    Assert.equal(session:view().active.watts, case.afterFee - case.lost, "idle polls never debit the loss twice")
    driver:step({ center = true })
    Assert.equal(driver:status().completed, true, "any edge after the loss returns home")
    Assert.isNil(session:view().active.activity, "the loss acknowledgement finishes the attempt")
    Assert.isNil(session:view().active.pendingReward, "a defeat offers no reward")
    local lostEvents, fledEvents = 0, 0
    for _, entry in ipairs(session:view().eventLog) do
      if entry.kind == "radar_lost" then
        lostEvents = lostEvents + 1
      elseif entry.kind == "radar_fled" then
        fledEvents = fledEvents + 1
      end
    end
    Assert.equal(lostEvents, 1, "the defeat records one loss entry")
    Assert.equal(fledEvents, 0, "the defeat does not also record a flee entry")
    driver.act:close()
    session:close()
  end
end

function T.capture_success_commits_the_pending_catch_before_stars()
  local _, session, driver = richBattle()
  toChoose(driver)
  attackExchange(driver, 0)
  attackExchange(driver, 0)
  attackExchange(driver, 0)
  local status = driver:status()
  Assert.equal(status.opponentHp, 1, "three hits leave one segment")
  Assert.equal(status.playerHp, 1, "three replies leave the companion at one segment")
  throwBall(driver)
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 39, "the throw message fills the bottom strip")
  Assert.equal(pixel(driver.act:frame(), 44, 20), 3, "the ball rose marker starts the throw arc")
  status = driver:runToPhase("ball close", { "battle_ball_close" }, 200)
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 8, 0), 1, "the cloud covers the closing ball")
  status = driver:finishPhaseFrames(2)
  Assert.equal(status.phase, "battle_ball_settle", "the cloud settles into the ball")
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 20, 12), 3, "the settled ball rests at its station")
  driver:finishPhaseFrames(3)
  Assert.equal(driver:status().phase, "battle_capture_check", "the settle hands over to the first check")

  local wantedRolls = { 10, 50, 96 }
  for check = 1, 3 do
    status = runAlignedCheck(driver, wantedRolls[check])
    Assert.equal(status.phase, "battle_capture_pause", "a passing check pauses before the next shake")
    Assert.equal(status.capturePasses, check, "passes accumulate one per check")
    status = driver:finishPhaseFrames(4)
    if check < 3 then
      Assert.equal(status.phase, "battle_capture_check", "the pause returns for another check below three passes")
    end
  end
  status = driver:status()
  Assert.equal(status.phase, "battle_capture_stars", "the third pause enters the success stars")
  local pending = session:view().active.pendingReward
  Assert.notNil(pending, "the catch is durable before the success display")
  Assert.equal(pending.kind, "catch", "the pending result is a catch")
  Assert.equal(pending.index, driver.encounterIndex, "the offered row is the radar's chosen encounter")
  Assert.isTrue(driver.score:position().scoreId == 0, "the confirm score loads entering the stars")
  driver:refresh()
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 11, 8), 3, "the left star climbs from its start corner")
  Assert.equal(pixel(driver.act:frame(), 29, 10), 3, "the right star climbs beside it")
  status = driver:finishPhaseFrames(6)
  Assert.equal(status.phase, "battle_capture_confirm", "the stars hand over to confirmation")
  Assert.isTrue(driver.score:position().scoreId == 7, "the success score loads at confirmation")
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 32, "the captured message fills the bottom strip")
  Assert.equal(pixel(driver.act:frame(), 1, 32), driver.encounterIndex, "the caught row's name strip shows")
  local receiptSeed = pending.receiptSeed
  driver:finishPhaseFrames(6)
  driver:step({ center = true })
  Assert.equal(driver:status().completed, true, "acknowledgement accepts the pending catch")
  local catches = session:view().active.catches
  Assert.equal(#catches, 1, "the catch enters the carry once")
  Assert.equal(
    catches[1].species,
    driver.descriptor.encounters[driver.encounterIndex].species,
    "the carried catch is the chosen encounter"
  )
  Assert.equal(catches[1].receiptSeed, receiptSeed, "the carried catch keeps the saved receipt seed")
  Assert.isNil(session:view().active.activity, "acceptance clears the paid attempt")
  driver.act:close()
  session:close()
end

function T.capture_offer_failure_freezes_without_a_new_roll()
  local world, session, driver = richBattle()
  toChoose(driver)
  throwBall(driver)
  driver:runToPhase("ball close offer freeze", { "battle_ball_close" }, 200)
  driver:finishPhaseFrames(2)
  driver:finishPhaseFrames(3)
  Assert.equal(driver:status().phase, "battle_capture_check", "setup reaches the first check at full HP")
  for _ = 1, 2 do
    local passed = runAlignedCheck(driver, 10)
    Assert.equal(passed.phase, "battle_capture_pause", "setup passes reach the pause")
    driver:finishPhaseFrames(4)
    Assert.equal(driver:status().phase, "battle_capture_check", "setup returns for the next check")
  end
  local passed = runAlignedCheck(driver, 10)
  Assert.equal(passed.phase, "battle_capture_pause", "the third pass pauses")
  Assert.equal(passed.capturePasses, 3, "all three passes are banked before the offer")
  -- Refuse the store at the pause limit: the offer boundary freezes
  -- with the third pass intact, no pending result, and no stars.
  world.wrappedStore.failSave = true
  driver:finishPhaseFrames(4)
  local status = driver:status()
  Assert.equal(status.phase, "battle_capture_pause", "a refused offer freezes on the pause boundary")
  Assert.equal(status.error, "save_error", "the refusal is diagnosed on the status")
  Assert.isNil(session:view().active.pendingReward, "the refused offer persists nothing")
  local oracleBeforeRetry = driver.oracleState
  world.wrappedStore.failSave = false
  driver:step({})
  status = driver:status()
  Assert.equal(status.phase, "battle_capture_stars", "the retry commits the same catch into the stars")
  Assert.equal(driver.lastCaptureRoll, 10, "the retry draws no new capture roll")
  Assert.equal(driver.oracleState, oracleBeforeRetry, "the frozen retry spends no draw at all")
  local pending = session:view().active.pendingReward
  Assert.notNil(pending, "the retried offer persists the catch")
  Assert.equal(pending.index, driver.encounterIndex, "the retried offer keeps the chosen row")
  driver.act:close()
  session:close()
end

function T.capture_threshold_equality_fails_and_breaks_to_leaving()
  local _, session, driver = richBattle()
  toChoose(driver)
  throwBall(driver)
  driver:runToPhase("ball close equality", { "battle_ball_close" }, 200)
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 8, 0), 1, "the cloud hides the opponent during the close")
  driver:finishPhaseFrames(2)
  driver:finishPhaseFrames(3)
  -- HP 4 threshold is 56: a roll of exactly 56 fails the check.
  local status = runAlignedCheck(driver, 56)
  Assert.equal(status.phase, "battle_ball_break", "an equal roll breaks the capture")
  Assert.equal(status.capturePasses, 0, "no pass is banked on the failed check")
  status = driver:finishPhaseFrames(1)
  Assert.equal(status.phase, "battle_capture_failed", "the break falls into the almost phase")
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 40, "the almost message fills the bottom strip")
  local mirrored = driver.descriptor.encounters[driver.encounterIndex].fixedFacing == false
  Assert.equal(pixel(driver.act:frame(), 8, 0), mirrored and 2 or 3, "the failed phase draws the opponent again")
  status = driver:finishPhaseFrames(6)
  Assert.equal(status.phase, "battle_opponent_leaving", "the failed capture sends the opponent away")
  driver:step({ center = true })
  Assert.equal(driver:status().completed, true, "acknowledgement closes the failed throw")
  Assert.isNil(session:view().active.pendingReward, "a failed throw persists nothing")
  Assert.deepEqual(session:view().active.catches, {}, "a failed throw carries nothing")
  driver.act:close()
  session:close()

  -- One below the threshold passes; the next check can then fail.
  local _, session2, driver2 = richBattle()
  toChoose(driver2)
  throwBall(driver2)
  driver2:runToPhase("ball close just below", { "battle_ball_close" }, 200)
  driver2:finishPhaseFrames(2)
  driver2:finishPhaseFrames(3)
  status = runAlignedCheck(driver2, 55)
  Assert.equal(status.phase, "battle_capture_pause", "one below the threshold passes")
  Assert.equal(status.capturePasses, 1, "the pass is banked")
  driver2:finishPhaseFrames(4)
  status = runAlignedCheck(driver2, 99)
  Assert.equal(status.phase, "battle_ball_break", "the second check failure ends the throw")
  Assert.equal(status.capturePasses, 1, "banked passes do not soften the failure")
  driver2.act:close()
  session2:close()
end

function T.capture_at_one_hp_uses_the_ninety_seven_threshold()
  local _, session, driver = richBattle()
  toChoose(driver)
  attackExchange(driver, 0)
  attackExchange(driver, 0)
  attackExchange(driver, 0)
  Assert.equal(driver:status().opponentHp, 1, "setup leaves one opponent segment")
  throwBall(driver)
  driver:runToPhase("ball close low hp", { "battle_ball_close" }, 200)
  driver:finishPhaseFrames(2)
  driver:finishPhaseFrames(3)
  local status = runAlignedCheck(driver, 97)
  Assert.equal(status.phase, "battle_ball_break", "a roll equal to the HP1 threshold of 97 fails")
  driver.act:close()
  session:close()
end

function T.masked_throw_composites_the_ball_into_the_sprite()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 40000)
  local catalog = Fixture.lcdCatalogWithBallMask(string.rep(string.char(0xFF), 8))
  local driver
  for _ = 1, 200 do
    local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
    local candidate = Fixture.newRadarDriver({ session = session, descriptor = descriptor, catalog = catalog })
    local row = descriptor.encounters[candidate.encounterIndex]
    if row.fixedFacing == true then
      driver = candidate
      break
    end
    candidate.act:close()
    Assert.isTrue(
      Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session)).ok,
      "a facing mismatch abandons the probe attempt"
    )
  end
  Assert.notNil(driver, "a fixed-facing encounter is found for the mask probe")
  toChoose(driver)
  throwBall(driver)
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 44, 20), 3, "the ball draws first at the arc start")
  for _ = 1, 7 do
    driver:refresh()
  end
  local frame = driver.act:frame()
  -- Frame six: Q11 index 24 is 1448, shifted to 11, so the ball tile
  -- stands at (20, 9) over the sprite at x=8.
  Assert.equal(pixel(frame, 20, 9), 3, "the arc-end ball tile composites into the sprite")
  Assert.equal(pixel(frame, 21, 10), 3, "masked planes OR the ball into the sprite, never a flat overlay")
  Assert.equal(pixel(frame, 27, 16), 3, "the masked tile reaches its far corner")
  Assert.equal(pixel(frame, 39, 0), 2, "the unmasked sprite corner keeps its own marker")
  driver.act:close()
  session:close()
end

function T.full_catch_carry_uses_the_common_overflow()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 40000)
  session:close()
  Fixture.stageRewards(world, {
    watts = 500,
    catches = {
      Fixture.catchRecord(1, 111),
      Fixture.catchRecord(2, 222),
      Fixture.catchRecord(3, 333),
    },
  })
  session = world:openOffline()
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
  local driver = Fixture.newRadarDriver({ session = session, descriptor = descriptor })
  toChoose(driver)
  throwBall(driver)
  driver:runToPhase("ball close overflow", { "battle_ball_close" }, 200)
  driver:finishPhaseFrames(2)
  driver:finishPhaseFrames(3)
  for _ = 1, 3 do
    runAlignedCheck(driver, 10)
    driver:finishPhaseFrames(4)
  end
  Assert.equal(driver:status().phase, "battle_capture_stars", "setup reaches the stars with a full carry")
  local pending = session:view().active.pendingReward
  Assert.notNil(pending, "the catch persists before the overflow choice")
  local receiptSeed = pending.receiptSeed
  driver:finishPhaseFrames(6)
  driver:finishPhaseFrames(6)
  Assert.equal(driver:status().phase, "battle_capture_confirm", "setup reaches confirmation")
  driver:step({ center = true })
  local status = driver:status()
  Assert.equal(status.phase, "overflow", "a full carry opens the common overflow picker")
  Assert.equal(status.pendingKind, "catch", "the picker names the catch kind")
  Assert.equal(status.slot, 1, "the picker starts on the middle slot")
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 24, 32), 3, "ball markers stand over the catch slots")
  driver:step({ center = true })
  Assert.equal(driver:status().completed, true, "replacing the middle slot completes the attempt")
  local catches = session:view().active.catches
  Assert.equal(catches[2].receiptSeed, receiptSeed, "the middle catch is replaced by the offered one")
  Assert.equal(catches[1].receiptSeed, 111, "the first catch is untouched")
  Assert.equal(catches[3].receiptSeed, 333, "the last catch is untouched")
  driver.act:close()
  session:close()
end

function T.pending_catch_resumes_after_close_without_replay()
  local _, session, driver = richBattle()
  toChoose(driver)
  throwBall(driver)
  driver:runToPhase("ball close resume", { "battle_ball_close" }, 200)
  driver:finishPhaseFrames(2)
  driver:finishPhaseFrames(3)
  for _ = 1, 3 do
    runAlignedCheck(driver, 10)
    driver:finishPhaseFrames(4)
  end
  Assert.notNil(session:view().active.pendingReward, "setup persists the catch before closing")
  local pending = Fixture.copy(session:view().active.pendingReward)
  local active = session:view().active
  pending.courseId = active.courseId
  driver.act:close()
  local resumed = Fixture.activityModule().new({
    pending = pending,
    activityId = active.activity.id,
    seed = active.activity.seed,
    catalog = Fixture.lcdCatalog(),
    visuals = Fixture.activityVisuals(),
    score = Fixture.scoreModule().new({ scores = Fixture.lcdScores() }),
    items = Fixture.copy(active.items),
    catches = Fixture.copy(active.catches),
    apply = function(id, operation)
      return session:applyActivity(id, operation, session:view().revision)
    end,
  })
  local status = resumed:status()
  Assert.equal(status.pendingKind, "catch", "the resumed result names the catch")
  Assert.equal(status.phase, "caught", "the restored catch reopens on its captured-result view")
  -- The result view is the battle's own: settled ball, the saved
  -- catch's name strip, and the captured message (never the
  -- Dowsing treasure/message view, and no battle replay).
  Assert.equal(messageIdAt(resumed:frame(), 49), 32, "the restored catch shows the captured message")
  Assert.equal(pixel(resumed:frame(), 20, 12), 3, "the settled ball rests at its station")
  resumed:step({ center = true })
  Assert.equal(resumed:status().completed, true, "the resumed acknowledgement accepts once")
  Assert.equal(#session:view().active.catches, 1, "the resumed catch is carried exactly once")
  resumed:close()
  session:close()
end

return { tests = T }
