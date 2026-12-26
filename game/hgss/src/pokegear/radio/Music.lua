-- The music broadcast: weekday, dex, and card-gated track selection in
-- the retail pokemon_music.c shape. The tune-in sample selects the track
-- and day line, the track starts at setup, the day line loops while the
-- day-of-month still matches both the tune-in capture and the capture
-- taken after the intro prints, and any other day ends the segment so
-- the next one reselects from the new day.

local Errors = require("libs.errors.src.Errors")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")

---@class RadioMusicShow
---@field key string
---@field title string?
---@field host string?
---@field printer table<string, unknown>
---@field episodeId integer
---@field segmentDone boolean
---@field update fun(self: RadioMusicShow)
local Music = {}

Music.SHOW_KEY = "radio.music"
Music.MARCH_SEQUENCE = "radio.music.march"
Music.LULLABY_SEQUENCE = "radio.music.lullaby"
Music.HOENN_SEQUENCE = "radio.music.hoenn"
Music.SINNOH_SEQUENCE = "radio.music.sinnoh"

Music.ERROR = {
  SEQUENCE_UNAVAILABLE = "POKEGEAR_RADIO_SEQUENCE_UNAVAILABLE",
}

local MUSIC_BANK = 416
-- Day-line overrides in source order: Wednesday with the national dex,
-- Thursday with it, and the Sunday no-card fallback.
local DAY_WEDNESDAY_DEX, DAY_THURSDAY_DEX, DAY_SUNDAY_NO_CARD = 10, 11, 12

local CARD_ITEM = "GB_SOUNDS"
local CARD_SELECTION_DIVISOR = 25000
local CARD_SELECTION_SLICE = 1000
local CARD_SELECTION_ENTRIES = 25

---@param index integer
---@return string
local function cardSequence(index)
  assert(index >= 0 and index < CARD_SELECTION_ENTRIES, "the card selection stays inside its source table")
  return string.format("radio.music.card.%02d", index + 1)
end

---@param services table<string, unknown>
---@param moment table<string, integer>
---@return string sequence, integer dayEntry
local function selectTrack(services, moment)
  local world = assert(services.world, "the music broadcast reads its world facts")
  assert(type(world) == "table", "the music broadcast keeps its world projection")
  -- Our weekday runs Monday=0; the source week runs Sunday=0.
  local weekday = (PokegearCalendar.weekday(moment) + 1) % 7
  local dayEntry = 3 + weekday
  if weekday == 1 or weekday == 5 then
    return Music.MARCH_SEQUENCE, dayEntry
  end
  if weekday == 2 or weekday == 6 then
    return Music.LULLABY_SEQUENCE, dayEntry
  end
  local hasDex = world.hasNationalDex
  assert(type(hasDex) == "function", "the world projection answers the national-dex fact")
  local national = hasDex(world) == true
  if weekday == 3 then
    if national then
      return Music.HOENN_SEQUENCE, DAY_WEDNESDAY_DEX
    end
    return Music.MARCH_SEQUENCE, dayEntry
  end
  if weekday == 4 then
    if national then
      return Music.SINNOH_SEQUENCE, DAY_THURSDAY_DEX
    end
    return Music.LULLABY_SEQUENCE, dayEntry
  end
  assert(weekday == 0, "the music weekday stays inside its seven-day matrix")
  local hasItem = world.hasItem
  assert(type(hasItem) == "function", "the world projection answers inventory facts")
  if hasItem(world, CARD_ITEM, 1) == true then
    local random = assert(services.random, "the card selection draws its source stream")
    assert(type(random) == "table", "the music broadcast keeps its draw stream")
    local draw = random.lc
    assert(type(draw) == "function", "the draw stream answers labelled draws")
    local pick = draw(random, "music-card-selection")
    local index = math.floor((pick % CARD_SELECTION_DIVISOR) / CARD_SELECTION_SLICE)
    assert(index >= 0 and index < CARD_SELECTION_ENTRIES, "the card selection stays inside its source table")
    return cardSequence(index), dayEntry
  end
  return Music.MARCH_SEQUENCE, DAY_SUNDAY_NO_CARD
end

-- Opens the music broadcast for one tune-in: the tune-in sample selects
-- the track, the introduction and day line queue, and the selected track
-- starts at once.
---@param showKey string
---@param services table<string, unknown>
---@return RadioMusicShow
function Music.newShow(showKey, services)
  assert(showKey == Music.SHOW_KEY, "the music broadcast opens its own show")
  assert(type(services) == "table", "the music broadcast needs its services")
  local messages = assert(services.messages, "the music broadcast needs its message formatter")
  assert(type(messages) == "table", "the music broadcast keeps its message formatter")
  local line = messages.line
  assert(type(line) == "function", "the message formatter answers line requests")
  local audio = assert(services.audio, "the music broadcast needs its audio facade")
  assert(type(audio) == "table", "the music broadcast keeps its audio facade")
  local clock = assert(services.clock, "the music broadcast needs its civil clock")
  assert(type(clock) == "table", "the music broadcast keeps its civil clock")
  local printer = assert(services.printer, "the music broadcast needs its line printer")
  assert(type(printer) == "table", "the music broadcast keeps its line printer")

  local tuneSample = clock.nowLocal(clock)
  local sequence, dayEntry = selectTrack(services, tuneSample)
  local titleLine = line(messages, MUSIC_BANK, 0)
  assert(type(titleLine) == "table" and type(titleLine.text) == "string", "the title line reads as text")
  local hostLine = line(messages, MUSIC_BANK, 1)
  assert(type(hostLine) == "table" and type(hostLine.text) == "string", "the host line reads as text")
  local introLine = line(messages, MUSIC_BANK, 2)
  assert(type(introLine) == "table" and type(introLine.text) == "string", "the intro line reads as text")
  local dayLine = line(messages, MUSIC_BANK, dayEntry)
  assert(type(dayLine) == "table" and type(dayLine.text) == "string", "the day line reads as text")
  local push = printer.push
  assert(type(push) == "function", "the line printer queues originals")
  push(printer, introLine.text)
  push(printer, dayLine.text)

  local playRadio = audio.playRadio
  assert(type(playRadio) == "function", "the audio facade starts radio sequences")
  if playRadio(audio, sequence) ~= true then
    Errors.raise(
      Music.ERROR.SEQUENCE_UNAVAILABLE,
      "the music broadcast cannot start its selected track",
      { show = Music.SHOW_KEY, sequence = sequence }
    )
  end

  local tuneDay = tuneSample.day
  assert(type(tuneDay) == "number" and tuneDay % 1 == 0, "the tune-in sample carries its day-of-month")
  ---@type integer?
  local afterIntroDay = nil
  -- Frames left in the source WAIT_OUT state after a day mismatch:
  -- RadioShow_DelayAndScrollLine calls until it returns true (the
  -- 45-frame delay, its first scroll-phase call, and eight 2px scroll
  -- calls), counted from the exit delay's counter reset.
  local waitOutFrames = nil
  local show = {
    key = Music.SHOW_KEY,
    title = titleLine.text,
    host = hostLine.text,
    printer = printer,
    episodeId = PokegearCalendar.weekday(tuneSample),
    segmentDone = false,
  }

  function show.update(self)
    if self.segmentDone then
      return
    end
    if waitOutFrames ~= nil then
      waitOutFrames = waitOutFrames - 1
      if waitOutFrames <= 0 then
        self.segmentDone = true
      end
      return
    end
    local state = printer.state
    assert(type(state) == "function", "the line printer reports its progress")
    local progress = state(printer)
    -- The source captures afterIntroDate as the day line starts printing
    -- (PKMUSSTATE_PRINT_DAY), after the intro printer finished; the
    -- intro message completing is that same capture point.
    if afterIntroDay == nil and progress.messagesCompleted >= 1 then
      local introSample = clock.nowLocal(clock)
      assert(type(introSample.day) == "number", "civil samples carry their day-of-month")
      afterIntroDay = introSample.day
    end
    if progress.complete ~= true then
      return
    end
    local now = clock.nowLocal(clock)
    -- Day-of-month only, against both captures: a month rollover onto
    -- the same numbered day loops, any other numbered day ends.
    if now.day == afterIntroDay and now.day == tuneDay then
      -- PKMUSSTATE_PRINT_DAY recaptures the after-intro date at the
      -- start of every looped day line, not only the first.
      afterIntroDay = now.day
      local restart = printer.restart
      assert(type(restart) == "function", "the line printer restarts its held line")
      restart(printer, dayLine.text)
    else
      -- The source hard-stops the radio player when the day rolls over,
      -- so the old track never sounds through the scroll-off or past
      -- an exit inside that window; the segment itself ends only
      -- after the WAIT_OUT delay-and-scroll completes.
      local stopRadio = audio.stopRadio
      assert(type(stopRadio) == "function", "the audio facade stops radio sequences")
      stopRadio(audio)
      waitOutFrames = 54
    end
  end

  return show --[[@as RadioMusicShow]]
end

return Music
