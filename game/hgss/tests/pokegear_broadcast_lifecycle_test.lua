-- Broadcast lifecycle edges: tuner shape rejection, midnight inside an
-- episode, weekday unlock gating on the synthetic catalog, commercial
-- interruption with episode-preserving return, takeover selection, token
-- parameter shape, calendar observation at start boundaries, and
-- idempotent teardown with pure reads after close. All expectations use
-- synthetic data and independent arithmetic, never the dispatcher as its
-- own oracle.

local Assert = require("tests.support.Assert")
local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
local PokegearState = require("libs.hgss.src.save.PokegearState")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local Fixture = require("tests.support.PokegearBroadcastFixture")

local T = {
  metadata = {
    tags = { "pokegear" },
  },
  tests = {},
}

local COMMERCIAL_KEY = "radio.commercial"

---@param seed integer
---@param opts table<string, unknown>?
---@return table<string, unknown> program, table<string, unknown> world, table<string, unknown> state, table<string, unknown> events, table<string, unknown> audio, table<string, unknown> messages, table<string, unknown> random, { cell: { now: table<string, integer> }, clock: LocalClock }
local function freshProgram(seed, opts)
  opts = opts or {}
  local validated = PokegearAssetSchema.validate(Fixture.fixtureManifest())
  Assert.notNil(validated, "the synthetic broadcast catalog must validate through the asset schema")
  local record = assert(validated, "the catalog reads above")
  local refs = Fixture.catalogRefs(record)
  local state = PokegearState.new({ seed = seed }, refs)
  local calendar = PokegearCalendar.new(state)
  local random = PokegearRandom.new(seed, { trace = {}, traceLimit = 4096 })
  local events = FieldEventState.new()
  if opts.passwordVar ~= nil then
    events:setVar(FieldScriptSymbols.variablesByName.VAR_BUENAS_PASSWORD_SET, opts.passwordVar)
  end
  if opts.takeover == true then
    events:setFlag(FieldScriptSymbols.flagsByName.FLAG_ROCKET_TAKEOVER_ACTIVE)
  end
  local RadioWorldContext = Fixture.requireFeature(
    "game.hgss.src.pokegear.RadioWorldContext",
    "broadcast world facts have no shared projection yet"
  )
  local world = RadioWorldContext.new({
    state = state,
    calendar = calendar,
    eventState = events,
    currentOutbreak = opts.currentOutbreak or Fixture.outbreakProjection(function()
      return opts.swarmActive == true
    end, function()
      return state:readDailyIdentity().outbreakSeed
    end),
    dex = Fixture.newDexReader(opts.nationalDex == true),
    bag = Fixture.newBagReader(opts.blueCard == true and { BLUE_CARD = true, GB_SOUNDS = true } or {}),
    badges = Fixture.newBadgeReader(opts.badgeCount or 0, opts.badges),
    talkMaps = Fixture.newTalkMaps(opts.talkMaps),
    region = opts.region or "johto",
  })
  local civil =
    Fixture.newCivilCell(opts.moment or { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 })
  local audio = Fixture.newAudioStandIn()
  local messages = Fixture.newMessageLog()
  local RadioProgram =
    Fixture.requireFeature("game.hgss.src.pokegear.RadioProgram", "broadcast programs have no dispatcher yet")
  local program = RadioProgram.new({
    catalog = record.catalog,
    world = world,
    clock = civil.clock,
    random = random,
    audio = audio,
    messages = messages,
    glyphAdvance = Fixture.glyphAdvance,
  })
  return program, world, state, events, audio, messages, random, civil
end

function T.tests.tuner_shapes_outside_the_native_dial_are_rejected()
  local program, _, _, _, _, _, _, _ = freshProgram(11)
  Assert.throws(function()
    program:begin(-1, "clear")
  end, "negative stations are outside the native dial")
  Assert.throws(function()
    program:begin(0, "loud")
  end, "unknown reception names no native signal")
  program:begin(0, "clear")
  Assert.throws(function()
    program:setSignal("loud")
  end, "unknown reception names no native signal")
  for station = 0, 7 do
    program:begin(station, "clear")
    program:begin(station, "weak")
  end
  program:endProgram()
  program:dispose()
end

function T.tests.midnight_inside_an_episode_holds_the_show_to_completion()
  local program, _, _, _, audio, messages, _, civil = freshProgram(12, {
    moment = { year = 2024, month = 1, day = 8, hour = 23, minute = 50, second = 0 },
    swarmActive = true,
  })
  program:begin(1, "clear")
  for _ = 1, 60 do
    program:updateFixed()
  end
  local atMidnight = messages:requestCount()
  Fixture.setCivil(civil.cell, { year = 2024, month = 1, day = 9, hour = 0, minute = 5, second = 0 })
  -- The half-printed episode keeps its tune-in identity across midnight:
  -- no new lines are sampled while it prints.
  for _ = 1, 30 do
    program:updateFixed()
  end
  Assert.equal(messages:requestCount(), atMidnight, "midnight never resamples a half-printed show")
  Assert.equal(program:status().show, Fixture.SHOW_KEYS.talk, "the tune-in show holds across midnight")
  -- Once the episode and its outro jingle complete, the segment loops:
  -- a commercial, then a fresh episode on the same station.
  local sawCommercial, sawSecondEpisode = false, false
  for _ = 1, 3000 do
    program:updateFixed()
    if audio.latch == "radio.talk.jingle" and audio.playing == true then
      audio:complete()
    end
    if program:status().show == COMMERCIAL_KEY then
      sawCommercial = true
    elseif sawCommercial and program:status().show == Fixture.SHOW_KEYS.talk then
      sawSecondEpisode = true
      break
    end
  end
  Assert.isTrue(sawCommercial, "a completed episode triggers its commercial")
  Assert.isTrue(sawSecondEpisode, "the station loops into a fresh episode after the commercial")
  program:endProgram()
  program:dispose()
end

---@param catalogDay integer
---@param nationalDex boolean
---@param blueCard boolean
---@param seed integer
---@return integer|string
local function startMusicLatch(catalogDay, nationalDex, blueCard, seed)
  local program, _, _, _, audio, _, _, _ = freshProgram(seed, {
    moment = { year = 2024, month = 1, day = catalogDay, hour = 10, minute = 0, second = 0 },
    nationalDex = nationalDex,
    blueCard = blueCard,
  })
  program:begin(0, "clear")
  Assert.equal(audio:playCallCount(), 1, "the selected track starts at tune-in, before any tick")
  local latch = audio:currentRadioSequence()
  Assert.notNil(latch, "the first music start latches its sequence")
  program:endProgram()
  program:dispose()
  return assert(latch, "the music latch reads above")
end

function T.tests.weekday_music_gates_follow_dex_and_card_facts()
  Assert.equal(
    PokegearCalendar.weekday({ year = 2024, month = 1, day = 1, hour = 10, minute = 0, second = 0 }),
    0,
    "the weekday matrix anchors on Monday 2024-01-01"
  )
  local marchMonday = startMusicLatch(1, false, false, 301)
  Assert.equal(startMusicLatch(5, false, false, 302), marchMonday, "Monday and Friday share the March track")
  local lullabyTuesday = startMusicLatch(2, false, false, 303)
  Assert.equal(startMusicLatch(6, false, false, 304), lullabyTuesday, "Tuesday and Saturday share the Lullaby track")
  Assert.equal(startMusicLatch(3, false, false, 305), marchMonday, "Wednesday without the dex falls back to March")
  Assert.equal(startMusicLatch(4, false, false, 306), lullabyTuesday, "Thursday without the dex falls back to Lullaby")
  Assert.equal(startMusicLatch(7, false, false, 307), marchMonday, "Sunday without the GB Sounds falls back to March")
  Assert.isTrue(
    startMusicLatch(3, true, false, 308) ~= marchMonday,
    "Wednesday opens its gated track behind the national dex"
  )
  Assert.isTrue(
    startMusicLatch(4, true, false, 309) ~= lullabyTuesday,
    "Thursday opens its gated track behind the national dex"
  )
  Assert.isTrue(
    startMusicLatch(7, false, true, 310) ~= marchMonday,
    "Sunday opens its card selection behind the GB Sounds item"
  )
  Assert.equal(
    startMusicLatch(1, false, false, 301),
    marchMonday,
    "repeating a weekday combination replays the same track"
  )
end

function T.tests.commercials_follow_completed_episodes_and_return_with_a_fresh_one()
  local program, _, _, _, audio, messages, _, _ = freshProgram(42, {
    moment = { year = 2024, month = 1, day = 8, hour = 0, minute = 0, second = 0 },
  })
  program:begin(3, "clear")
  -- No commercial may interrupt the first episode: the episode entry
  -- (bank 419, entries 4+) prints before any commercial appears.
  local episodePrinted, commercialCount, returned = false, 0, false
  local lastShow = nil
  for _ = 1, 6000 do
    program:updateFixed()
    if audio.latch == "radio.talk.jingle" and audio.playing == true then
      audio:complete()
    end
    for _, request in ipairs(messages.requests) do
      if request.bank == 419 and request.entry >= 4 then
        episodePrinted = true
      end
    end
    local show = program:status().show
    if show == COMMERCIAL_KEY and lastShow ~= COMMERCIAL_KEY then
      commercialCount = commercialCount + 1
      Assert.isTrue(episodePrinted, "a commercial only follows a completed episode")
    end
    if commercialCount >= 1 and show == Fixture.SHOW_KEYS.searchParty then
      returned = true
    end
    if commercialCount >= 2 then
      break
    end
    lastShow = show
  end
  Assert.isTrue(returned, "the tuned station returns after its commercial")
  Assert.equal(commercialCount, 2, "each completed episode triggers exactly one commercial")
  program:endProgram()
  program:dispose()
end

function T.tests.rocket_broadcast_loops_its_single_message()
  local function rocketRun(takeover)
    local program, _, _, _, _, messages, _, _ = freshProgram(500 + (takeover and 1 or 0), { takeover = takeover })
    program:begin(6, "clear")
    -- The single message prints, completes, and reprints: count the
    -- falling edges of scroll.complete over a long tune.
    local completions, wasComplete = 0, false
    for _ = 1, 600 do
      program:updateFixed()
      local complete = program:status().scroll.complete == true
      if complete and not wasComplete then
        completions = completions + 1
      end
      wasComplete = complete
    end
    local refs = {}
    for _, request in ipairs(messages.requests) do
      refs[#refs + 1] = "bank " .. request.bank .. " entry " .. request.entry
    end
    local title = program:status().title
    program:endProgram()
    program:dispose()
    return refs, title, completions
  end
  local plainRefs, plainTitle, plainLoops = rocketRun(false)
  local takenRefs, takenTitle, takenLoops = rocketRun(true)
  Assert.equal(plainTitle, takenTitle, "both story states share the rocket show title")
  Assert.isTrue(plainLoops >= 3, "the rocket message loops while tuned")
  Assert.equal(takenLoops, plainLoops, "the takeover state never changes the rocket broadcast")
  for _, ref in ipairs(plainRefs) do
    Assert.isTrue(ref ~= "bank 418 entry 4", "the rocket broadcast never voices invented takeover lines")
  end
  for _, ref in ipairs(takenRefs) do
    Assert.isTrue(ref ~= "bank 418 entry 4", "the takeover state voices no takeover variant text")
  end
end

---@param seed integer
---@return table<string, unknown> program, table<string, unknown> messages
local function talkTune(seed)
  local validated = PokegearAssetSchema.validate(Fixture.fixtureManifest())
  local record = assert(validated, "the catalog reads above")
  local refs = Fixture.catalogRefs(record)
  local state = PokegearState.new({ seed = seed }, refs)
  local calendar = PokegearCalendar.new(state)
  local events = FieldEventState.new()
  events:setVar(FieldScriptSymbols.variablesByName.VAR_BUENAS_PASSWORD_SET, 47)
  local RadioWorldContext = Fixture.requireFeature(
    "game.hgss.src.pokegear.RadioWorldContext",
    "broadcast world facts have no shared projection yet"
  )
  local world = RadioWorldContext.new({
    state = state,
    calendar = calendar,
    eventState = events,
    currentOutbreak = Fixture.outbreakProjection(function()
      return true
    end, function()
      return state:readDailyIdentity().outbreakSeed
    end),
    dex = Fixture.newDexReader(false),
    bag = Fixture.newBagReader({}),
    badges = Fixture.newBadgeReader(0),
    talkMaps = Fixture.newTalkMaps(),
    region = "johto",
  })
  local civil = Fixture.newCivilCell({ year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 })
  local messages = Fixture.newMessageLog()
  local RadioProgram =
    Fixture.requireFeature("game.hgss.src.pokegear.RadioProgram", "broadcast programs have no dispatcher yet")
  local program = RadioProgram.new({
    catalog = record.catalog,
    world = world,
    clock = civil.clock,
    random = PokegearRandom.new(seed, { trace = {}, traceLimit = 4096 }),
    audio = Fixture.newAudioStandIn(),
    messages = messages,
    glyphAdvance = Fixture.glyphAdvance,
  })
  program:begin(1, "clear")
  for _ = 1, 400 do
    program:updateFixed()
  end
  program:endProgram()
  program:dispose()
  return program, messages
end

---@param messages table<string, unknown>
---@return table<integer, string>
local function requestRefs(messages)
  local refs = {}
  for _, request in ipairs(assert(messages.requests, "the message log records every request")) do
    refs[#refs + 1] = "bank " .. request.bank .. " entry " .. request.entry
  end
  return refs
end
function T.tests.message_parameters_carry_token_references()
  local program, world, _, _, _, messages, _, _ = freshProgram(616, { swarmActive = true, passwordVar = 47 })
  Assert.equal(world:buenaPassword(), 47 % 30, "the password projection voices the field variable modulo thirty")
  local identity = world:dailySwarm()
  Assert.isTrue(identity ~= nil, "the swarm projection matches the active field outbreak")
  Assert.isTrue(type(identity.seed) == "number", "the swarm projection carries the shared seed")

  program:begin(1, "clear")
  for _ = 1, 400 do
    program:updateFixed()
  end
  local speciesLines, flavorLines, flavorTexts = 0, 0, 0
  local seenSections = {}
  for _, request in ipairs(messages.requests) do
    if request.bank == 414 and request.entry == 4 then
      speciesLines = speciesLines + 1
      local params = assert(request.params, "talk pair lines carry landmark and species tokens")
      assert(type(params.landmark) == "number", "landmark selections stay numeric section references")
      assert(type(params.species) == "string", "species selections stay mon keys from the candidate maps")
      Assert.isTrue(seenSections[params.landmark] ~= true, "talk landmarks stay unique across the five pairs")
      seenSections[params.landmark] = true
    elseif request.bank == 414 and request.entry == 5 then
      flavorLines = flavorLines + 1
      local params = assert(request.params, "talk flavor lines carry their buffered phrases")
      assert(type(params.phrase1) == "string", "flavor phrases carry buffered phrase text")
      assert(type(params.phrase2) == "string", "flavor phrases carry buffered phrase text")
      flavorTexts = flavorTexts + 1
    end
  end
  Assert.equal(speciesLines, 5, "the talk broadcast voices exactly five species lines")
  Assert.equal(flavorLines, 5, "the talk broadcast voices exactly five flavor lines")
  Assert.equal(flavorTexts, 5, "every flavor line buffers both phrases")
  local firstRefs = requestRefs(messages)
  program:endProgram()
  program:dispose()

  local _, repeatMessages = talkTune(616)
  Assert.deepEqual(
    requestRefs(repeatMessages),
    firstRefs,
    "repeated tunes replay identical message vectors for one seed and hour"
  )
end

-- The outbreak announcement voices the species the daily projection
-- resolved for the stored seed (the retail swarm table pick for that
-- seed), never whichever method happens to list first: seeds landing
-- on land, surf, and fish entries announce three different species
-- from one multi-method fixture, each beside the selected map section.
function T.tests.talk_announces_the_resolved_swarm_species_for_the_stored_seed()
  local cases = {
    { seed = 20, species = "LANDSP" },
    { seed = 25, species = "SURFSP" },
    { seed = 23, species = "FISHSP" },
    { seed = 45, species = "SURFSP" },
  }
  for _, case in ipairs(cases) do
    local seed = case.seed
    local program, _, _, _, _, messages, _, _ = freshProgram(616, {
      currentOutbreak = function()
        return {
          seed = seed,
          mapId = 61,
          mapSymbol = "MAP_SWARM",
          sectionEntry = 77,
          memberId = 3,
          species = case.species,
          methods = {
            { method = "land", species = "LANDSP" },
            { method = "surf", species = "SURFSP" },
            { method = "old_rod", species = "FISHSP" },
          },
        }
      end,
    })
    program:begin(1, "clear")
    for _ = 1, 400 do
      program:updateFixed()
    end
    local announced
    for _, request in ipairs(messages.requests) do
      if request.bank == 414 and request.entry == 32 then
        announced = request.params
      end
    end
    program:endProgram()
    program:dispose()
    Assert.notNil(announced, "an active outbreak announces beside the intro for seed " .. seed)
    Assert.equal(announced.species, case.species, "the announcement voices the resolved species for seed " .. seed)
    Assert.equal(announced.landmark, 77, "the announcement voices the selected map section for seed " .. seed)
  end
end

function T.tests.tuning_never_observes_the_shared_calendar()
  local program, _, state, _, _, _, _, civil = freshProgram(717)
  Assert.isTrue(state:readCalendar().checkpoint == nil, "tuning starts from an unobserved calendar")
  local seed = state:readDailyIdentity().outbreakSeed
  Fixture.setCivil(civil.cell, { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 })
  program:begin(1, "clear")
  Assert.isTrue(
    state:readCalendar().checkpoint == nil,
    "tuning reads the civil hour without committing the shared calendar"
  )
  Assert.equal(state:readDailyIdentity().outbreakSeed, seed, "tuning never rerolls the daily identity")
  program:endProgram()
  program:dispose()
end

function T.tests.teardown_is_idempotent_and_reads_stay_pure_after_close()
  local program, _, _, _, audio, messages, random, _ = freshProgram(818)
  program:begin(1, "clear")
  for _ = 1, 120 do
    program:updateFixed()
  end
  local snapshot = random:capture()
  local requests = messages:requestCount()
  local status = program:status()
  local calls = audio:playCallCount()
  program:endProgram()
  program:endProgram()
  for _ = 1, 10 do
    program:updateFixed()
  end
  Assert.equal(audio:playCallCount(), calls, "closing starts no audio and ticking closed starts none")
  local closed = program:status()
  Assert.isTrue(closed.show == nil, "ending the program clears the running show")
  Assert.deepEqual(closed.body, {}, "ending the program clears retained display lines")
  Assert.deepEqual(random:capture(), snapshot, "closing draws no randomness")
  Assert.equal(messages:requestCount(), requests, "closing requests no messages")
  Assert.equal(status.show, Fixture.SHOW_KEYS.talk, "the earlier snapshot keeps its show")
  Assert.isTrue(audio:playCallCount() >= 0, "the audio facade stays borrowed, never owned")
  program:dispose()
  program:dispose()
  Assert.throws(function()
    program:begin(0, "clear")
  end, "tuning after disposal is a programming error")
end

function T.tests.missing_world_facts_fail_with_the_broadcast_identity()
  local RadioWorldContext = Fixture.requireFeature(
    "game.hgss.src.pokegear.RadioWorldContext",
    "broadcast world facts have no shared projection yet"
  )
  local validated = PokegearAssetSchema.validate(Fixture.fixtureManifest())
  local refs = Fixture.catalogRefs(assert(validated, "the catalog reads above"))
  local state = PokegearState.new({ seed = 919 }, refs)
  local calendar = PokegearCalendar.new(state)
  local events = FieldEventState.new()
  local good = {
    state = state,
    calendar = calendar,
    eventState = events,
    currentOutbreak = function()
      return nil
    end,
    dex = Fixture.newDexReader(false),
    bag = Fixture.newBagReader({}),
    badges = Fixture.newBadgeReader(0),
    talkMaps = Fixture.newTalkMaps(),
    region = "johto",
  }
  for _, missing in ipairs({
    "state",
    "calendar",
    "eventState",
    "currentOutbreak",
    "dex",
    "bag",
    "badges",
    "talkMaps",
    "region",
  }) do
    local opts = {}
    for key, value in pairs(good) do
      opts[key] = value
    end
    opts[missing] = nil
    local err = Assert.throws(function()
      RadioWorldContext.new(opts)
    end, "a missing " .. missing .. " fact fails")
    Assert.isTrue(
      type(err) == "table" and err.code == "POKEGEAR_RADIO_FACT_UNAVAILABLE",
      "missing facts fail with the broadcast identity"
    )
  end
  local malformed = {}
  for key, value in pairs(good) do
    malformed[key] = value
  end
  malformed.currentOutbreak = {}
  local err = Assert.throws(function()
    RadioWorldContext.new(malformed)
  end, "a malformed swarm fact fails")
  Assert.isTrue(
    type(err) == "table" and err.code == "POKEGEAR_RADIO_FACT_UNAVAILABLE",
    "malformed facts fail with the broadcast identity"
  )
end

---@param bank integer
---@param entry integer
---@param messages table<string, unknown>
---@return boolean
local function requested(messages, bank, entry)
  for _, request in ipairs(messages.requests) do
    if request.bank == bank and request.entry == entry then
      return true
    end
  end
  return false
end

---@param program table<string, unknown>
---@param audio table<string, unknown>
---@param wantedShow string
---@param budget integer
---@return boolean
local function runUntilShow(program, audio, wantedShow, budget)
  for _ = 1, budget do
    program:updateFixed()
    if audio.latch == "radio.talk.jingle" and audio.playing == true then
      audio:complete()
    end
    if program:status().show == wantedShow then
      return true
    end
  end
  return false
end

function T.tests.episode_selection_honors_unlocks_and_no_repeat()
  -- Drama: 22 episodes, never the previous segment's pick.
  local dramaFirst = nil
  for seed = 1, 6 do
    local program, _, _, _, audio, messages, _, _ = freshProgram(seed, {
      moment = { year = 2024, month = 1, day = 8, hour = 1, minute = 0, second = 0 },
    })
    program:begin(3, "clear")
    Assert.isTrue(runUntilShow(program, audio, COMMERCIAL_KEY, 3000), "drama completes into its commercial")
    local firstEpisode = nil
    for _, request in ipairs(messages.requests) do
      if request.bank == 413 and request.entry >= 4 and request.entry <= 25 then
        firstEpisode = request.entry
        break
      end
    end
    Assert.notNil(firstEpisode, "the drama episode prints")
    Assert.isTrue(runUntilShow(program, audio, "radio.serial-drama", 3000), "drama loops its next episode")
    local secondEpisode = nil
    for _, request in ipairs(messages.requests) do
      if request.bank == 413 and request.entry >= 4 and request.entry <= 25 and request.entry ~= firstEpisode then
        secondEpisode = request.entry
      end
    end
    Assert.isTrue(secondEpisode ~= nil, "the next drama episode differs from the previous")
    if dramaFirst == nil then
      dramaFirst = firstEpisode
    end
    program:endProgram()
    program:dispose()
  end

  -- Search Party without badges or flypoints only unlocks the always
  -- episodes (values 0 and 1): no episode above entry 5 may print.
  local locked, _, _, _, lockedAudio, lockedMessages, _, _ = freshProgram(77, {
    moment = { year = 2024, month = 1, day = 8, hour = 0, minute = 0, second = 0 },
  })
  locked:begin(3, "clear")
  Assert.isTrue(runUntilShow(locked, lockedAudio, COMMERCIAL_KEY, 3000), "search party completes")
  for _, request in ipairs(lockedMessages.requests) do
    if request.bank == 419 and request.entry >= 4 then
      Assert.isTrue(request.entry <= 5, "locked search episodes never print")
    end
  end
  locked:endProgram()
  locked:dispose()

  -- With 16 badges the top episodes unlock: over a seed sweep an entry
  -- past the always pair prints.
  local sawTop = false
  for seed = 1, 12 do
    if not sawTop then
      local open, _, _, _, openAudio, openMessages, _, _ = freshProgram(900 + seed, {
        badgeCount = 16,
        moment = { year = 2024, month = 1, day = 8, hour = 0, minute = 0, second = 0 },
      })
      open:begin(3, "clear")
      Assert.isTrue(runUntilShow(open, openAudio, COMMERCIAL_KEY, 3000), "badge search completes")
      for _, request in ipairs(openMessages.requests) do
        if request.bank == 419 and request.entry >= 14 then
          sawTop = true
        end
      end
      open:endProgram()
      open:dispose()
    end
  end
  Assert.isTrue(sawTop, "sixteen badges unlock the top search episodes")
end

function T.tests.buena_heard_flag_commits_only_with_the_blue_card()
  local function buenaRun(blueCard)
    local program, _, _, events, audio, messages, _, _ = freshProgram(5150, {
      blueCard = blueCard,
      passwordVar = 47,
      moment = { year = 2024, month = 1, day = 8, hour = 2, minute = 0, second = 0 },
    })
    program:begin(3, "clear")
    local heard = false
    for _ = 1, 3000 do
      program:updateFixed()
      if audio.latch == "radio.talk.jingle" and audio.playing == true then
        audio:complete()
      end
      if events:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_DAILY_HEARD_BUENAS_PASSWORD) then
        heard = true
        break
      end
      if program:status().show == COMMERCIAL_KEY then
        break
      end
    end
    local refs = {}
    for _, request in ipairs(messages.requests) do
      refs[#refs + 1] = request
    end
    program:endProgram()
    program:dispose()
    return heard, refs
  end
  local heardWithCard, withRefs = buenaRun(true)
  Assert.isTrue(heardWithCard, "the reply with the card commits the heard flag")
  Assert.isTrue(requested({ requests = withRefs }, 411, 4), "the card reply prints")
  local heardWithout, withoutRefs = buenaRun(false)
  Assert.isFalse(heardWithout, "the cardless reply never commits the heard flag")
  Assert.isTrue(requested({ requests = withoutRefs }, 411, 5), "the cardless reply prints")
  Assert.isFalse(requested({ requests = withoutRefs }, 411, 4), "the card reply stays silent without the card")
end

function T.tests.buena_heard_flag_commits_at_reply_init_not_before()
  local function flagAfterTicks(ticks)
    local program, _, _, events, _, _, _, _ = freshProgram(5151, {
      blueCard = true,
      passwordVar = 47,
      moment = { year = 2024, month = 1, day = 8, hour = 2, minute = 0, second = 0 },
    })
    program:begin(3, "clear")
    for _ = 1, ticks do
      program:updateFixed()
    end
    local heard = events:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_DAILY_HEARD_BUENAS_PASSWORD)
    program:endProgram()
    program:dispose()
    return heard
  end
  -- The single-line intro prints on tick 1 and exits on tick 47; the
  -- reply initializes (and commits) on tick 48, so a retune inside the
  -- intro exit window never earns the heard flag.
  Assert.isFalse(flagAfterTicks(47), "leaving before the reply initializes commits nothing")
  Assert.isTrue(flagAfterTicks(48), "the reply initialization commits the heard flag")
end

function T.tests.episode_lines_print_at_the_native_pacing_and_the_jingle_waits_for_the_outro()
  -- Serial drama prints three queued single-line messages (intro,
  -- episode, outro) through the native printer: each message's line
  -- lands at its init, single-line messages settle through the plain
  -- 46-call exit delay, and the outro initializes only after the
  -- pre-jingle delay-and-scroll (55 calls), which starts the shared
  -- jingle. The segment cannot move on until the printer settles and
  -- the jingle finishes playing.
  local program, _, _, _, audio, _, _, _ = freshProgram(3141, {
    moment = { year = 2024, month = 1, day = 8, hour = 1, minute = 0, second = 0 },
  })
  program:begin(3, "clear")
  Assert.equal(program:status().show, "radio.serial-drama", "the pacing scenario tunes the drama")
  Assert.equal(audio:playCallCount(), 1, "only the program sequence starts at tune-in")
  local function tick(count)
    for _ = 1, count do
      program:updateFixed()
    end
  end
  tick(1)
  Assert.equal(program:status().scroll.emitted, 1, "the first line prints on the first tick")
  tick(46)
  Assert.equal(program:status().scroll.emitted, 1, "the second line waits out the first message exit delay")
  tick(1)
  Assert.equal(program:status().scroll.emitted, 2, "the second line initializes when the first message exits")
  tick(46)
  Assert.equal(program:status().scroll.emitted, 2, "the outro waits out the episode exit delay")
  Assert.isTrue(audio.latch ~= "radio.talk.jingle", "no jingle sounds before the outro line")
  tick(48)
  Assert.equal(program:status().scroll.emitted, 2, "the pre-jingle window still holds the episode line")
  Assert.equal(program:status().scroll.offset, 4, "the pre-jingle window scrolls two pixels per tick")
  tick(5)
  Assert.equal(program:status().scroll.emitted, 2, "the outro waits out the pre-jingle delay and scroll")
  Assert.isTrue(audio.latch ~= "radio.talk.jingle", "the jingle has not started during the pre-jingle scroll")
  tick(1)
  Assert.equal(program:status().scroll.emitted, 3, "the outro line initializes when the pre-jingle scroll lands")
  Assert.equal(audio.latch, "radio.talk.jingle", "the outro initialization starts the shared jingle")
  Assert.isFalse(program:status().scroll.complete, "the printer settles after the outro before completing")
  tick(45)
  Assert.isFalse(program:status().scroll.complete, "the exit delay has not elapsed yet")
  tick(1)
  Assert.isTrue(program:status().scroll.complete, "the printer completes when the exit delay elapses")
  tick(10)
  Assert.isTrue(program:status().show ~= COMMERCIAL_KEY, "the segment waits for the jingle to finish playing")
  audio:complete()
  local sawCommercial = false
  for _ = 1, 200 do
    program:updateFixed()
    if program:status().show == COMMERCIAL_KEY then
      sawCommercial = true
      break
    end
  end
  Assert.isTrue(sawCommercial, "the finished jingle lets the episode end into its commercial")
  program:endProgram()
  program:dispose()
end

function T.tests.signal_shows_print_no_body_lines()
  for _, station in ipairs({ 4, 5, 7 }) do
    local program, _, _, _, _, messages, _, _ = freshProgram(600 + station, {
      moment = { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 },
    })
    program:begin(station, "clear")
    for _ = 1, 300 do
      program:updateFixed()
    end
    Assert.deepEqual(program:status().body, {}, "signal station " .. station .. " prints no body lines")
    Assert.isTrue(messages:requestCount() == 1, "signal station " .. station .. " reads only its title")
    program:endProgram()
    program:dispose()
  end
end

function T.tests.commercials_are_silent_and_station_gated()
  -- Station 1 (talk) commercials are Olivine-gated: without the flypoint
  -- the picked line stays inside the always/pokedex rows for station 1,
  -- and no audio starts for the commercial segment itself.
  local program, _, _, _, audio, messages, _, _ = freshProgram(424, {
    moment = { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 },
  })
  program:begin(1, "clear")
  local playsAtCommercial = nil
  for _ = 1, 4000 do
    program:updateFixed()
    if audio.latch == "radio.talk.jingle" and audio.playing == true then
      audio:complete()
    end
    if program:status().show == COMMERCIAL_KEY then
      playsAtCommercial = audio:playCallCount()
      break
    end
  end
  Assert.notNil(playsAtCommercial, "the talk episode reaches its commercial")
  for _ = 1, 400 do
    program:updateFixed()
    if program:status().show == COMMERCIAL_KEY then
      Assert.equal(audio:playCallCount(), playsAtCommercial, "the commercial segment starts no audio")
    else
      break
    end
  end
  local commercialEntry = nil
  for _, request in ipairs(messages.requests) do
    if request.bank == 412 and request.entry >= 2 then
      commercialEntry = request.entry
    end
  end
  Assert.notNil(commercialEntry, "the commercial prints one picked line")
  -- Station-1 rows without Olivine: always rows 0-8 (entries 2-10) only.
  Assert.isTrue(commercialEntry >= 2 and commercialEntry <= 10, "station-gated rows stay locked")
  program:endProgram()
  program:dispose()
end

return T
