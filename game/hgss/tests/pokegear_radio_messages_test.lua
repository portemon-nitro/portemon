-- Radio broadcast text through the real field message provider: supplied
-- template references resolve their title, body, player-name, species,
-- landmark, password-label, and scalar parameters into detached formatted
-- records; every acquired bank is released on success and failure; and the
-- twelve broadcast programs open with current references without leaving a
-- raw substitution marker or default empty text.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local PokegearComposition = require("game.hgss.src.pokegear.PokegearComposition")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")
local Episodes = require("game.hgss.src.pokegear.radio.Episodes")
local Music = require("game.hgss.src.pokegear.radio.Music")
local Special = require("game.hgss.src.pokegear.radio.Special")

local T = {
  metadata = {
    tags = { "pokegear", "messages" },
  },
  tests = {},
}

local PLAYER_NAME = "GOLD"
local SPECIES_KEY = "CHIKORITA"
local LANDMARK_LABEL = "Route-α"
local PASSWORD_INDEX = 17
local PASSWORD_LABEL = "PW57:" .. PLAYER_NAME

local function charmapFor(texts)
  local charmap, nextCode = {}, 0x2000
  for _, text in ipairs(texts) do
    for glyph in Utf8Glyphs.iter(text) do
      if charmap[glyph] == nil then
        charmap[glyph] = nextCode
        nextCode = nextCode + 1
      end
    end
  end
  for _, char in ipairs({
    "A",
    "B",
    "C",
    "D",
    "E",
    "F",
    "G",
    "H",
    "I",
    "J",
    "K",
    "L",
    "M",
    "N",
    "O",
    "P",
    "Q",
    "R",
    "S",
    "T",
    "U",
    "V",
    "W",
    "X",
    "Y",
    "Z",
    "0",
    "1",
    "2",
    "3",
    "4",
    "5",
    "6",
    "7",
    "8",
    "9",
    " ",
    "-",
    ":",
  }) do
    if charmap[char] == nil then
      charmap[char] = nextCode
      nextCode = nextCode + 1
    end
  end
  return charmap
end

local function glyphFactory()
  local codes, nextCode = {}, 0x7000
  return function(text)
    local code = codes[text]
    if code == nil then
      nextCode = nextCode + 1
      code = nextCode
      codes[text] = code
    end
    return FieldMessageFixture.glyph(code, text)
  end
end

local function message(...)
  local tokens = { ... }
  tokens[#tokens + 1] = FieldMessageFixture.eos()
  return tokens
end

local function syntheticBanks()
  local glyph = glyphFactory()
  local function plain(text)
    return message(glyph(text))
  end
  local function withSpeciesAndLandmark(prefix)
    return message(
      glyph(prefix),
      FieldMessageFixture.control(FieldMessageText.STRVAR_1, { 1, 0 }),
      glyph("/"),
      FieldMessageFixture.control(FieldMessageText.STRVAR_1 + 4, { 0, 0 })
    )
  end
  local banks = {}
  local music = {}
  for id = 0, 20 do
    music[id + 1] = plain("MUSIC " .. id)
  end
  music[1] = message(glyph("TUNE:"), FieldMessageFixture.trainerName({}))
  banks[416] = music

  local talk = {}
  for id = 0, 40 do
    talk[id + 1] = plain("TALK " .. id)
  end
  talk[33] = withSpeciesAndLandmark("OUTBREAK ")
  talk[5] = withSpeciesAndLandmark("PAIR ")
  talk[6] = message(
    glyph("PAIR "),
    FieldMessageFixture.control(FieldMessageText.STRVAR_1, { 1, 0 }),
    glyph("@"),
    FieldMessageFixture.control(FieldMessageText.STRVAR_1 + 4, { 0, 0 }),
    glyph("/"),
    FieldMessageFixture.control(FieldMessageText.STRVAR_1 + 28, { 2, 0 }),
    glyph("/"),
    FieldMessageFixture.control(FieldMessageText.STRVAR_1 + 28, { 3, 0 })
  )
  banks[414] = talk

  for _, bankId in ipairs({ 409, 410, 412, 413, 415, 417, 418, 419, 420 }) do
    local bank = {}
    for id = 0, 40 do
      bank[id + 1] = plain("SHOW" .. bankId .. "_" .. id)
    end
    banks[bankId] = bank
  end

  local password = {}
  for id = 0, 10 do
    password[id + 1] = plain("BUENA " .. id)
  end
  password[5] =
    message(glyph("SAY "), FieldMessageFixture.control(FieldMessageText.STRVAR_34 + 18, { 0, 0 }), glyph("!"))
  banks[411] = password

  local answers = {}
  for id = 0, 60 do
    answers[id + 1] = plain("ANSWER " .. id)
  end
  answers[40 + PASSWORD_INDEX + 1] = message(glyph("PW57:"), FieldMessageFixture.trainerName({}))
  banks[66] = answers

  local landmarks = {}
  for id = 0, 60 do
    landmarks[id + 1] = plain("PLACE " .. id)
  end
  landmarks[11] = plain(LANDMARK_LABEL)
  banks[279] = landmarks
  local fallback = { plain("FARAWAY"), plain("Remote"), plain("Elsewhere") }
  banks[280] = fallback
  return banks
end

local function newRuntime(banks, opts)
  opts = opts or {}
  local provider = FieldMessageFixture.provider(banks)
  local recordedContexts = {}
  local realFormat = provider.format
  function provider.format(self, template, context, resolvers)
    recordedContexts[#recordedContexts + 1] = context
    return realFormat(self, template, context, resolvers)
  end
  local runtime = {
    messageProvider = provider,
    playerData = { profile = { name = opts.playerName or PLAYER_NAME } },
    fontDef = {
      charmap = charmapFor({ PLAYER_NAME, SPECIES_KEY, LANDMARK_LABEL, PASSWORD_LABEL, "FARAWAY", "Remote" }),
    },
    monCatalog = (function()
      local base = CatalogFixture.makeCatalog()
      return {
        species = function(_, key)
          return base:species(key)
        end,
        speciesByNativeId = function(_, nativeId)
          if nativeId == 152 then
            return base:speciesByNativeId(nativeId)
          end
          return { name = "MON" .. tostring(nativeId) }
        end,
      }
    end)(),
  }
  local catalog = opts.catalog or { landmarkLabels = { bank = 279, fallbackBank = 280, fallbackEntry = 2 } }
  return runtime, catalog, provider, recordedContexts
end

local function assertNoRawMarker(text, label)
  Assert.isTrue(type(text) == "string" and text ~= "", label .. " reads non-empty text")
  Assert.isTrue(text:find("{", 1, true) == nil and text:find("}", 1, true) == nil, label .. " carries no raw marker")
end

function T.tests.formatter_resolves_each_supported_parameter_and_releases_its_bank()
  local runtime, catalog, provider, contexts = newRuntime(syntheticBanks())
  local messages = PokegearComposition.radioMessages(runtime, catalog)
  local baseline = provider:stats()

  local title = messages:line(416, 0)
  Assert.equal(title.text, "TUNE:" .. PLAYER_NAME, "TRNAME resolves from the live player profile")
  local outbreak = messages:line(414, 32, { species = SPECIES_KEY, landmark = 10 })
  Assert.equal(
    outbreak.text,
    "OUTBREAK CHIKORITA/" .. LANDMARK_LABEL,
    "species and landmark resolve through their owners"
  )
  local pair = messages:line(414, 5, { species = 152, landmark = 10, phrase1 = 3, phrase2 = 4 })
  Assert.equal(
    pair.text,
    "PAIR CHIKORITA@" .. LANDMARK_LABEL .. "/3/4",
    "species/landmark/phrase parameters all resolve"
  )
  local password = messages:line(411, 4, { password = PASSWORD_INDEX })
  Assert.equal(
    password.text,
    "SAY " .. PASSWORD_LABEL .. "!",
    "the dynamic password answer label resolves through its provider bank"
  )
  local episode = messages:line(419, 2, { episode = 5 })
  Assert.equal(episode.text, "SHOW419_2", "episode lines still resolve their supplied reference")

  local formatted = provider:stats()
  Assert.equal(formatted.references, baseline.references, "every broadcast read releases its message bank")
  Assert.equal(formatted.live, baseline.live, "no broadcast bank lease outlives the read")
  local passwordContext = nil
  for _, context in ipairs(contexts) do
    if type(context) == "table" and context.password == PASSWORD_INDEX then
      passwordContext = context
    end
  end
  Assert.notNil(passwordContext, "the real formatter receives the caller parameter context")
  assertNoRawMarker(title.text, "title")
  assertNoRawMarker(outbreak.text, "outbreak")
  assertNoRawMarker(pair.text, "pair")
  assertNoRawMarker(password.text, "password reply")
end

function T.tests.formatter_failures_name_the_reference_and_release_banks()
  local banks = syntheticBanks()
  banks[414] = nil
  local runtime, catalog, provider = newRuntime(banks)
  local messages = PokegearComposition.radioMessages(runtime, catalog)
  local baseline = provider:stats()
  local missingOk, missingErr = pcall(function()
    messages:line(414, 32, { species = SPECIES_KEY, landmark = 10 })
  end)
  Assert.isFalse(missingOk, "a missing required bank fails")
  Assert.isTrue(tostring(missingErr):find("414", 1, true) ~= nil, "the failure names the missing bank and entry")
  Assert.equal(provider:stats().references, baseline.references, "a failed bank acquisition leaks no reference")

  local banks2 = syntheticBanks()
  local runtime2, catalog2, provider2 = newRuntime(banks2)
  local messages2 = PokegearComposition.radioMessages(runtime2, catalog2)
  local baseline2 = provider2:stats()
  local paramsOk, paramsErr = pcall(function()
    messages2:line(414, 32, { landmark = 10 })
  end)
  Assert.isFalse(paramsOk, "a missing supplied substitution parameter fails")
  Assert.isTrue(tostring(paramsErr):find("414", 1, true) ~= nil, "the failure attributes the message reference")
  Assert.equal(
    provider2:stats().references,
    baseline2.references,
    "an unresolved substitution releases the acquired bank"
  )

  local banks3 = syntheticBanks()
  banks3[279] = nil
  banks3[280] = nil
  local runtime3, catalog3, provider3 = newRuntime(banks3)
  local messages3 = PokegearComposition.radioMessages(runtime3, catalog3)
  local baseline3 = provider3:stats()
  local labelOk, labelErr = pcall(function()
    messages3:line(414, 32, { species = SPECIES_KEY, landmark = 10 })
  end)
  Assert.isFalse(labelOk, "a missing landmark label bank fails")
  Assert.isTrue(tostring(labelErr):find("279", 1, true) ~= nil, "the failure names the label bank")
  Assert.equal(provider3:stats().references, baseline3.references, "the label failure releases the enclosing bank")
end

function T.tests.every_broadcast_show_opens_with_formatted_current_references()
  local runtime, catalog, provider = newRuntime(syntheticBanks())
  local messages = PokegearComposition.radioMessages(runtime, catalog)
  local clock = {
    nowLocal = function()
      return { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 }
    end,
  }
  local audio = {
    playRadio = function()
      return true
    end,
    stopRadio = function() end,
    currentRadioSequence = function()
      return nil
    end,
    radioIsPlaying = function()
      return false
    end,
  }
  local world = {
    observeCivilMoment = function() end,
    dailySwarm = function()
      return {
        seed = 7,
        mapId = 60,
        mapSymbol = "MAP_NEW_BARK",
        sectionEntry = 10,
        memberId = 0,
        species = SPECIES_KEY,
        methods = { { method = "land", species = SPECIES_KEY } },
      }
    end,
    hasNationalDex = function()
      return true
    end,
    hasItem = function()
      return true
    end,
    buenaPassword = function()
      return PASSWORD_INDEX
    end,
    markBuenaHeard = function() end,
    rocketTakeover = function()
      return true
    end,
    flagSet = function()
      return false
    end,
    flypointVisited = function()
      return false
    end,
    hasBadge = function()
      return false
    end,
    badgeCount = function()
      return 0
    end,
    hasPokedex = function()
      return false
    end,
    region = function()
      return "johto"
    end,
    talkCandidates = function()
      return {
        { section = 10, species = { SPECIES_KEY }, uncaught = { SPECIES_KEY } },
        { section = 20, species = { SPECIES_KEY }, uncaught = {} },
        { section = 30, species = { SPECIES_KEY }, uncaught = {} },
        { section = 40, species = { SPECIES_KEY }, uncaught = {} },
        { section = 50, species = { SPECIES_KEY }, uncaught = {} },
      }
    end,
  }
  local showKeys = {
    Music.SHOW_KEY,
    Episodes.TALK_KEY,
    Episodes.SEARCH_PARTY_KEY,
    Episodes.SERIAL_DRAMA_KEY,
    Episodes.BUENA_KEY,
    Episodes.TRAINER_PROFILES_KEY,
    Episodes.TOWN_PEOPLE_KEY,
    Special.POKE_FLUTE_KEY,
    Special.UNOWN_KEY,
    Special.ROCKET_KEY,
    Special.MAHOGANY_KEY,
    Special.COMMERCIAL_KEY,
  }
  for _, showKey in ipairs(showKeys) do
    local pushed = {}
    local printer = {
      push = function(_, text)
        pushed[#pushed + 1] = text
      end,
      state = function()
        return { emitted = #pushed, total = #pushed, complete = true }
      end,
    }
    local services = {
      messages = messages,
      audio = audio,
      random = PokegearRandom.new(9001),
      world = world,
      clock = clock,
      printer = printer,
      station = 1,
    }
    local show
    if showKey == Music.SHOW_KEY then
      show = Music.newShow(showKey, services)
    elseif
      showKey:find("^radio%.", 1)
      and showKey ~= Special.POKE_FLUTE_KEY
      and showKey ~= Special.UNOWN_KEY
      and showKey ~= Special.ROCKET_KEY
      and showKey ~= Special.MAHOGANY_KEY
      and showKey ~= Special.COMMERCIAL_KEY
    then
      show = Episodes.newShow(showKey, services)
    else
      show = Special.newShow(showKey, services)
    end
    Assert.equal(show.key, showKey, "the opened show keeps its semantic key")
    assertNoRawMarker(show.title, showKey .. " title")
    if show.host ~= nil then
      assertNoRawMarker(show.host, showKey .. " host")
    end
    if
      showKey == Special.POKE_FLUTE_KEY
      or showKey == Special.UNOWN_KEY
      or showKey == Special.MAHOGANY_KEY
    then
      Assert.equal(#pushed, 0, showKey .. " queues no body lines")
    else
      Assert.isTrue(#pushed > 0, showKey .. " queues its body lines")
    end
    for index, line in ipairs(pushed) do
      assertNoRawMarker(line, showKey .. " body " .. index)
    end
  end
  local finalStats = provider:stats()
  Assert.equal(finalStats.references, 0, "opening every show leaves no retained message bank lease")
end

return T
