-- The six episodic broadcasts: talk, search party, serial drama, the
-- password show, trainer profiles, and town people. Each program follows
-- its retail shape in tmp/pokeheartgold/src/application/pokegear/radio/
-- shows/: a setup sequence starts at tune-in, the intro prints, the
-- episode body prints, and the outro prints under the shared radio
-- jingle, whose completion ends the segment. Episode selection draws
-- from the shared draw stream with the source no-repeat and unlock rules.

local Errors = require("libs.errors.src.Errors")

---@class RadioEpisodeShow
---@field key string
---@field title string?
---@field host string?
---@field printer table<string, unknown>
---@field episodeId integer
---@field segmentDone boolean
---@field jingleStarted boolean
---@field update fun(self: RadioEpisodeShow)
local Episodes = {}

Episodes.TALK_KEY = "radio.talk"
Episodes.SEARCH_PARTY_KEY = "radio.search-party"
Episodes.SERIAL_DRAMA_KEY = "radio.serial-drama"
Episodes.BUENA_KEY = "radio.buena"
Episodes.TRAINER_PROFILES_KEY = "radio.trainer-profiles"
Episodes.TOWN_PEOPLE_KEY = "radio.town-people"

-- The shared episodic outro jingle (SEQ_GS_RADIO_JINGLE in radio_show.c)
-- and each show's continuing setup sequence role.
Episodes.JINGLE_SEQUENCE = "radio.talk.jingle"
Episodes.TALK_PROGRAM_SEQUENCE = "radio.talk.program"
Episodes.SEARCH_PARTY_PROGRAM_SEQUENCE = "radio.search-party.program"
Episodes.SERIAL_DRAMA_PROGRAM_SEQUENCE = "radio.serial-drama.program"
Episodes.BUENA_PROGRAM_SEQUENCE = "radio.buena.program"
Episodes.TRAINER_PROFILES_PROGRAM_SEQUENCE = "radio.trainer-profiles.program"
Episodes.TOWN_PEOPLE_PROGRAM_SEQUENCE = "radio.town-people.program"

Episodes.ERROR = {
  SEQUENCE_UNAVAILABLE = "POKEGEAR_RADIO_SEQUENCE_UNAVAILABLE",
}

-- Retail message banks (msgdata members) and zero-based entries per show:
-- 0 title, 1 host, 2 intro, 3 outro under the jingle.
local TALK_BANK = 414
local SEARCH_BANK = 419
local DRAMA_BANK = 413
local BUENA_BANK = 411
local PROFILES_BANK = 420
local TOWN_BANK = 415

local BUENA_TOKEN_BANK, BUENA_TOKEN_BASE = 66, 40
Episodes.PASSWORD_LABEL_BANK = BUENA_TOKEN_BANK
Episodes.PASSWORD_LABEL_ENTRY_BASE = BUENA_TOKEN_BASE
local BUENA_REPLY_WITH_CARD, BUENA_REPLY_WITHOUT_CARD = 4, 5
local BUENA_CARD_ITEM = "BLUE_CARD"

local TALK_PAIR_COUNT = 5
-- Talk flavor phrases buffer bank entries 6..18 and 19..31 by draw.
local TALK_FLAVOR_FIRST_BASE, TALK_FLAVOR_SECOND_BASE = 6, 19
local TALK_STEP_DIVISOR = 3
local TALK_PHRASE_MODULO = 13

-- Search Party episode unlock classes in source order
-- (pokemon_search_party.c sEpisodeUnlockFlags): always, Azalea Rockets,
-- Plain badge, Radio Tower rockets, 8/9/16 badges, Vermilion flypoint,
-- 16 badges. The unlocked list carries episode values in table order.
local SEARCH_EPISODE_UNLOCKS = {
  "always",
  "always",
  "azalea",
  "plain",
  "tower",
  "badges8",
  "badges9",
  "vermilion",
  "vermilion",
  "vermilion",
  "badges16",
  "badges16",
  "badges16",
}

-- That Town, These People episode unlock classes in source order
-- (that_town_these_people.c sEpisodeUnlockFlags).
local TOWN_EPISODE_UNLOCKS = {
  "always",
  "always",
  "always",
  "always",
  "always",
  "always",
  "always",
  "goldenrod",
  "mahogany",
  "blackthorn",
  "vermilion",
  "vermilion",
  "vermilion",
  "vermilion",
  "vermilion",
  "vermilion",
  "vermilion",
  "vermilion",
  "vermilion",
  "vermilion",
}

---@param services table<string, unknown>
---@return table<string, unknown> messages, table<string, unknown> printer
local function lineServices(services)
  local messages = assert(services.messages, "episodic broadcasts need a message formatter")
  assert(type(messages) == "table", "episodic broadcasts keep a message formatter")
  assert(type(messages.line) == "function", "the message formatter answers line requests")
  local printer = assert(services.printer, "episodic broadcasts need a line printer")
  assert(type(printer) == "table", "episodic broadcasts keep a line printer")
  assert(type(printer.push) == "function", "the line printer queues originals")
  return messages, printer
end

---@param lineText unknown
---@return string
local function originalText(lineText)
  assert(type(lineText) == "table" and type(lineText.text) == "string", "broadcast lines read as text")
  return lineText.text
end

---@param audio table<string, unknown>
---@param showKey string
---@param sequence string
local function startSequence(audio, showKey, sequence)
  local playRadio = audio.playRadio
  assert(type(playRadio) == "function", "the audio facade starts radio sequences")
  if playRadio(audio, sequence) ~= true then
    Errors.raise(
      Episodes.ERROR.SEQUENCE_UNAVAILABLE,
      "the episodic broadcast cannot start its sequence",
      { show = showKey, sequence = sequence }
    )
  end
end

---@param services table<string, unknown>
---@param label string
---@return integer
local function draw(services, label)
  local random = assert(services.random, "episodic broadcasts need their draw stream")
  assert(type(random) == "table" and type(random.lc) == "function", "the draw stream answers labelled draws")
  local value = random:lc(label)
  assert(type(value) == "number", "the draw stream answers numbers")
  return value --[[@as integer]]
end

-- Opens one episodic program: title and host read entry 0 and 1 of the
-- show bank, the setup sequence starts, body messages queue in order,
-- and initializing the outro message (after its pre-jingle delay and
-- scroll, RadioPrintAndPlayJingle) starts the shared outro jingle.
-- The segment ends once the printer completes and the jingle
-- finishes playing.
---@param showKey string
---@param services table<string, unknown>
---@param bank integer
---@param lineSpecs table<integer, { bank: integer, entry: integer, params: table<string, unknown>? }>|fun(): table<integer, { bank: integer, entry: integer, params: table<string, unknown>? }>
---@param hooks { onMessageInit: fun(index: integer)?, episodeId: integer?, programSequence: string }
---@return RadioEpisodeShow
local function openProgram(showKey, services, bank, lineSpecs, hooks)
  local messages, printer = lineServices(services)
  local audio = assert(services.audio, "episodic broadcasts need their audio facade")
  assert(type(audio) == "table", "episodic broadcasts keep an audio facade")
  local titleText = originalText(messages:line(bank, 0))
  local hostText = originalText(messages:line(bank, 1))
  ---@type table<integer, { bank: integer, entry: integer, params: table<string, unknown>? }>
  local specs
  if type(lineSpecs) == "function" then
    specs = lineSpecs()
  else
    specs = lineSpecs
  end
  assert(#specs > 0, "episodic broadcasts end on their outro message")
  for index, spec in ipairs(specs) do
    -- Every episodic show delays and scrolls once more after the last
    -- body message before the jingle outro initializes without the
    -- scroll-exit wait (shows/*_Print case before RadioPrintAndPlayJingle).
    local opts = index == #specs and { noScroll = true, preScroll = true } or nil
    printer:push(originalText(messages:line(spec.bank, spec.entry, spec.params)), opts)
  end
  startSequence(audio, showKey, hooks.programSequence)

  local show = {
    key = showKey,
    title = titleText,
    host = hostText,
    printer = printer,
    episodeId = hooks.episodeId or 0,
    segmentDone = false,
    jingleStarted = false,
  }
  -- The outro message queues last in every episodic program, so its
  -- initialization is the jingle start, exactly like
  -- RadioPrintAndPlayJingle.
  local outroIndex = #specs
  local function onMessageInit(index)
    if hooks.onMessageInit ~= nil then
      hooks.onMessageInit(index)
    end
    if index == outroIndex and show.jingleStarted ~= true then
      show.jingleStarted = true
      local playRadio = audio.playRadio
      assert(type(playRadio) == "function", "the audio facade starts radio sequences")
      playRadio(audio, Episodes.JINGLE_SEQUENCE)
    end
  end
  printer.onMessageInit = onMessageInit
  function show.update(self)
    if self.segmentDone then
      return
    end
    if self.jingleStarted ~= true then
      return
    end
    local state = printer.state
    assert(type(state) == "function", "the line printer reports its progress")
    if state(printer).complete ~= true then
      return
    end
    local playing = audio.radioIsPlaying
    assert(type(playing) == "function", "the audio facade reports playback liveness")
    if playing(audio) == true then
      return
    end
    self.segmentDone = true
  end
  return show --[[@as RadioEpisodeShow]]
end

---@param bank integer
---@param entry integer
---@param params table<string, unknown>?
---@return { bank: integer, entry: integer, params: table<string, unknown>? }
local function spec(bank, entry, params)
  return { bank = bank, entry = entry, params = params }
end

-- Picks the next episode index with the source no-repeat rule against the
-- previous segment's episode index (preserved across a commercial).
---@param services table<string, unknown>
---@param label string
---@param slots integer
---@return integer
local function pickEpisode(services, label, slots)
  assert(slots > 0, "serial broadcasts select from a non-empty episode rotation")
  local last = services.lastEpisodeId
  local episode = draw(services, label) % slots
  if episode == last then
    episode = (episode + 1) % slots
  end
  return episode
end

-- Builds the talk broadcast: intro, the outbreak announcement while an
-- outbreak is active, five landmark/species pairs sampled from the world
-- candidate maps (unique sections, uncaught preference), then step and
-- flavor draws in source order. Each pair prints the species line and
-- the flavor line buffered from the phrase entries.
---@param services table<string, unknown>
---@return table<integer, { bank: integer, entry: integer, params: table<string, unknown>? }>
local function buildTalkLines(services)
  local messages = assert(services.messages, "the talk broadcast needs its message formatter")
  local world = assert(services.world, "the talk broadcast needs its world facts")
  assert(type(world) == "table", "the talk broadcast keeps its world projection")
  assert(type(world.talkCandidates) == "function", "the world projection answers talk candidate maps")
  assert(type(world.dailySwarm) == "function", "the world projection answers the daily swarm")

  local candidates = world:talkCandidates()
  assert(type(candidates) == "table" and #candidates >= TALK_PAIR_COUNT, "talk sampling needs five candidate maps")
  local chosenSections = {}
  local pairs = {}
  for pair = 1, TALK_PAIR_COUNT do
    local candidate
    repeat
      local index = (draw(services, "talk-landmark-" .. pair) % #candidates) + 1
      candidate = candidates[index]
      assert(type(candidate) == "table", "talk candidates carry map records")
    until chosenSections[candidate.section] ~= true
    chosenSections[candidate.section] = true
    local all = assert(candidate.species, "talk candidates carry their species lists")
    local uncaught = assert(candidate.uncaught, "talk candidates carry their uncaught lists")
    assert(type(all) == "table" and #all > 0, "talk candidate maps carry species")
    assert(type(uncaught) == "table", "talk candidate uncaught lists read as lists")
    -- The source draws the priority coin only for a single priority
    -- species, and its priority branch always draws the species index
    -- (even modulo one), so the shared draw stream stays aligned.
    local species
    if #uncaught == 0 or (#uncaught == 1 and (draw(services, "talk-priority-coin-" .. pair) % 1000) < 500) then
      species = all[(draw(services, "talk-species-" .. pair) % #all) + 1]
    else
      species = uncaught[(draw(services, "talk-species-" .. pair) % #uncaught) + 1]
    end
    pairs[pair] = { section = candidate.section, species = species }
  end
  local step = ((draw(services, "talk-step") % TALK_STEP_DIVISOR) + 1) * 2
  local phrase1 = draw(services, "talk-phrase-1") % TALK_PHRASE_MODULO
  local phrase2 = draw(services, "talk-phrase-2") % TALK_PHRASE_MODULO

  local specs = { spec(TALK_BANK, 2) }
  local swarm = world:dailySwarm()
  if swarm ~= nil then
    assert(type(swarm) == "table", "the daily swarm reads as a record")
    -- The projection resolves the announced species for the stored
    -- seed (its source-table pick); the broadcast voices that species
    -- beside that map's section and never re-derives a method pick.
    specs[#specs + 1] = spec(TALK_BANK, 32, {
      landmark = assert(swarm.sectionEntry, "the outbreak announcement reads its selected map section"),
      species = assert(swarm.species, "the outbreak announcement reads its resolved species"),
    })
  end
  for pair = 1, TALK_PAIR_COUNT do
    local flavor1 = originalText(messages:line(TALK_BANK, TALK_FLAVOR_FIRST_BASE + phrase1))
    local flavor2 = originalText(messages:line(TALK_BANK, TALK_FLAVOR_SECOND_BASE + phrase2))
    specs[#specs + 1] = spec(TALK_BANK, 4, { landmark = pairs[pair].section, species = pairs[pair].species })
    specs[#specs + 1] = spec(TALK_BANK, 5, {
      landmark = pairs[pair].section,
      species = pairs[pair].species,
      phrase1 = flavor1,
      phrase2 = flavor2,
    })
    phrase1 = (phrase1 + step) % TALK_PHRASE_MODULO
    phrase2 = (phrase2 + step) % TALK_PHRASE_MODULO
  end
  specs[#specs + 1] = spec(TALK_BANK, 3)
  return specs
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioEpisodeShow
local function newTalk(showKey, services)
  assert(showKey == Episodes.TALK_KEY, "the talk broadcast opens its own show")
  local function talkLines()
    return buildTalkLines(services)
  end
  return openProgram(showKey, services, TALK_BANK, talkLines, {
    episodeId = 0,
    programSequence = Episodes.TALK_PROGRAM_SEQUENCE,
  })
end

---@param world table<string, unknown>
---@param unlockClass string
---@param badgeCount integer
---@return boolean
local function unlockSatisfied(world, unlockClass, badgeCount)
  if unlockClass == "always" then
    return true
  elseif unlockClass == "azalea" then
    return world:flagSet("FLAG_BEAT_AZALEA_ROCKETS") == true
  elseif unlockClass == "plain" then
    return world:hasBadge("plain") == true
  elseif unlockClass == "tower" then
    return world:flagSet("FLAG_BEAT_RADIO_TOWER_ROCKETS") == true
  elseif unlockClass == "badges8" then
    return badgeCount >= 8
  elseif unlockClass == "badges9" then
    return badgeCount >= 9
  elseif unlockClass == "badges16" then
    return badgeCount >= 16
  elseif unlockClass == "goldenrod" then
    return world:flypointVisited("GOLDENROD") == true
  elseif unlockClass == "mahogany" then
    return world:flypointVisited("MAHOGANY") == true
  elseif unlockClass == "blackthorn" then
    return world:flypointVisited("BLACKTHORN") == true
  elseif unlockClass == "vermilion" then
    return world:flypointVisited("VERMILION") == true
  end
  error("unknown episode unlock class " .. tostring(unlockClass), 0)
end

---@param services table<string, unknown>
---@param unlockClasses table<integer, string>
---@return table<integer, integer>
local function unlockedEpisodes(services, unlockClasses)
  local world = assert(services.world, "serial broadcasts need their world facts")
  assert(type(world) == "table", "serial broadcasts keep their world projection")
  assert(type(world.badgeCount) == "function", "the world projection answers the badge count")
  local badgeCount = world:badgeCount() --[[@as integer]]
  assert(type(badgeCount) == "number" and badgeCount % 1 == 0 and badgeCount >= 0, "badge counts stay integral")
  local unlocked = {}
  for index, unlockClass in ipairs(unlockClasses) do
    if unlockSatisfied(world, unlockClass, badgeCount) then
      unlocked[#unlocked + 1] = index - 1
    end
  end
  assert(#unlocked > 0, "serial broadcasts always unlock an episode")
  return unlocked
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioEpisodeShow
local function newSearchParty(showKey, services)
  assert(showKey == Episodes.SEARCH_PARTY_KEY, "the search party opens its own show")
  local unlocked = unlockedEpisodes(services, SEARCH_EPISODE_UNLOCKS)
  local episodeIndex = pickEpisode(services, "search-party-episode", #unlocked)
  local episode = unlocked[episodeIndex + 1]
  return openProgram(showKey, services, SEARCH_BANK, {
    spec(SEARCH_BANK, 2),
    spec(SEARCH_BANK, 4 + episode),
    spec(SEARCH_BANK, 3),
  }, {
    episodeId = episodeIndex,
    programSequence = Episodes.SEARCH_PARTY_PROGRAM_SEQUENCE,
  })
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioEpisodeShow
local function newSerialDrama(showKey, services)
  assert(showKey == Episodes.SERIAL_DRAMA_KEY, "the serial drama opens its own show")
  local episode = pickEpisode(services, "serial-drama-episode", 22)
  return openProgram(showKey, services, DRAMA_BANK, {
    spec(DRAMA_BANK, 2),
    spec(DRAMA_BANK, 4 + episode),
    spec(DRAMA_BANK, 3),
  }, {
    episodeId = episode,
    programSequence = Episodes.SERIAL_DRAMA_PROGRAM_SEQUENCE,
  })
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioEpisodeShow
local function newBuena(showKey, services)
  assert(showKey == Episodes.BUENA_KEY, "the password show opens its own broadcast")
  local world = assert(services.world, "the password show needs its world facts")
  assert(type(world) == "table", "the password show keeps its world projection")
  assert(type(world.buenaPassword) == "function", "the world projection answers the password identity")
  assert(type(world.hasItem) == "function", "the world projection answers inventory facts")
  assert(type(world.markBuenaHeard) == "function", "the world projection commits the heard flag")
  local password = math.floor(world:buenaPassword())
  assert(
    type(password) == "number" and password % 1 == 0 and password >= 0 and password < 30,
    "the broadcast password stays a thirty-entry index"
  )
  local withCard = world:hasItem(BUENA_CARD_ITEM, 1) == true
  local replyEntry = withCard and BUENA_REPLY_WITH_CARD or BUENA_REPLY_WITHOUT_CARD
  local function commitHeardOnReply(index)
    -- The heard flag commits when the reply message initializes, after
    -- the intro printer fully exits, and only while the Blue Card is
    -- held (buenas_password.c Print case 1).
    if index == 2 and withCard then
      world:markBuenaHeard()
    end
  end
  return openProgram(showKey, services, BUENA_BANK, {
    spec(BUENA_BANK, 2),
    spec(BUENA_BANK, replyEntry, { password = password }),
    spec(BUENA_BANK, 3),
  }, {
    episodeId = password,
    onMessageInit = commitHeardOnReply,
    programSequence = Episodes.BUENA_PROGRAM_SEQUENCE,
  })
end

-- Draws three distinct episode message ids from the unlocked field.
---@param services table<string, unknown>
---@param label string
---@param unlocked table<integer, integer>
---@param baseEntry integer
---@return integer[]
local function pickThreeEpisodes(services, label, unlocked, baseEntry)
  local picked = {}
  local seen = {}
  for slot = 1, 3 do
    local msgId
    repeat
      msgId = baseEntry + unlocked[(draw(services, label .. "-" .. slot) % #unlocked) + 1]
    until seen[msgId] ~= true
    seen[msgId] = true
    picked[slot] = msgId
  end
  return picked
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioEpisodeShow
local function newTrainerProfiles(showKey, services)
  assert(showKey == Episodes.TRAINER_PROFILES_KEY, "trainer profiles open their own show")
  local pool = {}
  for episode = 0, 15 do
    pool[#pool + 1] = episode
  end
  local picked = pickThreeEpisodes(services, "trainer-profile", pool, 4)
  return openProgram(showKey, services, PROFILES_BANK, {
    spec(PROFILES_BANK, 2),
    spec(PROFILES_BANK, picked[1]),
    spec(PROFILES_BANK, picked[2]),
    spec(PROFILES_BANK, picked[3]),
    spec(PROFILES_BANK, 3),
  }, {
    episodeId = 0,
    programSequence = Episodes.TRAINER_PROFILES_PROGRAM_SEQUENCE,
  })
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioEpisodeShow
local function newTownPeople(showKey, services)
  assert(showKey == Episodes.TOWN_PEOPLE_KEY, "town people open their own show")
  local unlocked = unlockedEpisodes(services, TOWN_EPISODE_UNLOCKS)
  local picked = pickThreeEpisodes(services, "town-person", unlocked, 4)
  return openProgram(showKey, services, TOWN_BANK, {
    spec(TOWN_BANK, 2),
    spec(TOWN_BANK, picked[1]),
    spec(TOWN_BANK, picked[2]),
    spec(TOWN_BANK, picked[3]),
    spec(TOWN_BANK, 3),
  }, {
    episodeId = 0,
    programSequence = Episodes.TOWN_PEOPLE_PROGRAM_SEQUENCE,
  })
end

-- Opens one of the six episodic broadcasts by its semantic show key. The
-- mapping is fixed; unknown keys are a programming error, never a quiet
-- generic broadcast.
---@param showKey string
---@param services table<string, unknown>
---@return RadioEpisodeShow
function Episodes.newShow(showKey, services)
  if showKey == Episodes.TALK_KEY then
    return newTalk(showKey, services)
  end
  if showKey == Episodes.SEARCH_PARTY_KEY then
    return newSearchParty(showKey, services)
  end
  if showKey == Episodes.SERIAL_DRAMA_KEY then
    return newSerialDrama(showKey, services)
  end
  if showKey == Episodes.BUENA_KEY then
    return newBuena(showKey, services)
  end
  if showKey == Episodes.TRAINER_PROFILES_KEY then
    return newTrainerProfiles(showKey, services)
  end
  if showKey == Episodes.TOWN_PEOPLE_KEY then
    return newTownPeople(showKey, services)
  end
  error("unknown episodic broadcast " .. tostring(showKey), 0)
end

return Episodes
