-- Live radio settlement through the real field composition: an accepted
-- continuing broadcast survives losing focus, leaving the pocket gear and an
-- untouched reopen; a finite tune-in cue or a lost station restores the
-- effective field music exactly once through the real field audio owner.
-- The normal field runtime, cached catalog, provider, audio service and save
-- root stay production-owned; only the host audio output is a recording
-- boundary and the render trap stays active.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local Fixture = require("tests.support.PokegearJourneyFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local LocalClock = require("game.src.LocalClock")
local StartMenuFacts = require("tests.acceptance.support.StartMenuFacts")

local DERIVED_ASSETS = {}
for _, key in ipairs(Fixture.JOURNEY_ASSETS) do
  DERIVED_ASSETS[#DERIVED_ASSETS + 1] = key
end
for _, bankId in ipairs({ 702, 705, 706, 709 }) do
  DERIVED_ASSETS[#DERIVED_ASSETS + 1] = "audio-bank:" .. tostring(bankId)
end

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = DERIVED_ASSETS,
    tags = { "pokegear", "audio", "acceptance" },
  },
  tests = {},
}

-- Synthetic music broadcast templates: the title, introduction, and weekday
-- selections requested by the supplied show. Every message is a short
-- synthetic label encoded by the production message encoder; no broadcast
-- prose or ROM bytes enter here.
---@return table<string, love.Data>
local function syntheticMusicBanks()
  local codes, nextCode = {}, 0x6000
  local function glyph(text)
    local code = codes[text]
    if code == nil then
      nextCode = nextCode + 1
      code = nextCode
      codes[text] = code
    end
    return FieldMessageFixture.glyph(code, text)
  end
  local function message(text)
    return { glyph(text), FieldMessageFixture.eos() }
  end
  local music = {}
  for id = 0, 15 do
    if id == 1 then
      music[id + 1] = message("TUNE")
    elseif id == 2 then
      music[id + 1] = message("INTRO")
    else
      music[id + 1] = message("DAY" .. id)
    end
  end
  local drama = {}
  for id = 0, 25 do
    drama[id + 1] = message("DRAMA" .. id)
  end
  local talk = {}
  for id = 0, 40 do
    talk[id + 1] = message("TALK" .. id)
  end
  return {
    [FieldMessageCache.bankPath(416)] = FieldMessageFixture.encode(FieldMessageFixture.bank(416, music)),
    [FieldMessageCache.bankPath(413)] = FieldMessageFixture.encode(FieldMessageFixture.bank(413, drama)),
    [FieldMessageCache.bankPath(414)] = FieldMessageFixture.encode(FieldMessageFixture.bank(414, talk)),
  }
end

---@param game table
local function confirm(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

---@param game table
local function cancel(game)
  game.runtime:pressCancel()
  game:step()
  game.runtime:releaseCancel()
end

---@param game table
local function application(game)
  return assert(
    game.runtime.applicationHost:status().application,
    "the pocket gear application must own the field tick"
  )
end

---@param game table
local function tuneFirstPreset(game)
  confirm(game)
  Assert.isTrue(application(game).entered, "entering the card runs its one input edge")
  for _ = 1, 8 do
    game:step()
  end
  confirm(game)
  local child = assert(application(game).child, "the radio card publishes its tuner status")
  Assert.equal(child.station, 0, "the first preset tunes the music station")
  Assert.equal(child.signal, 2, "the first preset tunes clear reception")
end

---@param game table
---@param audio table
---@param symbol string
---@return boolean
local function waitForJingle(game, audio, symbol)
  for _ = 1, 3600 do
    game:step()
    if audio:currentRadioSymbol() == symbol and audio:radioIsPlaying() then
      return true
    end
  end
  return false
end

---@param game table
local function tuneTalk(game)
  confirm(game)
  Assert.isTrue(application(game).entered, "entering the card runs its one input edge")
  for _ = 1, 8 do
    game:step()
  end
  confirm(game)
  confirm(game)
  local child = assert(application(game).child, "the radio card publishes its tuner status")
  Assert.equal(child.station, 1, "the second preset tunes the talk station")
end

-- Wraps the real GameSound backend methods so the scenario counts actual
-- playback, restore and fade traffic while still delegating every call.
---@param audio table
---@return table<string, unknown> recorder
local function recordAudioBackend(audio)
  local sound = assert(rawget(audio, "_sound"), "the field audio controller keeps its real sound backend")
  local log = { calls = {} }
  for _, name in ipairs({
    "playRadio",
    "stopRadio",
    "pauseRadio",
    "resumeRadio",
    "playMusic",
    "stopMusic",
    "resetMusic",
    "temporaryMusic",
    "fadeMusicOut",
    "fadeMusicIn",
    "moveSequenceVolume",
    "queueMusicReplacement",
  }) do
    local original = sound[name]
    if type(original) == "function" then
      sound[name] = function(self, ...)
        log.calls[#log.calls + 1] = { name = name, args = { ... } }
        return original(self, ...)
      end
    end
  end
  ---@param prefix string
  ---@return integer count
  function log:count(prefix)
    local seen = 0
    for _, call in ipairs(self.calls) do
      if call.name == prefix then
        seen = seen + 1
      end
    end
    return seen
  end
  ---@param name string
  ---@return table[]
  function log:named(name)
    local found = {}
    for _, call in ipairs(self.calls) do
      if call.name == name then
        found[#found + 1] = call
      end
    end
    return found
  end
  function log:clear()
    self.calls = {}
  end
  return log
end

local MONDAY_MORNING = LocalClock.new(function()
  return { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 }
end)

---@param versionId string
---@return table<string, string|love.Data>
local function silentMusicMapAssets(versionId)
  local baseReader = GeneratedCacheFixture.reader(versionId)
  local path = "data/generated/field/maps/0060/field.lua"
  local content = assert(baseReader:read(path), "the prepared field map data is readable")
  local dayChanged, dayCount = content:gsub('(music = {%s*day = )"[^"]+"', "%1nil", 1)
  Assert.equal(dayCount, 1, "the map music day branch is replaced for the silent field")
  local silent, nightCount = dayChanged:gsub('(night = )"[^"]+"', "%1nil", 1)
  Assert.equal(nightCount, 1, "the map music night branch is replaced for the silent field")
  return { [path] = silent }
end

function T.tests.stable_broadcast_survives_focus_exit_and_untouched_reopen()
  local versionId = AcceptanceHarness.defaultVersion()
  local overlay = GeneratedCacheFixture.overlay(versionId, syntheticMusicBanks())
  local harness = AcceptanceHarness.new({
    generatedView = function()
      return overlay.reader
    end,
  })
  local game = harness:boot({
    versionId = versionId,
    map = Fixture.TOWN,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      localClock = MONDAY_MORNING,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local runtime = game.runtime
    game:setWorldState({ flag = Fixture.FLAGS.FLAG_GOT_POKEGEAR })
    StartMenuFacts.grantRightColumn(game)
    local state = assert(runtime.pokegearState, "the field runtime owns companion state")
    state:registerCard("radio")
    state:setPreference("lastApp", "radio")
    local audio = assert(runtime.audio, "the field runtime owns its audio service")
    local log = recordAudioBackend(audio)
    local mapMusic = audio:currentMusic()
    Assert.notNil(mapMusic, "map entry establishes the effective field music")
    local catalog = assert(runtime.pokegearCatalog, "the runtime owns its compiled catalog")
    local marchSymbol = assert(catalog.radioAudio["radio.music.march"], "the catalog binds the continuing track")

    Fixture.openGearThroughMenu(game)
    tuneFirstPreset(game)
    local settled = false
    for _ = 1, 3600 do
      game:step()
      if audio:currentRadioSymbol() == marchSymbol and audio:radioIsPlaying() then
        settled = true
        break
      end
    end
    Assert.isTrue(settled, "the continuing station track becomes the accepted playback")
    local retainedLatch = audio:currentRadioSequence()
    Assert.notNil(retainedLatch, "the continuing broadcast holds a real audio latch")
    Assert.equal(audio:currentMusic(), mapMusic, "the field music identity stays the policy reference behind radio")
    log:clear()

    -- Leaving focus for the strip never stops, restarts or restores the show.
    cancel(game)
    Assert.isFalse(application(game).entered, "the back key returns focus to the strip")
    for _ = 1, 20 do
      game:step()
    end
    Assert.isTrue(audio:radioIsPlaying(), "focus change alone keeps the continuing broadcast playing")
    Assert.equal(audio:currentRadioSequence(), retainedLatch, "focus change keeps the accepted radio latch")
    Assert.equal(log:count("stopRadio"), 0, "focus change never stops the radio")
    Assert.equal(log:count("playRadio"), 0, "focus change never restarts playback")
    Assert.equal(log:count("playMusic"), 0, "focus change never restores field music")

    -- Closing the shell keeps the stable playback; no settlement restarts BGM.
    Fixture.closeGearThroughMenu(game)
    Assert.isTrue(audio:radioIsPlaying(), "closing during continuing playback keeps radio playing")
    Assert.equal(audio:currentRadioSequence(), retainedLatch, "closing keeps the continuing radio latch")
    Assert.equal(audio:currentRadioSymbol(), marchSymbol, "closing keeps the canonical continuing symbol")
    Assert.equal(log:count("playMusic"), 0, "closing stable playback never restores map music over it")
    Assert.equal(log:count("stopRadio"), 0, "closing stable playback never stops the accepted latch")
    Assert.equal(log:count("fadeMusicOut"), 0, "closing stable playback never fades unrelated audible field audio")

    -- Reopening without tuning must neither disturb the retained playback nor
    -- start or restore anything merely from construction or cancellation.
    log:clear()
    Fixture.openGearThroughMenu(game)
    Assert.equal(application(game).tab, "radio", "the reopened shell restores the radio card")
    for _ = 1, 20 do
      game:step()
    end
    Assert.isTrue(audio:radioIsPlaying(), "untouched reopen leaves the retained radio playing")
    Assert.equal(audio:currentRadioSequence(), retainedLatch, "untouched reopen keeps the same retained latch")
    Assert.equal(log:count("stopRadio"), 0, "untouched construction never stops retained playback")
    Assert.equal(log:count("playRadio"), 1, "reopening restarts the segment at the saved cursor")
    Assert.equal(log:count("playMusic"), 0, "untouched construction never restarts field music")
    Fixture.closeGearThroughMenu(game)
    Assert.isTrue(audio:radioIsPlaying(), "closing an untouched reopen keeps playback alive")
    Assert.equal(audio:currentRadioSequence(), retainedLatch, "closing an untouched reopen keeps the latch")
    Assert.equal(log:count("playMusic"), 0, "closing an untouched reopen restores no field music")
    Assert.equal(log:count("stopRadio"), 0, "closing an untouched reopen stops no playback")
    Assert.deepEqual(state:readPreferences().radioCursor, { x = 112, y = 76 }, "the saved cursor stays integral")
  end, debug.traceback)
  game:close()
  pcall(function()
    GeneratedCacheFixture.close(overlay)
  end)
  if not ok then
    error(err, 0)
  end
end

function T.tests.finite_exit_and_reception_loss_restore_field_music_once()
  local versionId = AcceptanceHarness.defaultVersion()
  local overlay = GeneratedCacheFixture.overlay(versionId, syntheticMusicBanks())
  local harness = AcceptanceHarness.new({
    generatedView = function()
      return overlay.reader
    end,
  })
  local game = harness:boot({
    versionId = versionId,
    map = Fixture.TOWN,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      localClock = MONDAY_MORNING,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local runtime = game.runtime
    game:setWorldState({ flag = Fixture.FLAGS.FLAG_GOT_POKEGEAR })
    StartMenuFacts.grantRightColumn(game)
    local state = assert(runtime.pokegearState, "the field runtime owns companion state")
    state:registerCard("radio")
    state:setPreference("lastApp", "radio")
    local audio = assert(runtime.audio, "the field runtime owns its audio service")
    local log = recordAudioBackend(audio)
    local mapMusic = audio:currentMusic()
    Assert.notNil(mapMusic, "map entry establishes the effective field music")
    local catalog = assert(runtime.pokegearCatalog, "the runtime owns its compiled catalog")
    local jingleSymbol = assert(catalog.radioAudio["radio.talk.jingle"], "the catalog binds the outro jingle")

    Fixture.openGearThroughMenu(game)
    tuneTalk(game)
    Assert.isTrue(waitForJingle(game, audio, jingleSymbol), "the outro jingle latches at episode end")
    Assert.equal(audio:currentRadioSymbol(), jingleSymbol, "the finite outro jingle is latched before completion")
    Assert.isTrue(audio:radioIsPlaying(), "the finite outro jingle is actually playing")

    -- Leaving the gear during the finite cue settles audio through the real
    -- owner: the latch clears and effective field music returns once.
    log:clear()
    Fixture.closeGearThroughMenu(game)
    Assert.isNil(audio:currentRadioSequence(), "a finite cue exit clears the radio latch")
    Assert.isFalse(audio:radioIsPlaying(), "a finite cue exit leaves no radio playing")
    Assert.equal(audio:currentMusic(), mapMusic, "a finite cue exit restores the effective field music")
    Assert.equal(log:count("playMusic"), 1, "a finite cue exit restores field music exactly once")
    Assert.equal(assert(log:named("playMusic")[1]).args[1], mapMusic, "the restore plays the effective field music")
    for _ = 1, 60 do
      game:step()
    end
    Assert.equal(log:count("playMusic"), 1, "the finished restore never restarts field music again")
    Assert.isNil(audio:currentRadioSequence(), "the settled exit stays silent on radio")
    Assert.equal(audio:currentMusic(), mapMusic, "the settled field keeps its restored music")

    -- Reopen and tune the finite cue again, then walk the cursor
    -- entirely off the talk circle: loss of reception closes the station
    -- and restores music once.
    Fixture.openGearThroughMenu(game)
    tuneTalk(game)
    Assert.isTrue(waitForJingle(game, audio, jingleSymbol), "the reopened tune reaches its outro jingle")
    Assert.equal(audio:currentRadioSymbol(), jingleSymbol, "the reopened tune starts its finite cue")
    log:clear()
    for _ = 1, 10 do
      game.runtime:press("left")
      game:step()
      game.runtime:release("left")
    end
    local lost = assert(application(game).child, "the radio card publishes its tuner status")
    Assert.equal(lost.station, 255, "moving off every station tunes no station")
    Assert.equal(lost.signal, 0, "moving off every station reads no signal")
    Assert.isNil(audio:currentRadioSequence(), "reception loss clears the radio latch")
    Assert.isFalse(audio:radioIsPlaying(), "reception loss stops radio playback")
    -- The source stays silent inside the gear after a loss: the field
    -- music returns only when the gear unloads (the exit settlement).
    Assert.equal(log:count("playMusic"), 0, "reception loss restores nothing inside the gear")
    for _ = 1, 60 do
      game:step()
    end
    Assert.equal(log:count("playMusic"), 0, "the lost station stays silent while the gear is open")
    Assert.isNil(audio:currentRadioSequence(), "the lost station stays silent")
    Fixture.closeGearThroughMenu(game)
    Assert.equal(log:count("playMusic"), 1, "unloading after a loss restores field music exactly once")
    Assert.equal(audio:currentMusic(), mapMusic, "unload restores the effective field music")
    for _ = 1, 60 do
      game:step()
    end
    Assert.equal(log:count("playMusic"), 1, "unload restoration never repeats")
  end, debug.traceback)
  game:close()
  pcall(function()
    GeneratedCacheFixture.close(overlay)
  end)
  if not ok then
    error(err, 0)
  end
end

function T.tests.silent_effective_music_stays_silent_after_radio_settlement()
  local versionId = AcceptanceHarness.defaultVersion()
  local assets = syntheticMusicBanks()
  for path, content in pairs(silentMusicMapAssets(versionId)) do
    assets[path] = content
  end
  local overlay = GeneratedCacheFixture.overlay(versionId, assets)
  local harness = AcceptanceHarness.new({
    generatedView = function()
      return overlay.reader
    end,
  })
  local game = harness:boot({
    versionId = versionId,
    map = Fixture.TOWN,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      localClock = MONDAY_MORNING,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local runtime = game.runtime
    game:setWorldState({ flag = Fixture.FLAGS.FLAG_GOT_POKEGEAR })
    StartMenuFacts.grantRightColumn(game)
    local state = assert(runtime.pokegearState, "the field runtime owns companion state")
    state:registerCard("radio")
    state:setPreference("lastApp", "radio")
    local audio = assert(runtime.audio, "the field runtime owns its audio service")
    local log = recordAudioBackend(audio)
    Assert.isNil(audio:currentMusic(), "the silent field carries no effective field music")
    Assert.isNil(audio:effectiveMusic(), "the silent field resolves no effective music reference")

    local catalog = assert(runtime.pokegearCatalog, "the runtime owns its compiled catalog")
    local jingleSymbol = assert(catalog.radioAudio["radio.talk.jingle"], "the catalog binds the outro jingle")
    Fixture.openGearThroughMenu(game)
    tuneTalk(game)
    Assert.isTrue(waitForJingle(game, audio, jingleSymbol), "the outro jingle plays over the silent field")
    Assert.isTrue(audio:radioIsPlaying(), "the finite cue plays over the silent field")
    log:clear()
    Fixture.closeGearThroughMenu(game)
    Assert.isNil(audio:currentRadioSequence(), "silent exit clears the radio latch")
    Assert.isFalse(audio:radioIsPlaying(), "silent exit leaves no radio playing")
    Assert.isNil(audio:currentMusic(), "silent effective music restores silence, not a fabricated track")
    Assert.equal(log:count("playMusic"), 0, "silent effective music never plays a substitute track")
    for _ = 1, 60 do
      game:step()
    end
    Assert.equal(log:count("playMusic"), 0, "the silent field stays silent after the exit transition")
    Assert.isNil(audio:currentMusic(), "the settled silent field remains silent")
  end, debug.traceback)
  game:close()
  pcall(function()
    GeneratedCacheFixture.close(overlay)
  end)
  if not ok then
    error(err, 0)
  end
end

return T
