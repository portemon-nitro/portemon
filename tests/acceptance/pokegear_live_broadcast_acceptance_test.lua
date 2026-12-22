-- Live broadcast through the normal field and pocket-gear composition:
-- the unlocked card opens the real radio shell, the child alone advances the
-- tuned show with formatted provider text, the finite tune-in cue hands off
-- to the continuing station track, a later password show selects its dynamic
-- label from the live world variable and commits its heard flag once at the
-- intended line. Only host audio output and the save root are recording
-- boundaries; maps, providers, catalog bindings and event state stay real.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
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

local PASSWORD_VAR = assert(FieldScriptSymbols.variablesByName.VAR_BUENAS_PASSWORD_SET)
local HEARD_FLAG = assert(FieldScriptSymbols.flagsByName.FLAG_DAILY_HEARD_BUENAS_PASSWORD)
local PASSWORD = 17
local PLAYER_NAME = "GOLD"

-- Builds the synthetic template banks used by the tuned shows: every message
-- carries its own short label, with a dynamic player-name token on the music
-- title and on the password label. The fixture is normalized tokens encoded by
-- the production message encoder; no broadcast prose or ROM bytes enter here.
---@return table<string, string|love.Data>
local function syntheticBanks()
  local codes, nextCode = {}, 0x5000
  local function glyph(text)
    local code = codes[text]
    if code == nil then
      nextCode = nextCode + 1
      code = nextCode
      codes[text] = code
    end
    return FieldMessageFixture.glyph(code, text)
  end
  local function message(...)
    local tokens = { ... }
    tokens[#tokens + 1] = FieldMessageFixture.eos()
    return tokens
  end
  local function plain(text)
    return message(glyph(text))
  end
  local function named(prefix)
    return message(glyph(prefix), glyph(":"), FieldMessageFixture.trainerName({}))
  end

  local banks = {}
  local music = {}
  for id = 0, 15 do
    if id == 1 then
      music[id + 1] = named("TUNE")
    elseif id == 2 then
      music[id + 1] = plain("INTRO")
    else
      music[id + 1] = plain("DAY" .. id)
    end
  end
  banks[500] = music

  local talk = {}
  talk[1] = plain("ALT0")
  talk[2] = plain("TALK TITLE")
  talk[3] = plain("TALK INTRO")
  talk[4] = plain("TALK OUTBREAK")
  talk[5] = plain("TALK DETAIL FOUR")
  talk[6] = plain("TALK DETAIL FIVE")
  banks[501] = talk

  local talkPairs = {}
  talkPairs[1] = plain("PAIR ZERO")
  for id = 1, 5 do
    talkPairs[id + 1] = plain("PAIR " .. id)
  end
  banks[502] = talkPairs

  local town = {}
  town[1] = plain("TOWN ZERO")
  town[2] = plain("TOWN TITLE")
  for id = 2, 5 do
    town[id + 1] = plain("TOWN LINE " .. id)
  end
  banks[506] = town

  local password = {}
  password[1] = plain("BUENA ZERO")
  password[2] = plain("BUENA TITLE")
  password[3] = plain("BUENA INTRO")
  password[4] = plain("BUENA MESSAGE FOUR")
  password[5] = plain("BUENA REPLY CARD")
  password[6] = plain("BUENA REPLY")
  banks[411] = password

  local voice = {}
  for id = 0, 69 do
    if id >= 40 then
      voice[id + 1] = named("VOICE" .. id)
    else
      voice[id + 1] = plain("NOTE " .. id)
    end
  end
  banks[66] = voice

  local assets = {}
  for bankId, messages in pairs(banks) do
    assets[FieldMessageCache.bankPath(bankId)] = FieldMessageFixture.encode(FieldMessageFixture.bank(bankId, messages))
  end
  return assets
end

---@param game table
local function confirm(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

---@param game table
---@return table
local function application(game)
  return assert(
    game.runtime.applicationHost:status().application,
    "the pocket gear application must own the field tick"
  )
end

---@param game table
---@return table
local function childProgramStatus(game)
  local status = application(game)
  local child = assert(status.child, "the radio card publishes its tuner status")
  return assert(child.program, "the radio child publishes its detached broadcast status")
end

function T.tests.actual_child_advances_formatted_broadcast_and_commits_heard_once()
  local versionId = AcceptanceHarness.defaultVersion()
  local overlay = GeneratedCacheFixture.overlay(versionId, syntheticBanks())
  local harness = AcceptanceHarness.new({
    generatedView = function()
      return overlay.reader
    end,
  })
  local sample = { year = 2024, month = 1, day = 8, hour = 11, minute = 0, second = 0 }
  local game = harness:boot({
    versionId = versionId,
    map = Fixture.TOWN,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      localClock = LocalClock.new(function()
        return {
          year = sample.year,
          month = sample.month,
          day = sample.day,
          hour = sample.hour,
          minute = sample.minute,
          second = sample.second,
        }
      end),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local runtime = game.runtime
    local worldState = assert(runtime.scripts and runtime.scripts.worldState, "the live field owns its world state")
    local provider = assert(runtime.messageProvider, "the field owns its real message provider")
    game:setWorldState({ flag = Fixture.FLAGS.FLAG_GOT_POKEGEAR })
    game:setWorldState({ variable = PASSWORD_VAR, value = PASSWORD })
    StartMenuFacts.grantRightColumn(game)
    local gearState = assert(runtime.pokegearState, "the field runtime owns companion state")
    gearState:registerCard("radio")
    gearState:setPreference("lastApp", "radio")

    local formattedContexts = {}
    local realFormat = provider.format
    function provider.format(self, template, context, resolvers)
      if type(context) == "table" then
        formattedContexts[#formattedContexts + 1] = context
      end
      return realFormat(self, template, context, resolvers)
    end
    local baselineStats = provider:stats()
    local catalog = assert(runtime.pokegearCatalog, "the runtime owns its compiled catalog")
    local binding = assert(catalog.radioAudio, "the compiled catalog supplies radio audio roles")
    local jingleSymbol = assert(binding["radio.music.jingle"], "the catalog binds the tune-in cue")
    local marchSymbol = assert(binding["radio.music.march"], "the catalog binds the continuing station track")

    Fixture.openGearThroughMenu(game)
    Assert.equal(application(game).tab, "radio", "the remembered radio tab opens through the normal shell")
    confirm(game)
    Assert.isTrue(application(game).entered, "entering the card runs its one input edge")
    confirm(game)
    local tuned = application(game).child
    Assert.equal(tuned.station, 0, "the preset tunes the music station")
    Assert.equal(tuned.signal, 2, "the preset tunes clear reception")
    local program = childProgramStatus(game)
    Assert.equal(program.show, "radio.music", "the child opens the scheduled music show")
    Assert.equal(program.title, "TUNE:" .. PLAYER_NAME, "the title formats the live player-name token")
    Assert.isTrue(
      runtime.audio:currentRadioSymbol() == jingleSymbol,
      "the tune-in cue starts on the admitted radio audio role"
    )

    local marched = false
    local framed = 0
    for _ = 1, 3600 do
      game:step()
      framed = framed + 1
      if runtime.audio:currentRadioSymbol() == marchSymbol then
        marched = true
        break
      end
    end
    Assert.isTrue(marched, "the finite tune-in cue hands off to the continuing station track")
    Assert.isTrue(framed > 1, "the finite cue completes on the audio clock, not at tune")

    local dayLineSeen = false
    for _ = 1, 900 do
      game:step()
      local current = childProgramStatus(game)
      local lines = current.body
      local joined = type(lines) == "table" and table.concat(lines, "\n") or ""
      if joined:find("INTRO", 1, true) ~= nil and joined:find("DAY10", 1, true) ~= nil then
        dayLineSeen = true
        break
      end
    end
    Assert.isTrue(dayLineSeen, "the shell tick prints the intro and scheduled day line without manual program ticks")
    local snapshot = childProgramStatus(game)
    Assert.equal(snapshot.title, "TUNE:" .. PLAYER_NAME, "the formatted title survives subsequent ticks")
    Assert.isTrue(
      table.concat(snapshot.body, "\n"):find("{TRNAME}", 1, true) == nil,
      "no raw substitution marker reaches the tuned display"
    )

    local statsBeforeRead = provider:stats()
    local bodyBeforeRead = table.concat(snapshot.body, "\n")
    local firstRead = application(game).child
    local secondRead = application(game).child
    Assert.equal(firstRead.program.title, secondRead.program.title, "repeated status reads agree on the title")
    Assert.equal(
      table.concat(firstRead.program.body, "\n"),
      table.concat(secondRead.program.body, "\n"),
      "repeated status reads keep identical display lines"
    )
    Assert.equal(
      table.concat(secondRead.program.body, "\n"),
      bodyBeforeRead,
      "status reads leave the displayed broadcast identical"
    )
    Assert.equal(provider:stats().references, statsBeforeRead.references, "status reads acquire no message lease")
    Assert.equal(provider:stats().loads, statsBeforeRead.loads, "status reads format no message")
    Assert.equal(runtime.audio:currentRadioSymbol(), marchSymbol, "status reads leave playback unchanged")

    -- Move from the music preset to the alternating station and then the
    -- cycling station at hour eleven, where the password show runs.
    confirm(game)
    confirm(game)
    confirm(game)
    local passwordStation = application(game).child
    Assert.equal(passwordStation.station, 3, "the cycling station tunes through its presets")
    Assert.equal(childProgramStatus(game).show, "radio.buena", "the cycling station opens the scheduled password show")

    local heardCalls = 0
    local eventState = assert(runtime.eventState, "the live field owns its event state")
    local realSetFlag = eventState.setFlag
    function eventState.setFlag(self, flagId)
      if flagId == HEARD_FLAG then
        heardCalls = heardCalls + 1
      end
      return realSetFlag(self, flagId)
    end

    local voiceShown = false
    for _ = 1, 600 do
      game:step()
      local current = childProgramStatus(game)
      local joined = table.concat(current.body, "\n")
      if joined:find("VOICE57:" .. PLAYER_NAME, 1, true) ~= nil then
        voiceShown = true
        break
      end
    end
    Assert.isTrue(voiceShown, "the password label formats the dynamic player-name token from its selected entry")
    Assert.isTrue(worldState:isFlagSet(HEARD_FLAG), "reaching the password answer commits the heard flag once")
    Assert.equal(heardCalls, 1, "the emitted line hook commits exactly once")
    for _ = 1, 120 do
      game:step()
    end
    Assert.equal(heardCalls, 1, "further ticks and printed lines never repeat the heard hook")
    Assert.isTrue(runtime.audio.radioIsPlaying ~= nil, "the live audio owner stays the playback authority")

    local passwordContextSeen = false
    for _, context in ipairs(formattedContexts) do
      if context.password == PASSWORD then
        passwordContextSeen = true
        break
      end
    end
    Assert.isTrue(passwordContextSeen, "the selected password parameter reaches the real formatter context")
    local finalJoins = table.concat(childProgramStatus(game).body, "\n") .. "\n" .. childProgramStatus(game).title
    Assert.isTrue(finalJoins:find("{TRNAME}", 1, true) == nil, "formatted broadcast bodies never retain raw tokens")

    local finalStats = provider:stats()
    Assert.equal(finalStats.references, baselineStats.references, "every radio read releases its message bank")
    Assert.equal(finalStats.live, baselineStats.live, "no radio bank lease outlives its formatted read")
    Assert.isTrue(finalStats.loads > baselineStats.loads, "the radio reads opened provider banks")
    Assert.isTrue(finalStats.disposals > baselineStats.disposals, "balanced releases dispose opened radio banks")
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
