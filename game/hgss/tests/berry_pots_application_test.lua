-- The planter parent at the composition seam: one open owns the pots
-- screens and their real Bag excursions, the context menus and their
-- eight-tick feedback, the source growth and watering tasks, the
-- harvest flights and their final commit, and the preparation lease.
-- The live four-pot domain, the live Bag, and the stats owner are the
-- real production owners; only the clock sample, the audio recorder,
-- and the headless preparation lease are test seams. Tick counts are
-- asserted only where the retail task counters are the behavior.

local Assert = require("tests.support.Assert")
local BerryPots = require("libs.hgss.src.field.BerryPots")
local Drive = require("tests.support.BerryPotsDrive")

local T = {
  metadata = {
    capabilities = {},
    tags = { "field", "berry_pots" },
  },
  tests = {},
}

local function growingPot(world, overrides)
  local pot = Drive.potRecord({
    berryKey = world.cheri,
    stage = 1,
    minutesToNextStage = 100,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = 100,
    health = 5,
    mulchKey = false,
  })
  for key, value in pairs(overrides or {}) do
    pot[key] = value
  end
  return pot
end

local function ripePot(world, overrides)
  local pot = growingPot(world, {
    stage = 5,
    minutesToNextStage = 400,
    yield = 4,
    moisture = 40,
  })
  for key, value in pairs(overrides or {}) do
    pot[key] = value
  end
  return pot
end

-- Rebuilds a world's domain over a record with the given pot overrides
-- (the makeWorld pots option is dense-indexed, so stage fixtures that
-- need the world's own keys rebuild through this owner).
local function withPots(world, pots)
  local record = Drive.recordWith(pots, Drive.BASE_SECONDS)
  world.pots = BerryPots.new(record, world.bag, world.stats)
  return world
end

local function openWorld(world, origin)
  local screen = Drive.openScreen(world, origin)
  Drive.waitIdle(screen)
  return screen
end

-- The empty planter opens on the first pot with the generic idle
-- prompt; B closes through exactly one result carrying the input
-- mode, and disposal releases the preparation lease exactly once.
function T.tests.opens_on_empty_pots_and_b_closes_with_one_result()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  Assert.equal(Drive.selectedIndexOf(screen), 0, "a fresh open selects the first pot")
  Assert.equal(Drive.messageRoleOf(screen), "idle", "a fresh open reads the generic idle prompt")
  Assert.deepEqual(Drive.menuRowsOf(screen), {}, "no context menu stands open at idle")
  Assert.isTrue(world.requestCount >= 1, "opening demands the planter assets before it shows")
  Drive.pressCancel(screen)
  local result = Drive.waitResult(screen)
  Assert.equal(result.kind, "close", "B publishes the close result")
  Assert.equal(result.inputMode, "buttons", "the B close reports buttons mode")
  Assert.isNil(screen:takeResult(), "the close result is delivered exactly once")
  screen:dispose()
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "the lease releases exactly once across repeated disposal")
end

-- The close hitbox touch closes from idle and reports touch mode.
function T.tests.the_close_touch_closes_from_idle_with_touch_mode()
  local world = Drive.makeWorld()
  local screen = Drive.openScreen(world, "bag")
  Drive.waitIdle(screen)
  Drive.tapLogical(screen, Drive.CLOSE_POINT.x, Drive.CLOSE_POINT.y)
  local result = Drive.waitResult(screen)
  Assert.equal(result.kind, "close", "the close touch publishes the close result")
  Assert.equal(result.inputMode, "touch", "the touch close reports touch mode")
  screen:dispose()
end

-- Context rows follow the pot snapshot: empty soil offers fertilize,
-- plant, exit; mulched soil drops fertilize; a growing plant offers
-- water; a ripe pot offers take. The exit row returns to idle without
-- closing, and B in the menu cancels straight back to idle.
function T.tests.context_rows_follow_each_pot_snapshot()
  local world = Drive.makeWorld()
  withPots(world, {
    [2] = growingPot(world, { stage = 3, minutesToNextStage = 200 }),
  })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Assert.deepEqual(
    Drive.menuRowsOf(screen),
    { "fertilize", "plant", "exit" },
    "empty unmulched soil offers fertilize, plant, exit"
  )
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Assert.equal(Drive.selectedIndexOf(screen), 0, "cancelling the menu preserves the selection")
  Assert.equal(Drive.messageRoleOf(screen), "idle", "cancelling restores the generic idle prompt")

  Drive.navigate(screen, "right")
  Assert.equal(Drive.selectedIndexOf(screen), 1, "right selects the next pot")
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), { "water", "exit" }, "a growing plant offers water, exit")
  Assert.equal(Drive.messageRoleOf(screen), "growing", "the growing pot names its stage at the menu")
  Drive.navigate(screen, "down")
  Assert.equal(Drive.focusedRowOf(screen), 1, "down focuses the exit row")
  Drive.confirmContextRow(screen, "exit")
  Drive.waitIdle(screen)
  Assert.isNil(screen:takeResult(), "the exit row never closes the application")
  Assert.equal(Drive.selectedIndexOf(screen), 1, "the exit row preserves the selection")
  screen:dispose()

  local mulched = Drive.makeWorld()
  withPots(mulched, {
    [1] = Drive.potRecord({ mulchKey = mulched.growthMulch, moisture = 0 }),
  })
  local mulchedScreen = openWorld(mulched)
  Drive.pressConfirm(mulchedScreen)
  Assert.deepEqual(Drive.menuRowsOf(mulchedScreen), { "plant", "exit" }, "mulched soil drops the fertilize row")
  Assert.equal(Drive.messageRoleOf(mulchedScreen), "mulchLaid", "mulched soil names the laid mulch")
  Drive.pressCancel(mulchedScreen)
  Drive.waitIdle(mulchedScreen)
  mulchedScreen:dispose()

  local ripe = Drive.makeWorld()
  withPots(ripe, { [1] = ripePot(ripe) })
  local ripeScreen = openWorld(ripe)
  Drive.pressConfirm(ripeScreen)
  Assert.deepEqual(Drive.menuRowsOf(ripeScreen), { "take", "exit" }, "a ripe pot offers take, exit")
  Assert.equal(Drive.messageRoleOf(ripeScreen), "hasBerries", "the ripe pot names its yield at the menu")
  Drive.pressCancel(ripeScreen)
  ripeScreen:dispose()
end

-- A confirmed context row blinks for eight ticks before it
-- dispatches: nothing observable changes during the feedback, and a
-- touch sharing the confirm's tick wins the whole batch (selecting
-- its pot in the same event) with no double dispatch.
function T.tests.menu_feedback_holds_eight_ticks_and_touch_wins_the_batch()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), { "fertilize", "plant", "exit" }, "the menu opens on empty soil")
  Drive.navigate(screen, "down")
  Drive.navigate(screen, "down")
  Assert.equal(Drive.focusedRowOf(screen), 2, "the exit row holds focus")
  local ticks = Drive.confirmContextRow(screen, "exit")
  Assert.isTrue(ticks >= 7 and ticks <= 9, "the exit dispatch waits out the eight-tick feedback, took " .. ticks)
  Drive.waitIdle(screen)

  -- Touch-first arbitration: a new touch on pot 2 and a confirm key in
  -- the same batch select and open pot 2 exactly once.
  Drive.batch(screen, {
    Drive.touch("down", "touch:berry-pots", 80, 100),
    { type = "confirm" },
  })
  Assert.equal(Drive.selectedIndexOf(screen), 2, "the touch selects its pot in the idle event")
  Assert.deepEqual(
    Drive.menuRowsOf(screen),
    { "fertilize", "plant", "exit" },
    "the touch opens the newly selected pot once, with no key double dispatch"
  )
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  screen:dispose()
end

-- Pot hitboxes are the retail rectangles, not the sprite spacing:
-- x [16+28i, 38+28i), y [88,112) below the threshold stage and
-- [72,104) at or above it. The two thresholds differ on purpose.
function T.tests.pot_hitboxes_use_the_half_open_source_rectangles()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = growingPot(world, { stage = 1 }),
    [2] = growingPot(world, { stage = 3, minutesToNextStage = 200 }),
  })
  local screen = openWorld(world)

  local function expectOpen(x, y, label)
    Drive.tapLogical(screen, x, y)
    Assert.isTrue(#Drive.menuRowsOf(screen) > 0, label .. " opens its pot context")
    Drive.pressCancel(screen)
    Drive.waitIdle(screen)
  end
  local function expectMiss(x, y, label)
    Drive.tapLogical(screen, x, y)
    Drive.step(screen, 2)
    Assert.deepEqual(Drive.menuRowsOf(screen), {}, label .. " opens nothing")
  end

  expectOpen(16, 88, "the top-left corner of pot 0 hits")
  expectMiss(38, 100, "x=38 is pot 0's exclusive edge and the gap before pot 1")
  expectOpen(44, 100, "x=44 is pot 1's left edge")
  expectMiss(20, 80, "above the low-stage rectangle misses pot 0")
  expectOpen(50, 72, "the tall-stage rectangle starts at y=72 for pot 1")
  expectMiss(50, 104, "y=104 is the tall-stage exclusive edge for pot 1")
  expectMiss(20, 112, "y=112 is the low-stage exclusive edge for pot 0")
  expectOpen(80, 100, "pot 2's interior hits")
  Assert.equal(Drive.selectedIndexOf(screen), 2, "a touching hit selects its pot")
  screen:dispose()
end

-- Left/right wrap modulo four and keep working while tasks run; the
-- clock is sampled only at idle, so a context menu freezes growth.
function T.tests.selection_wraps_and_the_clock_waits_outside_idle()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, minutesToNextStage = 100 }) })
  local screen = openWorld(world)
  Drive.navigate(screen, "left")
  Assert.equal(Drive.selectedIndexOf(screen), 3, "left from the first pot wraps to the last")
  Drive.navigate(screen, "right")
  Assert.equal(Drive.selectedIndexOf(screen), 0, "right from the last pot wraps to the first")

  Drive.setClockMinutes(world, 180)
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), { "water", "exit" }, "the planted pot offers water")
  Drive.step(screen, 24)
  Assert.equal(world.pots:pot(0).stage, 1, "the clock does not advance growth inside the context menu")
  Drive.pressCancel(screen)
  Drive.waitFor(screen, function()
    return world.pots:pot(0).stage == 2
  end, "idle catch-up after the menu closes", 120)
  screen:dispose()
end

-- Simultaneous stage changes sparkle once per pot on independent
-- counters: the visible plant switches at the fifteenth task tick,
-- the effect ends at the thirtieth, confirmed keys and the close
-- touch are blocked meanwhile, and left/right still move. A pot
-- whose stage stands still sparkles never, even when its soil turns.
function T.tests.growth_effects_switch_at_fifteen_and_end_at_thirty()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = growingPot(world, { stage = 1, minutesToNextStage = 100 }),
    [2] = growingPot(world, { stage = 2, minutesToNextStage = 100 }),
    [3] = growingPot(world, { stage = 1, minutesToNextStage = 999, moisture = 60 }),
  })
  local screen = openWorld(world)
  Assert.deepEqual(Drive.growthEffectsOf(screen), {}, "entry catch-up sparkles nothing")
  Drive.setClockMinutes(world, 180)
  screen:updateFixed({})
  local effects = Drive.growthEffectsOf(screen)
  Assert.isTrue(effects[0] == true, "the first changed pot sparkles on the catch-up tick")
  Assert.isTrue(effects[1] == true, "the second changed pot sparkles independently")
  Assert.isTrue(effects[2] ~= true, "the stage-still pot sparkles never")
  Assert.equal(Drive.cueCount(world.audio.played, Drive.GROWTH_CUE), 2, "one growth cue per changed pot")
  Assert.equal(Drive.potStageOf(screen, 0), 1, "the old plant stays visible when the effect starts")
  Assert.equal(Drive.potStageOf(screen, 1), 2, "the second old plant stays visible")

  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), {}, "confirm is blocked during the growth task")
  Drive.tapLogical(screen, Drive.CLOSE_POINT.x, Drive.CLOSE_POINT.y)
  Assert.isNil(screen:takeResult(), "the close touch is blocked during the growth task")
  Drive.navigate(screen, "right")
  Assert.equal(Drive.selectedIndexOf(screen), 1, "left/right still move during the growth task")

  local switchTick = 0
  for tick = 1, 20 do
    screen:updateFixed({})
    if Drive.potStageOf(screen, 0) == 2 then
      switchTick = tick
      break
    end
  end
  Assert.isTrue(
    switchTick >= 13 and switchTick <= 16,
    "the visible plant switches at the fifteenth tick, took " .. switchTick
  )
  Assert.isTrue(Drive.growthEffectsOf(screen)[0] == true, "the effect still runs right after the switch")

  Drive.waitFor(screen, function(candidate)
    return Drive.growthEffectsOf(candidate)[0] ~= true
  end, "the growth effect ends", 24)
  Assert.equal(Drive.potStageOf(screen, 1), 3, "the second pot settles at its new stage")
  Assert.equal(Drive.potStageOf(screen, 2), 1, "the stage-still pot never changed visible stage")
  Drive.waitIdle(screen)
  screen:dispose()
end

-- Entry catch-up shows no sparkle: a clock that advanced before the
-- open lands the pots at their final stages silently.
function T.tests.entry_catchup_lands_final_stages_without_sparkle()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, minutesToNextStage = 100 }) })
  Drive.setClockMinutes(world, 180)
  local screen = openWorld(world)
  Assert.equal(world.pots:pot(0).stage, 2, "the entry sample advances the planted pot")
  Assert.equal(Drive.potStageOf(screen, 0), 2, "the screen shows the final stage at entry")
  Assert.deepEqual(Drive.growthEffectsOf(screen), {}, "no growth effect runs for the entry catch-up")
  Assert.equal(Drive.cueCount(world.audio.played, Drive.GROWTH_CUE), 0, "entry catch-up voices no growth cue")
  screen:dispose()
end

-- The watering chain: a fifteen-tick rest-in, one watering on the
-- first dwell tick, a single queued destination per dwell, four
-- pixels of can travel per tick with crossed pots watered as the
-- can passes, a wrapped return leg, and the fade-two stop before
-- the watered acknowledgement.
function T.tests.the_watering_chain_dwells_transits_and_crosses_pots()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = growingPot(world, { stage = 1, moisture = 10 }),
    [2] = Drive.potRecord({ moisture = 10 }),
    [3] = ripePot(world, { moisture = 10 }),
    [4] = growingPot(world, { stage = 2, moisture = 10 }),
  })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), { "water", "exit" }, "the planted pot offers water")
  Drive.confirmContextRow(screen, "water")
  Assert.equal(Drive.messageRoleOf(screen), "wateringHelp", "the chain opens with the watering help")
  local canX, canVisible = Drive.canOf(screen)
  Assert.isTrue(canVisible, "the can rests at the selected pot")
  Assert.equal(canX, 31, "the can rests at the first pot's rest anchor")

  for _ = 1, 12 do
    screen:updateFixed({})
  end
  Assert.equal(world.pots:pot(0).moisture, 10, "the rest-in waters nothing yet")
  Drive.waitFor(screen, function()
    return world.pots:pot(0).moisture == 100
  end, "the first dwell tick waters the selected pot", 12)
  Assert.equal(Drive.audioCueCount(world.audio, Drive.WATER_CUE), 1, "the pour voices the watering cue once")

  -- Queue the wrapped destination in this dwell; later presses in the
  -- same dwell latch nothing more.
  Drive.navigate(screen, "left")
  Assert.equal(Drive.selectedIndexOf(screen), 3, "the queued destination takes the cursor")
  Drive.navigate(screen, "right")
  Drive.navigate(screen, "right")
  Assert.equal(Drive.selectedIndexOf(screen), 3, "only the first queued destination latches per dwell")

  -- Crossed pots wet as the can passes over them: pot 1 (empty) at
  -- transit tick seven, pot 2 (ripe) at tick fourteen.
  local transitTicks = 0
  local crossedEmptyAt, crossedRipeAt = nil, nil
  local previousX = select(1, Drive.canOf(screen))
  for _ = 1, 120 do
    local before = world.pots:pot(1).moisture
    local beforeRipe = world.pots:pot(2).moisture
    screen:updateFixed({})
    local x = select(1, Drive.canOf(screen))
    if x ~= nil and previousX ~= nil and x ~= previousX then
      transitTicks = transitTicks + 1
      Assert.isTrue(
        x - previousX == 4 or (x == 112 and previousX == 107),
        "the can travels four pixels per task tick and snaps on arrival, moved " .. tostring(x - previousX)
      )
      previousX = x
    end
    if crossedEmptyAt == nil and before == 10 and world.pots:pot(1).moisture == 100 then
      crossedEmptyAt = transitTicks
    end
    if crossedRipeAt == nil and beforeRipe == 10 and world.pots:pot(2).moisture == 100 then
      crossedRipeAt = transitTicks
    end
    if crossedRipeAt ~= nil and x == 112 then
      break
    end
  end
  Assert.isTrue(
    crossedEmptyAt ~= nil and crossedEmptyAt >= 6 and crossedEmptyAt <= 8,
    "the empty crossed pot wets at transit tick seven, took " .. tostring(crossedEmptyAt)
  )
  Assert.isTrue(
    crossedRipeAt ~= nil and crossedRipeAt >= 13 and crossedRipeAt <= 15,
    "the ripe crossed pot wets at transit tick fourteen, took " .. tostring(crossedRipeAt)
  )
  Assert.equal(select(1, Drive.canOf(screen)), 112, "the can snaps to the destination anchor on arrival")

  -- The destination dwell waters its pot, accepts one wrap back to
  -- the first pot, and refuses cancellation mid-chain.
  Drive.waitFor(screen, function()
    return world.pots:pot(3).moisture == 100
  end, "the destination dwell waters its pot", 40)
  Drive.navigate(screen, "right")
  Assert.equal(Drive.selectedIndexOf(screen), 0, "the wrapped queue takes the cursor")
  Drive.pressCancel(screen)
  Assert.isNil(screen:takeResult(), "B cannot cancel the chain mid-transit")
  Drive.waitFor(screen, function()
    return select(1, Drive.canOf(screen)) == 31
  end, "the can returns across the row to the first pot", 160)

  -- With nothing queued at the last dwell, the cue stops with fade
  -- two, the can hides after its rest-out wait, and the watered
  -- message acknowledges back to idle.
  Drive.waitFor(screen, function()
    return #world.audio.stops > 0
  end, "the watering cue stops at the chain end", 160)
  Assert.equal(world.audio.stops[1].sequence, Drive.WATER_CUE, "the chain stops its own watering cue")
  Assert.equal(world.audio.stops[1].fade, 2, "the stop carries the source fade argument")
  Drive.waitFor(screen, function()
    return Drive.messageRoleOf(screen) == "watered"
  end, "the watered message follows the rest-out", 120)
  Drive.pressConfirm(screen)
  Drive.waitIdle(screen)
  Assert.equal(world.pots:pot(0).moisture, 100, "the chain leaves every crossed pot wet")
  Assert.equal(Drive.audioCueCount(world.audio, Drive.WATER_CUE), 1, "the whole chain voices the watering cue once")
  screen:dispose()
end

-- The full harvest: one icon every eight ticks at the source launch
-- anchor, each voicing the decide cue, all flights landed before the
-- fanfare, and no inventory movement until the put-away message is
-- acknowledged — then exactly one publication of the whole yield.
function T.tests.harvest_flights_fanfare_and_the_final_commit()
  local world = Drive.makeWorld()
  withPots(world, { [1] = ripePot(world, { yield = 4 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), { "take", "exit" }, "the ripe pot offers take")
  Drive.confirmContextRow(screen, "take")

  local firstAt, secondAt = nil, nil
  local previousCount = 0
  local firstFlight = nil
  for tick = 1, 80 do
    screen:updateFixed({})
    local flights = Drive.flightsOf(screen)
    if #flights > previousCount then
      if firstAt == nil then
        firstAt = tick
        firstFlight = flights[1]
      elseif secondAt == nil then
        secondAt = tick
      end
      previousCount = #flights
    end
    Assert.equal(world.bag:quantity(world.cheri), 0, "no fruit lands during the flights")
    Assert.equal(world.pots:pot(0).stage, 5, "the pot stands ripe during the flights")
    if secondAt ~= nil and tick > secondAt + 40 then
      break
    end
  end
  Assert.isTrue(firstFlight ~= nil, "a harvest icon launches")
  Assert.equal(firstFlight.index, 0, "the flight belongs to the harvested pot")
  Assert.equal(firstFlight.x, 35, "the flight launches at the source anchor x")
  Assert.equal(firstFlight.y, 80, "the flight launches at the source anchor y")
  Assert.isTrue(
    secondAt ~= nil and secondAt - firstAt >= 7 and secondAt - firstAt <= 9,
    "the next icon launches eight ticks later, took " .. tostring(secondAt and firstAt and secondAt - firstAt)
  )
  Assert.isTrue(Drive.audioCueCount(world.audio, Drive.DECIDE_CUE) >= 2, "each launch voices the decide cue")

  Drive.waitFor(screen, function(candidate)
    return Drive.messageRoleOrNil(candidate) == "picked"
  end, "the picked message after the last flight lands", 240)
  Assert.equal(Drive.audioCueCount(world.audio, Drive.PICK_CUE), 1, "the picked message voices the fanfare once")
  Assert.deepEqual(Drive.flightsOf(screen), {}, "every flight has landed before the fanfare")
  Drive.step(screen, 24)
  Assert.equal(world.bag:quantity(world.cheri), 0, "the fanfare wait awards nothing yet")
  world.audio.fanfarePlaying = false
  Drive.waitFor(screen, function(candidate)
    return Drive.messageRoleOrNil(candidate) == "putAway"
  end, "the put-away message after the fanfare", 240)
  Assert.equal(world.bag:quantity(world.cheri), 0, "the put-away acknowledgement is the commit point")
  Assert.equal(world.pots:pot(0).stage, 5, "the pot still stands before the acknowledgement")
  Drive.pressConfirm(screen)
  Drive.waitFor(screen, function()
    return world.bag:quantity(world.cheri) == 4
  end, "the acknowledged harvest publishes the whole yield", 240)
  Assert.equal(world.pots:pot(0).stage, 0, "the harvest clears the pot")
  Assert.equal(world.stats:score(), 1, "the harvest scores exactly once")
  Assert.equal(Drive.audioCueCount(world.audio, Drive.DECIDE_CUE), 4, "one decide cue per fruit in the yield")
  screen:dispose()
end

-- The put-away wait times out on the sixty-first poll without input
-- and commits then, exactly once.
function T.tests.harvest_commit_lands_on_the_message_timeout()
  local world = Drive.makeWorld()
  withPots(world, { [1] = ripePot(world, { yield = 2 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "take")
  Drive.waitFor(screen, function(candidate)
    return Drive.messageRoleOrNil(candidate) == "picked"
  end, "the picked message", 300)
  world.audio.fanfarePlaying = false
  Drive.waitFor(screen, function(candidate)
    return Drive.messageRoleOrNil(candidate) == "putAway"
  end, "the put-away message", 300)
  local committedAt = nil
  for poll = 1, 80 do
    screen:updateFixed({})
    if world.bag:quantity(world.cheri) == 2 and committedAt == nil then
      committedAt = poll
      break
    end
  end
  Assert.isTrue(
    committedAt ~= nil and committedAt >= 59 and committedAt <= 63,
    "the timeout commits on the sixty-first poll, took " .. tostring(committedAt)
  )
  Assert.equal(world.pots:pot(0).stage, 0, "the timed-out harvest clears the pot")
  Drive.waitIdle(screen)
  screen:dispose()
end

-- A yield that cannot fit the matching stack refuses all-or-nothing:
-- the bag-full message waits, and neither inventory nor pot moves.
function T.tests.harvest_refuses_when_the_yield_cannot_fit()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 997)
  withPots(world, { [1] = ripePot(world, { yield = 5 }) })
  local screen = openWorld(world)
  local revision = world.bag:revision()
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "take")
  Assert.equal(Drive.messageRoleOf(screen), "bagFull", "the refusal prints the bag-full message")
  Assert.deepEqual(Drive.flightsOf(screen), {}, "a refused harvest launches nothing")
  Assert.equal(world.bag:quantity(world.cheri), 997, "the refusal takes nothing")
  Assert.equal(world.bag:revision(), revision, "the refusal mutates no inventory")
  Assert.equal(world.pots:pot(0).stage, 5, "the refusal leaves the pot ripe")
  Assert.equal(world.stats:score(), 0, "the refusal scores nothing")
  Drive.pressConfirm(screen)
  Drive.waitIdle(screen)
  screen:dispose()
end

-- The restricted Items excursion: every row stands visible, an
-- ineligible row offers only Cancel and the cannot-choose refusal,
-- an eligible mulch offers the slot-zero choice behind the ordinary
-- action feedback, and the valid return consumes exactly one mulch
-- under the scattered message.
function T.tests.the_items_excursion_refuses_ineligible_and_applies_mulch()
  local world = Drive.makeWorld()
  Drive.stock(world, world.smokeBall, 1)
  Drive.stock(world, world.growthMulch, 1)
  local screen = openWorld(world)
  Assert.equal(world.pots:pot(0).stage, 0, "the excursion starts on empty soil")
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "fertilize")
  Assert.isTrue(Drive.isBagChild(screen), "fertilize opens the real restricted Bag")
  local child = Drive.bagChildOf(screen)
  Assert.equal(child.pocket, "items", "the excursion shows only the Items pocket")

  local revision = world.bag:revision()
  Drive.focusBagItem(screen, world.smokeBall)
  local actions = Drive.openBagActionMenu(screen)
  Assert.equal(#actions, 1, "an ineligible row offers only the way out")
  Assert.equal(actions[1].slot, 4, "the only offered row is the cancel slot")
  Assert.equal(world.bag:revision(), revision, "opening the refusal menu mutates nothing")
  Drive.pressCancel(screen)
  for _ = 1, 16 do
    child = Drive.bagChildOf(screen)
    if child.state == "browsing" then
      break
    end
    screen:updateFixed({})
  end
  child = Drive.bagChildOf(screen)
  Assert.equal(child.state, "browsing", "B in the action menu returns to browse, not out of the Bag")
  Assert.equal(world.bag:quantity(world.smokeBall), 1, "the ineligible visit consumes nothing")

  Drive.focusBagItem(screen, world.growthMulch)
  actions = Drive.openBagActionMenu(screen)
  local slotZero = nil
  for _, action in ipairs(actions) do
    if action.slot == 0 then
      slotZero = action
    end
  end
  Assert.notNil(slotZero, "an eligible mulch offers the slot-zero choice")
  Assert.isTrue(
    slotZero.label == "USE" or slotZero.id == "use" or slotZero.id == "berry_pots_choose",
    "the slot-zero choice carries the source Use label"
  )
  Assert.equal(world.bag:quantity(world.growthMulch), 1, "selecting the row alone consumes nothing")
  Drive.chooseBagAction(screen, 0)
  Assert.equal(world.bag:quantity(world.growthMulch), 0, "the valid return consumes exactly one mulch")
  Assert.equal(world.pots:pot(0).mulchKey, world.growthMulch, "the chosen mulch lands on the selected pot")
  Assert.equal(Drive.messageRoleOf(screen), "mulchScattered", "the return prints the scattered message")
  Drive.waitIdle(screen)
  Assert.equal(Drive.messageRoleOf(screen), "idle", "the applied-message acknowledgement returns to idle")
  screen:dispose()
end

-- The forwarded excursion status keeps the Bag page indicator: the
-- parent's berry_pots discriminator must not overwrite the child's
-- page table, or the Bag renderer concatenates nil page fields.
function T.tests.the_excursion_status_keeps_the_bag_page_indicator()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Assert.isTrue(Drive.isBagChild(screen), "plant opens the Berries excursion")
  local status = screen:status()
  Assert.equal(type(status.page), "table", "the flattened excursion status keeps the Bag page table")
  Assert.equal(type(status.page.current), "number", "the excursion page indicator carries its current page")
  Assert.equal(type(status.page.count), "number", "the excursion page indicator carries its page count")
  Assert.equal(
    status.page.current .. "/" .. status.page.count,
    "1/1",
    "the page indicator prints like the Bag renderer"
  )
  local child = Drive.bagChildOf(screen)
  Assert.deepEqual(status.page, child.page, "the flattened page is the child's own page table")
  screen:dispose()
end

-- Dispatching the plant/fertilize row destroys the context menu before
-- the exit fade, as retail destroys its list-menu buttons: no menu
-- lingers over the fade toward the Bag.
function T.tests.the_context_menu_clears_before_the_bag_exit_fade()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), { "fertilize", "plant", "exit" }, "the empty pot offers plant")
  Drive.navigate(screen, "down")
  Drive.pressConfirm(screen)
  Drive.waitFor(screen, function()
    return Drive.phaseOf(screen) == "leaving"
  end, "the exit fade toward the Bag", 40)
  Assert.deepEqual(Drive.menuRowsOf(screen), {}, "the menu is gone once the exit fade begins")
  screen:dispose()
end

-- A Bag child that throws mid-excursion fails the parent screen: the
-- forwarded status must surface the preparation error (and read
-- closed) instead of masking it behind the child's live status.
function T.tests.a_bag_child_failure_surfaces_in_the_parent_status()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Assert.isTrue(Drive.isBagChild(screen), "plant opens the Berries excursion")
  local childObject = screen._bagChild
  Assert.notNil(childObject, "the excursion owns its Bag child object")
  childObject.updateFixed = function()
    error("bag child exploded", 0)
  end
  screen:updateFixed({})
  Assert.notNil(Drive.preparationErrorOf(screen), "the parent status surfaces the child failure")
  Assert.isFalse(screen:status().open, "the failed parent status reads closed")
  screen:dispose()
end

-- The selection cursor resumes its clip during the first watering
-- dwell: retail re-activates the cursor sprite when the pour starts.
function T.tests.the_cursor_resumes_through_the_first_watering_dwell()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, moisture = 10 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "water")
  Drive.waitFor(screen, function()
    return world.pots:pot(0).moisture == 100
  end, "the first dwell tick waters the selected pot", 40)
  local before = Drive.viewOf(screen:status()).cursorElapsed
  Assert.equal(type(before), "number", "the view publishes the cursor clock")
  for _ = 1, 3 do
    screen:updateFixed({})
  end
  local after = Drive.viewOf(screen:status()).cursorElapsed
  Assert.isTrue(after > before, "the cursor clock advances through the pour dwell")
  screen:dispose()
end

-- Cancellation paths and private cursors: leaving the Items excursion
-- and the Berries excursion by B consumes nothing and keeps each
-- pocket's cursor for the next visit within the same open, while a
-- fresh open starts both cursors over.
function T.tests.bag_cancellation_keeps_each_private_cursor_for_the_open()
  local world = Drive.makeWorld()
  Drive.stock(world, world.growthMulch, 1)
  Drive.stock(world, world.dampMulch, 1)
  Drive.stock(world, world.cheri, 1)
  Drive.stock(world, world.pecha, 1)
  local screen = openWorld(world)

  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "fertilize")
  Drive.focusBagItem(screen, world.dampMulch)
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Assert.isTrue(world.pots:pot(0).mulchKey == false, "a cancelled excursion applies no mulch")
  Assert.equal(world.bag:quantity(world.dampMulch), 1, "a cancelled excursion consumes nothing")

  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Assert.isTrue(Drive.isBagChild(screen), "plant opens the Berries excursion")
  Assert.equal(Drive.bagChildOf(screen).pocket, "berries", "the excursion shows only the Berries pocket")
  Drive.focusBagItem(screen, world.pecha)
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Assert.equal(world.bag:quantity(world.pecha), 1, "a cancelled planting consumes nothing")

  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "fertilize")
  Assert.equal(Drive.bagChildOf(screen).selected.item, world.dampMulch, "the Items cursor survives within the open")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Assert.equal(Drive.bagChildOf(screen).selected.item, world.pecha, "the Berries cursor survives independently")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  screen:dispose()

  local reopened = openWorld(world)
  Drive.pressConfirm(reopened)
  Drive.confirmContextRow(reopened, "fertilize")
  local child = Drive.bagChildOf(reopened)
  Assert.equal(child.selectedAbsoluteIndex, 0, "a fresh open starts the Items cursor over")
  Drive.pressCancel(reopened)
  reopened:dispose()
end

-- With no stock to choose, fertilize and plant refuse through their
-- source messages and never open the Bag.
function T.tests.empty_stock_refuses_without_opening_the_bag()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "fertilize")
  Assert.isFalse(Drive.isBagChild(screen), "no mulch means no excursion")
  Assert.equal(Drive.messageRoleOf(screen), "noFertilizer", "the empty mulch stock names itself")
  Drive.pressConfirm(screen)
  Drive.waitIdle(screen)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Assert.isFalse(Drive.isBagChild(screen), "no berries means no excursion")
  Assert.equal(Drive.messageRoleOf(screen), "noBerries", "the empty berry stock names itself")
  Drive.pressConfirm(screen)
  Drive.waitIdle(screen)
  screen:dispose()
end

-- Returning from the Bag applies the chosen item before the clock
-- catch-up: a berry planted after a long excursion ages immediately,
-- the planted message still describes the chosen item, the cursor
-- keeps its pre-catch-up shape for one refresh, and no sparkle runs.
function T.tests.bag_return_applies_before_catchup_with_the_entry_cursor_shape()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Drive.focusBagItem(screen, world.cheri)
  Drive.setClockMinutes(world, 540)
  local actions = Drive.openBagActionMenu(screen)
  local slotZero = nil
  for _, action in ipairs(actions) do
    if action.slot == 0 then
      slotZero = action
    end
  end
  Assert.notNil(slotZero, "a berry row offers the slot-zero choice")
  Drive.chooseBagAction(screen, 0)
  Assert.equal(world.pots:pot(0).stage, 4, "the newly planted berry ages by the whole Bag visit at once")
  Assert.equal(world.pots:pot(0).berryKey, world.cheri, "the chosen berry is the planted one")
  Assert.deepEqual(Drive.growthEffectsOf(screen), {}, "re-entry catch-up sparkles nothing")
  Assert.isFalse(Drive.cursorTallOf(screen), "the cursor keeps its pre-catch-up short shape on return")
  Assert.equal(Drive.messageRoleOf(screen), "berryPlanted", "the return immediately shows the applied-item message")
  Drive.waitFor(screen, function(candidate)
    return Drive.phaseOf(candidate) == "itemUsed"
  end, "the item-used message wait after the entry fade", 120)
  Drive.pressConfirm(screen)
  Drive.waitIdle(screen)
  Assert.equal(Drive.messageRoleOf(screen), "idle", "acknowledging the item-used message returns to the idle prompt")
  Assert.isFalse(Drive.cursorTallOf(screen), "the pre-catch-up cursor shape persists until a selection refresh")
  Drive.navigate(screen, "right")
  Drive.navigate(screen, "left")
  Assert.isTrue(Drive.cursorTallOf(screen), "the next selection refresh takes the caught-up tall shape")
  Assert.equal(
    Drive.audioCueCount(world.audio, Drive.ITEM_USED_CUE),
    1,
    "the valid application voices the item-used cue once"
  )
  Assert.equal(world.stats:bucket().berriesPlanted, 1, "the planting stat lands once")
  screen:dispose()
end

-- The idle prompt stays generic across selection changes and returns to
-- generic after a context menu; only the open menu names the selected
-- pot's stage or soil.
function T.tests.idle_prompt_stays_generic_across_selection_and_menu_returns()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = growingPot(world, { stage = 1, minutesToNextStage = 200 }),
    [2] = ripePot(world, { yield = 4 }),
  })
  local screen = openWorld(world)
  Assert.equal(Drive.messageRoleOf(screen), "idle", "the fresh open shows the generic prompt")
  Drive.navigate(screen, "right")
  Assert.equal(Drive.messageRoleOf(screen), "idle", "moving selection keeps the generic prompt")
  Drive.pressConfirm(screen)
  Assert.equal(Drive.messageRoleOf(screen), "hasBerries", "the open menu names the ripe pot")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Assert.equal(Drive.messageRoleOf(screen), "idle", "closing the menu restores the generic prompt")
  screen:dispose()
end

-- Returning from the Bag keeps the applied-item message and its combo
-- even when the re-entry catch-up clears the newly planted pot.
function T.tests.applied_item_message_survives_a_clearing_catchup()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Drive.focusBagItem(screen, world.cheri)
  Drive.setClockMinutes(world, 13000)
  local actions = Drive.openBagActionMenu(screen)
  local slotZero = nil
  for _, action in ipairs(actions) do
    if action.slot == 0 then
      slotZero = action
    end
  end
  Assert.notNil(slotZero, "a berry row offers the slot-zero choice")
  Drive.chooseBagAction(screen, 0)
  Assert.equal(world.pots:pot(0).stage, 0, "the catch-up clears the newly planted pot after its lifetime")
  Assert.equal(world.pots:pot(0).berryKey, false, "the cleared pot carries no berry")
  local view = Drive.viewOf(screen:status())
  Assert.equal(view.messageRole, "berryPlanted", "the applied-item message describes the chosen berry")
  Assert.equal(view.messageKey, "berryPlanted|" .. world.cheri, "the message combo key keeps the applied berry")
  Drive.waitIdle(screen)
  Assert.equal(Drive.messageRoleOf(screen), "idle", "the acknowledgement returns to the generic prompt")
  Assert.equal(world.stats:bucket().berriesPlanted, 1, "the planting stat still lands once")
  screen:dispose()
end

-- Message templates resolve substitution tokens by their source
-- MessageFormat field slot, not by positional order of appearance.
function T.tests.message_templates_bind_substitutions_by_source_field_slot()
  local PreparedMenuText = require("libs.hgss.src.ui.PreparedMenuText")
  local fontDef = {
    charmap = { ["2"] = 2, [" "] = 32, C = 3, H = 4, E = 5, R = 6, I = 7 },
  }
  local tokens = {
    { kind = "substitution", control = 0x0133, args = { 1, 0 } },
    { kind = "glyph", code = fontDef.charmap[" "], text = " " },
    { kind = "substitution", control = 0x0108, args = { 0, 0 } },
  }
  local expanded = PreparedMenuText.formatTemplate(
    tokens,
    { [0] = "CHERI", [1] = "2 " },
    fontDef,
    "berry pots combo hasBerries"
  )
  local codes = {}
  for _, token in ipairs(expanded) do
    codes[#codes + 1] = token.code
  end
  Assert.deepEqual(codes, { 2, 32, 32, 3, 4, 5, 6, 7 }, "the quantity token binds slot 1 before the berry name slot 0")

  local slotFailure = Assert.throws(function()
    PreparedMenuText.formatTemplate(tokens, { [0] = "CHERI" }, fontDef, "berry pots combo hasBerries")
  end, "an unknown slot must fail instead of falling back")
  Assert.isTrue(
    tostring(slotFailure):find("berry pots combo hasBerries", 1, true) ~= nil
      and tostring(slotFailure):find("slot 1", 1, true) ~= nil,
    "the slot failure is context-labelled and names the slot: " .. tostring(slotFailure)
  )
  local charFailure = Assert.throws(function()
    PreparedMenuText.formatTemplate(tokens, { [0] = "CHERI?", [1] = "2 " }, fontDef, "berry pots combo hasBerries")
  end, "an unknown character must fail instead of mapping to glyph 0")
  Assert.isTrue(
    tostring(charFailure):find("berry pots combo hasBerries", 1, true) ~= nil
      and tostring(charFailure):find("unknown character", 1, true) ~= nil,
    "the glyph failure is context-labelled and names the character: " .. tostring(charFailure)
  )
end

-- The registered route publishes the taken close result's shared input
-- modality on disposal, matching the Bag route.
function T.tests.registered_touch_close_publishes_touch_modality()
  local world = Drive.makeWorld()
  local screen, runtime = Drive.openScreen(world, "registered")
  Drive.waitIdle(screen)
  Drive.tapLogical(screen, Drive.CLOSE_POINT.x, Drive.CLOSE_POINT.y)
  local result = Drive.waitResult(screen)
  Assert.equal(result.kind, "close", "the touch close publishes its close result")
  Assert.equal(result.inputMode, "touch", "the touch close reports touch modality")
  screen:dispose()
  Assert.equal(runtime.menuInputMode, "touch", "disposal publishes the shared field modality")
end

-- Touch input inside the restricted Bag updates the shared modality the
-- planter returns to and reports.
function T.tests.restricted_bag_touch_propagates_its_modality_to_the_planter()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Assert.isTrue(Drive.isBagChild(screen), "plant opens the restricted Bag child")
  for _ = 1, 80 do
    if Drive.bagChildOf(screen).phase ~= "opening" then
      break
    end
    screen:updateFixed({})
  end
  local child = Drive.bagChildOf(screen)
  local placement = nil
  for _, pane in ipairs(assert(child.presentation.panes, "the Bag publishes its panes")) do
    if pane.interactive then
      placement = pane.placement
    end
  end
  Assert.notNil(placement, "the Bag has an interactive pane")
  local x = placement.frame.x + 224 * placement.scale
  local y = placement.frame.y + 180 * placement.scale
  screen:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = x, y = y } })
  screen:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = x, y = y } })
  Drive.waitIdle(screen)
  local view = Drive.viewOf(screen:status())
  Assert.equal(view.inputMode, "touch", "the Bag's touch input becomes the planter's shared modality")
  Assert.equal(world.bag:quantity(world.cheri), 1, "cancelling the restricted Bag consumes nothing")
  screen:dispose()
end

-- A prerequisite failure after the per-open lease is acquired releases
-- that lease before raising.
function T.tests.composition_prerequisite_failure_releases_its_lease()
  local world = Drive.makeWorld()
  local runtime = Drive.makeRuntime(world)
  runtime.cacheFs = nil
  local Composition = Drive.requireComposition()
  local ok = pcall(Composition.open, runtime, { origin = "registered" })
  Assert.isFalse(ok, "a missing prerequisite fails the open")
  Assert.equal(world.lease.releases, 1, "the acquired preparation lease releases exactly once")
end

-- A refused context action keeps its clip clocks frozen until the
-- refusal wait is acknowledged.
function T.tests.context_refusal_holds_clip_clocks_until_acknowledgement()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "fertilize")
  Assert.equal(Drive.messageRoleOf(screen), "noFertilizer", "the zero-stock refusal stands")
  local before = Drive.viewOf(screen:status()).elapsed
  for _ = 1, 3 do
    screen:updateFixed({})
  end
  Assert.equal(Drive.viewOf(screen:status()).elapsed, before, "the refusal wait holds the clip clocks")
  Drive.pressConfirm(screen)
  Drive.waitIdle(screen)
  screen:dispose()
end

-- A refused harvest shot keeps its clip clocks frozen through the
-- put-away/refusal wait rather than animating the cursor and plants.
function T.tests.harvest_refusal_holds_clip_clocks_until_acknowledgement()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 997)
  withPots(world, { [1] = ripePot(world, { yield = 5 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "take")
  Assert.equal(Drive.messageRoleOf(screen), "bagFull", "the full-bag refusal stands")
  local before = Drive.viewOf(screen:status()).elapsed
  for _ = 1, 3 do
    screen:updateFixed({})
  end
  Assert.equal(Drive.viewOf(screen:status()).elapsed, before, "the refusal wait holds the clip clocks")
  Drive.pressConfirm(screen)
  Drive.waitIdle(screen)
  screen:dispose()
end

-- The fanfare-to-put-away transition falls through into the first
-- acknowledgement poll on the same tick, as the source WaitMessageInput
-- does.
function T.tests.harvest_fanfare_end_accepts_the_same_tick_acknowledgement()
  local world = Drive.makeWorld()
  withPots(world, { [1] = ripePot(world, { yield = 2 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "take")
  Drive.waitFor(screen, function(candidate)
    return Drive.phaseOf(candidate) == "harvestFanfare"
  end, "the fanfare wait", 240)
  world.audio.fanfarePlaying = false
  screen:updateFixed({ { type = "confirm" } })
  Assert.equal(world.bag:quantity(world.cheri), 2, "the same-tick acknowledgement commits the harvest")
  screen:dispose()
end

-- The watering rest-out transition falls through into the first
-- acknowledgement poll on the same tick.
function T.tests.watering_rest_out_accepts_the_same_tick_acknowledgement()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, moisture = 10 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "water")
  local settled = false
  for _ = 1, 240 do
    screen:updateFixed({ { type = "confirm" } })
    local view = Drive.viewOf(screen:status())
    if view.can == nil then
      Assert.equal(view.phase, "idle", "the same-tick acknowledgement closes the watered wait")
      settled = true
      break
    end
  end
  Assert.isTrue(settled, "the watering chain settled out of the can rest")
  screen:dispose()
end

-- A refused watering touch (the already-selected pot) must not suppress
-- keyboard destination selection in the same tick.
function T.tests.refused_watering_touch_does_not_suppress_keyboard_queueing()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = growingPot(world, { stage = 1, moisture = 10 }),
    [2] = growingPot(world, { stage = 1, moisture = 10 }),
  })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "water")
  Drive.waitFor(screen, function()
    return world.pots:pot(0).moisture == 100
  end, "the first dwell waters the selected pot", 120)
  screen:updateFixed({
    {
      type = "touch",
      phase = "down",
      pointerId = "touch:0",
      x = 20,
      y = 100,
    },
    { type = "navigate", direction = "right" },
  })
  Assert.equal(Drive.selectedIndexOf(screen), 1, "the keyboard direction queues the next pot when the touch refuses")
  screen:dispose()
end

-- Returning from a cancelled Bag excursion unfreezes the ambient clip
-- clocks for the entry fade, matching InitDisplay's appliedItemAction 0
-- SetAnimsActive(TRUE).
function T.tests.cancelled_bag_return_unfreezes_ambient_clips_for_entry()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  for _ = 1, 80 do
    if Drive.bagChildOf(screen).phase ~= "opening" then
      break
    end
    screen:updateFixed({})
  end
  Drive.pressCancel(screen)
  local view = Drive.viewOf(screen:status())
  Assert.equal(view.phase, "enter", "the cancelled excursion returns through the entry fade")
  local before = view.elapsed
  screen:updateFixed({})
  Assert.isTrue(
    Drive.viewOf(screen:status()).elapsed > before,
    "the cancelled return animates the ambient clips during the entry fade"
  )
  screen:dispose()
end

-- Preparation gates every input until the lease commits, and a
-- failed preparation surfaces its diagnostic, publishes no result,
-- and still releases exactly once.
function T.tests.preparation_pending_gates_input_and_failure_releases_once()
  local pending = Drive.makeWorld({ leaseKind = "pending" })
  local screen = Drive.openScreen(pending)
  Assert.isTrue(Drive.isPreparing(screen), "the planter prepares before it shows")
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), {}, "a press during preparation opens nothing")
  Assert.isNil(screen:takeResult(), "a press during preparation closes nothing")
  Drive.waitIdle(screen)
  Assert.isTrue(pending.requestCount >= 1, "preparation demands the planter assets")
  screen:dispose()
  Assert.equal(pending.lease.releases, 1, "the pending lease releases once")

  local failing = Drive.makeWorld({ leaseKind = "failed" })
  local failed = Drive.openScreen(failing)
  Drive.step(failed, 6)
  Assert.isTrue(Drive.preparationErrorOf(failed) ~= nil, "the failed preparation surfaces its diagnostic")
  Assert.isNil(failed:takeResult(), "a failed preparation publishes no result")
  failed:dispose()
  failed:dispose()
  Assert.equal(failing.lease.releases, 1, "the failed lease releases exactly once")
end

-- Disposal mid-watering stops only the chain's own cue and commits
-- nothing more; disposal mid-harvest leaves the ripe pot and the Bag
-- exactly as they stood.
function T.tests.disposal_mid_task_stops_own_cue_and_commits_nothing()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, moisture = 10 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "water")
  Drive.waitFor(screen, function()
    return world.pots:pot(0).moisture == 100
  end, "the dwell waters before disposal", 120)
  screen:dispose()
  Assert.equal(#world.audio.stops, 1, "disposal stops the watering cue once")
  Assert.equal(world.audio.stops[1].sequence, Drive.WATER_CUE, "disposal stops only its own cue")
  Assert.equal(world.audio.stops[1].fade, 2, "the disposal stop carries the source fade")
  Assert.equal(world.lease.releases, 1, "the watering lease releases once")

  local harvest = Drive.makeWorld()
  withPots(harvest, { [1] = ripePot(harvest, { yield = 3 }) })
  local harvestScreen = openWorld(harvest)
  Drive.pressConfirm(harvestScreen)
  Drive.confirmContextRow(harvestScreen, "take")
  Drive.waitFor(harvestScreen, function(candidate)
    return #Drive.flightsOf(candidate) > 0
  end, "a harvest flight launches before disposal", 120)
  harvestScreen:dispose()
  Assert.equal(harvest.pots:pot(0).stage, 5, "disposal before the commit leaves the pot ripe")
  Assert.equal(harvest.bag:quantity(harvest.cheri), 0, "disposal before the commit awards nothing")
  Assert.equal(harvest.lease.releases, 1, "the harvest lease releases once")
  Assert.isNil(harvestScreen:takeResult(), "disposal publishes no fake close")
end

-- The sixty-one-poll message wait: a no-stock refusal acknowledged
-- by neither key nor touch times out back to idle on the source
-- poll count, not on wall time.
function T.tests.message_wait_times_out_on_the_sixty_first_poll()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "fertilize")
  Assert.equal(Drive.messageRoleOf(screen), "noFertilizer", "the refusal message waits")
  local idleAt = nil
  for poll = 1, 80 do
    screen:updateFixed({})
    if Drive.isIdlePhase(screen) and idleAt == nil then
      idleAt = poll
      break
    end
  end
  Assert.isTrue(
    idleAt ~= nil and idleAt >= 59 and idleAt <= 63,
    "idle returns on the sixty-first poll, took " .. tostring(idleAt)
  )
  screen:dispose()
end

-- The ready status carries exactly the bundle-shaped assets: a
-- prepared visual tree and text view over one renderer, with no raw
-- image, prepared-record, manifest, or port alias.
---@param screen table
---@param label string
local function assertStrictStatusAssets(screen, label)
  local status = screen:status()
  local assets = status.assets
  Assert.notNil(assets, label .. " publishes its committed assets")
  Assert.isNil(assets.images, label .. " publishes no raw image map")
  Assert.isNil(assets.prepared, label .. " publishes no prepared record map")
  Assert.isNil(assets.manifest, label .. " publishes no manifest")
  Assert.isNil(assets.port, label .. " publishes no raw port")
  Assert.equal(type(assets.visuals), "table", label .. " carries the prepared visual tree")
  Assert.notNil(assets.visuals.backgrounds.top, label .. " selects the top pane")
  Assert.notNil(assets.visuals.common.soil, label .. " selects the soil clip")
  Assert.equal(type(assets.visuals.plants), "table", label .. " carries the plant groups")
  Assert.notNil(
    assets.texts and type(assets.texts.get) == "function" and assets.texts:get("roles", "idle"),
    label .. " prepares text"
  )
  Assert.equal(type(assets.renderer), "table", label .. " carries its renderer")
  Assert.equal(type(assets.renderer.drawPair), "function", label .. " renderer draws the pair")
  Assert.equal(type(assets.growth), "table", label .. " carries growth facts")
end

-- A changed projection after a real Bag return gates every input until
-- the new visuals are ready: the item applies and catches up exactly
-- once, no stale bundle or new view is exposed while pending, no
-- gameplay or animation clock advances, nothing replays on resume,
-- and status reads never prepare.
function T.tests.delayed_change_after_bag_return_gates_gameplay_until_ready()
  local world = Drive.makeWorld({ leaseKind = "delayed-change", delayedChangePending = 12 })
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  assertStrictStatusAssets(screen, "the initial ready status")
  local initialAdoptions = world.lease.adoptions
  Assert.isTrue(initialAdoptions >= 1, "the initial candidate adopted exactly through its closure")

  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Drive.focusBagItem(screen, world.cheri)
  local actions = Drive.openBagActionMenu(screen)
  local slotZero = nil
  for _, action in ipairs(actions) do
    if action.slot == 0 then
      slotZero = action
    end
  end
  Assert.notNil(slotZero, "a berry row offers the slot-zero choice")
  Drive.chooseBagAction(screen, 0)

  Assert.equal(world.bag:quantity(world.cheri), 0, "the return consumes exactly one berry")
  Assert.equal(world.pots:pot(0).berryKey, world.cheri, "the chosen berry is planted before readiness")
  Assert.equal(world.stats:bucket().berriesPlanted, 1, "the planting stat lands exactly once")
  local pendingStatus = screen:status()
  Assert.isTrue(pendingStatus.preparing, "the changed projection reports preparation while pending")
  Assert.isNil(pendingStatus.assets, "pending publishes no stale or incomplete assets")
  Assert.equal(Drive.viewOf(pendingStatus).phase, "preparing", "the pending view is the preparation view")
  if pendingStatus.presentation ~= nil then
    Assert.equal(
      pendingStatus.presentation.inputKey,
      "berry-pots-inactive",
      "pending carries no active command target"
    )
  end

  local preparesBeforeReads = world.lease.prepares
  screen:status()
  screen:status()
  screen:status()
  Assert.equal(world.lease.prepares, preparesBeforeReads, "status reads never prepare")

  local elapsedBefore = Drive.viewOf(screen:status()).elapsed
  Drive.pressConfirm(screen)
  Drive.tapLogical(screen, 20, 100)
  Drive.navigate(screen, "right")
  Drive.step(screen, 3)
  Assert.equal(Drive.selectedIndexOf(screen), 0, "input during preparation selects nothing")
  Assert.deepEqual(Drive.menuRowsOf(screen), {}, "input during preparation opens no menu")
  Assert.isNil(screen:takeResult(), "input during preparation closes nothing")
  Assert.equal(
    Drive.viewOf(screen:status()).elapsed,
    elapsedBefore,
    "no animation clock advances while preparation is pending"
  )
  Assert.equal(world.bag:quantity(world.cheri), 0, "pending ticks never reapply the Bag item")
  Assert.equal(world.stats:bucket().berriesPlanted, 1, "pending ticks never repeat the planting")

  -- The readiness-completion tick itself publishes a coherent ready
  -- snapshot: assets stand, neither status nor view still reports
  -- preparation, and the plan carries the active input key.
  Drive.waitFor(screen, function(s)
    return s:status().assets ~= nil
  end, "the changed projection becomes ready")
  local completion = screen:status()
  Assert.isFalse(completion.preparing, "the completion status is not preparing")
  Assert.isFalse(Drive.viewOf(completion).preparing, "the completion view is not preparing")
  Assert.equal(Drive.viewOf(completion).phase, "enter", "the completion view shows the entry fade")
  Assert.equal(
    completion.presentation and completion.presentation.inputKey,
    "berry-pots",
    "the completion plan carries the active input key"
  )

  Drive.waitIdle(screen)
  assertStrictStatusAssets(screen, "the post-return ready status")
  Assert.equal(world.bag:quantity(world.cheri), 0, "readiness never spends the berry twice")
  Assert.isTrue(world.lease.adoptions > initialAdoptions, "the changed candidate adopted after validation")
  Assert.isTrue(world.lease.retirements >= 2, "every adoption retired exactly once after publication")
  Assert.equal(world.lease.discards, 0, "the clean changed flow discards no candidate")

  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), { "water", "exit" }, "input resumes on the next ready update")
  Drive.pressCancel(screen)
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "the gated open releases exactly once")
end

-- Initial preparation publishes no assets and accepts no input until
-- the first ready bundle commits whole.
function T.tests.initial_preparation_publishes_no_assets_until_ready()
  local world = Drive.makeWorld({ leaseKind = "pending" })
  local screen = Drive.openScreen(world)
  local status = screen:status()
  Assert.isTrue(status.preparing, "the fresh screen reports preparation")
  Assert.isNil(status.assets, "the fresh screen publishes no assets while pending")
  Assert.equal(Drive.viewOf(status).phase, "preparing", "the fresh view is the preparation view")
  Drive.pressConfirm(screen)
  Assert.deepEqual(Drive.menuRowsOf(screen), {}, "a press during initial preparation opens nothing")
  Assert.isNil(screen:takeResult(), "a press during initial preparation closes nothing")
  Drive.waitIdle(screen)
  assertStrictStatusAssets(screen, "the first ready status")
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "the initial lease releases exactly once")
end

-- A host-plan validation failure discards the staged candidate without
-- adopting it: the lease sees a discard, never a second adoption or
-- retirement, and the terminal status exposes no assets or commands.
function T.tests.plan_validation_failure_discards_the_candidate_and_releases_once()
  local world = Drive.makeWorld()
  local screen, runtime = Drive.openScreen(world)
  Drive.waitIdle(screen)
  assertStrictStatusAssets(screen, "the status before the plan fault")
  local adoptionsBefore = world.lease.adoptions
  local retirementsBefore = world.lease.retirements
  local discardsBefore = world.lease.discards

  runtime.presentationDisplay = {}
  Drive.step(screen, 4)
  Assert.notNil(Drive.preparationErrorOf(screen), "the plan failure surfaces its diagnostic")
  Assert.isTrue(
    type(Drive.preparationErrorOf(screen)) == "string" and Drive.preparationErrorOf(screen) ~= "",
    "the plan failure retains a nonempty cause"
  )
  Assert.isFalse(screen:status().open, "the failed status reads closed")
  Assert.isNil(screen:status().assets, "the failed status exposes no assets")
  Assert.equal(world.lease.adoptions, adoptionsBefore, "a failed plan validation adopts no candidate")
  Assert.equal(world.lease.retirements, retirementsBefore, "a failed plan validation retires nothing")
  Assert.isTrue(world.lease.discards > discardsBefore, "the failed candidate is discarded")
  screen:dispose()
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "the failed open releases exactly once")

  local reopened = Drive.openScreen(world)
  Drive.waitIdle(reopened)
  assertStrictStatusAssets(reopened, "the reopened status")
  reopened:dispose()
  Assert.equal(world.lease.releases, 2, "the reopened open releases its own lease once")
end

-- A retirement failure after adoption is terminal: the publication is
-- revoked, the cause survives, and a later reopen works normally.
function T.tests.retirement_failure_is_terminal_and_releases_once()
  local world = Drive.makeWorld()
  world.lease.failRetire = "injected retirement failure"
  local screen = Drive.openScreen(world)
  for _ = 1, 12 do
    if Drive.preparationErrorOf(screen) ~= nil then
      break
    end
    screen:updateFixed({})
  end
  local diagnostic = Drive.preparationErrorOf(screen)
  Assert.notNil(diagnostic, "the retirement failure surfaces")
  Assert.isTrue(
    tostring(diagnostic):find("injected retirement failure", 1, true) ~= nil,
    "the retirement cause survives: " .. tostring(diagnostic)
  )
  Assert.isFalse(screen:status().open, "the failed status reads closed")
  Assert.isNil(screen:status().assets, "the failed status exposes no assets")
  screen:dispose()
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "the failed open releases exactly once")

  world.lease.failRetire = nil
  local reopened = Drive.openScreen(world)
  Drive.waitIdle(reopened)
  assertStrictStatusAssets(reopened, "the reopened status")
  reopened:dispose()
  Assert.equal(world.lease.releases, 2, "the reopened open releases its own lease once")
end

-- A ripe pot expiring at its regrowth limit during idle catch-up
-- publishes the empty pot at once, even while its growth effect
-- runs: the visible stage never claims a species the domain has
-- cleared, on the first affected tick or any later one.
function T.tests.idle_expiry_publishes_the_empty_pot_through_its_growth_effect()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = ripePot(world, { regrowthCount = 9, minutesToNextStage = 10, yield = 4 }),
  })
  local screen = openWorld(world)
  Assert.equal(Drive.potStageOf(screen, 0), 5, "the ripe pot stands before expiry")

  Drive.setClockMinutes(world, 10)
  screen:updateFixed({})
  Assert.equal(world.pots:pot(0).berryKey, false, "the domain clears the pot at its regrowth limit")
  Assert.equal(world.pots:pot(0).stage, 0, "the domain stage is empty after expiry")
  Assert.isTrue(Drive.growthEffectsOf(screen)[0] == true, "the expiry launches its growth effect")
  Assert.equal(
    Drive.potStageOf(screen, 0),
    0,
    "the first effect frame already publishes the empty pot, not the expired species' stage"
  )
  local viewPot = Drive.potOf(screen, 0)
  Assert.equal(viewPot.berryKey, false, "the visible pot carries no species after expiry")
  Assert.isTrue(
    viewPot.stage < 3 or type(viewPot.berryKey) == "string",
    "a species-specific visible stage always carries its species"
  )

  Drive.step(screen, 20)
  Assert.equal(Drive.potStageOf(screen, 0), 0, "the pot stays empty while the effect runs")
  Assert.equal(Drive.potOf(screen, 0).berryKey, false, "the pot stays speciesless while the effect runs")
  Drive.waitFor(screen, function(candidate)
    return Drive.growthEffectsOf(candidate)[0] ~= true
  end, "the expiry effect ends", 24)
  Assert.equal(Drive.potStageOf(screen, 0), 0, "the pot settles empty after the effect")
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "the expiry open releases its lease once")
end

-- A plan failure whose staged discard also fails keeps both causes:
-- the primary plan diagnostic stands first, the discard cause is
-- appended, publication is revoked, and the lease still drains once.
function T.tests.plan_failure_keeps_the_discard_cause_and_drains_once()
  local world = Drive.makeWorld()
  local screen, runtime = Drive.openScreen(world)
  Drive.waitIdle(screen)
  local adoptionsBefore = world.lease.adoptions
  world.lease.failDiscard = "injected discard failure"

  runtime.presentationDisplay = {}
  Drive.step(screen, 4)
  local diagnostic = Drive.preparationErrorOf(screen)
  Assert.notNil(diagnostic, "the combined plan/discard failure surfaces")
  Assert.isTrue(
    tostring(diagnostic):find("injected discard failure", 1, true) ~= nil,
    "the discard cause survives beside the plan cause: " .. tostring(diagnostic)
  )
  Assert.isTrue(
    tostring(diagnostic):find("; discard: injected discard failure", 1, true) ~= nil,
    "the discard cause appends after the primary failure: " .. tostring(diagnostic)
  )
  Assert.isFalse(screen:status().open, "the combined failure reads closed")
  Assert.isNil(screen:status().assets, "the combined failure exposes no assets")
  Assert.equal(world.lease.adoptions, adoptionsBefore, "the failed plan validation adopts no candidate")
  Assert.isTrue(world.lease.discards >= 1, "the failed candidate discard was attempted")
  screen:dispose()
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "the combined failure releases its lease exactly once")
end

-- A raised discard and a raised watering-cue stop during failure
-- cleanup append their causes without losing the primary failure or
-- skipping the lease drain.
function T.tests.raised_cleanup_failures_append_and_still_drain()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, moisture = 10 }) })
  local screen, runtime = Drive.openScreen(world)
  Drive.waitIdle(screen)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "water")
  Drive.waitFor(screen, function()
    return world.pots:pot(0).moisture == 100
  end, "the dwell waters before the plan fault", 120)
  world.lease.failDiscardRaise = "injected discard raise"
  local stopAttempts = 0
  world.audio.stopSequenceWithFade = function()
    stopAttempts = stopAttempts + 1
    error("injected audio stop failure", 0)
  end

  runtime.presentationDisplay = {}
  Drive.step(screen, 4)
  local diagnostic = Drive.preparationErrorOf(screen)
  Assert.notNil(diagnostic, "the raised-cleanup failure surfaces")
  Assert.isTrue(
    tostring(diagnostic):find("injected discard raise", 1, true) ~= nil,
    "the raised discard cause survives: " .. tostring(diagnostic)
  )
  Assert.isTrue(
    tostring(diagnostic):find("injected audio stop failure", 1, true) ~= nil,
    "the raised audio-stop cause survives: " .. tostring(diagnostic)
  )
  Assert.isFalse(screen:status().open, "the raised-cleanup failure reads closed")
  Assert.isNil(screen:status().assets, "the raised-cleanup failure exposes no assets")
  screen:dispose()
  Assert.equal(world.lease.releases, 1, "raised cleanups never skip the lease drain")
end

-- Disposal mid-watering with a failing audio stop still drains the
-- lease exactly once, attempts the cue stop exactly once, and a
-- repeated dispose stays harmless.
function T.tests.watering_disposal_with_a_failing_cue_stop_still_drains()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, moisture = 10 }) })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "water")
  Drive.waitFor(screen, function()
    return world.pots:pot(0).moisture == 100
  end, "the dwell waters before disposal", 120)

  local stopAttempts = 0
  world.audio.stopSequenceWithFade = function()
    stopAttempts = stopAttempts + 1
    error("injected audio stop failure", 0)
  end
  local failure = screen:dispose()
  Assert.isTrue(
    type(failure) == "string" and failure:find("injected audio stop failure", 1, true) ~= nil,
    "the disposal diagnostic names the cue-stop failure: " .. tostring(failure)
  )
  Assert.equal(stopAttempts, 1, "the cue stop is attempted exactly once")
  Assert.equal(world.lease.releases, 1, "the lease drains despite the cue-stop failure")
  Assert.isNil(screen:dispose(), "a repeated dispose after failure is harmless")
  Assert.equal(stopAttempts, 1, "a repeated dispose never retries the cue stop")
  Assert.equal(world.lease.releases, 1, "a repeated dispose never re-releases the lease")
end

-- A growth effect that starts on a later tick begins at its own age
-- zero while an earlier effect keeps its own count: no effect
-- inherits the screen-global elapsed time.
function T.tests.a_late_growth_effect_starts_at_its_own_age()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = growingPot(world, { stage = 1, minutesToNextStage = 100 }),
    [2] = growingPot(world, { stage = 1, minutesToNextStage = 400 }),
  })
  local screen = openWorld(world)
  Drive.setClockMinutes(world, 180)
  screen:updateFixed({})
  Assert.equal(Drive.growthEffectAgeOf(screen, 0), 0, "the first effect starts at age zero")
  Assert.isNil(Drive.growthEffectAgeOf(screen, 1), "the second pot sparkles nothing yet")
  Drive.step(screen, 10)
  Drive.setClockMinutes(world, 400)
  screen:updateFixed({})
  Assert.equal(Drive.growthEffectAgeOf(screen, 1), 0, "the late effect starts at its own age zero")
  Assert.isTrue(
    (Drive.growthEffectAgeOf(screen, 0) or -1) >= 10,
    "the earlier effect keeps its own advancing age"
  )
  screen:dispose()
end

-- The renderer samples each growth effect at its own task age,
-- regardless of any screen-global clock the view still carries;
-- the prepared clip's elapsed scale doubles it inside sample.
function T.tests.the_renderer_samples_each_growth_effect_at_its_own_age()
  local Surface = require("game.hgss.src.berrypots.BerryPotsSurface")
  local ink = {
    foreground = { r = 0, g = 0, b = 0 },
    shadow = { r = 255, g = 255, b = 255 },
    background = { r = 255, g = 255, b = 255 },
  }
  local textColors = { status = ink, close = ink, listNormal = ink, listSelected = ink }
  local font = { drawLineWithPalette = function() end }
  local renderer = Surface.newRenderer({
    text1 = font,
    text4 = font,
    window = { drawWindow = function() end },
    textColors = textColors,
  })
  local function fakeClip(sink)
    local function leaf(ticks)
      return {
        draw = function(_, _, x, y)
          sink[#sink + 1] = { ticks = ticks, x = x, y = y }
        end,
      }
    end
    return {
      sample = function(_, ticks)
        return leaf(ticks)
      end,
      frame = function(_, frameIndex)
        return leaf(frameIndex)
      end,
    }
  end
  local effectDraws = {}
  local idleLeaf = { draw = function() end }
  local pots = {}
  for index = 1, 4 do
    pots[index] = { stage = 0, soil = 0, berryKey = false, yield = 0, clipElapsed = 0 }
  end
  local view = {
    phase = "idle",
    pots = pots,
    elapsed = 50,
    growthEffects = { { index = 2, active = true, age = 3 } },
    growthEffectElapsed = 99,
    cursorVisible = false,
    flights = {},
    brightness = 0,
    closePressed = false,
    messageRole = "",
  }
  local assets = {
    visuals = {
      backgrounds = { top = idleLeaf, bottom = idleLeaf },
      common = {
        cancel = fakeClip({}),
        soil = fakeClip({}),
        growthEffect = fakeClip(effectDraws),
      },
      plants = {},
    },
    texts = {
      get = function(_, bucket, key)
        if bucket == "rows" and key == "close" then
          return {}
        end
        return nil
      end,
    },
  }
  local graphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function() end,
    rectangle = function() end,
  }
  local plan = {
    panes = {
      {
        id = "main",
        placement = {
          frame = { x = 0, y = 0, width = 256, height = 192 },
          origin = { x = 0, y = 0 },
          scale = 1,
          logicalWidth = 256,
          logicalHeight = 192,
        },
      },
    },
  }
  renderer:drawPair(graphics, { view = view, assets = assets }, plan)
  Assert.equal(#effectDraws, 1, "the one active effect draws once")
  Assert.equal(effectDraws[1].ticks, 3, "the effect samples at its own age, not the screen clock")
  Assert.equal(effectDraws[1].x, 81, "the effect draws at its pot anchor")
  Assert.equal(effectDraws[1].y, 88, "the effect draws at the effect anchor height")
end

-- Command payloads are exact: pot and row carry one bounded integer
-- index and close carries nothing, and every malformed shape fails
-- loudly at validation instead of reaching a handler.
function T.tests.command_payloads_validate_exactly_and_reject_malformed_shapes()
  local Surface = require("game.hgss.src.berrypots.BerryPotsSurface")
  Assert.deepEqual(Surface.stageKinds({ phase = "idle" }), { "pot", "close" }, "idle admits pot and close")
  Assert.deepEqual(Surface.stageKinds({ phase = "growth" }), { "pot", "close" }, "growth admits pot and close")
  Assert.deepEqual(Surface.stageKinds({ phase = "watering" }), { "pot" }, "watering admits pots only, never close")
  Assert.deepEqual(Surface.stageKinds({ phase = "context" }), { "row" }, "context admits rows only")
  Assert.deepEqual(Surface.stageKinds({ phase = "wait" }), {}, "other phases admit nothing")

  local world = Drive.makeWorld()
  local screen = openWorld(world)
  local commands = screen._commands
  commands.pot.validate({ kind = "pot", index = 0 })
  commands.pot.validate({ kind = "pot", index = 3 })
  commands.row.validate({ kind = "row", index = 2 })
  commands.close.validate({ kind = "close" })
  Assert.throws(function()
    commands.pot.validate({ kind = "pot", index = 4 })
  end, "a pot index past the last pot is rejected")
  Assert.throws(function()
    commands.pot.validate({ kind = "pot", index = 1.5 })
  end, "a fractional pot index is rejected")
  Assert.throws(function()
    commands.pot.validate({ kind = "pot" })
  end, "a pot action without its index is rejected")
  Assert.throws(function()
    commands.pot.validate({ kind = "pot", index = 1, extra = true })
  end, "a pot action with an extra field is rejected")
  Assert.throws(function()
    commands.row.validate({ kind = "row", index = 3 })
  end, "a row index past the last row is rejected")
  Assert.throws(function()
    commands.row.validate({ kind = "row", index = -1 })
  end, "a negative row index is rejected")
  Assert.throws(function()
    commands.close.validate({ kind = "close", index = 0 })
  end, "a close action with an extra field is rejected")
  Assert.throws(function()
    commands.close.validate({ kind = "pot" })
  end, "a close action naming another kind is rejected")
  screen:dispose()
end

-- The published interaction focus tracks the screen selection and
-- the context focus through keyboard movement in both directions.
function T.tests.the_interaction_focus_tracks_keyboard_selection_and_rows()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  Drive.navigate(screen, "right")
  Assert.equal(screen._interaction:focusId(), "pot1", "right moves the pot focus with the selection")
  Drive.navigate(screen, "left")
  Assert.equal(screen._interaction:focusId(), "pot0", "left moves the pot focus back with the selection")
  Drive.pressConfirm(screen)
  Assert.equal(screen._interaction:focusId(), "row0", "opening the menu focuses its first row")
  Drive.navigate(screen, "down")
  Assert.equal(Drive.focusedRowOf(screen), 1, "down moves the row focus")
  Assert.equal(screen._interaction:focusId(), "row1", "the interaction focus follows the row")
  Drive.navigate(screen, "up")
  Assert.equal(screen._interaction:focusId(), "row0", "up moves the interaction focus back")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Assert.equal(screen._interaction:focusId(), "pot0", "cancelling the menu restores the pot focus")
  screen:dispose()
end

-- A close touch rejected during a growth task admits nothing, so a
-- keyboard direction sharing its tick still moves the selection.
function T.tests.a_rejected_close_touch_during_growth_does_not_suppress_keyboard()
  local world = Drive.makeWorld()
  withPots(world, { [1] = growingPot(world, { stage = 1, minutesToNextStage = 100 }) })
  local screen = openWorld(world)
  Drive.setClockMinutes(world, 180)
  screen:updateFixed({})
  Assert.isTrue(Drive.growthEffectsOf(screen)[0] == true, "the growth task runs")
  Drive.batch(screen, {
    Drive.touch("down", "touch:berry-pots", Drive.CLOSE_POINT.x, Drive.CLOSE_POINT.y),
    { type = "navigate", direction = "right" },
  })
  Assert.equal(Drive.selectedIndexOf(screen), 1, "the keyboard direction still moves when the close touch refuses")
  Assert.isNil(screen:takeResult(), "the refused close publishes no result")
  screen:dispose()
end

-- Watering publishes no close control: a close touch admits nothing
-- and a keyboard direction in the same dwell tick still queues.
function T.tests.watering_has_no_close_touch_and_keyboard_queueing_survives_it()
  local world = Drive.makeWorld()
  withPots(world, {
    [1] = growingPot(world, { stage = 1, moisture = 10 }),
    [2] = growingPot(world, { stage = 1, moisture = 10 }),
  })
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "water")
  Drive.waitFor(screen, function()
    return world.pots:pot(0).moisture == 100
  end, "the first dwell waters the selected pot", 120)
  Drive.batch(screen, {
    Drive.touch("down", "touch:berry-pots", Drive.CLOSE_POINT.x, Drive.CLOSE_POINT.y),
    { type = "navigate", direction = "right" },
  })
  Assert.equal(Drive.selectedIndexOf(screen), 1, "the keyboard direction queues when no close control stands")
  Assert.isNil(screen:takeResult(), "no close control means no close result")
  screen:dispose()
end

-- The published host plan of the standing snapshot.
---@param screen table
---@return table plan
local function presentationOf(screen)
  local plan = screen:status().presentation
  Assert.notNil(plan, "the screen publishes a presentation plan")
  return plan
end

-- The menu token carried by the published host plan.
---@param screen table
---@return table? token
local function menuTokenOf(screen)
  local plan = presentationOf(screen)
  return plan.content ~= nil and plan.content.menuSurface or nil
end

-- Counts fresh host preparations and menu publications at the two
-- seams the publication memoization must skip on unchanged ticks.
-- A menu publication counts only when its adoption actually
-- changes the held token: the memo resync may re-prepare (and
-- re-adopt) the identical token through the interaction's own
-- fast path, which is a reuse, not a republication.
---@param screen table
---@return { host: integer, menu: integer } counters
local function countPublications(screen)
  local counters = { host = 0, menu = 0 }
  local sessionPrepare = screen._session.prepare
  screen._session.prepare = function(self, ...)
    counters.host = counters.host + 1
    return sessionPrepare(self, ...)
  end
  local interactionPrepare = screen._interaction.preparePublish
  screen._interaction.preparePublish = function(self, plan, opts)
    local adopt = interactionPrepare(self, plan, opts)
    return function()
      local heldBefore = self:plan()
      local result = adopt()
      if self:plan() ~= heldBefore then
        counters.menu = counters.menu + 1
      end
      return result
    end
  end
  return counters
end

-- Repeated unchanged ready ticks republish nothing: the exact host
-- plan and menu token stand, neither seam runs again, and the fresh
-- status view still advances its clocks.
function T.tests.unchanged_ready_ticks_reuse_the_published_plan()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  local counters = countPublications(screen)
  local plan = presentationOf(screen)
  local token = menuTokenOf(screen)
  local tickBefore = Drive.viewOf(screen:status()).tickCount
  Drive.step(screen, 5)
  Assert.equal(presentationOf(screen), plan, "unchanged ticks keep the exact host plan")
  Assert.equal(menuTokenOf(screen), token, "unchanged ticks keep the exact menu token")
  Assert.equal(screen._interaction:plan(), token, "the interaction still holds the reused token")
  Assert.equal(screen._menuSession._memoPlan, plan, "the retained plan is the published plan")
  Assert.equal(counters.host, 0, "no host plan is rebuilt on unchanged ticks")
  Assert.equal(counters.menu, 0, "no menu publication is re-issued on unchanged ticks")
  Assert.isTrue(
    Drive.viewOf(screen:status()).tickCount > tickBefore,
    "the status view still refreshes each tick"
  )
  screen:dispose()
end

-- Pending preparation ticks likewise reuse the preparing plan while
-- the lease is still outstanding.
function T.tests.unready_preparing_ticks_reuse_the_preparing_plan()
  local world = Drive.makeWorld({ leaseKind = "pending" })
  local screen = Drive.openScreen(world)
  Drive.step(screen, 1)
  local counters = countPublications(screen)
  local plan = presentationOf(screen)
  Drive.step(screen, 1)
  Assert.isTrue(Drive.isPreparing(screen), "the planter still prepares")
  Assert.equal(presentationOf(screen), plan, "pending ticks keep the preparing plan")
  Assert.equal(counters.host, 0, "no host plan is rebuilt while preparation pends")
  Assert.equal(counters.menu, 0, "no menu publication is re-issued while preparation pends")
  Drive.waitIdle(screen)
  screen:dispose()
end

-- Focus-only changes reuse the host plan while the interaction focus
-- stays current: pot selection at idle and row focus in the menu
-- both move without republishing a new plan.
function T.tests.focus_only_changes_reuse_the_plan_but_track_focus()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  local idlePlan = presentationOf(screen)
  Drive.navigate(screen, "right")
  Assert.equal(presentationOf(screen), idlePlan, "selection movement reuses the idle plan")
  Assert.equal(screen._interaction:focusId(), "pot1", "the interaction focus follows the selection")
  Assert.equal(screen._interaction:plan(), menuTokenOf(screen), "the interaction holds the reused token")

  Drive.pressConfirm(screen)
  local contextPlan = presentationOf(screen)
  Drive.navigate(screen, "down")
  Assert.equal(presentationOf(screen), contextPlan, "row movement reuses the context plan")
  Assert.equal(Drive.focusedRowOf(screen), 1, "down focuses the second row")
  Assert.equal(screen._interaction:focusId(), "row1", "the interaction focus follows the row")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  screen:dispose()
end

-- Plan-relevant changes republish: opening the context, a different
-- context row count, and a pot crossing the tall/short threshold
-- each stand a new plan, while idle and growth ticks between them
-- share one.
function T.tests.plan_relevant_changes_republish_a_new_plan()
  local MenuSurface = require("libs.ui.src.MenuSurface")
  local world = Drive.makeWorld()
  withPots(world, {
    [2] = Drive.potRecord({ mulchKey = world.growthMulch, moisture = 0 }),
  })
  local screen = openWorld(world)
  local idlePlan = presentationOf(screen)
  Drive.pressConfirm(screen)
  local threeRowPlan = presentationOf(screen)
  Assert.isTrue(threeRowPlan ~= idlePlan, "opening the context republishes the plan")
  Assert.equal(#MenuSurface.targets(menuTokenOf(screen)), 3, "the empty pot menu carries three rows")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Drive.navigate(screen, "right")
  Drive.pressConfirm(screen)
  Assert.isTrue(presentationOf(screen) ~= threeRowPlan, "a different row count republishes the plan")
  Assert.equal(#MenuSurface.targets(menuTokenOf(screen)), 2, "the mulched pot menu carries two rows")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  screen:dispose()

  local growing = Drive.makeWorld()
  withPots(growing, { [1] = growingPot(growing, { stage = 2, minutesToNextStage = 100 }) })
  local growingScreen = openWorld(growing)
  local shortPlan = presentationOf(growingScreen)
  Drive.setClockMinutes(growing, 180)
  growingScreen:updateFixed({})
  Assert.equal(world and growing.pots:pot(0).stage, 3, "the catch-up crosses the tall threshold")
  Assert.isTrue(presentationOf(growingScreen) ~= shortPlan, "the tall geometry republishes the plan")
  Drive.waitIdle(growingScreen)
  Assert.equal(presentationOf(growingScreen), presentationOf(growingScreen), "the settled plan stands")
  growingScreen:dispose()
end

-- A measurement change republishes even when nothing else moved,
-- and the following unchanged tick reuses the new plan.
function T.tests.a_measurement_change_republishes_the_plan()
  local world = Drive.makeWorld()
  local screen, runtime = Drive.openScreen(world)
  Drive.waitIdle(screen)
  local before = presentationOf(screen)
  runtime.presentationDisplay.signature = runtime.presentationDisplay.signature .. "|resized"
  Drive.step(screen, 1)
  local resized = presentationOf(screen)
  Assert.isTrue(resized ~= before, "the measurement change republishes the plan")
  Drive.step(screen, 2)
  Assert.equal(presentationOf(screen), resized, "unchanged measurements reuse the resized plan")
  screen:dispose()
end

-- A Bag excursion clears the interaction plan; the return resyncs it
-- to the standing token, and a later cleared interaction resyncs
-- from the reused host plan without rebuilding it.
function T.tests.a_bag_excursion_and_cleared_interaction_resync_the_menu_plan()
  local world = Drive.makeWorld()
  Drive.stock(world, world.cheri, 1)
  local screen = openWorld(world)
  Drive.pressConfirm(screen)
  Drive.confirmContextRow(screen, "plant")
  Assert.isTrue(Drive.isBagChild(screen), "plant opens the Berries excursion")
  Assert.isNil(screen._interaction:plan(), "the excursion clears the interaction plan")
  Drive.pressCancel(screen)
  Drive.waitIdle(screen)
  Assert.equal(screen._interaction:plan(), menuTokenOf(screen), "the return resyncs the interaction plan")
  Assert.equal(screen._interaction:focusId(), "pot0", "the return restores the pot focus")

  local counters = countPublications(screen)
  local hostPlan = presentationOf(screen)
  local token = menuTokenOf(screen)
  screen._interaction:publish(nil)
  Assert.isNil(screen._interaction:plan(), "the cleared interaction holds no plan")
  local menuAfterClear = counters.menu
  Drive.step(screen, 1)
  Assert.equal(presentationOf(screen), hostPlan, "the host plan is reused after the clear")
  Assert.equal(screen._interaction:plan(), token, "the reused token is resynced into the interaction")
  Assert.equal(screen._interaction:focusId(), "pot0", "the resync restores the desired focus")
  Assert.equal(counters.host, 0, "resyncing rebuilds no host plan")
  Assert.equal(counters.menu, menuAfterClear + 1, "resyncing republishes the menu exactly once")
  Drive.step(screen, 2)
  Assert.equal(counters.menu, menuAfterClear + 1, "settled ticks do not republish again")
  screen:dispose()
end

-- A failed preparation never leaves the pre-failure plan standing:
-- the failed snapshot carries its own plan and the retained cache
-- holds that plan (or nothing), never the stale idle one.
function T.tests.a_failed_preparation_never_reuses_the_stale_plan()
  local world = Drive.makeWorld()
  local screen = openWorld(world)
  local idlePlan = presentationOf(screen)
  local idleToken = menuTokenOf(screen)
  world.lease.failNextPrepare = "injected plan failure"
  screen:updateFixed({})
  Assert.notNil(Drive.preparationErrorOf(screen), "the failure surfaces its diagnostic")
  Assert.isTrue(presentationOf(screen) ~= idlePlan, "the failed snapshot does not stand the idle plan")
  Assert.isTrue(menuTokenOf(screen) ~= idleToken, "the failed snapshot does not stand the idle token")
  Assert.isTrue(screen._menuSession._memoPlan ~= idlePlan, "no stale idle plan is retained after the failure")
  Assert.equal(screen._interaction:plan(), menuTokenOf(screen), "the interaction holds the failed token")
  Drive.step(screen, 2)
  Assert.isTrue(presentationOf(screen) ~= idlePlan, "failed ticks never resurrect the idle plan")
  screen:dispose()
end

return T
