-- Frozen reception through the real field and pocket-gear composition:
-- the opened radio card captures its station table once at load while the
-- field map stays parked, so toggling the takeover state mid-session
-- retunes nothing; only reopening the card admits the new table. Only the
-- host audio output and save root are recording boundaries; runtime, maps,
-- provider and flags remain production-owned and the render trap stays on.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local Fixture = require("tests.support.PokegearJourneyFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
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
    tags = { "pokegear", "acceptance" },
  },
  tests = {},
}

local TAKEOVER_VARIABLE = assert(FieldScriptSymbols.variablesByName.VAR_SCENE_ROCKET_TAKEOVER)

---@return table<string, love.Data>
local function syntheticBanks()
  local codes, nextCode = {}, 0x9000
  local function glyph(text)
    local code = codes[text]
    if code == nil then
      nextCode = nextCode + 1
      code = nextCode
      codes[text] = code
    end
    return FieldMessageFixture.glyph(code, text)
  end
  local function line(text)
    return { glyph(text), FieldMessageFixture.eos() }
  end
  local music = {}
  for id = 0, 15 do
    music[id + 1] = line("MUSIC " .. id)
  end
  local rocket = {}
  for id = 0, 5 do
    rocket[id + 1] = line("ROCKET " .. id)
  end
  local function generic(prefix, count)
    local bank = {}
    for id = 0, count do
      bank[id + 1] = line(prefix .. " " .. id)
    end
    return bank
  end
  return {
    [FieldMessageCache.bankPath(416)] = FieldMessageFixture.encode(FieldMessageFixture.bank(416, music)),
    [FieldMessageCache.bankPath(418)] = FieldMessageFixture.encode(FieldMessageFixture.bank(418, rocket)),
    [FieldMessageCache.bankPath(413)] = FieldMessageFixture.encode(FieldMessageFixture.bank(413, generic("DRAMA", 25))),
    [FieldMessageCache.bankPath(419)] = FieldMessageFixture.encode(FieldMessageFixture.bank(419, generic("SEARCH", 25))),
    [FieldMessageCache.bankPath(411)] = FieldMessageFixture.encode(FieldMessageFixture.bank(411, generic("BUENA", 25))),
    [FieldMessageCache.bankPath(412)] = FieldMessageFixture.encode(FieldMessageFixture.bank(412, generic("SPOT", 40))),
  }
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

function T.tests.story_flags_apply_only_when_the_card_reopens()
  local versionId = AcceptanceHarness.defaultVersion()
  local overlay = GeneratedCacheFixture.overlay(versionId, syntheticBanks())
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
    Fixture.openGearThroughMenu(game)
    confirm(game)
    Assert.isTrue(application(game).entered, "entering the card runs its one input edge")
  for _ = 1, 8 do
    game:step()
  end
    confirm(game)
    local initial = assert(application(game).child, "the radio card publishes its tuner status")
    Assert.equal(initial.station, 0, "the regular Johto table tunes station zero at the first preset")
    Assert.equal(initial.signal, 2, "the regular Johto table reads clear reception")
    Assert.equal(initial.program.show, "radio.music", "the regular table opens the music show")

    -- Setting the live takeover scene variable mid-session changes
    -- nothing: the table captured at load stays frozen while the card is
    -- open, and repeated reads keep the original station and show.
    local takeoverState = assert(runtime.scripts and runtime.scripts.worldState, "the field owns its world state")
    takeoverState:setVar(TAKEOVER_VARIABLE, 2)
    local provider = assert(runtime.messageProvider, "the field owns its real provider")
    local statsBefore = provider:stats()
    for _ = 1, 12 do
      game:step()
      local frozen = assert(application(game).child, "the radio card keeps its tuner status")
      Assert.equal(frozen.station, 0, "the mid-session takeover flag retunes nothing")
      Assert.equal(frozen.signal, 2, "the frozen table still reads clear reception")
      Assert.equal(frozen.program.show, "radio.music", "the frozen table keeps the running show")
    end
    Assert.equal(provider:stats().loads, statsBefore.loads, "status reads load no new message banks")
    Assert.equal(provider:stats().references, statsBefore.references, "status reads leak no message lease")

    -- Reopening the card captures the takeover table: the same saved
    -- cursor now lands on station six under its own scheduled show.
    Fixture.closeGearThroughMenu(game)
    Fixture.openGearThroughMenu(game)
    if not application(game).entered then
      confirm(game)
    end
    for _ = 1, 8 do
      game:step()
    end
    local takeover = assert(application(game).child, "the reopened radio card publishes its tuner status")
    Assert.equal(takeover.station, 6, "reopening admits the takeover station table")
    Assert.equal(takeover.signal, 2, "the takeover table reads clear reception at the saved cursor")
    Assert.equal(takeover.program.show, "radio.rocket", "the captured table opens its own scheduled show")

    -- Clearing the scene variable likewise applies only on the next
    -- reopen, returning to the regular Johto table and station zero.
    takeoverState:setVar(TAKEOVER_VARIABLE, 0)
    game:step()
    local stillFrozen = assert(application(game).child, "the radio card keeps its tuner status")
    Assert.equal(stillFrozen.station, 6, "clearing the flag mid-session retunes nothing")
    Fixture.closeGearThroughMenu(game)
    Fixture.openGearThroughMenu(game)
    if not application(game).entered then
      confirm(game)
    end
    for _ = 1, 8 do
      game:step()
    end
    local regular = assert(application(game).child, "the reopened radio card publishes its tuner status")
    Assert.equal(regular.station, 0, "reopening after clearing restores the regular Johto table")
    Assert.equal(regular.signal, 2, "the restored table reads clear reception")
    Assert.equal(regular.program.show, "radio.music", "the restored table opens its scheduled show")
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
