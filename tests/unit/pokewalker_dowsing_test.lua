-- Playable Dowsing over the real session: the hidden patch, per-poll
-- draw order, item rolls, hints, disabled patches, score-gated reveal,
-- overflow replacement, and pending-result resume. Expected draws are
-- recomputed with the accessory generator arithmetic (1664525 /
-- 1013904223 mod 2^32) and the firmware cast/modulo expressions,
-- counting one pre-dispatch draw per poll exactly as the firmware
-- update does. The session, store, and reward owners are production
-- code; only the step source is synthetic.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local U32 = require("libs.codec.src.U32")

local T = {}

local function pwNext(state)
  return U32.add(U32.mul(state, 1664525), 1013904223)
end

-- ((u8)(((u16)draw << 3) >> 8)) % 6 with C promotion and truncation.
local function hiddenOf(seed)
  local draw = pwNext(seed)
  return math.floor((draw % 65536) / 32) % 256 % 6
end

local function itemDrawOf(state)
  local draw = pwNext(state)
  return math.floor(draw / 8) % 256 % 100, draw
end

local function pixel(frame, x, y)
  return string.byte(frame, y * 96 + x + 1)
end

local function messageIdAt(frame, y)
  return pixel(frame, 1, y) + pixel(frame, 2, y) * 4 + pixel(frame, 3, y) * 16
end

local function earn(world, session, steps)
  world.source.total = world.source.total + steps
  world.source.daySteps = world.source.daySteps + steps
  Assert.isTrue(session:refresh().ok, "the stroll credits its steps")
end

local function depart(world)
  local session = world:openOffline()
  local result = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "setup departs: " .. tostring(result.reason))
  return session
end

local function applyFor(session)
  return function(id, operation)
    return session:applyActivity(id, operation, session:view().revision)
  end
end

local function newScore()
  return Fixture.scoreModule().new({ scores = Fixture.lcdScores() })
end

-- One paid Dowsing attempt over the real session plus its draw oracle.
-- Construction consumes the init draw; every driver step consumes one
-- pre-dispatch draw before the controller sees its edges.
local function newDriver(world, session)
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", session:view().revision))
  local score = newScore()
  local active = session:view().active
  local act = Fixture.activityModule().new({
    descriptor = descriptor,
    catalog = Fixture.lcdCatalog(),
    visuals = Fixture.activityVisuals(),
    score = score,
    items = Fixture.copy(active.items),
    catches = Fixture.copy(active.catches),
    apply = applyFor(session),
  })
  local driver = {
    world = world,
    session = session,
    descriptor = descriptor,
    score = score,
    act = act,
    oracle = pwNext(descriptor.seed),
    hidden = hiddenOf(descriptor.seed),
    refreshes = 0,
    offeredIndex = nil,
  }
  function driver:step(edges)
    -- A frozen refusal boundary consumes no draw, in the oracle
    -- exactly as in the controller.
    if self.act:status().error == nil then
      self.oracle = pwNext(self.oracle)
    end
    return self.act:step(edges or {})
  end
  function driver:refresh()
    self.refreshes = self.refreshes + 1
    return self.act:refresh()
  end
  function driver:advance(ticks)
    return self.act:advance(ticks)
  end
  -- A score loaded after another waits out the retained separator
  -- compare before its first record, so cue totals alone no longer
  -- bound the wait; advance until the gated score is done.
  function driver:advancePastScore()
    for _ = 1, 16 do
      if not self.score:active() then
        break
      end
      self:advance(512)
    end
    Assert.isFalse(self.score:active(), "the gated score finishes within the advance budget")
  end
  function driver:navigateTo(target)
    local guard = 0
    while self.act:status().selectedPatch ~= target do
      guard = guard + 1
      Assert.isTrue(guard <= 6, "navigation reaches the target patch")
      self:step({ right = true })
    end
  end
  function driver:confirmPatch(patch)
    self:navigateTo(patch)
    self:step({ center = true })
    Assert.equal(self.act:status().phase, "reveal", "confirming a live patch starts the reveal")
  end
  function driver:finishReveal()
    for _ = 1, 4 do
      self:refresh()
    end
    self:advancePastScore()
    local status = self:step({})
    -- Publish the transition frame at the next refresh, as the
    -- host LCD does; the poll itself never composes.
    self:refresh()
    return status
  end
  function driver:oracleItemIndex()
    local course = self.world.courses[0]
    local dailySteps = self.descriptor.dailySteps
    for index = 1, 10 do
      local draw
      draw, self.oracle = itemDrawOf(self.oracle)
      if dailySteps >= course.items[index].minimumSteps and draw < course.items[index].chance then
        self.offeredIndex = index
        return index
      end
    end
    self.offeredIndex = 10
    return 10
  end
  return driver
end

function T.first_try_success_offers_the_oracle_item_and_accepts_it()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  Assert.equal(session:view().active.watts, 5, "setup banks five Watts")
  local driver = newDriver(world, session)
  Assert.equal(session:view().active.watts, 2, "the entry fee debits three Watts once")
  local status = driver.act:status()
  Assert.equal(status.phase, "select", "the attempt opens in patch selection")
  Assert.equal(status.selectedPatch, 0, "selection starts at patch zero")
  Assert.equal(status.attemptsLeft, 2, "two attempts are loaded")
  Assert.isFalse(status.emptyPatch, "no patch is disabled at entry")

  local frame = driver.act:frame()
  Assert.equal(#frame, 6144, "the select frame is one logical LCD frame")
  Assert.equal(pixel(frame, 0, 0), 3, "the course motif opens the frame")
  Assert.equal(pixel(frame, 65, 1), 2, "the attempts digit shows two")
  Assert.equal(pixel(frame, 0, 24), 2, "the first grass patch draws")
  Assert.equal(pixel(frame, 4, 40), 1, "the cursor shows its first variant at frame zero")
  Assert.equal(messageIdAt(frame, 49), 23, "the search message fills the bottom strip")

  driver:confirmPatch(driver.hidden)
  driver:finishReveal()
  local index = driver:oracleItemIndex()
  status = driver.act:status()
  Assert.equal(status.phase, "found", "the correct patch ends in the found phase")
  Assert.isTrue(driver.score:position().scoreId == 5, "the found score replaces the confirm score")
  local pending = session:view().active.pendingReward
  Assert.notNil(pending, "the exact item persists before acknowledgement")
  Assert.equal(pending.kind, "item", "the pending result is an item")
  Assert.equal(pending.index, index, "the offered row is the first oracle pass, or the fallback last row")
  Assert.equal(pending.itemKey, world.courses[0].items[index].item, "the offered key matches the chosen row")

  frame = driver.act:frame()
  Assert.equal(pixel(frame, 16 * driver.hidden + 4, 24), 1, "the treasure marks the hidden patch")
  Assert.equal(pixel(frame, 16 * driver.hidden, 24), 0, "the found patch cell itself is skipped")
  Assert.equal(pixel(frame, 1, 33), 2, "the item name strip fills below the patches")
  Assert.equal(messageIdAt(frame, 49), 24, "the found message fills the bottom strip")

  driver:step({ center = true })
  Assert.equal(driver.act:status().completed, true, "acknowledgement completes the attempt")
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[index].item },
    "the accepted item enters the carry exactly once"
  )
  Assert.isNil(session:view().active.activity, "acceptance clears the paid attempt")
  Assert.isNil(session:view().active.pendingReward, "acceptance clears the pending result")
  driver.act:close()
  session:close()
end

function T.first_miss_hints_by_distance_disables_the_patch_then_succeeds()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  local driver = newDriver(world, session)
  local hidden = driver.hidden
  local missPatch = hidden < 5 and hidden + 1 or hidden - 2
  local near = math.abs(missPatch - hidden) < 2

  driver:confirmPatch(missPatch)
  -- Reveal frames: the selected patch is the shifted grass, the rest
  -- stay plain, and the countdown needs all four refreshes.
  driver:refresh()
  local frame = driver.act:frame()
  local selX = 16 * missPatch
  Assert.equal(pixel(frame, selX, 24), 0, "the shifted selected patch vacates its top rows")
  Assert.equal(pixel(frame, selX, 26), 2, "the grass marker rides the +2 reveal shift")
  Assert.equal(pixel(frame, 16 * ((missPatch + 1) % 6), 24), 2, "unselected patches stay plain grass")
  for _ = 1, 3 do
    driver:refresh()
  end
  driver:advancePastScore()
  driver:step({})
  local status = driver.act:status()
  Assert.equal(status.phase, "empty", "a wrong patch ends in the empty phase")
  Assert.equal(status.attemptsLeft, 1, "the miss spends one attempt")
  Assert.equal(status.emptyPatch, missPatch, "the first empty patch is recorded")
  Assert.isTrue(driver.score:position().scoreId == 4, "the failure score plays on the miss")
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 25, "the empty message fills the bottom strip")

  driver:step({ left = true })
  Assert.equal(driver.act:status().phase, "hint", "acknowledging the miss opens the hint")
  driver:refresh()
  Assert.equal(
    messageIdAt(driver.act:frame(), 49),
    near and 26 or 27,
    "the hint is near exactly when the patches differ by one"
  )
  driver:step({ right = true })
  Assert.equal(driver.act:status().phase, "select", "acknowledging the hint returns to selection")
  driver:refresh()
  frame = driver.act:frame()
  Assert.equal(pixel(frame, 16 * missPatch, 24), 3, "the disabled patch draws lit")
  Assert.equal(pixel(frame, 65, 1), 1, "the attempts digit drops to one")

  -- Confirming the disabled patch is rejected with the back cue and
  -- costs no attempt.
  driver:navigateTo(missPatch)
  driver:step({ center = true })
  status = driver.act:status()
  Assert.equal(status.phase, "select", "the disabled patch refuses confirmation")
  Assert.equal(status.attemptsLeft, 1, "the refusal costs no attempt")
  Assert.isTrue(driver.score:position().scoreId == 1, "the back score marks the refusal")

  driver:confirmPatch(hidden)
  driver:finishReveal()
  local index = driver:oracleItemIndex()
  local pending = session:view().active.pendingReward
  Assert.equal(pending.index, index, "the second-try find offers the oracle item with no reroll")
  driver:step({ left = true })
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[index].item },
    "any edge acknowledges the find into a free slot"
  )
  driver.act:close()
  session:close()
end

function T.final_miss_reveals_the_treasure_and_finishes_without_reward()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  local driver = newDriver(world, session)
  local hidden = driver.hidden
  local firstMiss = (hidden + 2) % 6
  local secondMiss = (hidden + 3) % 6

  driver:confirmPatch(firstMiss)
  driver:finishReveal()
  Assert.equal(driver.act:status().phase, "empty", "the first miss lands empty")
  driver:step({ center = true })
  Assert.equal(driver.act:status().phase, "hint", "the first miss hints before returning")
  if hidden == 5 then
    -- firstMiss is patch 1, three away from patch 5: far.
    Assert.equal(messageIdAt(driver.act:frame(), 49), 27, "end patches are far, never near")
  end
  driver:step({ center = true })
  driver:confirmPatch(secondMiss)
  driver:finishReveal()
  local status = driver.act:status()
  Assert.equal(status.phase, "empty", "the final miss lands empty")
  Assert.equal(status.attemptsLeft, 0, "both attempts are spent")
  Assert.equal(status.emptyPatch, firstMiss, "only the first empty patch stays disabled")
  local frame = driver.act:frame()
  Assert.equal(pixel(frame, 16 * hidden + 4, 22), 1, "the final miss uncovers the treasure at its row")
  Assert.equal(pixel(frame, 65, 1), 0, "the attempts digit shows zero")

  driver:step({ center = true })
  Assert.equal(driver.act:status().completed, true, "acknowledging the final miss completes the attempt")
  Assert.isNil(session:view().active.pendingReward, "a final miss offers nothing")
  Assert.isNil(session:view().active.activity, "the final miss clears the paid attempt")
  Assert.deepEqual(session:view().active.items, {}, "no item is granted for a miss")
  Assert.equal(session:view().active.watts, 2, "the fee is spent and never refunded")
  driver.act:close()
  session:close()
end

function T.reveal_waits_for_both_frame_countdown_and_score()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 200)
  local driver = newDriver(world, session)
  Assert.equal(session:view().active.watts, 7, "setup affords two attempts")

  driver:confirmPatch(driver.hidden)
  for _ = 1, 4 do
    driver:refresh()
  end
  driver:step({})
  Assert.equal(driver.act:status().phase, "reveal", "the active confirm score holds the reveal")
  driver:advance(Fixture.SCORE_TICKS[0] - 1)
  driver:step({})
  Assert.equal(driver.act:status().phase, "reveal", "one score tick short still holds the reveal")
  driver:advancePastScore()
  driver:step({})
  Assert.equal(driver.act:status().phase, "found", "score completion releases the reveal")

  local index = driver:oracleItemIndex()
  driver:step({ center = true })
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[index].item },
    "the gated reveal still accepts its item"
  )
  driver.act:close()

  local second = newDriver(world, session)
  second:confirmPatch(second.hidden)
  second:advancePastScore()
  second:step({})
  Assert.equal(second.act:status().phase, "reveal", "the frame countdown holds even with the score done")
  for _ = 1, 3 do
    second:refresh()
  end
  second:step({})
  Assert.equal(second.act:status().phase, "reveal", "three refreshes are not enough")
  second:refresh()
  second:step({})
  Assert.equal(second.act:status().phase, "found", "the fourth refresh releases the reveal")
  second:oracleItemIndex()
  second:step({ center = true })
  second.act:close()
  session:close()
end

function T.input_priority_and_simultaneous_edges_follow_source_order()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  local driver = newDriver(world, session)
  driver:step({ left = true, right = true })
  local status = driver.act:status()
  Assert.equal(status.selectedPatch, 0, "left then right in one poll returns to the start patch")
  Assert.isTrue(driver.score:position().scoreId == 2, "directional polls load the move score")
  driver:step({ center = true, left = true })
  status = driver.act:status()
  Assert.equal(status.phase, "reveal", "center wins the poll and starts the reveal")
  Assert.equal(status.selectedPatch, 0, "the losing left edge never moves the selection")
  driver.act:close()
  session:close()
end

function T.polls_between_refreshes_never_publish_early()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  local driver = newDriver(world, session)
  local published = driver.act:frame()
  driver:step({ right = true })
  Assert.equal(driver.act:status().selectedPatch, 1, "the poll mutates controller state")
  Assert.equal(driver.act:frame(), published, "the published frame is unchanged until a refresh")
  driver:step({ right = true })
  Assert.equal(driver.act:frame(), published, "further polls still publish nothing")
  driver:refresh()
  Assert.isTrue(driver.act:frame() ~= published, "the refresh publishes the accumulated state")
  driver.act:close()
  session:close()
end

function T.failed_offer_freezes_the_result_and_retries_without_rerolling()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  local driver = newDriver(world, session)
  driver:confirmPatch(driver.hidden)
  for _ = 1, 4 do
    driver:refresh()
  end
  driver:advancePastScore()
  world.wrappedStore.failSave = true
  driver:step({})
  local index = driver:oracleItemIndex()
  local status = driver.act:status()
  -- The refusal freezes on the last valid reveal frame: no found
  -- phase, no pending kind, and the published frame still shows
  -- the search message rather than a result that does not exist.
  Assert.equal(status.phase, "reveal", "the failed offer freezes on the reveal boundary")
  Assert.isFalse(status.pendingKind, "no result is acknowledged before the offer lands")
  Assert.equal(status.error, "save_error", "the refusal is diagnosed on the status")
  Assert.isNil(session:view().active.pendingReward, "the failed write persists no pending result")
  Assert.isTrue(
    not (driver.score:position() ~= nil and driver.score:position().scoreId == 5),
    "the found score does not claim success before the offer lands"
  )
  Assert.equal(messageIdAt(driver.act:frame(), 49), 23, "the held frame still shows the search message")
  local oracleAtFreeze = driver.oracle
  driver:step({})
  driver:step({})
  Assert.equal(driver.oracle, oracleAtFreeze, "frozen retries consume no generator draws")
  Assert.equal(driver.act:status().phase, "reveal", "repeated refusals stay frozen")
  world.wrappedStore.failSave = false
  driver:step({})
  Assert.isNil(driver.act:status().error, "the retry clears the diagnosed error")
  Assert.equal(driver.act:status().phase, "found", "the committed retry enters the found phase")
  Assert.equal(
    session:view().active.pendingReward.index,
    index,
    "the retry offers the originally chosen row, never a reroll"
  )
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 24, "the found frame publishes only after the commit")
  Assert.isTrue(driver.score:position().scoreId == 5, "the found cue plays only after the commit")
  driver:step({ center = true })
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[index].item },
    "the retried offer accepts normally"
  )
  driver.act:close()
  session:close()
end

local function stageFullItems(world, session)
  session:close()
  Fixture.stageRewards(world, {
    watts = 30,
    items = { "POTION", "ETHER", "SITRUS_BERRY" },
  })
  return world:openOffline()
end

function T.overflow_declines_rejects_beyond_last_and_replaces_by_slot()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  session = stageFullItems(world, session)
  local original = { "POTION", "ETHER", "SITRUS_BERRY" }

  -- Decline: left from the first slot discards the incoming item only.
  local driver = newDriver(world, session)
  driver:confirmPatch(driver.hidden)
  driver:finishReveal()
  local index = driver:oracleItemIndex()
  driver:step({ center = true })
  local status = driver.act:status()
  Assert.equal(status.phase, "overflow", "a full carry opens the overflow picker")
  Assert.equal(status.slot, 1, "the picker starts on the middle slot")
  driver:refresh()
  local frame = driver.act:frame()
  Assert.equal(pixel(frame, 0, 0), 3, "the return arrow opens the overflow frame")
  Assert.equal(pixel(frame, 8, 0), 3, "the confirmation prompt follows the arrow")
  Assert.equal(pixel(frame, 24, 32), 1, "item markers stand over the three slots")
  Assert.equal(pixel(frame, 1, 49), 2, "the selected slot strip shows at the bottom")
  driver:step({ left = true })
  Assert.equal(driver.act:status().slot, 0, "left moves the picker to the first slot")
  driver:step({ left = true })
  Assert.equal(driver.act:status().completed, true, "left from the first slot declines")
  Assert.deepEqual(session:view().active.items, original, "declining keeps every carried item")
  Assert.isNil(session:view().active.pendingReward, "declining clears the incoming item only")
  Assert.equal(world.courses[0].items[index].item ~= nil, true, "the declined row was a genuine offer")
  driver.act:close()

  -- Replace the middle slot, then reject past the last and replace it.
  local second = newDriver(world, session)
  second:confirmPatch(second.hidden)
  second:finishReveal()
  local secondIndex = second:oracleItemIndex()
  second:step({ center = true })
  Assert.equal(second.act:status().phase, "overflow", "the second find also overflows")
  second:step({ center = true })
  local expected = Fixture.copy(original)
  expected[2] = world.courses[0].items[secondIndex].item
  Assert.deepEqual(session:view().active.items, expected, "center replaces the selected middle slot")
  second.act:close()

  local third = newDriver(world, session)
  third:confirmPatch(third.hidden)
  third:finishReveal()
  local thirdIndex = third:oracleItemIndex()
  third:step({ center = true })
  third:step({ right = true })
  Assert.equal(third.act:status().slot, 2, "right reaches the last slot")
  third:step({ right = true })
  Assert.equal(third.act:status().slot, 2, "right at the last slot is rejected without wrapping")
  Assert.isTrue(third.score:position().scoreId == 1, "the rejection loads the back score")
  third:step({ center = true })
  expected[3] = world.courses[0].items[thirdIndex].item
  Assert.deepEqual(session:view().active.items, expected, "center replaces the last slot")
  third.act:close()
  session:close()
end

function T.overflow_left_and_center_in_one_poll_replaces_after_moving()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  session = stageFullItems(world, session)
  local driver = newDriver(world, session)
  driver:confirmPatch(driver.hidden)
  driver:finishReveal()
  local index = driver:oracleItemIndex()
  driver:step({ center = true })
  Assert.equal(driver.act:status().slot, 1, "the picker starts in the middle")
  driver:step({ left = true, center = true })
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[index].item, "ETHER", "SITRUS_BERRY" },
    "source order moves first, then replaces the moved-to slot"
  )
  driver.act:close()
  session:close()
end

local function resumedActivity(session)
  local active = session:view().active
  local pending = Fixture.copy(active.pendingReward)
  pending.courseId = active.courseId
  return Fixture.activityModule().new({
    pending = pending,
    activityId = active.activity.id,
    seed = active.activity.seed,
    catalog = Fixture.lcdCatalog(),
    visuals = Fixture.activityVisuals(),
    score = newScore(),
    items = Fixture.copy(active.items),
    catches = Fixture.copy(active.catches),
    apply = applyFor(session),
  })
end

function T.pending_item_resumes_after_close_without_a_second_fee()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  local driver = newDriver(world, session)
  driver:confirmPatch(driver.hidden)
  driver:finishReveal()
  local index = driver:oracleItemIndex()
  local wattsAfterFee = session:view().active.watts
  driver.act:close()

  local resumed = resumedActivity(session)
  local status = resumed:status()
  Assert.equal(status.phase, "found", "the restored result reopens on the found phase")
  Assert.equal(status.pendingKind, "item", "the restored result names its kind")
  Assert.equal(session:view().active.watts, wattsAfterFee, "resuming charges nothing again")
  Assert.equal(pixel(resumed:frame(), 1, 33), 2, "the restored found frame shows the item strip")
  resumed:step({ center = true })
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[index].item },
    "the resumed result accepts the saved item, not a new roll"
  )
  resumed:close()
  session:close()
end

function T.pending_catch_shares_the_overflow_picker()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 200)
  session:close()
  Fixture.stageRewards(world, {
    watts = 30,
    catches = {
      Fixture.catchRecord(1, 111),
      Fixture.catchRecord(2, 222),
      Fixture.catchRecord(3, 333),
    },
  })
  session = world:openOffline()
  local trio = Fixture.copy(session:view().active.encounters)
  local radar = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", session:view().revision))
  Assert.isTrue(
    Fixture.applyActivity(session, radar.id, { kind = "offer_catch", index = 2 }, session:view().revision).ok,
    "setup persists the catch offer"
  )
  local receiptSeed = session:view().active.pendingReward.receiptSeed

  local act = resumedActivity(session)
  local status = act:status()
  Assert.equal(status.phase, "overflow", "a full catch carry opens the same picker")
  Assert.equal(status.pendingKind, "catch", "the restored result names the catch kind")
  Assert.equal(status.slot, 1, "the picker starts in the middle")
  local frame = act:frame()
  Assert.equal(pixel(frame, 24, 32), 3, "ball markers stand over the catch slots")
  Assert.equal(pixel(frame, 1, 49), 2, "the selected catch strip shows at the bottom")
  act:step({ center = true })
  local catches = session:view().active.catches
  Assert.equal(catches[2].species, trio[2].species, "the middle catch is replaced by the offered one")
  Assert.equal(catches[2].receiptSeed, receiptSeed, "the replacement keeps the saved receipt seed")
  Assert.equal(catches[1].receiptSeed, 111, "the neighbours are untouched")
  act:close()
  session:close()
end

function T.malformed_input_and_close_are_terminal_and_idempotent()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  local driver = newDriver(world, session)
  Assert.throws(function()
    driver.act:step({ left = "yes" })
  end, "non-boolean edges are refused")
  Assert.throws(function()
    driver.act:step("left")
  end, "a bare edge string is refused")
  local frameBefore = driver.act:frame()
  driver.act:close()
  driver.act:close()
  Assert.equal(driver.act:frame(), frameBefore, "closing keeps the last frame without advancing")
  Assert.isFalse(driver.score:active(), "closing releases the score")
  Assert.throws(function()
    driver.score:play(0)
  end, "the released score cannot play again")
  local status = driver.act:step({})
  Assert.equal(status.phase, "select", "a closed controller consumes no further polls")
  session:close()
end

-- Malformed catalog and descriptor fields fail loudly at
-- construction instead of degrading to plausible defaults in the
-- item roll.
function T.malformed_course_rows_and_descriptor_fields_fail_loudly()
  local function construct(catalog, descriptor)
    return Fixture.activityModule().new({
      descriptor = descriptor,
      catalog = catalog,
      visuals = Fixture.activityVisuals(),
      score = newScore(),
      items = {},
      catches = {},
      apply = function()
        return { ok = true }
      end,
    })
  end
  local brokenCatalog = Fixture.lcdCatalog()
  brokenCatalog.courses[0].items[2].chance = nil
  Assert.isFalse(
    pcall(construct, brokenCatalog, Fixture.dowsingDescriptor()),
    "a course row without its chance is refused"
  )
  local descriptor = Fixture.dowsingDescriptor()
  descriptor.dailySteps = nil
  Assert.isFalse(pcall(construct, Fixture.lcdCatalog(), descriptor), "a descriptor without its daily count is refused")
  Assert.isTrue(pcall(construct, Fixture.lcdCatalog(), Fixture.dowsingDescriptor()), "complete inputs construct")
end

-- Bonus-course dowsing: a passed bonus roll stores the event item
-- immediately in the event slot; a miss or below-gate find pays the
-- flat Watts award and shows the received panel until acknowledged.
function T.bonus_dowsing_stores_the_event_item_or_pays_watts()
  local function bonusWorld(chance, minimumSteps)
    local courses = Fixture.courses()
    courses[0].bonus = {
      item = {
        item = "GREAT_BALL",
        minimumSteps = minimumSteps or 0,
        chance = chance,
        receipt = 7,
      },
    }
    local world = Fixture.newWorld({ total = 0 })
    local session = world:openOffline({ courses = courses })
    local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
    Assert.isTrue(departed.ok, "setup departs: " .. tostring(departed.reason))
    earn(world, session, 100)
    return world, session
  end

  local world, session = bonusWorld(100)
  local driver = newDriver(world, session)
  Assert.notNil(driver.descriptor.bonusItem, "setup carries the bonus item")
  driver:confirmPatch(driver.hidden)
  local status = driver:finishReveal()
  Assert.equal(status.phase, "found", "the bonus item opens the found flow")
  Assert.equal(status.pendingKind, "bonus_item", "the found flow names the event item")
  Assert.isNil(session:view().active.pendingReward, "the event item is not a pending carry reward")
  Assert.equal(session:view().eventItem, "GREAT_BALL", "the event item is stored in the event slot")
  Assert.deepEqual(session:view().active.items, {}, "the ordinary item carry stays untouched")
  Assert.deepEqual(session:view().bonusReceipts, { 7 }, "the reveal marks the bonus receipt")
  Assert.equal(messageIdAt(driver.act:frame(), 49), 24, "the found message fills the bottom strip")
  driver.act:step({ center = true })
  Assert.equal(driver.act:status().completed, true, "acknowledgement returns home")
  Assert.deepEqual(session:view().active.items, {}, "acknowledgement stores no ordinary carry item")
  driver.act:close()
  session:close()

  local wattsWorld, wattsSession = bonusWorld(0)
  local wattsDriver = newDriver(wattsWorld, wattsSession)
  local before = wattsSession:view().active.watts
  wattsDriver:confirmPatch(wattsDriver.hidden)
  local found = wattsDriver:finishReveal()
  Assert.equal(found.phase, "found", "the failed bonus roll stays on the received panel")
  Assert.equal(found.pendingKind, "bonus_watts", "the received panel names the Watts award")
  Assert.equal(wattsSession:view().active.watts, before + 10, "the first-try award pays ten Watts")
  Assert.isNil(wattsSession:view().bonusReceipts[1], "no receipt is marked without the item")
  Assert.isNil(wattsSession:view().eventItem, "no event item slot is occupied")
  Assert.isNil(wattsSession:view().active.activity, "the award ends the attempt durably")
  Assert.equal(messageIdAt(wattsDriver.act:frame(), 49), 15, "the received message fills the bottom strip")
  wattsDriver.act:step({})
  Assert.equal(wattsDriver.act:status().completed, false, "an idle poll keeps the received panel")
  wattsDriver.act:step({ left = true })
  Assert.equal(wattsDriver.act:status().completed, true, "acknowledgement returns home")
  wattsDriver.act:close()
  wattsSession:close()

  local gatedWorld, gatedSession = bonusWorld(100, 200)
  local gatedDriver = newDriver(gatedWorld, gatedSession)
  local gatedBefore = gatedSession:view().active.watts
  gatedDriver:confirmPatch(gatedDriver.hidden)
  local gated = gatedDriver:finishReveal()
  Assert.equal(gated.pendingKind, "bonus_watts", "a below-gate find awards Watts without rolling the item")
  Assert.equal(gatedSession:view().active.watts, gatedBefore + 10, "the below-gate award pays the flat Watts")
  gatedDriver.act:close()
  gatedSession:close()
end

-- A refused durable write during a bonus reward freezes the exact
-- operation and retries it on the next poll without rerolling.
function T.bonus_dowsing_refusal_freezes_and_retries_the_same_reward()
  local courses = Fixture.courses()
  courses[0].bonus = {
    item = { item = "GREAT_BALL", minimumSteps = 0, chance = 100, receipt = 7 },
  }
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline({ courses = courses })
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup departs: " .. tostring(departed.reason))
  earn(world, session, 100)
  local driver = newDriver(world, session)
  driver:confirmPatch(driver.hidden)
  world.wrappedStore.failSave = true
  for _ = 1, 4 do
    driver:refresh()
  end
  driver:advancePastScore()
  driver:step({})
  local frozen = driver.act:status()
  Assert.equal(frozen.error, "save_error", "the refused bonus item freezes on the reveal boundary")
  Assert.equal(frozen.phase, "reveal", "the frozen attempt stays on the valid reveal frame")
  Assert.isNil(session:view().eventItem, "the refused write stores no event item")
  world.wrappedStore.failSave = false
  driver:step({})
  local recovered = driver.act:status()
  Assert.equal(recovered.phase, "found", "the retry lands the same bonus reward")
  Assert.equal(recovered.pendingKind, "bonus_item", "the retried result is the event item")
  Assert.equal(session:view().eventItem, "GREAT_BALL", "the event item slot fills after recovery")
  Assert.deepEqual(session:view().bonusReceipts, { 7 }, "the receipt marks once")
  driver.act:close()
  session:close()
end

return { tests = T }
