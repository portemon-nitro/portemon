-- Poké Radar selection and timing over the real session: the shared
-- chance roll against each chosen row's step threshold, group round
-- counts, the initial hidden delay with live confirmation, first-round
-- free retries, later-round failure, timeout counters, reveal round
-- setup, closing bands, and the single-fee transition into battle.
-- Expected draws come from the hand-transcribed firmware oracle in
-- the fixture (construction draws plus one pre-dispatch draw per
-- poll); attempts whose construction must exhibit a boundary are
-- found by beginning and abandoning real paid attempts until the
-- oracle predicts the boundary case, never by seeding the controller.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")

local T = {}

local PATCH_X = { 8, 16, 56, 64 }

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

-- Turns the stored balance without touching the admitted day count, so
-- threshold-boundary attempts can still afford the Radar fee.
local function stageWatts(world, session, watts)
  session:close()
  Fixture.stageRewards(world, { watts = watts })
  return world:openOffline()
end

-- Begins real paid Radar attempts until the construction oracle
-- matches the predicate, abandoning each non-matching attempt through
-- the session. Returns the kept descriptor and its construction.
local function findAttempt(world, session, label, predicate, maxAttempts)
  for _ = 1, maxAttempts or 600 do
    local outcome = Fixture.beginActivity(session, "radar", revision(session))
    local descriptor = Fixture.activityDescriptor(outcome)
    local construction = Fixture.radarConstruction(descriptor)
    if predicate(descriptor, construction) then
      return descriptor, construction
    end
    Assert.isTrue(
      Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session)).ok,
      label .. ": a non-matching attempt abandons cleanly"
    )
  end
  error("no begun attempt matched " .. label, 2)
end

local function newDriver(session, descriptor)
  return Fixture.newRadarDriver({ session = session, descriptor = descriptor })
end

local function richWorld()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 40000)
  return world, session
end

function T.selection_uses_one_shared_roll_with_exact_threshold_boundaries()
  -- One Watt below the first row's threshold: the row is skipped even
  -- when the shared roll would pass it, and the search falls through
  -- to the fallback encounter.
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  local trio = session:view().active.encounters
  Assert.notNil(trio, "departure fixes the encounter trio")
  earn(world, session, trio[1].minimumSteps - 1)
  session = stageWatts(world, session, 9000)
  Assert.equal(session:view().active.dailySteps, trio[1].minimumSteps - 1, "setup admits one step below the gate")
  local descriptor, construction = findAttempt(world, session, "a roll that would pass the gated row", function(d, c)
    return c.chanceRoll < d.encounters[1].chance
  end)
  local driver = newDriver(session, descriptor)
  local status = driver:status()
  Assert.equal(status.phase, "radar_select", "the attempt opens in radar selection")
  Assert.equal(
    status.encounterIndex,
    construction.encounterIndex,
    "the gated first row is skipped despite the passing shared roll"
  )
  Assert.equal(status.encounterIndex, 3, "no eligible row passes, so the fallback third encounter is chosen")
  driver.act:close()
  session:close()

  -- Exactly at the threshold the row is eligible, and a roll equal to
  -- its chance fails it (the comparison is strict).
  world = Fixture.newWorld({ total = 0 })
  session = depart(world)
  trio = session:view().active.encounters
  earn(world, session, trio[1].minimumSteps)
  session = stageWatts(world, session, 9000)
  Assert.equal(session:view().active.dailySteps, trio[1].minimumSteps, "setup admits exactly the gate count")
  descriptor, construction = findAttempt(world, session, "a roll equal to the first chance", function(d, c)
    return c.chanceRoll == d.encounters[1].chance
  end, 900)
  driver = newDriver(session, descriptor)
  status = driver:status()
  Assert.equal(status.encounterIndex, construction.encounterIndex, "the oracle row order predicts the choice")
  Assert.isTrue(status.encounterIndex ~= 1, "a roll equal to the chance does not pass the first row")
  driver.act:close()
  Assert.isTrue(
    Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session)).ok,
    "the probed attempt abandons through the session"
  )

  -- One below the chance passes the first row outright.
  descriptor, construction = findAttempt(world, session, "a roll one below the first chance", function(d, c)
    return c.chanceRoll == d.encounters[1].chance - 1
  end, 900)
  driver = newDriver(session, descriptor)
  status = driver:status()
  Assert.equal(status.encounterIndex, 1, "just below the chance passes the first row")
  Assert.equal(status.roundCount, construction.rounds, "the rounds draw follows the passing row")
  driver.act:close()
  session:close()
end

function T.round_counts_cover_each_group_minimum_and_maximum()
  local world, session = richWorld()
  -- The departed trio's chances fall as its step gates rise, so its
  -- middle row can never win the shared roll; stage a trio whose
  -- chances rise past the first row so every group is reachable.
  session:close()
  local stagedTrio = {}
  for index = 1, 3 do
    stagedTrio[index] = Fixture.copy(Fixture.courses()[0].encounters[index])
  end
  stagedTrio[1].minimumSteps = 0
  stagedTrio[1].chance = 10
  stagedTrio[2].minimumSteps = 0
  stagedTrio[2].chance = 90
  stagedTrio[3].minimumSteps = 0
  stagedTrio[3].chance = 50
  Fixture.stageRewards(world, { watts = 9000, encounters = stagedTrio })
  session = world:openOffline()
  local cases = {
    { encounter = 1, rounds = 3 },
    { encounter = 1, rounds = 4 },
    { encounter = 2, rounds = 2 },
    { encounter = 2, rounds = 3 },
    { encounter = 3, rounds = 1 },
    { encounter = 3, rounds = 2 },
  }
  for _, wanted in ipairs(cases) do
    local descriptor, construction = findAttempt(
      world,
      session,
      "encounter group " .. wanted.encounter .. " with " .. wanted.rounds .. " rounds",
      function(_, c)
        return c.encounterIndex == wanted.encounter and c.rounds == wanted.rounds
      end
    )
    local driver = newDriver(session, descriptor)
    local status = driver:status()
    Assert.equal(status.encounterIndex, wanted.encounter, "the chosen row is exposed from construction")
    Assert.equal(status.roundCount, wanted.rounds, "group round counts run min..max from one draw bit")
    Assert.equal(status.round, 0, "round counting starts at the first round")
    Assert.equal(status.selectedPatch, 0, "patch selection starts at patch zero")
    driver.act:close()
    Assert.isTrue(
      Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session)).ok,
      "the probed attempt abandons through the session"
    )
  end
  session:close()
end

function T.select_render_places_patches_cursor_and_hides_the_bubble_during_delay()
  local world, session = richWorld()
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
  local driver = newDriver(session, descriptor)
  local frame = driver.act:frame()
  Assert.equal(#frame, 6144, "the select frame is one logical LCD frame")
  for patch = 0, 3 do
    local x = PATCH_X[patch + 1]
    local y = 24 * (patch % 2)
    Assert.equal(pixel(frame, x, y), 2, "each radar grass tile draws at its source position")
    Assert.equal(pixel(frame, x + 31, y + 23), 3, "the grass tile marker lands in the far corner")
  end
  Assert.equal(pixel(frame, 0, 8), 1, "the first cursor variant shows beside patch zero at frame zero")
  Assert.equal(messageIdAt(frame, 49), 28, "the radar search message fills the bottom strip")
  -- During the hidden delay the bubble is not drawn: the active
  -- patch's bubble corner still carries the grass marker, not the
  -- round bubble marker.
  local ax = PATCH_X[driver.activePatch + 1] + 16
  local ay = 24 * (driver.activePatch % 2)
  Assert.equal(pixel(frame, ax + 15, ay + 15), 3, "the hidden bubble leaves the grass marker visible")
  -- Five no-edge polls spend the delay; the round bubble then shows
  -- for round zero at the active patch.
  for _ = 1, 5 do
    driver:step({})
  end
  driver:refresh()
  frame = driver.act:frame()
  Assert.equal(pixel(frame, ax + 15, ay + 15), 2, "the round-zero bubble draws once the delay expires")
  driver.act:close()
  session:close()
end

function T.confirmation_is_accepted_during_the_hidden_delay()
  local world, session = richWorld()
  local descriptor, construction = findAttempt(world, session, "an active patch needing navigation", function(_, c)
    return c.activePatch ~= 0
  end)
  local driver = newDriver(session, descriptor)
  Assert.equal(construction.activePatch, driver.activePatch, "the oracle and controller agree on the active patch")
  driver:navigateTo(driver.activePatch)
  driver:confirm()
  local status = driver:status()
  Assert.equal(status.phase, "radar_reveal", "a correct confirmation inside the delay still reveals")
  Assert.isTrue(driver.score:position().scoreId == 3, "the radar response score marks the correct patch")
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 29, "the response message fills the bottom strip")
  local ax = PATCH_X[driver.activePatch + 1] + 16
  local ay = 24 * (driver.activePatch % 2)
  Assert.equal(pixel(driver.act:frame(), ax, ay), 3, "the reveal marker draws over the active patch")
  driver.act:close()
  session:close()
end

function T.first_round_wrong_spends_no_counter_and_later_timeout_is_exact()
  local world, session = richWorld()
  local descriptor, construction = findAttempt(world, session, "a nonzero active patch", function(_, c)
    return c.activePatch ~= 0
  end)
  local driver = newDriver(session, descriptor)
  local wattsAfterFee = session:view().active.watts
  -- Poll 1 confirms the wrong patch (selection still zero): the
  -- failure cue plays and neither counter is spent.
  driver:confirm()
  local status = driver:status()
  Assert.equal(status.phase, "radar_select", "a first-round wrong leaves the search in selection")
  Assert.equal(status.round, 0, "a first-round wrong does not advance the round")
  Assert.isTrue(driver.score:position().scoreId == 4, "the failure score marks the wrong patch")
  driver:advanceScore()
  -- The remaining budget is the full 5 delay polls plus the 64
  -- response polls: 68 quiet polls still search, the 69th escapes.
  for _ = 1, 68 do
    driver:step({})
  end
  Assert.equal(driver:status().phase, "radar_select", "the unspent wrong poll buys one extra quiet poll")
  driver:step({})
  status = driver:status()
  Assert.equal(status.phase, "radar_failure", "the response counter reaching zero escapes the search")
  Assert.isTrue(driver.score:position().scoreId == 14, "the escape score marks the failed search")
  driver:refresh()
  Assert.equal(messageIdAt(driver.act:frame(), 49), 30, "the radar escape message fills the bottom strip")
  Assert.equal(pixel(driver.act:frame(), 0, 8), 0, "the failure frame draws no selection cursor")
  driver:step({ center = true })
  Assert.equal(driver:status().completed, true, "any edge acknowledges the failed search home")
  Assert.isNil(session:view().active.activity, "acknowledgement finishes the paid attempt")
  Assert.isNil(session:view().active.pendingReward, "a failed search offers no reward")
  Assert.equal(session:view().active.watts, wattsAfterFee, "the fee is spent once and never refunded")
  for _, entry in ipairs(session:view().eventLog) do
    Assert.isTrue(entry.kind ~= "radar_fled", "a failed search records no flee entry")
  end
  driver.act:close()
  session:close()
end

function T.reveal_setup_uses_source_delay_response_and_bubble_per_round()
  local world, session = richWorld()
  local descriptor, construction = findAttempt(world, session, "a two-round search", function(_, c)
    return c.rounds >= 2
  end)
  local driver = newDriver(session, descriptor)
  driver:navigateTo(driver.activePatch)
  driver:confirm()
  Assert.equal(driver:status().phase, "radar_reveal", "the correct patch reveals")
  local confirmedPatch = driver.activePatch
  local status = driver:waitUntil("the reveal to hand over the next round", function(s)
    return s.phase == "radar_select"
  end, 200)
  Assert.equal(status.round, 1, "the reveal ends by advancing the round")
  Assert.equal(driver.round, 1, "the oracle tracks the same round")
  Assert.equal(status.selectedPatch, confirmedPatch, "selection persists across rounds")
  -- The next response window is exactly the oracle delay plus the
  -- round-one limit of 48 polls; the last poll escapes.
  local quiet = driver.delay + Fixture.RADAR_RESPONSE_LIMITS[2]
  for _ = 1, quiet - 1 do
    driver:step({})
  end
  Assert.equal(driver:status().phase, "radar_select", "one poll before the window closes still searches")
  driver:step({})
  Assert.equal(driver:status().phase, "radar_failure", "the round-one window closes into failure")
  driver:step({ left = true })
  Assert.equal(driver:status().completed, true, "any edge closes the failed search")
  driver.act:close()
  session:close()
end

function T.later_round_wrong_ends_the_search_without_reward()
  local world, session = richWorld()
  local descriptor = findAttempt(world, session, "a two-round search", function(_, c)
    return c.rounds >= 2
  end)
  local driver = newDriver(session, descriptor)
  local wattsAfterFee = session:view().active.watts
  driver:navigateTo(driver.activePatch)
  driver:confirm()
  driver:waitUntil("the second round to open", function(s)
    return s.phase == "radar_select"
  end, 200)
  Assert.equal(driver:status().round, 1, "setup reaches the second round")
  local wrong = (driver.activePatch + 1) % 4
  driver:navigateTo(wrong)
  driver:confirm()
  local status = driver:status()
  Assert.equal(status.phase, "radar_failure", "a later-round wrong ends the whole search")
  Assert.isTrue(driver.score:position().scoreId == 14, "the escape score marks the later wrong")
  driver:step({ right = true })
  Assert.equal(driver:status().completed, true, "acknowledgement finishes the attempt once")
  Assert.isNil(session:view().active.pendingReward, "the later wrong offers nothing")
  Assert.equal(session:view().active.watts, wattsAfterFee, "no Watts are awarded or refunded for the miss")
  driver.act:close()
  session:close()
end

function T.score_gates_polls_and_simultaneous_edges_follow_source_order()
  local world, session = richWorld()
  -- Score gate: the move score from navigating blocks the next poll.
  local descriptor, construction = findAttempt(world, session, "a nonzero active patch", function(_, c)
    return c.activePatch ~= 0
  end)
  local driver = newDriver(session, descriptor)
  driver:navigateTo(driver.activePatch)
  Assert.isTrue(driver.score:active(), "the move score is active after navigating")
  driver:step({ center = true })
  Assert.equal(driver:status().phase, "radar_select", "an active score suspends the confirmation poll")
  driver:advanceScore()
  driver:step({ center = true })
  Assert.equal(driver:status().phase, "radar_reveal", "the same confirmation lands once the score ends")
  driver.act:close()
  Assert.isTrue(
    Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session)).ok,
    "the gated attempt abandons cleanly"
  )

  -- LEFT applies before CENTER in one poll: moving onto the active
  -- patch confirms it.
  descriptor, construction = findAttempt(world, session, "active patch three", function(_, c)
    return c.activePatch == 3
  end)
  driver = newDriver(session, descriptor)
  driver:step({ left = true, center = true })
  local status = driver:status()
  Assert.equal(status.selectedPatch, 3, "left wraps the selection before the centre check")
  Assert.equal(status.phase, "radar_reveal", "the moved-to patch confirms in the same poll")
  driver.act:close()
  Assert.isTrue(
    Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session)).ok,
    "the simultaneous-edge attempt abandons cleanly"
  )

  -- RIGHT applies before CENTER too: moving off the active patch
  -- turns the same poll into a first-round wrong.
  descriptor, construction = findAttempt(world, session, "active patch zero", function(_, c)
    return c.activePatch == 0
  end)
  driver = newDriver(session, descriptor)
  driver:step({ right = true, center = true })
  status = driver:status()
  Assert.equal(status.selectedPatch, 1, "right moves before the centre check")
  Assert.equal(status.phase, "radar_select", "moving off the active patch refuses the confirmation")
  Assert.isTrue(driver.score:position().scoreId == 4, "the first-round wrong cue replaces the move cue")
  driver.act:close()
  session:close()
end

function T.closing_bands_enter_battle_with_the_same_encounter_and_one_fee()
  local world, session = richWorld()
  local descriptor, construction = findAttempt(world, session, "a one-round search", function(_, c)
    return c.rounds == 1
  end)
  local driver = newDriver(session, descriptor)
  local wattsAfterFee = session:view().active.watts
  driver:playRadarCorrectly()
  local status = driver:status()
  Assert.equal(status.phase, "radar_transition", "the final reveal enters the closing transition")
  driver:refresh()
  Assert.equal(pixel(driver.act:frame(), 90, 0), 0, "the first closing band has zero height")
  driver:refresh()
  local frame = driver.act:frame()
  Assert.equal(pixel(frame, 90, 0), 3, "the top closing band grows over the top rows")
  Assert.equal(pixel(frame, 90, 7), 3, "the first band spans eight rows")
  Assert.equal(pixel(frame, 90, 8), 0, "rows below the band stay uncovered")
  Assert.equal(pixel(frame, 90, 63), 3, "the bottom closing band mirrors the top")
  Assert.equal(pixel(frame, 90, 56), 3, "the bottom band spans the last eight rows")
  status = driver:runToPhase("battle opening", { "battle_opening" }, 20)
  Assert.equal(status.encounterIndex, construction.encounterIndex, "battle keeps the radar's chosen encounter")
  Assert.equal(session:view().active.watts, wattsAfterFee, "entering battle charges no second fee")
  Assert.isTrue(driver.score:position().scoreId == 10, "the battle encounter score loads at battle entry")
  driver.act:close()
  session:close()
end

-- A bonus encounter rolls ahead of the trio: with its gates met
-- the attempt opens on encounter four with three or four rounds.
-- A failed bonus roll falls through to a fresh ordinary chance draw;
-- reusing the failed bonus roll shifts the encounter, rounds, and patch.
function T.bonus_miss_draws_a_fresh_ordinary_chance_roll()
  local courses = Fixture.courses()
  courses[0].bonus = {
    pokemon = {
      minimumSteps = 0,
      chance = 0,
      receipt = 9,
      encounter = Fixture.copy(courses[0].encounters[1]),
    },
  }
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline({ courses = courses })
  local departed = session:depart(0, 0, 0, revision(session), { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup departs: " .. tostring(departed.reason))
  earn(world, session, 400)
  -- Compare each begun attempt against the retired single-roll oracle;
  -- keep one whose fresh ordinary roll changes the outcome.
  local descriptor, construction
  for _ = 1, 200 do
    local candidate = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
    local fresh = Fixture.radarConstruction(candidate)
    local state = candidate.seed % 4294967296
    local chanceDraw = Fixture.pwNext(state)
    local chanceRoll = chanceDraw % 100
    local index = 3
    for row = 1, 3 do
      local encounter = candidate.encounters[row]
      if candidate.dailySteps >= encounter.minimumSteps and chanceRoll < encounter.chance then
        index = row
        break
      end
    end
    local roundsDraw = Fixture.pwNext(chanceDraw)
    local rounds = (4 - index) + math.floor(roundsDraw / 8) % 2
    local patchDraw = Fixture.pwNext(roundsDraw)
    local patch = math.floor((patchDraw % 65536) / 32) % 4
    if fresh.encounterIndex ~= index or fresh.rounds ~= rounds or fresh.activePatch ~= patch then
      descriptor, construction = candidate, fresh
      break
    end
    Assert.isTrue(
      Fixture.applyActivity(session, candidate.id, { kind = "abandon" }, revision(session)).ok,
      "a non-distinguishing attempt abandons cleanly"
    )
  end
  Assert.notNil(descriptor, "a distinguishing attempt exists")
  local driver = Fixture.newRadarDriver({ session = session, descriptor = descriptor })
  local status = driver:status()
  Assert.equal(status.encounterIndex, construction.encounterIndex, "the ordinary encounter follows its own fresh roll")
  Assert.equal(status.roundCount, construction.rounds, "rounds draw after the ordinary roll")
  Assert.equal(driver.activePatch, construction.activePatch, "the active patch follows the shifted draw stream")
  driver.act:close()
  session:close()
end

function T.bonus_encounter_is_chosen_ahead_of_the_trio()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 400)
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
  descriptor.bonusEncounter = {
    encounter = Fixture.copy(descriptor.encounters[1]),
    minimumSteps = 0,
    chance = 100,
    receipt = 9,
  }
  local visuals = Fixture.activityVisuals()
  visuals.encounterFrames[4] = visuals.encounterFrames[1]
  visuals.encounterStrips[4] = visuals.encounterStrips[1]
  local driver = Fixture.newRadarDriver({ session = session, descriptor = descriptor, visuals = visuals })
  Assert.equal(driver.act:status().encounterIndex, 4, "the bonus encounter wins the opening roll")
  driver.act:close()
  session:close()
end

return { tests = T }
