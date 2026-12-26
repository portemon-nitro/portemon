-- The five special broadcasts: flute, unown, rocket, mahogany, and the
-- bounded commercial segment. The signal shows print only their title
-- (their retail Print returns FALSE forever), the rocket show loops its
-- single message, and commercials are silent text picked from the
-- gated thirty-six entry table (commercials.c).

local Errors = require("libs.errors.src.Errors")

---@class RadioSpecialShow
---@field key string
---@field title string?
---@field host string?
---@field printer table<string, unknown>
---@field episodeId integer
---@field loopsForever boolean
---@field update fun(self: RadioSpecialShow)
local Special = {}

Special.POKE_FLUTE_KEY = "radio.poke-flute"
Special.UNOWN_KEY = "radio.unown"
Special.ROCKET_KEY = "radio.rocket"
Special.MAHOGANY_KEY = "radio.mahogany"
Special.COMMERCIAL_KEY = "radio.commercial"

Special.ERROR = {
  SEQUENCE_UNAVAILABLE = "POKEGEAR_RADIO_SEQUENCE_UNAVAILABLE",
}

local FLUTE_BANK = 417
local FLUTE_SEQUENCE = "radio.flute"
local UNOWN_BANK = 410
local UNOWN_SEQUENCE = "radio.unown"
local ROCKET_BANK = 418
local ROCKET_SEQUENCE = "radio.rocket"
local MAHOGANY_BANK = 409
local MAHOGANY_SEQUENCE = "radio.mahogany"
local COMMERCIAL_BANK = 412

-- The latched audio sequence identities behind the flute and unown shows.
-- Gameplay effects and the script music query resolve through these, never
-- through the show keys above.
Special.FLUTE_SEQUENCE = FLUTE_SEQUENCE
Special.UNOWN_SEQUENCE = UNOWN_SEQUENCE
Special.ROCKET_SEQUENCE = ROCKET_SEQUENCE
Special.MAHOGANY_SEQUENCE = MAHOGANY_SEQUENCE

-- The retail commercial table (commercials.c sCommercialsData): unlock
-- class, region bitmask (Johto 1, Kanto 2), and station restriction
-- (0xFF = any station). One unlocked entry plays per commercial segment.
local COMMERCIAL_ANY_STATION = 0xFF
local COMMERCIAL_TABLE = {
  { "always", 3, COMMERCIAL_ANY_STATION },
  { "always", 3, COMMERCIAL_ANY_STATION },
  { "always", 3, COMMERCIAL_ANY_STATION },
  { "always", 3, COMMERCIAL_ANY_STATION },
  { "always", 3, COMMERCIAL_ANY_STATION },
  { "always", 1, COMMERCIAL_ANY_STATION },
  { "always", 1, COMMERCIAL_ANY_STATION },
  { "always", 1, COMMERCIAL_ANY_STATION },
  { "always", 1, COMMERCIAL_ANY_STATION },
  { "always", 3, 2 },
  { "always", 3, 2 },
  { "pokedex", 3, COMMERCIAL_ANY_STATION },
  { "pokedex", 3, COMMERCIAL_ANY_STATION },
  { "pokedex", 3, COMMERCIAL_ANY_STATION },
  { "pokedex", 3, COMMERCIAL_ANY_STATION },
  { "ecruteak", 1, 3 },
  { "ecruteak", 1, 3 },
  { "ecruteak", 1, 3 },
  { "ecruteak", 1, 2 },
  { "ecruteak", 1, 2 },
  { "ecruteak", 3, 2 },
  { "cianwood", 3, 2 },
  { "cianwood", 1, 3 },
  { "olivine", 3, 1 },
  { "olivine", 3, 1 },
  { "olivine", 3, 1 },
  { "olivine", 3, 1 },
  { "olivine", 3, 1 },
  { "olivine", 3, 1 },
  { "gameClear", 3, 3 },
  { "vermilion", 2, 3 },
  { "vermilion", 2, 3 },
  { "vermilion", 2, 3 },
  { "vermilion", 2, 3 },
  { "vermilion", 2, 3 },
  { "restoredPower", 3, 3 },
}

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
      Special.ERROR.SEQUENCE_UNAVAILABLE,
      "the special broadcast cannot start its sequence",
      { show = showKey, sequence = sequence }
    )
  end
end

---@param messages table<string, unknown>
---@param printer table<string, unknown>
---@param audio table<string, unknown>
---@param showKey string
---@param bank integer
---@param hostEntry integer?
---@param lineEntry integer?
---@param sequence string?
---@param loopsForever boolean
---@param opts { noScroll: boolean?, exitDelayTicks: integer? }?
---@return RadioSpecialShow
local function openSpecial(showKey, messages, printer, audio, bank, hostEntry, lineEntry, sequence, loopsForever, opts)
  local title = originalText(messages:line(bank, 0))
  local host = nil
  if hostEntry ~= nil then
    host = originalText(messages:line(bank, hostEntry))
  end
  local firstLineText = nil
  if lineEntry ~= nil then
    firstLineText = originalText(messages:line(bank, lineEntry))
    printer:push(firstLineText, opts ~= nil and opts.noScroll == true and { noScroll = true } or nil)
  end
  if sequence ~= nil then
    startSequence(audio, showKey, sequence)
  end
  local exitDelayTicks = opts ~= nil and opts.exitDelayTicks or nil
  local show = {
    key = showKey,
    title = title,
    host = host,
    printer = printer,
    episodeId = 0,
    loopsForever = loopsForever,
    segmentDone = false,
  }
  local exitDelaySeen = 0
  function show.update(self)
    if self.segmentDone == true then
      return
    end
    local state = printer.state
    assert(type(state) == "function", "the line printer reports its progress")
    if state(printer).complete ~= true then
      return
    end
    if exitDelayTicks ~= nil then
      -- Commercials_Print waits one plain delay after its printer
      -- completes before the segment ends.
      exitDelaySeen = exitDelaySeen + 1
      if exitDelaySeen >= exitDelayTicks then
        self.segmentDone = true
      end
      return
    end
    if self.loopsForever ~= true or firstLineText == nil then
      return
    end
    local restart = printer.restart
    assert(type(restart) == "function", "the line printer restarts its held line")
    restart(printer, firstLineText)
  end
  return show --[[@as RadioSpecialShow]]
end

---@param services table<string, unknown>
---@return table<string, unknown> messages, table<string, unknown> printer, table<string, unknown> audio
local function specialServices(services)
  local messages = assert(services.messages, "special broadcasts need a message formatter")
  assert(type(messages) == "table", "special broadcasts keep a message formatter")
  assert(type(messages.line) == "function", "the message formatter answers line requests")
  local audio = assert(services.audio, "special broadcasts need an audio facade")
  assert(type(audio) == "table", "special broadcasts keep an audio facade")
  local printer = assert(services.printer, "special broadcasts need a line printer")
  assert(type(printer) == "table", "special broadcasts keep a line printer")
  assert(type(printer.push) == "function", "the line printer queues originals")
  return messages, printer, audio
end

---@param showKey string
---@param services table<string, unknown>
---@param bank integer
---@param sequence string
---@return RadioSpecialShow
local function newSignalShow(showKey, services, bank, sequence)
  assert(
    showKey == Special.POKE_FLUTE_KEY or showKey == Special.UNOWN_KEY or showKey == Special.MAHOGANY_KEY,
    "signal broadcasts open only their own shows"
  )
  local messages, printer, audio = specialServices(services)
  return openSpecial(showKey, messages, printer, audio, bank, nil, nil, sequence, true)
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioSpecialShow
local function newPokeFlute(showKey, services)
  assert(showKey == Special.POKE_FLUTE_KEY, "the flute broadcast opens its own show")
  return newSignalShow(showKey, services, FLUTE_BANK, FLUTE_SEQUENCE)
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioSpecialShow
local function newUnown(showKey, services)
  assert(showKey == Special.UNOWN_KEY, "the unown broadcast opens its own show")
  return newSignalShow(showKey, services, UNOWN_BANK, UNOWN_SEQUENCE)
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioSpecialShow
local function newMahogany(showKey, services)
  assert(showKey == Special.MAHOGANY_KEY, "the mahogany broadcast opens its own show")
  return newSignalShow(showKey, services, MAHOGANY_BANK, MAHOGANY_SEQUENCE)
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioSpecialShow
local function newRocket(showKey, services)
  assert(showKey == Special.ROCKET_KEY, "the rocket broadcast opens its own show")
  local messages, printer, audio = specialServices(services)
  return openSpecial(showKey, messages, printer, audio, ROCKET_BANK, 1, 2, ROCKET_SEQUENCE, true)
end

---@param world table<string, unknown>
---@param unlockClass string
---@return boolean
local function commercialUnlockSatisfied(world, unlockClass)
  if unlockClass == "always" then
    return true
  elseif unlockClass == "pokedex" then
    return world:hasPokedex() == true
  elseif unlockClass == "ecruteak" then
    return world:flypointVisited("ECRUTEAK") == true
  elseif unlockClass == "cianwood" then
    return world:flypointVisited("CIANWOOD") == true
  elseif unlockClass == "olivine" then
    return world:flypointVisited("OLIVINE") == true
  elseif unlockClass == "vermilion" then
    return world:flypointVisited("VERMILION") == true
  elseif unlockClass == "gameClear" then
    return world:flagSet("FLAG_GAME_CLEAR") == true
  elseif unlockClass == "restoredPower" then
    return world:flagSet("FLAG_RESTORED_POWER") == true
  end
  error("unknown commercial unlock class " .. tostring(unlockClass), 0)
end

---@param showKey string
---@param services table<string, unknown>
---@return RadioSpecialShow
local function newCommercial(showKey, services)
  assert(showKey == Special.COMMERCIAL_KEY, "the commercial handoff opens its own show")
  local messages, printer, audio = specialServices(services)
  local world = assert(services.world, "commercial broadcasts need their world facts")
  assert(type(world) == "table", "commercial broadcasts keep their world projection")
  assert(type(world.region) == "function", "the world projection answers the reception region")
  local region = world:region()
  assert(region == "johto" or region == "kanto", "commercial regions name a native region")
  local regionBit = region == "johto" and 1 or 2
  local station = assert(services.station, "commercial broadcasts know their tuned station")
  assert(
    type(station) == "number" and station % 1 == 0 and station >= 0 and station <= 7,
    "tuning names a native station"
  )
  local random = assert(services.random, "commercial broadcasts need their draw stream")
  assert(type(random) == "table" and type(random.lc) == "function", "the draw stream answers labelled draws")

  local unlocked = {}
  for index, row in ipairs(COMMERCIAL_TABLE) do
    local unlockClass, regions, rowStation = row[1], row[2], row[3]
    if commercialUnlockSatisfied(world, unlockClass) then
      if rowStation == COMMERCIAL_ANY_STATION or rowStation == station then
        if regions == 3 or regions == regionBit then
          unlocked[#unlocked + 1] = index - 1
        end
      end
    end
  end
  assert(#unlocked > 0, "the always-unlocked commercials cover every reception")
  local pick = unlocked[(random:lc("commercial-pick") % #unlocked) + 1]
  -- RadioPrintInit(msg, 1) prints without the scroll-exit wait, then
  -- Commercials_Print waits the segment delay (46 calls at 45 frames).
  return openSpecial(showKey, messages, printer, audio, COMMERCIAL_BANK, nil, 2 + pick, nil, false, {
    noScroll = true,
    exitDelayTicks = 46,
  })
end

-- Opens one of the five special broadcasts by its semantic show key. The
-- mapping is fixed; unknown keys are a programming error, never a quiet
-- generic broadcast.
---@param showKey string
---@param services table<string, unknown>
---@return RadioSpecialShow
function Special.newShow(showKey, services)
  if showKey == Special.POKE_FLUTE_KEY then
    return newPokeFlute(showKey, services)
  end
  if showKey == Special.UNOWN_KEY then
    return newUnown(showKey, services)
  end
  if showKey == Special.ROCKET_KEY then
    return newRocket(showKey, services)
  end
  if showKey == Special.MAHOGANY_KEY then
    return newMahogany(showKey, services)
  end
  if showKey == Special.COMMERCIAL_KEY then
    return newCommercial(showKey, services)
  end
  error("unknown special broadcast " .. tostring(showKey), 0)
end

return Special
