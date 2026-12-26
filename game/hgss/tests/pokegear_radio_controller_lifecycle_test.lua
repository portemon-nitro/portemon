-- Radio child lifetime and discrete cursor: one controller tick advances the
-- broadcast exactly once, status publishes detached data without side
-- effects, semantic cursor coordinates quantize to legal integers while
-- outside aim and non-finite values fail before mutation, and disposal
-- settles true admitted playback exactly once without disturbing untouched
-- retained or continuing audio.

local Assert = require("tests.support.Assert")
local RadioController = require("game.hgss.src.pokegear.RadioController")
local RadioReception = require("game.hgss.src.pokegear.RadioReception")

local T = {
  metadata = {
    tags = { "pokegear", "audio" },
  },
  tests = {},
}

local function mapFacts()
  return { key = "route-29", region = "johto", allowsRadio = true, alph = false, mahogany = false }
end

local function flags()
  return { powerRestored = false, kantoExpansion = false, hideoutCleared = false, rocketTakeover = false }
end

local function audioStandIn()
  local audio = { latch = nil, playing = false, role = nil }
  function audio:currentRadioSequence()
    return self.latch
  end
  function audio:currentRadioRole()
    return self.role
  end
  function audio:radioIsPlaying()
    return self.playing == true
  end
  function audio:set(role)
    self.role = role
    self.latch = role ~= nil and 100 or nil
    self.playing = role ~= nil
  end
  function audio:clear()
    self.role = nil
    self.latch = nil
    self.playing = false
  end
  return audio
end

local function fieldAudioStandIn(effective)
  local fieldAudio = { effective = effective, finishes = {}, fades = {} }
  function fieldAudio:effectiveMusic()
    return self.effective
  end
  function fieldAudio:fadeMusicOut(spec)
    self.fades[#self.fades + 1] = spec
  end
  function fieldAudio:finishRadioUi(args)
    self.finishes[#self.finishes + 1] = args
    if args.mapMusic == nil then
      self.effective = nil
    end
  end
  return fieldAudio
end

local function programStandIn(audio)
  local program = {
    begins = 0,
    signals = 0,
    ends = 0,
    closes = 0,
    ticks = 0,
    disposes = 0,
    active = false,
    failBegin = false,
  }
  function program:begin(station, signal)
    self.begins = self.begins + 1
    if self.failBegin then
      error("program begin failed", 0)
    end
    self.active = true
    self.station = station
    self.signal = signal
  end
  function program:setSignal(signal)
    if signal ~= self.signal then
      self.signals = self.signals + 1
      self.signal = signal
    end
  end
  function program:endProgram()
    self.ends = self.ends + 1
    self.active = false
  end
  function program:closeStation()
    self.closes = self.closes + 1
    self.active = false
    audio:clear()
  end
  function program:updateFixed()
    self.ticks = self.ticks + 1
  end
  function program:dispose()
    self.disposes = self.disposes + 1
  end
  function program:status()
    return { show = self.active and "radio.music" or nil, body = { "line" } }
  end
  return program
end

local function harness(saved, effective, audio, fieldAudio)
  local state = {
    preference = saved or { x = 128, y = 128 },
    reads = 0,
    writes = 0,
  }
  function state:readPreferences()
    self.reads = self.reads + 1
    return { radioCursor = { x = self.preference.x, y = self.preference.y } }
  end
  function state:setPreference(key, value)
    assert(key == "radioCursor", "controller persists only the cursor")
    self.preference = { x = value.x, y = value.y }
    self.writes = self.writes + 1
  end
  audio = audio or audioStandIn()
  fieldAudio = fieldAudio or fieldAudioStandIn(effective)
  local program = programStandIn(audio)
  local map = mapFacts()
  local liveFlags = flags()
  local effects = {}
  local controller = RadioController.new({
    state = state,
    catalog = {},
    program = program,
    reception = RadioReception,
    presentation = {},
    map = map,
    flags = function()
      return liveFlags
    end,
    audio = audio,
    fieldAudio = fieldAudio,
    effect = function(sequence)
      effects[#effects + 1] = sequence
    end,
  })
  return {
    controller = controller,
    state = state,
    program = program,
    audio = audio,
    fieldAudio = fieldAudio,
    flags = liveFlags,
    effects = effects,
  }
end

function T.tests.construction_defers_radio_start_to_the_first_tick()
  local h = harness({ x = 112, y = 76 })
  -- Construction is the source Radio_Load: it records the cursor and
  -- touches no audio, so a pending candidate that is disposed before
  -- its first tick settles nothing at all.
  Assert.equal(h.controller:status().station, 255, "construction alone opens no station")
  Assert.equal(h.program.begins, 0, "construction tunes nothing")
  h.controller:dispose()
  Assert.equal(#h.fieldAudio.finishes, 0, "dispose before start settles no audio")
  Assert.equal(h.program.begins, 0, "dispose before start begins nothing")

  local started = harness({ x = 112, y = 76 })
  started.controller:updateFixed({})
  Assert.equal(started.controller:status().station, 255, "the entry fade defers the station open")
  Assert.equal(started.program.begins, 0, "no station opens during the entry fade")
  Assert.equal(#started.fieldAudio.fades, 1, "a tuned entry fades the field music first")
  Assert.equal(started.fieldAudio.fades[1].durationTicks, 6, "the tuned entry fade runs six source frames")
  started.controller:updateFixed({ { type = "confirm" } })
  Assert.equal(started.program.begins, 0, "input waits out the entry fade like the source input loop")
  for _ = 1, 4 do
    started.controller:updateFixed({})
  end
  local status = started.controller:status()
  Assert.equal(status.station, 0, "the saved cursor opens its station when the fade completes")
  Assert.equal(status.signal, 2, "the saved cursor reads its clear reception")
  Assert.deepEqual(status.cursor, { x = 112, y = 76 }, "the saved position stays the cursor")
  Assert.equal(started.program.begins, 1, "the fade tunes the remembered station exactly once")
  Assert.equal(started.fieldAudio.finishes[1], nil, "starting never settles audio")

  local fading = harness({ x = 112, y = 76 })
  fading.controller:updateFixed({})
  fading.controller:dispose()
  Assert.equal(fading.program.begins, 0, "disposing during the entry fade begins nothing")
  Assert.equal(#fading.fieldAudio.finishes, 1, "disposing during the entry fade restores the field music once")
  Assert.isTrue(fading.fieldAudio.finishes[1].restore == true, "the fade-interrupted exit uses the restore path")

  local silent = harness({ x = 128, y = 92 })
  Assert.equal(silent.program.begins, 0, "construction before start begins nothing")
  Assert.equal(#silent.fieldAudio.fades, 0, "construction before start fades nothing")
  silent.controller:updateFixed({})
  Assert.equal(silent.controller:status().station, 255, "a saved cursor outside every station stays silent")
  Assert.equal(silent.controller:status().signal, 0, "a stationless saved cursor reads no signal")
  Assert.equal(silent.program.begins, 0, "a stationless saved cursor begins nothing")
  Assert.equal(#silent.fieldAudio.fades, 1, "an untuned entry fades the field music out")
  Assert.equal(silent.fieldAudio.fades[1].durationTicks, 6, "the entry fade runs six source frames")
  silent.controller:dispose()
  Assert.equal(#silent.fieldAudio.finishes, 1, "an untuned exit restores the faded field music once")
  Assert.isTrue(silent.fieldAudio.finishes[1].restore == true, "the untuned exit uses the restore path")
end

function T.tests.set_cursor_quantizes_legal_integers_and_rejects_outside_aims()
  local h = harness({ x = 128, y = 92 })
  h.controller:setCursor(112.4, 75.6)
  local tuned = h.controller:status()
  Assert.deepEqual(tuned.cursor, { x = 112, y = 76 }, "fractional aims quantize to nearest integers")
  Assert.equal(tuned.station, 0, "an accepted fractional tune selects its station")
  Assert.equal(tuned.signal, 2, "an accepted fractional tune reads clear reception")
  Assert.equal(h.program.begins, 1, "the semantic cursor commands one tuning")

  h.controller:setCursor(127.6, 143.9)
  Assert.deepEqual(
    h.controller:status().cursor,
    { x = 128, y = 143 },
    "near-rim rounding chooses a legal integer strictly inside the dial"
  )
  h.controller:setCursor(179.6, 92)
  Assert.deepEqual(
    h.controller:status().cursor,
    { x = 179, y = 92 },
    "the strict rim keeps the rounded coordinate inside"
  )

  local before = h.controller:status()
  for _, bad in ipairs({
    { 0 / 0, 92 },
    { math.huge, 92 },
    { 60, 92 },
    { 128, 145 },
  }) do
    local ok = pcall(function()
      h.controller:setCursor(bad[1], bad[2])
    end)
    Assert.isFalse(ok, "outside or non-finite aim must be rejected")
    local after = h.controller:status()
    Assert.deepEqual(after.cursor, before.cursor, "rejected aim never mutates the cursor")
    Assert.equal(after.station, before.station, "rejected aim never changes tuning")
  end

  h.controller:dispose()
  Assert.deepEqual(h.state.preference, { x = 179, y = 92 }, "disposal persists only an integral legal cursor")
  Assert.equal(h.state.preference.x % 1, 0, "persisted x stays integral")
  Assert.equal(h.state.preference.y % 1, 0, "persisted y stays integral")
end

function T.tests.one_fixed_tick_advances_program_once_and_status_is_detached()
  local h = harness({ x = 112, y = 76 }, 4)
  Assert.equal(h.program.begins, 0, "construction alone tunes nothing")
  h.controller:updateFixed({})
  Assert.equal(h.program.begins, 0, "the entry fade defers the tuning past the first tick")
  Assert.equal(h.program.ticks, 1, "an idle child tick still advances the broadcast once")
  for _ = 1, 5 do
    h.controller:updateFixed({})
  end
  Assert.equal(h.program.begins, 1, "the sixth tick tunes the saved station exactly once")
  Assert.equal(h.program.ticks, 6, "every fade tick advanced the program once")
  h.controller:updateFixed({})
  Assert.equal(h.program.begins, 1, "an idle tick never retunes the opened station")
  Assert.equal(h.program.ticks, 7, "each fixed tick advances once")
  local first = h.controller:status()
  local second = h.controller:status()
  Assert.isTrue(first ~= second, "status returns a fresh detached snapshot")
  Assert.isTrue(first.program ~= second.program, "program status is freshly detached")
  Assert.isTrue(first.program.body ~= second.program.body, "program body is freshly detached")
  Assert.equal(h.program.ticks, 7, "status reads never advance the program")
  h.controller:setCursor(112.4, 75.6)
  Assert.equal(h.program.begins, 1, "the same station retunes nothing")
  h.controller:setCursor(152, 76)
  Assert.equal(h.program.begins, 2, "a new station tunes the program once")
  h.controller:updateFixed({})
  Assert.equal(h.program.ticks, 8, "the tuning tick advances the program exactly once")
end

function T.tests.stable_and_paused_continuing_audio_survives_disposal()
  local h = harness({ x = 112, y = 76 }, 4)
  h.controller:setCursor(112, 76)
  h.audio:set("radio.music.march")
  h.controller:dispose()
  Assert.equal(h.audio.latch, 100, "continuing playback keeps its admitted latch")
  Assert.isTrue(h.audio:radioIsPlaying(), "continuing playback keeps playing")
  Assert.equal(#h.fieldAudio.finishes, 0, "stable exit never restores field music")
  Assert.equal(h.program.ends, 1, "stable exit ends the program once")
  Assert.equal(h.program.disposes, 1, "stable exit disposes the program once")
  h.controller:dispose()
  Assert.equal(h.program.ends, 1, "repeated disposal ends nothing more")
  Assert.equal(h.program.disposes, 1, "repeated disposal disposes nothing more")

  local paused = harness({ x = 112, y = 76 }, 4)
  paused.controller:setCursor(112, 76)
  paused.audio:set("radio.music.march")
  paused.audio.playing = false
  paused.controller:dispose()
  Assert.equal(paused.audio.latch, 100, "a paused stable latch persists across exit")
  Assert.equal(#paused.fieldAudio.finishes, 0, "a paused stable latch restores nothing")
end

function T.tests.finite_or_cleared_transients_restore_effective_music_once()
  local h = harness({ x = 112, y = 76 }, 42)
  h.controller:setCursor(112, 76)
  h.audio:set("radio.talk.jingle")
  h.controller:dispose()
  Assert.equal(#h.fieldAudio.finishes, 1, "a finite cue exit settles field audio once")
  Assert.equal(h.fieldAudio.finishes[1].mapMusic, 42, "the settlement restores the effective field music")
  Assert.equal(h.fieldAudio.finishes[1].kind, "transient", "the finite cue settles as a transient")
  Assert.equal(h.fieldAudio.finishes[1].tuned, true, "the settlement records the actual tuning")
  h.controller:dispose()
  Assert.equal(#h.fieldAudio.finishes, 1, "repeated disposal never restores field audio again")

  local silent = harness({ x = 112, y = 76 }, nil)
  silent.controller:setCursor(112, 76)
  silent.audio:set("radio.talk.jingle")
  silent.controller:dispose()
  Assert.equal(#silent.fieldAudio.finishes, 1, "a finite-cue exit settles once")
  Assert.isNil(silent.fieldAudio.finishes[1].mapMusic, "silence is restored as an explicit nil track")
end

function T.tests.untouched_reopen_and_reception_loss_settle_once()
  local untouched = harness({ x = 112, y = 76 }, 42)
  untouched.audio:set("radio.music.march")
  untouched.controller:dispose()
  Assert.equal(untouched.audio.latch, 100, "untouched reopen leaves retained playback untouched")
  Assert.equal(#untouched.fieldAudio.finishes, 0, "untouched reopen never settles field music")
  Assert.equal(untouched.program.ends, 1, "untouched disposal still ends its own program")

  local loss = harness({ x = 112, y = 76 }, 42)
  loss.controller:setCursor(112, 76)
  loss.audio:set("radio.talk.jingle")
  loss.controller:setCursor(128, 92)
  Assert.equal(loss.program.closes, 1, "leaving every station closes the tuned show once")
  Assert.equal(#loss.fieldAudio.finishes, 0, "reception loss stays silent inside the gear")
  loss.controller:dispose()
  Assert.equal(#loss.fieldAudio.finishes, 1, "unload after a loss restores effective music once")
  Assert.equal(loss.fieldAudio.finishes[1].restore, true, "unload restoration uses the restore path")
  Assert.equal(loss.fieldAudio.finishes[1].mapMusic, 42, "unload restoration uses the effective field music")
  loss.controller:dispose()
  Assert.equal(#loss.fieldAudio.finishes, 1, "repeated disposal never restores again")
  Assert.equal(loss.audio.latch, nil, "reception loss leaves the radio latch clear")
end

function T.tests.failed_begin_clears_the_station_and_retries_on_the_next_move()
  local h = harness({ x = 128, y = 92 }, 42)
  h.program.failBegin = true
  local ok = pcall(function()
    h.controller:setCursor(112, 76)
  end)
  Assert.isFalse(ok, "a failed program begin propagates")
  Assert.equal(h.program.begins, 1, "the failed tune was attempted once")
  Assert.equal(h.controller:status().station, 255, "a failed begin leaves no stale station behind")
  Assert.equal(h.controller:status().signal, 0, "a failed begin leaves no stale signal behind")
  h.program.failBegin = false
  h.controller:setCursor(114, 76)
  Assert.equal(h.program.begins, 2, "movement inside the failed station retries its begin")
  Assert.equal(h.controller:status().station, 0, "the retried tune opens its station")
  h.controller:dispose()
  Assert.equal(#h.fieldAudio.finishes, 1, "disposal after a failed tune restores field audio once")
  Assert.isTrue(h.fieldAudio.finishes[1].restore == true, "the failed-tune settlement uses the restore path")
  Assert.equal(h.program.disposes, 1, "disposal releases the program after failed tuning")
  h.controller:dispose()
  Assert.equal(h.program.disposes, 1, "disposal stays idempotent after a failed tune")
  Assert.deepEqual(h.state.preference, { x = 114, y = 76 }, "the accepted cursor still persists")
end

function T.tests.pad_grab_needs_cursor_proximity_and_release_never_retunes()
  local h = harness({ x = 112, y = 76 }, 42)
  local effectCount = #h.effects
  Assert.isFalse(h.controller:beginPad(152, 76), "a distant tap never teleports the cursor")
  Assert.deepEqual(h.controller:status().cursor, { x = 112, y = 76 }, "a rejected grab keeps the cursor")
  Assert.equal(h.program.begins, 0, "a rejected grab retunes nothing")
  Assert.isFalse(h.controller:movePad(152, 76), "held motion without an accepted grab never drags")
  Assert.deepEqual(h.controller:status().cursor, { x = 112, y = 76 }, "a failed grab never teleports on move")
  Assert.equal(h.program.begins, 0, "a failed grab begins nothing on move")
  Assert.equal(#h.effects, effectCount, "a grab voices no cursor tone")
  Assert.isTrue(h.controller:beginPad(116, 76), "a tap within eight pixels grabs the cursor")
  Assert.deepEqual(h.controller:status().cursor, { x = 116, y = 76 }, "the grab snaps to the tapped point")
  Assert.isTrue(h.controller:movePad(152, 76), "a held drag moves the cursor")
  Assert.equal(h.controller:status().station, 1, "the drag tunes the dragged station")
  local begins = h.program.begins
  h.controller:endPad(112, 76)
  Assert.deepEqual(h.controller:status().cursor, { x = 152, y = 76 }, "release never retunes to the release point")
  Assert.equal(h.program.begins, begins, "release begins nothing")
  Assert.isFalse(h.controller:movePad(112, 76), "motion after release never drags again")
  Assert.deepEqual(h.controller:status().cursor, { x = 152, y = 76 }, "post-release motion keeps the cursor")
end

function T.tests.key_walk_tests_the_full_endpoint_per_axis()
  local h = harness({ x = 128, y = 92 }, 42)
  h.controller:setCursor(178, 92)
  h.controller:nudge("right")
  Assert.deepEqual(
    h.controller:status().cursor,
    { x = 178, y = 92 },
    "an endpoint outside the rim blocks the whole axis step"
  )
  h.controller:nudge("down")
  Assert.deepEqual(h.controller:status().cursor, { x = 178, y = 94 }, "an inside endpoint moves the full two pixels")
end

function T.tests.held_direction_sets_walk_both_axes_at_once()
  local h = harness({ x = 128, y = 92 }, 42)
  h.controller:updateFixed({ { type = "navigate", directions = { right = true, down = true } } })
  Assert.deepEqual(
    h.controller:status().cursor,
    { x = 130, y = 94 },
    "a diagonal held set steps both axes like heldKeys"
  )
  h.controller:updateFixed({ { type = "navigate", directions = { left = true, right = true, up = true } } })
  Assert.deepEqual(
    h.controller:status().cursor,
    { x = 132, y = 92 },
    "right overwrites left and up steps alone, matching the source assignments"
  )
end

function T.tests.direct_preset_selection_snaps_and_tones()
  local h = harness({ x = 128, y = 92 }, 42)
  Assert.isNil(h.controller:status().presetSelected, "no preset marker is lit before a preset selection")
  h.controller:setPreset(0)
  Assert.equal(h.controller:status().presetSelected, 0, "a preset touch lights its own marker")
  h.controller:nudge("right")
  Assert.isNil(h.controller:status().presetSelected, "a key walk turns the preset markers off")
  h.controller:stepPreset()
  Assert.equal(h.controller:status().presetSelected, 1, "the A-key step lights the next marker")
  Assert.isTrue(h.controller:beginPad(152, 76), "a tap on the cursor grabs it")
  Assert.isNil(h.controller:status().presetSelected, "a cursor grab turns the preset markers off")
  h.controller:endPad(152, 76)
  h.controller:setPreset(0)
  Assert.deepEqual(h.controller:status().cursor, { x = 112, y = 76 }, "preset zero snaps to the first channel")
  Assert.equal(h.controller:status().station, 0, "preset zero opens the first station")
  Assert.equal(h.effects[#h.effects], "SEQ_SE_GS_GEARCURSOR", "a direct preset voices the cursor tone")
  h.controller:setPreset(2)
  Assert.deepEqual(h.controller:status().cursor, { x = 96, y = 108 }, "preset two snaps to the third channel")
  Assert.equal(h.controller:status().station, 2, "preset two opens the third station")
end

return T
