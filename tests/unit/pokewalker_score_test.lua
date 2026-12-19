-- Accessory score timeline over normalized catalog events: exact
-- watch-tick boundaries, rests and separators, legato pitch retention
-- in the normalized frequencies, repeat loops, replacement, explicit
-- mute, and output-device failure. Expected positions are hand sums of
-- the fixture event durations at the 32768 Hz watch clock.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")

local T = {}

local function ev(ticks, frequency, legato, denominator)
  return {
    durationNumerator = ticks,
    durationDenominator = denominator or 32768,
    frequency = frequency,
    legato = legato == true,
  }
end

local function newScore(scores, extra)
  local opts = { scores = scores or Fixture.lcdScores() }
  for key, value in pairs(extra or {}) do
    opts[key] = value
  end
  return Fixture.scoreModule().new(opts)
end

function T.note_boundaries_land_on_exact_watch_ticks()
  local score = newScore()
  Assert.isFalse(score:active(), "no score is active before the first play")
  Assert.isNil(score:position(), "no position exists before the first play")
  score:advance(100)
  Assert.isFalse(score:active(), "advancing silence starts nothing")

  score:play(0)
  Assert.isTrue(score:active(), "the confirm score is active at play")
  local at = score:position()
  Assert.equal(at.scoreId, 0, "the position names the loaded score")
  Assert.equal(at.eventIndex, 1, "playback starts at the first event")
  Assert.equal(at.elapsedTicks, 0, "playback starts at tick zero")
  Assert.equal(at.remainingTicks, 1345, "the whole score remains at play")

  score:advance(1023)
  at = score:position()
  Assert.equal(at.eventIndex, 1, "one tick before the note ends it still sounds")
  Assert.equal(at.remainingTicks, 322, "note remainder plus separator remains")

  score:advance(1)
  at = score:position()
  Assert.equal(at.eventIndex, 2, "the separator event follows the note exactly")
  Assert.equal(at.elapsedTicks, 1024, "elapsed ticks accumulate across the boundary")
  Assert.equal(at.remainingTicks, 321, "the separator lasts its 321 ticks")

  score:advance(320)
  Assert.isTrue(score:active(), "the separator is still playing one tick from the end")
  score:advance(1)
  Assert.isFalse(score:active(), "the score ends exactly at its total duration")
  Assert.isNil(score:position(), "no position remains after the end")
  score:close()
end

function T.large_steps_and_replacement_reset_the_timeline()
  local score = newScore()
  score:play(0)
  score:advance(100000)
  Assert.isFalse(score:active(), "an overshooting step ends the score once, without looping a finished cue")

  score:play(0)
  score:advance(100)
  score:play(2)
  local at = score:position()
  Assert.equal(at.scoreId, 2, "replacement loads the new score")
  Assert.equal(at.eventIndex, 1, "replacement restarts at the first event")
  Assert.equal(at.elapsedTicks, 0, "replacement resets elapsed ticks")
  -- The replaced score's first record is interpreted only after the
  -- retained 320 compare (the separator the first score ended on)
  -- counts out: 321 initial ticks precede the 577-tick timeline.
  Assert.equal(at.remainingTicks, 898, "the move score total follows the retained-compare first wake")
  score:advance(898)
  Assert.isFalse(score:active(), "the replaced score runs its own course")
  score:close()
end

function T.rests_legato_and_rational_durations_keep_their_pitches()
  local scores = Fixture.lcdScores()
  scores[9] = {
    events = { ev(100, 440, true), ev(100, 880, true), ev(50, 0, false) },
    repeatFrom = false,
  }
  scores[10] = { events = { ev(1, 440, false, 16384) }, repeatFrom = false }
  local recording = Fixture.scoreOutput()
  local score = newScore(scores, { output = recording.output })

  score:play(9)
  Assert.deepEqual(recording.notes, { 440 }, "the first legato note sounds at its retained pitch")
  score:advance(100)
  Assert.deepEqual(recording.notes, { 440, 880 }, "the legato successor sounds its normalized pitch")
  Assert.equal(recording.stops, 0, "legato events carry no separator stop")
  score:advance(100)
  Assert.equal(recording.stops, 1, "the resting event silences the output")
  Assert.equal(score:position().eventIndex, 3, "the rest is the third event")
  score:advance(50)
  Assert.isFalse(score:active(), "the legato score ends at its hand total")

  score:play(10)
  -- The preceding rest event's fallback compare (49, from its
  -- 50-tick duration) counts out before the rational note is
  -- interpreted: 50 initial ticks precede its two sounding ticks.
  Assert.equal(
    score:position().remainingTicks,
    52,
    "a 1/16384 second duration is exactly two watch ticks after the first wake"
  )
  score:advance(50)
  Assert.deepEqual(recording.notes, { 440, 880, 440 }, "the rational note sounds at its first wake")
  score:advance(1)
  Assert.isTrue(score:active(), "one tick into a two-tick note it still sounds")
  score:advance(1)
  Assert.isFalse(score:active(), "the rational note ends on its tick")
  score:close()
end

function T.legato_to_nonlegato_same_pitch_stays_continuous()
  local scores = Fixture.lcdScores()
  scores[9] = {
    events = { ev(100, 440, true), ev(100, 440, false), ev(321, 0, false) },
    repeatFrom = false,
  }
  local recording = Fixture.scoreOutput()
  local score = newScore(scores, { output = recording.output })
  score:play(9)
  Assert.deepEqual(recording.notes, { 440 }, "the note starts once")
  score:advance(100)
  Assert.deepEqual(recording.notes, { 440 }, "the retained-pitch successor does not retrigger")
  Assert.equal(recording.stops, 0, "the source has no separator between retained-pitch records")
  score:advance(100)
  Assert.equal(recording.stops, 1, "the explicit rest silences the tone")
  score:close()
end

function T.repeat_scores_loop_from_the_marked_event()
  local scores = Fixture.lcdScores()
  scores[11] =
    { events = { ev(10, 440, false), ev(321, 0, false), ev(10, 220, false), ev(321, 0, false) }, repeatFrom = 1 }
  local recording = Fixture.scoreOutput()
  local score = newScore(scores, { output = recording.output })

  score:play(11)
  score:advance(662)
  Assert.isTrue(score:active(), "a repeating score is still active at its first pass end")
  local at = score:position()
  Assert.equal(at.eventIndex, 1, "the repeat restarts at the marked event")
  Assert.equal(at.elapsedTicks, 662, "elapsed ticks keep counting across the loop")
  -- The REPEAT record only rewires the pointer: the first record is
  -- interpreted at the next compare, one last-event period (321)
  -- after the pass end, exactly as BeepAdvance returns untouched.
  Assert.deepEqual(recording.notes, { 440, 220 }, "the looped first note waits one compare period")
  score:advance(320)
  Assert.deepEqual(recording.notes, { 440, 220 }, "the looped note is still waiting one tick early")
  score:advance(1)
  Assert.deepEqual(recording.notes, { 440, 220, 440 }, "the looped first note sounds at the next compare")
  Assert.equal(score:position().elapsedTicks, 983, "the loop period is the pass plus one compare period")
  score:advance(10)
  Assert.deepEqual(recording.notes, { 440, 220, 440 }, "the separator after the looped note stays silent")
  score:close()
  Assert.isFalse(score:active(), "close stops a looping score")
end

function T.output_notes_follow_events_and_failures_stay_logical()
  local recording = Fixture.scoreOutput()
  local score = newScore(nil, { output = recording.output })
  score:play(0)
  Assert.deepEqual(recording.notes, { 512 }, "the confirm note is emitted at play")
  score:advance(1024)
  Assert.equal(recording.stops, 1, "the separator stops the output")
  score:advance(321)
  Assert.equal(recording.stops, 2, "natural completion stops the output once more")
  score:close()
  Assert.equal(recording.stops, 2, "closing an ended score stops nothing twice")

  score = newScore(nil, { output = recording.output })
  score:play(0)
  score:advance(100)
  score:play(2)
  Assert.equal(recording.stops, 3, "replacement stops the replaced output exactly once")
  score:close()
  Assert.equal(recording.stops, 4, "close stops an active output exactly once")
  score:close()
  Assert.equal(recording.stops, 4, "a second close is inert")

  local broken = {
    note = function()
      error("output device lost", 0)
    end,
    stop = function()
      error("output device lost", 0)
    end,
  }
  local logical = newScore(nil, { output = broken })
  logical:play(0)
  Assert.isTrue(logical:active(), "a failing output cannot prevent the logical start")
  logical:advance(1345)
  Assert.isFalse(logical:active(), "a failing output cannot stall logical completion")
  logical:close()
end

function T.explicit_mute_selects_no_score_and_hold_only_freezes_output()
  local recording = Fixture.scoreOutput()
  local score = newScore(nil, { output = recording.output, muted = true })
  score:play(0)
  Assert.deepEqual(recording.notes, {}, "a muted load sounds nothing")
  Assert.isFalse(score:active(), "explicit mute means no logical score is selected")
  Assert.isNil(score:position(), "a muted load has no timeline position")
  score:advance(1345)
  Assert.isFalse(score:active(), "advancing cannot start the score that never loaded")
  score:setMuted(false)
  Assert.isFalse(score:active(), "unmuting never resurrects a score that was never loaded")
  score:play(0)
  Assert.isTrue(score:active(), "a load after unmuting selects the score again")
  Assert.deepEqual(recording.notes, { 512 }, "the unmuted load sounds its note")
  Assert.equal(recording.stops, 0, "the muted load never stopped an output it never started")
  -- Muting only stores the output mode on the device: the selected
  -- score and its timeline keep running (still gating polls), the
  -- emission alone is suppressed, and a load while muted does not
  -- replace the selection.
  score:setMuted(true)
  Assert.isTrue(score:active(), "muting mid-note keeps the selected score")
  Assert.equal(score:position().scoreId, 0, "the muted score keeps its position")
  Assert.equal(recording.stops, 1, "muting mid-note silences the looping output once")
  score:play(2)
  Assert.equal(score:position().scoreId, 0, "a load while muted does not replace the selected score")
  score:setMuted(false)
  Assert.deepEqual(recording.notes, { 512, 512 }, "unmuting resumes the current pitched event")
  score:setMuted(true)
  Assert.equal(recording.stops, 2, "muting again silences the resumed output once")
  score:advance(1344)
  Assert.isTrue(score:active(), "the muted timeline is still running one tick from its end")
  score:advance(1)
  Assert.isFalse(score:active(), "the muted timeline finishes at its natural tick")
  score:close()

  local held = Fixture.scoreOutput()
  local score2 = newScore(nil, { output = held.output })
  score2:play(0)
  Assert.deepEqual(held.notes, { 512 }, "the note sounds before the hold")
  score2:setHeld(true)
  Assert.equal(held.stops, 1, "holding silences the looping note at once")
  Assert.isTrue(score2:active(), "holding keeps the logical timeline selected")
  score2:setHeld(false)
  Assert.deepEqual(held.notes, { 512, 512 }, "releasing resumes the current note")
  score2:close()
end

function T.poll_boundaries_follow_timer_w_compare_periods()
  local scores = Fixture.lcdScores()
  scores[12] = {
    events = {
      { durationNumerator = 10, durationDenominator = 32768, periodTicks = 1, frequency = 0, legato = false },
      { durationNumerator = 100, durationDenominator = 32768, periodTicks = 25, frequency = 1310.72, legato = false },
      { durationNumerator = 321, durationDenominator = 32768, periodTicks = 321, frequency = 0, legato = false },
    },
    repeatFrom = false,
  }
  local score = newScore(scores)
  score:play(0)
  local at = score:position()
  Assert.equal(at.periodTicks, 64, "the confirm note period is its 512 Hz compare step")
  Assert.equal(at.pollInTicks, 64, "the first compare-A wake is one period out")
  score:advance(63)
  Assert.equal(score:position().pollInTicks, 1, "the wake lands on the period boundary")
  score:advance(1)
  Assert.equal(score:position().pollInTicks, 64, "the next wake is a fresh period out")
  score:advance(960)
  at = score:position()
  Assert.equal(at.eventIndex, 2, "the separator follows the note")
  Assert.equal(at.periodTicks, 321, "the separator period is its single 321-tick compare")
  Assert.equal(at.pollInTicks, 321, "the separator wakes only at its end")
  Assert.isTrue(at.foregroundWakes, "the separator's non-zero compare wakes the foreground")
  score:close()

  score = newScore(scores)
  score:play(12)
  at = score:position()
  Assert.equal(at.periodTicks, 1, "a rest event compares every watch tick")
  Assert.equal(at.pollInTicks, 1, "a rest wake is one tick out")
  Assert.isFalse(at.foregroundWakes, "a zero-compare rest never sleeps the foreground, so it is no wake source")
  score:advance(10)
  at = score:position()
  Assert.equal(at.eventIndex, 2, "the pitched event follows the rest")
  Assert.equal(at.pollInTicks, 25, "the pitched wake is its compare period out")
  score:advance(24)
  Assert.equal(score:position().pollInTicks, 1, "the pitched wake lands on its boundary")
  score:close()
end

function T.first_wake_counts_out_the_retained_compare_after_a_load()
  local recording = Fixture.scoreOutput()
  local score = newScore(nil, { output = recording.output })
  score:play(0)
  Assert.deepEqual(recording.notes, { 512 }, "with the boot compare at zero the first note is immediate")
  score:advance(1345)
  Assert.isFalse(score:active(), "the confirm score ends at its hand total")
  -- The separator left GRA at 320; the next load's first record is
  -- interpreted only when that compare counts out from TCNT=0,
  -- 321 ticks later, and that boundary is the first foreground wake.
  score:play(0)
  Assert.deepEqual(recording.notes, { 512 }, "the reloaded note waits out the retained compare")
  local at = assert(score:position())
  Assert.equal(at.pollInTicks, 321, "the first wake is the retained compare period out")
  Assert.equal(at.periodTicks, 321, "the first wake carries the retained compare")
  Assert.isTrue(at.foregroundWakes, "the retained non-zero compare wakes the foreground")
  Assert.equal(at.remainingTicks, 321 + 1345, "the initial wake precedes the whole timeline")
  score:advance(320)
  Assert.deepEqual(recording.notes, { 512 }, "one tick before the first wake nothing sounds yet")
  score:advance(1)
  Assert.deepEqual(recording.notes, { 512, 512 }, "the note sounds at the first wake")
  Assert.equal(score:position().pollInTicks, 64, "then the note's own compare schedules the wakes")
  score:advance(1345)
  Assert.isFalse(score:active(), "the reloaded score ends after its full timeline")
  score:close()
end

function T.misuse_is_diagnosed()
  local score = newScore()
  Assert.throws(function()
    score:play(99)
  end, "an unknown score id is refused")
  Assert.throws(function()
    score:advance(-1)
  end, "negative time travel is refused")
  Assert.throws(function()
    score:advance(1.5)
  end, "fractional watch ticks are refused")
  score:play(0)
  score:close()
  Assert.throws(function()
    score:play(0)
  end, "a closed score cannot play")
  Assert.throws(function()
    score:advance(1)
  end, "a closed score cannot advance")
end

return { tests = T }
