-- Generic header-table selection for trainer calls: the compiled
-- outgoing/incoming tables resolve through the source gates in order,
-- terminators report the empty script, and script type 1 (the source
-- Generic handler) draws the chatter species pair from trainer parties
-- and encounter slots, with SPECIES_RATTATA behind a caller map that
-- carries no encounter table; script type 2 buffers no species.
-- Deterministic draws replay the companion streams with no hidden
-- randomness.

local Assert = require("tests.support.Assert")
local PhoneCall = require("game.hgss.src.pokegear.PhoneCall")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local PokegearState = require("libs.hgss.src.save.PokegearState")

local T = {
  metadata = {
    tags = { "pokegear" },
  },
  tests = {},
}

local CONTACT = "custom.trainer-joey"

-- A source header table pads to its eight rows with the 255 terminator
-- gate, so scenarios name only the rows they exercise.
---@param rows table[]
---@return table[] eight-row source header table
local function headerTable(rows)
  local table_ = {}
  for index = 1, 8 do
    table_[index] = rows[index] or { 255, 0, 0, 0 }
  end
  assert(#rows <= 8, "a source header table never exceeds its eight rows")
  return table_
end

---@param headers table? compiled generic header tables or nil
---@param memberId integer? caller wild encounter member identity
---@return table catalog
local function fixtureCatalog(headers, memberId)
  return {
    contacts = {
      {
        key = CONTACT,
        family = "trainer",
        id = 10,
        entryType = 0,
        trainerClass = 2,
        trainerId = 8,
        mapId = 34,
        wildEncounterMemberId = memberId or 99,
        gift = 45,
        phoneScriptIfLocal = 29,
        greetingMsgSet = 0,
        rematchWeekday = 1,
        rematchTimeOfDay = 1,
        randomCallGroup = 1,
        genericHeaders = headers,
      },
    },
    contactOrder = { CONTACT },
    locations = { { key = "custom.new-bark" } },
    callDefinitions = {
      [30] = { kind = "none" },
      [33] = { kind = "rematch" },
      [34] = { kind = "rematch" },
      [35] = { kind = "none", male = { bank = 680, entry = 8 }, female = { bank = 680, entry = 8 } },
    },
  }
end

---@return table messages stub resolving script lines and the call greeting
local function fixtureMessages()
  return {
    greeting = "greet",
    resolveLine = function(_, _, scriptId)
      return { tokens = { { kind = "glyph", text = "line" .. scriptId } } }
    end,
    resolveContactEntry = function(_, _, entry)
      return { tokens = { { kind = "glyph", text = "entry" .. entry } } }
    end,
    resolveCallGreeting = function(_, _, _, _)
      return { tokens = { { kind = "glyph", text = "greet" } } }
    end,
    resolvePhoneUiMessage = function(_, id)
      return { text = "hang" .. id, tokens = { { kind = "glyph", text = "h" } } }
    end,
  }
end

---@param gateFacts table frozen gate facts behind callFacts
---@param species table? species draw recorders and pools
---@return table world stub
local function fixtureWorld(gateFacts, species)
  return {
    nativeSelectorFacts = function()
      return { localMap = false }
    end,
    callFacts = function()
      local facts = { localMap = false }
      for key, value in pairs(gateFacts or {}) do
        facts[key] = value
      end
      return facts
    end,
    queryRematch = function()
      return nil
    end,
    trainerPartySpecies = function(_, trainerId)
      if species ~= nil then
        species.trainer = trainerId
      end
      return (species and species.party) or { "rattata", "rattata" }
    end,
    encounterSpecies = function(_, mapId, band, class)
      if species ~= nil then
        species.map, species.band, species.class = mapId, band, class
      end
      return (species and species.slots) or { "rattata", "pidgey" }
    end,
    textSpeed = "mid",
  }
end

-- An audio boundary whose dial tones finish at once.
local function instantAudio()
  return {
    play = function() end,
    isEffectWaitComplete = function()
      return true
    end,
  }
end

-- Opens one generic-header call over the real engine: the compiled
-- catalog, the state owner, and the two source dial stages settle before
-- the header resolves, so every scenario starts at its branch.
---@param opts { seed: integer, headers: table?, gateFacts: table?, species: table?, direction: string?, definitions: table?, world: table?, messages: table?, prepare: fun(state: table)?, memberId: integer? }
---@return table call, table handle, table state, table world
local function openCall(opts)
  local catalog = fixtureCatalog(opts.headers, opts.memberId)
  if opts.definitions ~= nil then
    catalog.callDefinitions = opts.definitions
  end
  local state = PokegearState.new({ seed = opts.seed }, { catalog = catalog } --[[catalog refs]])
  state:registerContact(CONTACT)
  if opts.prepare ~= nil then
    opts.prepare(state)
  end
  local world = opts.world or fixtureWorld(opts.gateFacts, opts.species)
  local call = PhoneCall.new({
    state = state,
    catalog = catalog,
    messages = opts.messages or fixtureMessages(),
    world = world,
    audio = instantAudio(),
    random = PokegearRandom.new(opts.seed),
  })
  local handle = call:begin({
    id = "generic-1",
    contact = CONTACT,
    direction = opts.direction or "outgoing",
    kind = "ordinary",
  })
  call:step(handle, {})
  call:step(handle, {})
  return call, handle, state, world
end

-- A passing rematch gate resolves its script: tower cleared, seeking
-- staged, weekday and time inside the window.
function T.tests.rematch_gate_resolves_its_script()
  local world = fixtureWorld({ towerCleared = true, weekday = 1, timeOfDay = 1 })
  world.queryRematch = function()
    return { stage = 1, wins = 0 }
  end
  local call, handle = openCall({
    seed = 7,
    headers = { outgoing = headerTable({ { 2, 100, 0, 34 } }), incoming = headerTable({}) },
    world = world,
  })
  local view = call:view(handle)
  Assert.equal(view.stage, "message", "the passing gate reaches its message")
  Assert.isNil(view.result, "the resolved script plays instead of failing")
end

-- Seeking callers skip the plain rematch gate: the gift gate below wins
-- instead when a staged gift is present.
function T.tests.seeking_callers_skip_the_plain_rematch_gate()
  local gateWorld = fixtureWorld({ towerCleared = true })
  gateWorld.queryRematch = function()
    return { stage = 1, wins = 0 }
  end
  local call, handle = openCall({
    seed = 7,
    headers = {
      outgoing = headerTable({ { 2, 100, 0, 34 }, { 8, 100, 0, 30 } }),
      incoming = headerTable({}),
    },
    world = gateWorld,
    prepare = function(state)
      state:setContactReward(CONTACT, { item = "POTION", quantity = 1 })
    end,
  })
  local view = call:view(handle)
  Assert.equal(view.stage, "message", "the gift gate wins after the rematch gate fails")
  Assert.isNil(view.result, "the gift script plays instead of failing")
end

-- The window, contest-day, and takeover gates each resolve their
-- script when their facts hold, and fall through otherwise.
function T.tests.window_contest_and_takeover_gates_read_their_facts()
  local definitions = {
    [30] = { kind = "none" },
    [33] = { kind = "rematch" },
    [34] = { kind = "rematch" },
    [35] = { kind = "none" },
    [40] = { kind = "none" },
    [41] = { kind = "none" },
    [42] = { kind = "none" },
  }
  local gatedRows = { { 3, 100, 0, 40 }, { 4, 100, 0, 41 }, { 5, 100, 0, 42 }, { 1, 100, 0, 30 } }
  local function resolveWith(facts)
    local call, handle = openCall({
      seed = 7,
      headers = { outgoing = headerTable(gatedRows), incoming = headerTable({}) },
      gateFacts = facts,
      definitions = definitions,
    })
    return call:view(handle)
  end
  local window = resolveWith({ towerCleared = true, weekday = 1, timeOfDay = 1 })
  Assert.equal(window.stage, "message", "the rematch window resolves inside its window")
  Assert.equal(window.lines[2].text, "line40", "the window gate selects its script")
  local offWindow = resolveWith({ towerCleared = true, weekday = 2, timeOfDay = 1 })
  Assert.equal(offWindow.stage, "message", "a missed window falls through to the contest row")
  Assert.equal(offWindow.lines[1].text, "greet", "the greeting prints before the script")
  Assert.equal(offWindow.lines[2].text, "line41", "the contest gate selects its script")
  local contest = resolveWith({ towerCleared = true, weekday = 4, timeOfDay = 1 })
  Assert.equal(contest.stage, "message", "a contest day resolves the contest row")
  Assert.equal(contest.lines[2].text, "line41", "a second contest day stays on its row")
  local takeover = resolveWith({ towerCleared = true, weekday = 0, timeOfDay = 1, takeover = true })
  Assert.equal(takeover.stage, "message", "a takeover resolves the takeover row")
  Assert.equal(takeover.lines[2].text, "line42", "the takeover gate selects its script")
end

-- A nil terminator stops the scan and reports the empty script, which
-- fails loudly through the missing definition instead of playing a
-- plausible row.
function T.tests.terminator_reports_the_empty_script()
  local definitions = { [30] = { kind = "none" }, [33] = { kind = "rematch" } }
  local strictMessages = fixtureMessages()
  strictMessages.resolveLine = function(_, _, scriptId)
    if definitions[scriptId] == nil then
      local Errors = require("libs.errors.src.Errors")
      local ScriptErrors = require("libs.script.src.errors")
      local failure = Errors.new(ScriptErrors.FEATURE_UNAVAILABLE, "missing script " .. tostring(scriptId), {})
      error({ code = failure.code, message = failure.message, context = failure.context, domain = "phone" })
    end
    return { tokens = { { kind = "glyph", text = "line" .. scriptId } } }
  end
  local call, handle = openCall({
    seed = 7,
    headers = { outgoing = headerTable({}), incoming = headerTable({}) },
    definitions = definitions,
    messages = strictMessages,
  })
  local view = call:view(handle)
  Assert.notNil(view.result, "the empty script terminates the call instead of playing text")
  assert(view.result ~= nil, "terminal result asserted above")
  Assert.notNil(view.result.error, "the unresolvable script carries its attribution")
end

-- Script types 1 and 2 draw the species pair from the trainer party and
-- the encounter slots and publish it for the text resolver.
function T.tests.chatter_scripts_draw_the_species_pair()
  local species = { party = { "rattata", "pidgey" }, slots = { "caterpie", "weedle" } }
  local messages = fixtureMessages()
  openCall({
    seed = 7,
    headers = { outgoing = headerTable({ { 1, 100, 1, 35 } }), incoming = headerTable({}) },
    gateFacts = { timeOfDay = 1 },
    species = species,
    messages = messages,
  })
  Assert.equal(species.trainer, 8, "the party draw reads the caller trainer number")
  Assert.equal(species.map, 99, "the encounter draw reads the caller wild encounter member")
  Assert.equal(species.band, "day", "time band one reads the day slots")
  Assert.equal(species.class, 2, "the encounter draw reads the caller class")
  local buffer = messages.speciesStaging
  Assert.notNil(buffer, "the species pair stages through the message facade")
  assert(type(buffer) == "table", "species staging staged above")
  local pair = buffer[CONTACT]
  Assert.notNil(pair, "the buffer carries the caller pair")
  assert(type(pair) == "table", "caller pair published above")
  Assert.isTrue(pair.a == "rattata" or pair.a == "pidgey", "species A comes from the party")
  Assert.isTrue(pair.b == "caterpie" or pair.b == "weedle", "species B comes from the encounter slots")
end

-- Generic chatter reads the compiled world owners for both the caller
-- party and the encounter slots: the live phone world resolves the
-- trainer template and map table instead of drawing from stub data.
-- Returns the staged species pair and the call view for one member.
---@param memberId integer caller wild encounter member identity
---@return table pair, table view
local function composedChatterPair(memberId)
  local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")
  local HgssTrainerCatalog = require("libs.hgss.src.battle.HgssTrainerCatalog")
  local HgssEncounterCatalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local MapHeaderWorld = require("tests.support.MapHeaderWorld")
  local trainerCatalog = HgssTrainerCatalog.new({
    trainers = {
      [8] = {
        trainerClass = 2,
        nameReference = { name = "TRAINER8" },
        party = {
          { species = "RATTATA", level = 4 },
          { species = "PIDGEY", level = 5 },
        },
      },
    },
    programs = {},
    nativeMovementByType = { stationary = 0 },
    fieldMessageBank = 728,
  })
  local encounterCatalog = HgssEncounterCatalog.new(EncounterFixture.vectorCatalog())
  local catalog = fixtureCatalog({
    outgoing = headerTable({ { 1, 100, 1, 35 } }),
    incoming = headerTable({}),
  }, memberId)
  local state = PokegearState.new({ seed = 7 }, { catalog = catalog })
  state:registerContact(CONTACT)
  local messages = fixtureMessages()
  local world = PhoneWorldContext.new({
    state = state,
    flags = {
      isFlagSet = function()
        return false
      end,
      getVar = function()
        return 0
      end,
    },
    runtime = {
      _trainerCatalog = trainerCatalog,
      _encounterCatalog = encounterCatalog,
      session = { currentMap = { mapId = 1 } },
      mapLoader = MapHeaderWorld.loader({ 1, 11 }),
      localClock = {
        nowLocal = function()
          return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
        end,
      },
    },
  })
  local call = PhoneCall.new({
    state = state,
    catalog = catalog,
    messages = messages,
    world = world,
    audio = instantAudio(),
    random = PokegearRandom.new(7),
  })
  local handle = call:begin({ id = "generic-world", contact = CONTACT, direction = "outgoing", kind = "ordinary" })
  call:step(handle, {})
  call:step(handle, {})
  local buffer = messages.speciesStaging
  Assert.notNil(buffer, "the species pair stages through the message facade")
  local pair = assert(buffer[CONTACT], "the buffer carries the caller pair")
  return pair, call:view(handle)
end

function T.tests.generic_chatter_reads_species_from_the_composed_world_owners()
  local pair = composedChatterPair(11)
  Assert.isTrue(pair.a == "RATTATA" or pair.a == "PIDGEY", "species A comes from the compiled trainer party")
  local encounterSpecies = { CHIKORITA = true, TOTODILE = true, EEVEE = true, SHEDINJA = true }
  Assert.isTrue(encounterSpecies[pair.b] == true, "species B comes from the compiled encounter slots")
end

-- A caller map with no encounter table (member 255, the source
-- ENCDATA_NA identity) still buffers the encounter species behind a
-- type-1 script: the source encounter draw returns SPECIES_RATTATA
-- without reading any table, so the composed catalog lookup that
-- would fail for member 255 is never consulted.
function T.tests.generic_chatter_without_encounter_table_buffers_rattata()
  local pair, view = composedChatterPair(255)
  Assert.isNil(view.result, "the no-table chatter call plays instead of failing")
  Assert.isTrue(pair.a == "RATTATA" or pair.a == "PIDGEY", "species A comes from the compiled trainer party")
  Assert.equal(pair.b, "RATTATA", "species B is the source no-table encounter draw")
end

-- The same no-table draw through stub world owners: incoming type-1
-- chatter for a member-255 caller (Huey and Alfred, whose lighthouse
-- map header carries no encounter table) never asks the world for
-- encounter slots and publishes RATTATA behind slot 11.
function T.tests.no_table_caller_type1_chatter_never_reads_encounter_slots()
  local species = { party = { "rattata", "pidgey" } }
  local world = fixtureWorld({ timeOfDay = 1 }, species)
  world.encounterSpecies = function()
    error("no encounter table for member 255", 0)
  end
  local messages = fixtureMessages()
  local call, handle = openCall({
    seed = 7,
    headers = { outgoing = headerTable({}), incoming = headerTable({ { 1, 100, 1, 35 } }) },
    direction = "incoming",
    memberId = 255,
    species = species,
    world = world,
    messages = messages,
  })
  local view = call:view(handle)
  Assert.isNil(view.result, "the no-table incoming chatter plays instead of failing")
  local pair = assert(messages.speciesStaging and messages.speciesStaging[CONTACT], "the pair stages")
  Assert.equal(pair.b, "RATTATA", "species B is the source no-table encounter draw")
end

-- Script type 2 is the source Generic2 handler, which buffers no
-- species at all: neither the party draw nor the encounter draw runs.
function T.tests.type2_chatter_buffers_no_species()
  local species = { party = { "rattata", "pidgey" }, slots = { "caterpie", "weedle" } }
  local messages = fixtureMessages()
  openCall({
    seed = 7,
    headers = { outgoing = headerTable({ { 1, 100, 2, 35 } }), incoming = headerTable({}) },
    gateFacts = { timeOfDay = 1 },
    species = species,
    messages = messages,
  })
  Assert.isNil(species.trainer, "type 2 never draws the caller party species")
  Assert.isNil(species.map, "type 2 never draws the encounter species")
  Assert.isNil(messages.speciesStaging and messages.speciesStaging[CONTACT], "type 2 stages no species pair")
end

return T
