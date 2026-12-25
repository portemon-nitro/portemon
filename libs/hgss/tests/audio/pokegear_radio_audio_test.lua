-- Radio audio routing: the radio show plays through the dedicated radio
-- player without mutating the borrowed generated records. Starting radio
-- builds a detached routing record (radio player, radio priority) that keeps
-- the original sequence bank, program, and initial volume, while the cached
-- sequence keeps its ordinary player binding and the ordinary playback path
-- for the same base sequence is unchanged. Playback runs on the real
-- sequence engine with an in-memory mixer; no audio device is used.

local Assert = require("tests.support.Assert")
local AudioFixture = require("tests.support.AudioFixture")
local AudioAssetProvider = require("libs.hgss.src.audio.AudioAssetProvider")
local SequencePlayer = require("libs.nds.src.nitro.sound.SequencePlayer")
local VoiceMixer = require("libs.nds.src.nitro.sound.VoiceMixer")
local GameSound = require("libs.hgss.src.audio.GameSound")

local T = {}

local SAMPLE_RATE = 48000

-- Source radio player configuration: logical player 9, priority 65, one
-- simultaneous radio sequence, channels masked to 0xA7FE.
local RADIO_PLAYER_ID = 9
local RADIO_PRIORITY = 65
local RADIO_MAX_SEQUENCES = 1
local RADIO_CHANNEL_MASK = 0xA7FE

local RADIO_SEQUENCE_ID = 41
local RADIO_SEQUENCE_SYMBOL = "SEQ_RADIO_MUSIC_TEST"
local RADIO_BANK_ID = 12

local function voice(key)
  return {
    generator = { kind = "sample", sample = key },
    originalKey = 60,
    envelope = { attack = 127, decay = 0, sustain = 127, release = 127 },
    pan = 0,
  }
end

local function bank()
  return AudioFixture.bank(12, "BANK_TEST", { AudioFixture.key(1), AudioFixture.key(2) }, {
    [0] = { kind = "direct", voice = voice(AudioFixture.key(1)) },
    [1] = { kind = "direct", voice = voice(AudioFixture.key(2)) },
  })
end

local function loopingProgram()
  return {
    entry = 1,
    initialTrackMask = 0x0001,
    instructions = {
      { op = "program", program = 4 },
      { op = "note", key = 60, velocity = 96, duration = 24 },
      { op = "wait", duration = 12 },
      { op = "jump", target = 2 },
    },
  }
end

-- The production HGSS runtime supplies the radio player record through its
-- local audio provider adapter; this synthetic archive carries the same
-- record shape so the routing contract is provable without an audio device.
local function engineBundle()
  local keyA = AudioFixture.key(1)
  local keyB = AudioFixture.key(2)
  local bundle = AudioFixture.bundle()
  local radioSequence =
    AudioFixture.sequence(RADIO_SEQUENCE_ID, RADIO_SEQUENCE_SYMBOL, RADIO_BANK_ID, 1, loopingProgram(), {
      id = 1,
      initialVolume = 127,
      playerPriority = 64,
      channelPriority = 64,
    })
  bundle.index.sequences[RADIO_SEQUENCE_ID] =
    { id = RADIO_SEQUENCE_ID, symbol = RADIO_SEQUENCE_SYMBOL, bankId = RADIO_BANK_ID, playerId = 1 }
  bundle.index.sequenceBySymbol[RADIO_SEQUENCE_SYMBOL] = RADIO_SEQUENCE_ID
  bundle.index.players[RADIO_PLAYER_ID] =
    { id = RADIO_PLAYER_ID, maxSequences = RADIO_MAX_SEQUENCES, channelMask = RADIO_CHANNEL_MASK }
  bundle.sequences[RADIO_SEQUENCE_ID] = radioSequence
  bundle.banks[RADIO_BANK_ID] = bank()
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
  local sound = GameSound.new({ provider = provider, player = player })
  return sound, player, provider
end

function T.radio_routes_through_dedicated_player_without_mutating_cached_assets()
  local sound, player, provider = newComposition()

  local cached = provider:sequence(RADIO_SEQUENCE_SYMBOL)
  local cachedPlayerId = cached.player.id
  local cachedPriority = cached.player.playerPriority
  local cachedVolume = cached.player.initialVolume
  local cachedBankId = cached.bankId

  local radioConfig = provider:player(RADIO_PLAYER_ID)
  Assert.equal(radioConfig.maxSequences, RADIO_MAX_SEQUENCES, "radio player carries one sequence slot")
  Assert.equal(radioConfig.channelMask, RADIO_CHANNEL_MASK, "radio player carries the radio channel mask")

  local started = {}
  local realPlay = player.play
  player.play = function(self, handle, sequence, bank)
    started[#started + 1] = sequence
    return realPlay(self, handle, sequence, bank)
  end

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  Assert.equal(#started, 1, "starting radio starts one engine sequence")
  local routed = started[1]
  Assert.equal(routed.player.id, RADIO_PLAYER_ID, "radio starts on the dedicated radio player")
  Assert.equal(routed.player.playerPriority, RADIO_PRIORITY, "radio starts at radio priority")
  Assert.equal(routed.bankId, cachedBankId, "radio keeps the original sequence bank identity")
  Assert.equal(
    routed.player.initialVolume,
    cachedVolume,
    "radio keeps the sequence's own initial volume; 65 is only the player priority"
  )
  Assert.deepEqual(routed.program, cached.program, "radio keeps the immutable program")

  local fresh = provider:sequence(RADIO_SEQUENCE_SYMBOL)
  Assert.equal(fresh.player.id, cachedPlayerId, "cached sequence keeps its ordinary player binding")
  Assert.equal(fresh.player.playerPriority, cachedPriority, "cached sequence keeps its ordinary priority")

  player:render(250)
  Assert.isTrue(player:isPlayerPlaying(RADIO_PLAYER_ID), "radio is audible on the radio player headlessly")
  Assert.isTrue(sound:radioIsPlaying(), "radio liveness reports the active radio handle")
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "radio latch reports the selected sequence")

  sound:playMusic(RADIO_SEQUENCE_SYMBOL)
  player:render(250)
  Assert.isTrue(
    player:isPlayerPlaying(cachedPlayerId),
    "the ordinary path for the same base sequence still uses its own player"
  )
  Assert.isFalse(player:isPlayerPlaying(RADIO_PLAYER_ID), "ordinary playback stops the radio handle like PlayBGM")
  Assert.isNil(sound:currentRadioSequence(), "ordinary playback clears the radio latch even for the same sequence")
  local afterOrdinary = provider:sequence(RADIO_SEQUENCE_SYMBOL)
  Assert.equal(afterOrdinary.player.id, cachedPlayerId, "ordinary playback leaves cached metadata unchanged")
end

function T.radio_explicit_restart_restarts_the_engine_sequence()
  local sound, player = newComposition()

  local starts = 0
  local realPlay = player.play
  player.play = function(self, handle, sequence, bank)
    starts = starts + 1
    return realPlay(self, handle, sequence, bank)
  end

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(250)
  Assert.isTrue(sound:radioIsPlaying(), "radio is playing before the retune")

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(250)
  Assert.equal(starts, 2, "an explicit same-sequence start restarts the engine sequence")
  Assert.isTrue(sound:radioIsPlaying(), "the same station keeps playing across the restart")
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "the same station keeps its latch")
end

local BROKEN_SEQUENCE_ID = 43
local BROKEN_SEQUENCE_SYMBOL = "SEQ_RADIO_BROKEN_TEST"
local MISSING_BANK_ID = 99

local function brokenBundle()
  local bundle = engineBundle()
  bundle.index.sequences[BROKEN_SEQUENCE_ID] =
    { id = BROKEN_SEQUENCE_ID, symbol = BROKEN_SEQUENCE_SYMBOL, bankId = MISSING_BANK_ID, playerId = 1 }
  bundle.index.sequenceBySymbol[BROKEN_SEQUENCE_SYMBOL] = BROKEN_SEQUENCE_ID
  bundle.sequences[BROKEN_SEQUENCE_ID] =
    AudioFixture.sequence(BROKEN_SEQUENCE_ID, BROKEN_SEQUENCE_SYMBOL, MISSING_BANK_ID, 1, loopingProgram(), {
      id = 1,
      initialVolume = 127,
      playerPriority = 64,
      channelPriority = 64,
    })
  return bundle
end

function T.radio_start_with_a_missing_bank_stops_music_before_resolving()
  local broken = AudioFixture.residentCache(brokenBundle())
  local provider = AudioAssetProvider.new(broken, { acquireSource = AudioFixture.acquireSource() })
  local mixer = VoiceMixer.new({ sampleRate = SAMPLE_RATE })
  local player = SequencePlayer.new({
    sampleRate = SAMPLE_RATE,
    mixer = mixer,
    provider = provider,
  })
  local sound = GameSound.new({ provider = provider, player = player })

  sound:playMusic(RADIO_SEQUENCE_SYMBOL)
  player:render(120)

  Assert.throws(function()
    sound:playRadio(BROKEN_SEQUENCE_SYMBOL)
  end, "a missing radio bank is an attributed failure")
  Assert.isNil(sound:currentRadioSequence(), "a failed radio start latches nothing")
  Assert.isFalse(sound:radioIsPlaying(), "a failed radio start plays nothing")
  Assert.isFalse(player:isPlayerPlaying(RADIO_PLAYER_ID), "a failed radio start attaches no radio instance")
  Assert.equal(sound:currentMusic(), RADIO_SEQUENCE_ID, "a failed radio start retains the committed music reference")
  Assert.isFalse(
    player:isPlayerPlaying(1),
    "a failed radio start stops the audible BGM first, like SndRadio_StartSeq's StopMusic"
  )

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(250)
  Assert.isTrue(sound:radioIsPlaying(), "radio still starts cleanly after a failed acquisition")
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "the later start latches its own sequence")
end

function T.radio_handle_is_acquired_once_and_survives_stop_cycles()
  local sound, player = newComposition()

  local handles = 0
  local realCreateHandle = player.createHandle
  player.createHandle = function(self)
    handles = handles + 1
    return realCreateHandle(self)
  end

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(120)
  sound:stopRadio()
  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(120)
  sound:stopRadio(4)
  sound:updateSoundFrame()
  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  player:render(120)
  Assert.equal(handles, 1, "every radio start reuses the one runtime handle")
  Assert.isTrue(sound:radioIsPlaying(), "the reused handle plays after stop cycles")
  Assert.equal(sound:currentRadioSequence(), RADIO_SEQUENCE_ID, "the reused handle latches again")

  sound:stopRadio()
  sound:stopRadio()
  Assert.isNil(sound:currentRadioSequence(), "repeated stops stay clear")
  Assert.isFalse(sound:radioIsPlaying(), "repeated stops stay silent")
end

function T.radio_stop_tail_completes_on_the_semantic_timeline_without_output()
  local sound, player = newComposition()

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  Assert.isTrue(player:isPlayerPlaying(RADIO_PLAYER_ID), "radio attaches without any rendered output")

  sound:stopRadio(4)
  Assert.isNil(sound:currentRadioSequence(), "stop clears the latch before the tail")
  Assert.isTrue(player:isPlayerPlaying(RADIO_PLAYER_ID), "the faded instance is still attached mid-tail")

  for _ = 1, 4 do
    sound:updateSoundFrame()
  end
  Assert.isFalse(player:isPlayerPlaying(RADIO_PLAYER_ID), "the tail retires the instance on sound frames alone")
  Assert.isFalse(sound:radioIsPlaying(), "radio is silent once the tail finishes")
end

-- The supplied radio role binding resolves every current broadcast role
-- against normalized content compiled and staged through the ordinary audio
-- writer: the Pokegear closure demands exactly the required deduplicated
-- banks, the real provider resolves each canonical sequence and bank, and the
-- real player admits every role with its finite or continuing behavior while
-- leaving the canonical audio index free of role aliases.
function T.supplied_radio_role_bindings_play_every_required_role_through_staged_content()
  local AudioCache = require("libs.assets.src.audio.AudioCache")
  local AudioRuntime = require("libs.hgss.src.audio.AudioRuntime")
  local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
  local RadioAudioFixture = require("tests.support.RadioAudioFixture")
  local Music = require("game.hgss.src.pokegear.radio.Music")

  local binding = RadioAudioFixture.binding()
  local planIndex = RadioAudioFixture.index()
  local fieldOptions = {
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    fieldPosition = function()
      return 0, 0
    end,
    dayNight = function()
      return "day"
    end,
    fieldDataForMap = function()
      return nil
    end,
  }
  local function compose(cache)
    return AudioRuntime.compose({
      cacheFs = cache,
      outputRate = SAMPLE_RATE,
      acquireSource = AudioFixture.acquireSource(),
      field = fieldOptions,
    })
  end

  RadioAudioFixture.withBinding(binding, function()
    local dependencies, complete =
      ArtifactJobs.dependencies("pokegear", "global", { audioPlan = { index = planIndex } })
    Assert.isTrue(complete, "the pokegear audio closure is complete against the supplied binding and adopted index")
    local requiredBanks = {}
    for _, job in ipairs(dependencies) do
      if job.kind == "audio-bank" then
        requiredBanks[#requiredBanks + 1] = tonumber(job.key)
      end
    end
    table.sort(requiredBanks)
    Assert.isTrue(#requiredBanks > 0, "the pokegear closure demands the radio content banks before playback")
    for _, bankId in ipairs(requiredBanks) do
      Assert.isTrue(
        bankId ~= RadioAudioFixture.FIELD_MUSIC_BANK_ID,
        "the radio closure never demands the unrelated field-music bank"
      )
    end

    -- Cold cache: the catalog is staged but no bank closure is ready, so a
    -- required role's canonical sequence cannot play and latches nothing.
    local cold = RadioAudioFixture.stageContent({ catalogOnly = true })
    local coldRuntime = compose(cold.reader)
    local coldOk, coldErr =
      pcall(coldRuntime.fieldService.playRadio, coldRuntime.fieldService, binding[Music.MARCH_SEQUENCE])
    Assert.isFalse(coldOk, "a required radio sequence cannot play before its bank is staged: " .. tostring(coldErr))
    Assert.isNil(coldRuntime.fieldService:currentRadioSequence(), "a missing bank leaves the radio latch clear")
    coldRuntime:dispose()

    -- Warm cache: the catalog plus exactly the closure banks are staged and
    -- every required role resolves and plays through the real provider/player.
    local warm = RadioAudioFixture.stageContent({ bankIds = requiredBanks })
    local stagedIndex = assert(warm.reader:loadLua(AudioCache.indexPath()), "the staged catalog publishes its index")
    for _, role in ipairs(RadioAudioFixture.roleKeys()) do
      Assert.isNil(stagedIndex.sequenceBySymbol[role], "the staged canonical index carries no role alias: " .. role)
    end
    local provider = AudioAssetProvider.new(warm.reader, { acquireSource = AudioFixture.acquireSource() })
    local warmRuntime = compose(warm.reader)
    local sound, player, controller = warmRuntime.sound, warmRuntime.renderer, warmRuntime.fieldService
    Assert.isTrue(
      type(controller.currentRadioSymbol) == "function",
      "the field audio facade exposes the canonical radio symbol behind its numeric latch"
    )

    for _, role in ipairs(RadioAudioFixture.roleKeys()) do
      local canonical = binding[role]
      local expectedId = assert(
        planIndex.sequenceBySymbol[canonical],
        "the supplied binding names an indexed canonical sequence for " .. role
      )
      local expectedBankId =
        assert(planIndex.sequences[expectedId].bankId, "the canonical sequence for " .. role .. " names its bank")
      local sequence = provider:sequence(canonical)
      Assert.equal(sequence.id, expectedId, role .. " resolves its canonical sequence id")
      Assert.equal(sequence.bankId, expectedBankId, role .. " resolves its canonical sequence bank")
      Assert.equal(provider:bank(expectedBankId).id, expectedBankId, role .. " resolves its real bank")

      Assert.isTrue(controller:playRadio(canonical), role .. " is admitted by the real player")
      if RadioAudioFixture.isFinite(role) then
        local frames = 0
        while controller:radioIsPlaying() do
          Assert.isTrue(frames < 900, "finite role " .. role .. " completes within its frame budget")
          sound:updateSoundFrame()
          player:render(4)
          frames = frames + 4
        end
        Assert.isFalse(controller:radioIsPlaying(), "finite role " .. role .. " stops naturally")
      else
        player:render(120)
        Assert.isTrue(controller:radioIsPlaying(), "continuing role " .. role .. " keeps playing")
      end
      Assert.equal(controller:currentRadioSequence(), expectedId, role .. " latches its numeric sequence")
      Assert.equal(controller:currentRadioSymbol(), canonical, role .. " latches its canonical symbol")
      controller:stopRadio()
      Assert.isNil(controller:currentRadioSequence(), role .. " stop clears the numeric latch")
      Assert.isNil(controller:currentRadioSymbol(), role .. " stop clears the canonical symbol")
    end

    local marchCanonical = binding[Music.MARCH_SEQUENCE]
    local marchId = planIndex.sequenceBySymbol[marchCanonical]
    Assert.isTrue(controller:playRadio(marchId), "a canonical numeric reference still plays")
    player:render(120)
    Assert.isTrue(controller:radioIsPlaying(), "the canonical numeric reference is playing")
    Assert.equal(controller:currentRadioSequence(), marchId, "the canonical numeric reference latches its id")
    Assert.equal(
      controller:currentRadioSymbol(),
      marchCanonical,
      "the canonical numeric reference resolves the same canonical symbol"
    )
    controller:stopRadio()
    warmRuntime:dispose()
  end)
end

function T.radio_symbol_latch_follows_admission_pause_and_stop_without_provider_io()
  local sound, player, provider = newComposition()
  Assert.isNil(sound:currentRadioSymbol(), "no symbol exists before a radio start")
  local sequenceCalls = 0
  local realSequence = provider.sequence
  provider.sequence = function(self, reference)
    sequenceCalls = sequenceCalls + 1
    return realSequence(self, reference)
  end

  Assert.isTrue(sound:playRadio(RADIO_SEQUENCE_SYMBOL), "the radio sequence is admitted")
  player:render(120)
  Assert.equal(sound:currentRadioSymbol(), RADIO_SEQUENCE_SYMBOL, "admission latches the canonical symbol")
  local callsAfterAdmission = sequenceCalls
  Assert.equal(sound:currentRadioSymbol(), RADIO_SEQUENCE_SYMBOL, "repeated symbol reads keep the canonical identity")
  Assert.equal(sequenceCalls, callsAfterAdmission, "reading the symbol never resolves or loads the sequence asset")

  sound:pauseRadio()
  Assert.equal(sound:currentRadioSymbol(), RADIO_SEQUENCE_SYMBOL, "pausing keeps the canonical symbol")
  sound:resumeRadio()
  Assert.equal(sound:currentRadioSymbol(), RADIO_SEQUENCE_SYMBOL, "resuming keeps the canonical symbol")

  sound:playRadio(RADIO_SEQUENCE_SYMBOL)
  Assert.equal(sound:currentRadioSymbol(), RADIO_SEQUENCE_SYMBOL, "same-id admission keeps the canonical symbol")
  Assert.equal(sequenceCalls, callsAfterAdmission + 1, "same-id admission resolves the requested sequence once")

  sound:stopRadio(4)
  Assert.isNil(sound:currentRadioSymbol(), "a fade stop clears the canonical symbol at once")
  Assert.isNil(sound:currentRadioSequence(), "a fade stop clears the numeric latch at once")
  sound:stopRadio()
  Assert.isNil(sound:currentRadioSymbol(), "repeated stops stay clear")

  Assert.throws(function()
    sound:playRadio("SEQ_RADIO_MISSING_TEST")
  end, "an unknown radio sequence is rejected")
  Assert.isNil(sound:currentRadioSymbol(), "a rejected request never yields a new semantic identity")
end

return { tests = T }
