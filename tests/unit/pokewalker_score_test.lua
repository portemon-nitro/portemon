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
  Assert.equal(at.remainingTicks, 577, "the move score total is its note plus separator")
  score:advance(577)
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
  Assert.equal(score:position().remainingTicks, 2, "a 1/16384 second duration is exactly two watch ticks")
  score:advance(1)
  Assert.isTrue(score:active(), "one tick into a two-tick note it still sounds")
  score:advance(1)
  Assert.isFalse(score:active(), "the rational note ends on its tick")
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
  Assert.deepEqual(recording.notes, { 440, 220, 440 }, "the looped first note sounds again")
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
