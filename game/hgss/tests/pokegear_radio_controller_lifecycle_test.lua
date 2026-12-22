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
  local fieldAudio = { effective = effective, finishes = {} }
  function fieldAudio:effectiveMusic()
    return self.effective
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
  })
  return {
    controller = controller,
    state = state,
    program = program,
    audio = audio,
    fieldAudio = fieldAudio,
    flags = liveFlags,
  }
end

function T.tests.constructor_opens_saved_cursor_without_tuning_or_audio()
  local h = harness({ x = 128, y = 128 })
  local status = h.controller:status()
  Assert.equal(status.station, 255, "the saved cursor starts no station")
  Assert.equal(status.signal, 0, "the saved cursor starts no signal")
  Assert.deepEqual(status.cursor, { x = 128, y = 128 }, "the saved position stays the cursor")
  Assert.equal(status.program.show, nil, "no program runs before tuning")
  Assert.equal(h.program.begins, 0, "construction never tunes")
  Assert.equal(h.fieldAudio.finishes[1], nil, "construction never settles audio")
end

function T.tests.set_cursor_quantizes_legal_integers_and_rejects_outside_aims()
  local h = harness({ x = 128, y = 128 })
  h.controller:setCursor(112.4, 75.6)
  local tuned = h.controller:status()
  Assert.deepEqual(tuned.cursor, { x = 112, y = 76 }, "fractional aims quantize to nearest integers")
  Assert.equal(tuned.station, 0, "an accepted fractional tune selects its station")
  Assert.equal(tuned.signal, 2, "an accepted fractional tune reads clear reception")
  Assert.equal(h.program.begins, 1, "the semantic cursor commands one tuning")

  h.controller:setCursor(127.6, 143.9)
  Assert.deepEqual(
    h.controller:status().cursor,
    { x = 128, y = 144 },
    "near-rim rounding chooses a legal integer inside the dial"
  )
  h.controller:setCursor(179.6, 92)
  Assert.deepEqual(h.controller:status().cursor, { x = 180, y = 92 }, "the inclusive rim keeps the rounded coordinate")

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
  Assert.deepEqual(h.state.preference, { x = 180, y = 92 }, "disposal persists only an integral legal cursor")
  Assert.equal(h.state.preference.x % 1, 0, "persisted x stays integral")
  Assert.equal(h.state.preference.y % 1, 0, "persisted y stays integral")
end

function T.tests.one_fixed_tick_advances_program_once_and_status_is_detached()
  local h = harness({ x = 112, y = 76 }, 4)
  h.controller:updateFixed({})
  Assert.equal(h.program.ticks, 1, "an idle child tick still advances the broadcast once")
  Assert.equal(h.program.begins, 0, "the saved cursor is never tuned by an idle tick")
  h.controller:updateFixed({})
  Assert.equal(h.program.ticks, 2, "each fixed tick advances once")
  local first = h.controller:status()
  local second = h.controller:status()
  Assert.isTrue(first ~= second, "status returns a fresh detached snapshot")
  Assert.isTrue(first.program ~= second.program, "program status is freshly detached")
  Assert.isTrue(first.program.body ~= second.program.body, "program body is freshly detached")
  Assert.equal(h.program.ticks, 2, "status reads never advance the program")
  h.controller:setCursor(112.4, 75.6)
  Assert.equal(h.program.begins, 1, "the accepted cursor tunes the program")
  h.controller:updateFixed({})
  Assert.equal(h.program.ticks, 3, "the tuning tick advances the program exactly once")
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
  h.audio:set("radio.music.jingle")
  h.controller:dispose()
  Assert.equal(#h.fieldAudio.finishes, 1, "a finite cue exit settles field audio once")
  Assert.equal(h.fieldAudio.finishes[1].mapMusic, 42, "the settlement restores the effective field music")
  Assert.equal(h.fieldAudio.finishes[1].kind, "transient", "the finite cue settles as a transient")
  Assert.equal(h.fieldAudio.finishes[1].tuned, true, "the settlement records the actual tuning")
  h.controller:dispose()
  Assert.equal(#h.fieldAudio.finishes, 1, "repeated disposal never restores field audio again")

  local silent = harness({ x = 112, y = 76 }, nil)
  silent.controller:setCursor(112, 76)
  silent.audio:set("radio.commercial")
  silent.controller:dispose()
  Assert.equal(#silent.fieldAudio.finishes, 1, "a commercial exit settles once")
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
  loss.audio:set("radio.music.jingle")
  loss.controller:setCursor(128, 92)
  Assert.equal(loss.program.closes, 1, "leaving every station closes the tuned show once")
  Assert.equal(#loss.fieldAudio.finishes, 1, "reception loss restores effective music once")
  Assert.equal(loss.fieldAudio.finishes[1].restore, true, "loss restoration uses the station-closed path")
  Assert.equal(loss.fieldAudio.finishes[1].mapMusic, 42, "loss restoration uses the effective field music")
  loss.controller:dispose()
  Assert.equal(#loss.fieldAudio.finishes, 1, "disposal after a settled loss never restores again")
  Assert.equal(loss.audio.latch, nil, "reception loss leaves the radio latch clear")
end

function T.tests.failed_begin_still_disposes_idempotently()
  local h = harness({ x = 112, y = 76 }, 42)
  h.program.failBegin = true
  local ok = pcall(function()
    h.controller:setCursor(112, 76)
  end)
  Assert.isFalse(ok, "a failed program begin propagates")
  Assert.equal(h.program.begins, 1, "the failed tune was attempted once")
  h.controller:dispose()
  Assert.equal(h.program.disposes, 1, "disposal releases the program after failed tuning")
  h.controller:dispose()
  Assert.equal(h.program.disposes, 1, "disposal stays idempotent after a failed tune")
  Assert.deepEqual(h.state.preference, { x = 112, y = 76 }, "the accepted cursor still persists")
end

return T
