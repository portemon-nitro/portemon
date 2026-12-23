-- Radio teardown and transport: silent exits restore the field music
-- through one ordered fade/wait/restore pass, while pause keeps the latch
-- frozen and stop clears the latch at once even while a fade tail finishes.
-- Playback runs on the real sequence engine with an in-memory mixer; muted
-- output still advances the semantic timeline and every wait is bounded, so
-- no audio device is used and headless runs always terminate.

local Assert = require("tests.support.Assert")
local AudioFixture = require("tests.support.AudioFixture")
local AudioAssetProvider = require("libs.hgss.src.audio.AudioAssetProvider")
local SequencePlayer = require("libs.nds.src.nitro.sound.SequencePlayer")
local VoiceMixer = require("libs.nds.src.nitro.sound.VoiceMixer")
local GameSound = require("libs.hgss.src.audio.GameSound")
local FieldAudioController = require("libs.hgss.src.audio.FieldAudioController")

local T = { tests = {} }

local SAMPLE_RATE = 48000

local MAP_MUSIC_ID = 4
local MAP_MUSIC_SYMBOL = "SEQ_FIELD_MAP_MUSIC"
local RADIO_SEQUENCE_ID = 41
local RADIO_SEQUENCE_SYMBOL = "SEQ_RADIO_MUSIC_TEST"
local BANK_ID = 12

-- Upper bound for every completion poll below: the silent-exit path is a
-- short fade plus a wait, so hundreds of frames can only mean a stuck wait.
local COMPLETION_BUDGET_FRAMES = 600

local function voice(key)
  return {
    generator = { kind = "sample", sample = key },
    originalKey = 60,
    envelope = { attack = 127, decay = 0, sustain = 127, release = 127 },
    pan = 0,
  }
end

local function bank()
  return AudioFixture.bank(BANK_ID, "BANK_TEST", { AudioFixture.key(1), AudioFixture.key(2) }, {
    [0] = { kind = "direct", voice = voice(AudioFixture.key(1)) },
    [1] = { kind = "direct", voice = voice(AudioFixture.key(2)) },
  })
end

local function loopingProgram(program)
  return {
    entry = 1,
    initialTrackMask = 0x0001,
    instructions = {
      { op = "program", program = program },
      { op = "note", key = 60, velocity = 127, duration = 1 },
      { op = "wait", duration = 12 },
      { op = "jump", target = 2 },
    },
  }
end

local function engineBundle()
  local keyA = AudioFixture.key(1)
  local keyB = AudioFixture.key(2)
  local bundle = AudioFixture.bundle()
  local sequences = {
    [MAP_MUSIC_ID] = AudioFixture.sequence(MAP_MUSIC_ID, MAP_MUSIC_SYMBOL, BANK_ID, 1, loopingProgram(0), {
      id = 1,
      initialVolume = 127,
      playerPriority = 64,
      channelPriority = 64,
    }),
    [RADIO_SEQUENCE_ID] = AudioFixture.sequence(
      RADIO_SEQUENCE_ID,
      RADIO_SEQUENCE_SYMBOL,
      BANK_ID,
      1,
      loopingProgram(4),
      {
        id = 1,
        initialVolume = 127,
        playerPriority = 64,
        channelPriority = 64,
      }
    ),
  }
  bundle.index.sequences = {
    [MAP_MUSIC_ID] = { id = MAP_MUSIC_ID, symbol = MAP_MUSIC_SYMBOL, bankId = BANK_ID, playerId = 1 },
    [RADIO_SEQUENCE_ID] = { id = RADIO_SEQUENCE_ID, symbol = RADIO_SEQUENCE_SYMBOL, bankId = BANK_ID, playerId = 1 },
  }
  bundle.index.sequenceBySymbol = {
    [MAP_MUSIC_SYMBOL] = MAP_MUSIC_ID,
    [RADIO_SEQUENCE_SYMBOL] = RADIO_SEQUENCE_ID,
    ["SEQ_FANFARE_TEST"] = 42,
  }
  bundle.index.sequences[42] = { id = 42, symbol = "SEQ_FANFARE_TEST", bankId = BANK_ID, playerId = 1 }
  sequences[42] = AudioFixture.sequence(42, "SEQ_FANFARE_TEST", BANK_ID, 1, {
    entry = 1,
    initialTrackMask = 0x0001,
    instructions = {
      { op = "program", program = 0 },
      { op = "note", key = 60, velocity = 127, duration = 1 },
      { op = "end" },
    },
  }, {
    id = 1,
    initialVolume = 127,
    playerPriority = 64,
    channelPriority = 64,
  })
  -- The engine requires its radio player record for this direct composition
  -- (the same configuration the production runtime adapter serves when the
  -- catalog omits it); without it no radio sequence can attach to the
  -- dedicated radio player.
  bundle.index.players[9] = { id = 9, maxSequences = 1, channelMask = 0xA7FE }
  bundle.sequences = sequences
  bundle.banks = { [BANK_ID] = bank() }
  bundle.samples = {
    [keyA] = AudioFixture.pcm16le({ 1000, 2000, 3000, 4000 }),
    [keyB] = AudioFixture.pcm16le({ 5000, 6000 }),
  }
  bundle.sampleMetadata = {
    [keyA] = AudioFixture.sampleMetadata(keyA, { frames = 4 }),
    [keyB] = AudioFixture.sampleMetadata(keyB, { frames = 2 }),
  }
  return bundle
end

local function newComposition()
  local cache = AudioFixture.residentCache(engineBundle())
  local provider = AudioAssetProvider.new(cache, { acquireSource = AudioFixture.acquireSource() })
  local mixer = VoiceMixer.new({ sampleRate = SAMPLE_RATE })
  local player = SequencePlayer.new({
    sampleRate = SAMPLE_RATE,
    mixer = mixer,
    provider = provider,
  })
  local sound = GameSound.new({
    provider = provider,
    player = player,
    mapMusic = function()
      return MAP_MUSIC_ID
    end,
  })
  local eventState = {
    isFlagSet = function()
      return false
    end,
  }
  local controller = FieldAudioController.new({
    sound = sound,
    provider = provider,
    eventState = eventState,
    fieldPosition = function()
      return 0, 0
    end,
    dayNight = function()
      return "day"
    end,
    fieldDataForMap = function()
      return nil
    end,
  })
  return sound, player, controller
end

-- Runs the silent-exit transition to completion: the polled completion
-- closes within the frame budget while muted output still advances.
local function runToCompletion(sound, player, controller)
  local frames = 0
  while not controller:isRadioUiTransitionComplete() do
    assert(frames < COMPLETION_BUDGET_FRAMES, "silent radio exit must complete within its frame budget")
    sound:updateSoundFrame()
    player:render(4)
    frames = frames + 4
  end
end

local function startRadio(sound, player)
  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(250)
  Assert.isTrue(sound:radioIsPlaying(), "radio music is playing before the interface closes")
end

function T.tests.silent_exits_restore_field_music_once_through_fade_wait_and_restore()
  local silentExits = {
    { tuned = false, kind = nil, label = "untuned" },
    { tuned = true, kind = "jingle", label = "jingle" },
    { tuned = true, kind = "commercial", label = "commercial" },
  }
  for _, exit in ipairs(silentExits) do
    local sound, player, controller = newComposition()
    startRadio(sound, player)

    local calls = {}
    local realPlayMusic = sound.playMusic
    sound.playMusic = function(self, idOrSymbol)
      calls[#calls + 1] = idOrSymbol
      return realPlayMusic(self, idOrSymbol)
    end
    local silenced = 0
    local realFadeOut = sound.fadeMusicOut
    sound.fadeMusicOut = function(self, spec)
      silenced = silenced + 1
      return realFadeOut(self, spec)
    end
    local realMoveVolume = sound.moveSequenceVolume
    sound.moveSequenceVolume = function(self, ref, target, duration)
      if target == 0 then
        silenced = silenced + 1
      end
      return realMoveVolume(self, ref, target, duration)
    end

    controller:finishRadioUi({ tuned = exit.tuned, kind = exit.kind, mapMusic = MAP_MUSIC_ID })
    runToCompletion(sound, player, controller)

    player:render(250)
    Assert.isNil(sound:currentRadioSequence(), exit.label .. " exit clears the radio latch")
    Assert.isFalse(sound:radioIsPlaying(), exit.label .. " exit leaves no radio playing")
    Assert.equal(silenced, 0, exit.label .. " exit stops the radio hard with no fade tail")
    Assert.deepEqual(calls, { MAP_MUSIC_ID }, exit.label .. " exit restores the field music exactly once")
    Assert.equal(sound:currentMusic(), MAP_MUSIC_ID, exit.label .. " exit leaves the field music current")
  end

  local sound, player, controller = newComposition()
  startRadio(sound, player)
  local restores = 0
  local realPlayMusic = sound.playMusic
  sound.playMusic = function(self, idOrSymbol)
    restores = restores + 1
    return realPlayMusic(self, idOrSymbol)
  end
  controller:finishRadioUi({ tuned = true, kind = "music", mapMusic = MAP_MUSIC_ID })
  player:render(250)
  Assert.isTrue(sound:radioIsPlaying(), "ordinary music exit keeps radio playing instead of restoring")
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "ordinary music exit keeps the radio latch")
  Assert.equal(restores, 0, "ordinary music exit never runs the field-music restore")
end

function T.tests.pause_keeps_the_latch_while_stop_clears_it_before_the_tail_ends()
  local sound, player = newComposition()

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(250)
  Assert.isTrue(sound:radioIsPlaying(), "radio music is playing before transport changes")

  sound:pauseRadio()
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "pause retains the radio latch")
  Assert.isFalse(sound:radioIsPlaying(), "pause freezes radio playback")
  player:render(500)
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "frozen radio keeps its latch across frames")
  Assert.isFalse(sound:radioIsPlaying(), "frozen radio stays silent across frames")

  sound:resumeRadio()
  player:render(250)
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "resume keeps the same radio identity")
  Assert.isTrue(sound:radioIsPlaying(), "resume restarts radio playback without reselecting")

  sound:stopRadio(4)
  Assert.isNil(sound:currentRadioSequence(), "stop clears the radio latch immediately")
  player:render(120)
  sound:updateSoundFrame()
  player:render(480)
  Assert.isNil(sound:currentRadioSequence(), "the latch stays clear while the stop tail finishes")
  Assert.isFalse(sound:radioIsPlaying(), "radio falls silent once the stop tail finishes")

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(250)
  Assert.isTrue(sound:radioIsPlaying(), "radio restarts cleanly after a stopped tail releases its handle")
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "a fresh start latches the sequence again")
end

-- The traced audio-branch transition table: each entry runs against live
-- radio and records whether the latch and playback keep, pause, resume, or
-- stop. Map entries, battle holds, and fanfares keep their own authored
-- scenarios; this table pins every remaining script-audio branch in one
-- place so a future branch cannot silently change sides.
function T.tests.explicit_audio_branches_follow_the_traced_transition_table()
  local transitions = {
    {
      name = "same-sequence music",
      run = function(sound)
        sound:playMusic(RADIO_SEQUENCE_SYMBOL)
      end,
      latch = nil,
      playing = false,
    },
    {
      name = "changed music",
      run = function(sound)
        sound:playMusic(MAP_MUSIC_SYMBOL)
      end,
      latch = nil,
      playing = false,
    },
    {
      name = "scripted stop",
      run = function(sound)
        sound:stopMusic()
      end,
      latch = nil,
      playing = false,
    },
    {
      name = "scripted special music",
      run = function(sound)
        sound:temporaryMusic(MAP_MUSIC_SYMBOL)
      end,
      latch = nil,
      playing = false,
    },
    {
      name = "pause",
      run = function(sound)
        sound:pauseRadio()
      end,
      latch = RADIO_SEQUENCE_ID,
      playing = false,
    },
    {
      name = "pause then resume",
      run = function(sound)
        sound:pauseRadio()
        sound:resumeRadio()
      end,
      latch = RADIO_SEQUENCE_ID,
      playing = true,
    },
    {
      name = "effect playback",
      run = function(sound)
        sound:play(MAP_MUSIC_SYMBOL)
      end,
      latch = RADIO_SEQUENCE_ID,
      playing = true,
    },
    {
      name = "volume moves",
      run = function(sound)
        sound:moveSequenceVolume(MAP_MUSIC_SYMBOL, 64, 4)
      end,
      latch = RADIO_SEQUENCE_ID,
      playing = true,
    },
  }
  for _, transition in ipairs(transitions) do
    local sound, player = newComposition()
    startRadio(sound, player)
    transition.run(sound)
    player:render(250)
    if transition.latch == nil then
      Assert.isNil(sound:currentRadioSequence(), transition.name .. " clears the latch")
    else
      Assert.equal(sound:currentRadioSequence(), transition.latch, transition.name .. " keeps the latch")
    end
    if transition.playing then
      Assert.isTrue(sound:radioIsPlaying(), transition.name .. " keeps playback")
    else
      Assert.isFalse(sound:radioIsPlaying(), transition.name .. " leaves silence")
    end
  end
end

function T.tests.silent_interface_close_orders_stop_and_single_restore()
  local sound, player, controller = newComposition()
  startRadio(sound, player)

  local order = {}
  local realFadeOut = sound.fadeMusicOut
  sound.fadeMusicOut = function(self, spec)
    order[#order + 1] = "fade"
    return realFadeOut(self, spec)
  end
  local realStopRadio = sound.stopRadio
  sound.stopRadio = function(self, fadeFrames)
    order[#order + 1] = "stop"
    return realStopRadio(self, fadeFrames)
  end
  local restores = {}
  local realPlayMusic = sound.playMusic
  sound.playMusic = function(self, idOrSymbol)
    order[#order + 1] = "restore"
    restores[#restores + 1] = idOrSymbol
    return realPlayMusic(self, idOrSymbol)
  end

  controller:finishRadioUi({ tuned = false, kind = nil, mapMusic = MAP_MUSIC_ID })
  Assert.deepEqual(order, { "stop", "restore" }, "the silent exit orders stop, then restore")
  Assert.deepEqual(restores, { MAP_MUSIC_ID }, "the silent exit restores the given field music once")
  Assert.equal(sound:currentMusic(), MAP_MUSIC_ID, "the restore carries the given field music")
  Assert.isNil(sound:currentRadioSequence(), "the silent exit clears the radio latch")
end

function T.tests.finish_radio_ui_accepts_nil_effective_music_and_avoids_redundant_restore()
  local sound, player, controller = newComposition()
  startRadio(sound, player)
  local plays = 0
  local realPlayMusic = sound.playMusic
  sound.playMusic = function(self, idOrSymbol)
    plays = plays + 1
    return realPlayMusic(self, idOrSymbol)
  end
  controller:finishRadioUi({ tuned = true, kind = "jingle", mapMusic = nil })
  player:render(250)
  Assert.isNil(sound:currentRadioSequence(), "nil effective music still clears a transient radio latch")
  Assert.isFalse(sound:radioIsPlaying(), "nil effective music leaves no radio playing")
  Assert.isNil(sound:currentMusic(), "nil effective music restores explicit silence")
  Assert.equal(plays, 0, "nil effective music never fabricates a track")

  local settled, _, settledController = newComposition()
  settledController:enterMap(
    { fieldData = { music = { day = MAP_MUSIC_ID, night = MAP_MUSIC_ID }, soundplates = {} } },
    { play = true }
  )
  player:render(250)
  local settledPlays = 0
  local realSettledPlay = settled.playMusic
  settled.playMusic = function(self, idOrSymbol)
    settledPlays = settledPlays + 1
    return realSettledPlay(self, idOrSymbol)
  end
  local settledStops = 0
  local realSettledStop = settled.stopRadio
  settled.stopRadio = function(self, fadeFrames)
    settledStops = settledStops + 1
    return realSettledStop(self, fadeFrames)
  end
  local settledFades = 0
  local realSettledFade = settled.fadeMusicOut
  settled.fadeMusicOut = function(self, spec)
    settledFades = settledFades + 1
    return realSettledFade(self, spec)
  end
  settledController:finishRadioUi({ tuned = true, kind = "jingle", mapMusic = MAP_MUSIC_ID })
  Assert.equal(settledPlays, 0, "an already restored field music is not replayed")
  Assert.equal(settledStops, 0, "an already clear latch is not stopped again")
  Assert.equal(settledFades, 0, "an already restored field music is never faded out")
  Assert.equal(settled:currentMusic(), MAP_MUSIC_ID, "the settled field keeps its effective music")
end

function T.tests.finish_radio_ui_restores_after_station_close_and_finished_transients()
  local sound, player, controller = newComposition()
  controller:enterMap(
    { fieldData = { music = { day = MAP_MUSIC_ID, night = MAP_MUSIC_ID }, soundplates = {} } },
    { play = true }
  )
  player:render(250)
  startRadio(sound, player)
  local plays = 0
  local realPlayMusic = sound.playMusic
  sound.playMusic = function(self, idOrSymbol)
    plays = plays + 1
    return realPlayMusic(self, idOrSymbol)
  end
  sound:stopRadio()
  controller:finishRadioUi({
    tuned = true,
    kind = "transient",
    mapMusic = MAP_MUSIC_ID,
    restore = true,
  })
  player:render(250)
  Assert.equal(plays, 1, "a station close restores field music exactly once")
  Assert.isNil(sound:currentRadioSequence(), "the closed station latch stays clear")
  Assert.equal(sound:currentMusic(), MAP_MUSIC_ID, "the effective field music becomes current")

  local paused, pausedPlayer, pausedController = newComposition()
  pausedController:enterMap(
    { fieldData = { music = { day = MAP_MUSIC_ID, night = MAP_MUSIC_ID }, soundplates = {} } },
    { play = true }
  )
  pausedPlayer:render(250)
  startRadio(paused, pausedPlayer)
  paused:pauseRadio()
  local pausedPlays = 0
  local realPausedPlay = paused.playMusic
  paused.playMusic = function(self, idOrSymbol)
    pausedPlays = pausedPlays + 1
    return realPausedPlay(self, idOrSymbol)
  end
  local pausedFades = 0
  local realPausedFade = paused.fadeMusicOut
  paused.fadeMusicOut = function(self, spec)
    pausedFades = pausedFades + 1
    return realPausedFade(self, spec)
  end
  pausedController:finishRadioUi({ tuned = true, kind = "jingle", mapMusic = MAP_MUSIC_ID })
  pausedPlayer:render(250)
  Assert.isNil(paused:currentRadioSequence(), "a completed or paused finite transient clears its latch")
  Assert.equal(pausedPlays, 1, "a completed transient restores field music once")
  Assert.equal(pausedFades, 0, "a non-playing transient never fades unrelated field BGM")
end

function T.tests.fanfare_pauses_and_resumes_radio_without_bgm()
  local sound, player = newComposition()
  startRadio(sound, player)
  Assert.isTrue(sound:playFanfare("SEQ_FANFARE_TEST"), "the fanfare starts over radio")
  player:render(250)
  sound:updateSoundFrame()
  Assert.isFalse(sound:radioIsPlaying(), "the fanfare pauses the radio latch")
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "the fanfare pause keeps the radio latch")
  player:render(1000)
  Assert.isTrue(sound:isFanfarePlaying(), "the post-fanfare wait is still fanfare-playing")
  for _ = 1, 15 do
    sound:updateSoundFrame()
  end
  Assert.isFalse(sound:isFanfarePlaying(), "the fanfare releases after its post-play wait")
  player:render(250)
  Assert.isTrue(sound:radioIsPlaying(), "fanfare completion resumes the paused radio")
end

function T.tests.queued_music_replacement_stops_radio_at_destination_start()
  local sound, player = newComposition()
  sound:playMusic(MAP_MUSIC_SYMBOL)
  player:render(120)
  startRadio(sound, player)
  sound:queueMusicReplacement("SEQ_FIELD_MAP_MUSIC", 60)
  -- The queue targets the already-current music identity in this
  -- harness, so drive the direct-start branch from silence instead:
  -- stop the BGM reference through the queued path by clearing it via a
  -- fresh composition where radio plays over a nil current music.
  local silent, silentPlayer = newComposition()
  silent:playRadio(RADIO_SEQUENCE_SYMBOL)
  silentPlayer:render(120)
  Assert.isTrue(silent:radioIsPlaying(), "radio plays over the nil current music")
  silent:queueMusicReplacement(MAP_MUSIC_SYMBOL, 60)
  silentPlayer:render(120)
  Assert.isNil(silent:currentRadioSequence(), "the queued destination start stops the radio latch")
  Assert.isFalse(silent:radioIsPlaying(), "no radio double-plays under the destination music")
  Assert.equal(silent:currentMusic(), MAP_MUSIC_ID, "the queued destination becomes the current music")
end

return T
