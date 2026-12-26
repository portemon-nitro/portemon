-- Twelve-show broadcast dispatcher and show lifecycle: executable
-- station translation, segment looping with the post-episode scroll-off
-- and delay, one silent commercial after each completed episode with
-- episode-preserving return, and a pure status snapshot. Exactly one
-- program advances at a time; the audio facade owns any surviving
-- sequence across teardown. Reads and draws never advance, draw, or
-- mutate broadcast state.

local Episodes = require("game.hgss.src.pokegear.radio.Episodes")
local Music = require("game.hgss.src.pokegear.radio.Music")
local Special = require("game.hgss.src.pokegear.radio.Special")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class RadioProgram
---@field private _catalog table<string, unknown>
---@field private _world table<string, unknown>
---@field private _clock table<string, unknown>
---@field private _random table<string, unknown>
---@field private _glyphAdvance fun(char: string): integer
---@field private _audio table<string, unknown>
---@field private _messages table<string, unknown>
---@field private _signal string
---@field private _station integer
---@field private _active table<string, unknown>?
---@field private _transition integer?
---@field private _nextSegment string?
---@field private _lastShow string?
---@field private _lastEpisodeId integer
---@field private _disposed boolean
local RadioProgram = {}
RadioProgram.__index = RadioProgram

-- Native print progression (radio_show.c): each queued message prints
-- graphic line by graphic line. The first line prints at message
-- init; a multi-line first message waits out a plain 45-frame delay
-- before its second line, later lines wait out that delay plus an
-- 8-step 2px window scroll, and a message settles through the exit
-- delay (single-line) or delay-plus-scroll (multi-line) before the
-- next message initializes. Counter shapes mirror RadioShow_Delay
-- and RadioShow_DelayAndScrollLine call for call, so every wait takes
-- the source tick count. A completed segment then settles through
-- the dispatcher's scroll-off and delay into the next segment.
local DELAY_FRAMES = 45
local SCROLL_STEPS = 8
local POST_EPISODE_DELAY_FRAMES = 15
local SCROLL_OFF_FRAMES = 16
-- Weak reception corrupts the display copy of each printed line under this
-- parameter while the original stays immutable (String_RadioAddStatic,
-- pm_string.c): every glyph but a space draws once from the MT stream, and
-- a draw under the parameter replaces the glyph with the widest dot glyph
-- its source width allows, with the tiers derived from the dot glyphs'
-- own font advances exactly as the source derives them; narrower
-- glyphs keep their shape.
local STATIC_PARAMETER = 70
local STATIC_DRAW_LABEL = "radio_static"
local ELLIPSIS_GLYPH = "…"
local TWO_DOTS_GLYPH = "‥"
local ONE_DOT_GLYPH = "․"

local SIGNAL_CLEAR, SIGNAL_WEAK = "clear", "weak"
local STATION_FIRST, STATION_LAST = 0, 7

local EPISODE_KEYS = {
  [Episodes.TALK_KEY] = true,
  [Episodes.SEARCH_PARTY_KEY] = true,
  [Episodes.SERIAL_DRAMA_KEY] = true,
  [Episodes.BUENA_KEY] = true,
  [Episodes.TRAINER_PROFILES_KEY] = true,
  [Episodes.TOWN_PEOPLE_KEY] = true,
}

-- Only Search Party and Serial Drama write the no-repeat episode
-- memory (the source lastEpisodeID); every other show leaves it alone,
-- so e.g. a Buena password can never pollute the next episode pick.
local EPISODE_MEMORY_WRITERS = {
  [Episodes.SEARCH_PARTY_KEY] = true,
  [Episodes.SERIAL_DRAMA_KEY] = true,
}

local DISPATCH_KEYS = {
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

---@param glyphAdvance fun(char: string): integer
---@return { ellipsis: integer, twoDots: integer, oneDot: integer }
local function staticTiers(glyphAdvance)
  local function widthOf(glyph)
    local width = glyphAdvance(glyph)
    assert(type(width) == "number" and width % 1 == 0 and width >= 0, "dot glyph advances are non-negative integers")
    return width
  end
  return {
    ellipsis = widthOf(ELLIPSIS_GLYPH),
    twoDots = widthOf(TWO_DOTS_GLYPH),
    oneDot = widthOf(ONE_DOT_GLYPH),
  }
end

---@param text string
---@param random table<string, unknown>
---@param glyphAdvance fun(char: string): integer
---@param tiers { ellipsis: integer, twoDots: integer, oneDot: integer }
---@return string
local function applyStatic(text, random, glyphAdvance, tiers)
  local parts = {}
  for glyph in Utf8Glyphs.iter(text) do
    local replacement = glyph
    if glyph ~= " " then
      local drawMt = random.mt
      assert(type(drawMt) == "function", "weak reception draws from the MT stream")
      local draw = drawMt(random, STATIC_DRAW_LABEL)
      assert(type(draw) == "number" and draw % 1 == 0, "static draws are integers")
      if math.floor(draw / 256) % 101 < STATIC_PARAMETER then
        local width = glyphAdvance(glyph)
        assert(type(width) == "number" and width % 1 == 0 and width >= 0, "glyph advances are non-negative integers")
        if width >= tiers.ellipsis then
          replacement = ELLIPSIS_GLYPH
        elseif width >= tiers.twoDots then
          replacement = TWO_DOTS_GLYPH
        elseif width >= tiers.oneDot then
          replacement = ONE_DOT_GLYPH
        end
      end
    end
    parts[#parts + 1] = replacement
  end
  return table.concat(parts)
end

---@param text string
---@param signal string
---@param random table<string, unknown>
---@param glyphAdvance fun(char: string): integer
---@param tiers { ellipsis: integer, twoDots: integer, oneDot: integer }
---@return string
local function renderLine(text, signal, random, glyphAdvance, tiers)
  if signal == SIGNAL_WEAK then
    return applyStatic(text, random, glyphAdvance, tiers)
  end
  return text
end

-- Splits one message into graphic lines at its line breaks, mirroring
-- String_GetLineN: a trailing break does not add a phantom line.
---@param text string
---@return string[]
local function splitLines(text)
  local lines = {}
  local start = 1
  local index = 1
  while index <= #text do
    local byte = text:byte(index)
    if byte == 10 or byte == 13 or byte == 12 then
      lines[#lines + 1] = text:sub(start, index - 1)
      if byte == 13 and text:byte(index + 1) == 10 then
        index = index + 1
      end
      start = index + 1
    end
    index = index + 1
  end
  lines[#lines + 1] = text:sub(start)
  if #lines > 1 and lines[#lines] == "" then
    lines[#lines] = nil
  end
  return lines
end

-- Shared line printer: queues whole messages at setup and prints
-- them graphic line by graphic line through the radio_show.c state
-- machine (init, first-line/scroll waits, next-line advances, exit),
-- retaining every printed display line for later reads. Static
-- corruption applies per graphic line at its own print moment;
-- already-printed lines never change when the signal level moves.
-- The current scroll pixel offset rides state() so the surface can
-- shift its rows through the 2px-per-tick window scrolls.
local Printer = {}
Printer.__index = Printer

---@class RadioPrinterMessage
---@field lines string[] original graphic lines
---@field noScroll boolean last-line advance exits without the scroll-exit wait
---@field preScroll boolean a delay-and-scroll runs before this message initializes

---@param signal string
---@param random table<string, unknown>
---@param glyphAdvance fun(char: string): integer
---@return table<string, unknown>
local function newPrinter(signal, random, glyphAdvance)
  return setmetatable({
    _messages = {},
    _totalLines = 0,
    _display = {},
    _emitted = 0,
    _messageIndex = 1,
    _lineIndex = 0,
    _messagesCompleted = 0,
    _state = "init",
    _delayCounter = 0,
    _scrollCounter = 0,
    _scrollPx = 0,
    _isSecondLine = false,
    _complete = false,
    _signal = signal,
    _random = random,
    _glyphAdvance = glyphAdvance,
    _tiers = staticTiers(glyphAdvance),
    onMessageInit = nil,
  }, Printer)
end

---@param text string
---@param opts { noScroll: boolean?, preScroll: boolean? }?
function Printer:push(text, opts)
  assert(type(text) == "string", "printed lines carry their original text")
  local messages = assert(self._messages, "the line printer queues messages")
  local lines = splitLines(text)
  messages[#messages + 1] = {
    lines = lines,
    noScroll = opts ~= nil and opts.noScroll == true,
    preScroll = opts ~= nil and opts.preScroll == true,
  }
  self._totalLines = assert(self._totalLines, "the line printer counts its lines") + #lines
  if self._complete == true then
    self._complete = false
    self._messageIndex = #messages
    self._state = "init"
  end
end

-- Changes the static level for future print moments only. Lines already
-- on the window keep the garble (or clarity) they printed with.
---@param signal string
function Printer:setSignal(signal)
  assert(signal == SIGNAL_CLEAR or signal == SIGNAL_WEAK, "reception names a native signal")
  self._signal = signal
end

-- Clears the window and queues one held message for immediate reprint:
-- the looping day and rocket lines reprint in place without growing
-- the retained display copy.
---@param text string
function Printer:restart(text)
  assert(type(text) == "string", "restarted lines carry their original text")
  self._messages = {}
  self._totalLines = 0
  self._display = {}
  self._emitted = 0
  self._messageIndex = 1
  self._lineIndex = 0
  self._messagesCompleted = 0
  self._state = "init"
  self._delayCounter = 0
  self._scrollCounter = 0
  self._scrollPx = 0
  self._isSecondLine = false
  self._complete = false
  self:push(text)
end

---@return RadioPrinterMessage
function Printer:_currentMessage()
  local messages = assert(self._messages, "the line printer queues messages")
  return assert(messages[self._messageIndex], "the line printer stays inside its queue")
end

-- Prints one graphic line with the signal level in force at this
-- moment (PrintRadioLine) and retains its display copy.
---@param text string
function Printer:_printLine(text)
  self._emitted = assert(self._emitted, "the line printer counts its emissions") + 1
  local display = assert(self._display, "the line printer retains its display lines")
  display[self._emitted] = renderLine(
    text,
    assert(self._signal, "reception stays named"),
    assert(self._random, "the line printer draws static corruption"),
    assert(self._glyphAdvance, "the line printer tiers static corruption by glyph width"),
    assert(self._tiers, "the line printer derives its static tiers")
  )
  self._scrollPx = 0
end

-- One RadioShow_Delay step: true on the call after the counter reaches
-- the delay, exactly like the source counter shape.
---@return boolean
function Printer:_stepDelay()
  local counter = assert(self._delayCounter, "the line printer paces its delays")
  if counter < DELAY_FRAMES then
    self._delayCounter = counter + 1
  else
    self._delayCounter = 0
    return true
  end
  return false
end

-- One RadioShow_DelayAndScrollLine step: the plain delay first, then
-- one 2px window scroll per call until the scroll steps elapse.
---@return boolean
function Printer:_stepDelayAndScroll()
  local delayCounter = assert(self._delayCounter, "the line printer paces its delays")
  if delayCounter < DELAY_FRAMES then
    self._delayCounter = delayCounter + 1
    return false
  end
  local scrollCounter = assert(self._scrollCounter, "the line printer paces its scrolls")
  if scrollCounter > 0 then
    self._scrollPx = assert(self._scrollPx, "the line printer tracks its scroll") + 2
  end
  if scrollCounter < SCROLL_STEPS then
    self._scrollCounter = scrollCounter + 1
    return false
  end
  self._scrollCounter = 0
  self._delayCounter = 0
  return true
end

-- Message init (RadioPrintInit): the first graphic line prints now.
function Printer:_initMessage()
  local message = self:_currentMessage()
  self:_printLine(message.lines[1])
  self._lineIndex = 1
  if self.onMessageInit ~= nil then
    self.onMessageInit(self._messageIndex)
  end
  if #message.lines <= 1 then
    self._state = "waitExit"
  elseif self._isSecondLine ~= true then
    self._state = "waitFirst"
  else
    self._state = "waitScroll"
  end
end

-- Message exit (EXIT): advance to the next queued message's init on
-- the next tick, or complete the printer when the queue drains.
function Printer:_completeMessage()
  self._messagesCompleted = assert(self._messagesCompleted, "the line printer counts its messages") + 1
  self._messageIndex = assert(self._messageIndex, "the line printer tracks its message") + 1
  local messages = assert(self._messages, "the line printer queues messages")
  if self._messageIndex > #messages then
    self._state = "done"
    self._complete = true
  elseif messages[self._messageIndex].preScroll == true then
    self._state = "waitPreScroll"
  else
    self._state = "init"
  end
end

function Printer:tick()
  if self._complete == true then
    return
  end
  local messages = assert(self._messages, "the line printer queues messages")
  if #messages == 0 then
    self._state = "done"
    self._complete = true
    return
  end
  local state = assert(self._state, "the line printer tracks its state")
  if state == "init" then
    self:_initMessage()
  elseif state == "waitFirst" then
    if self:_stepDelay() then
      self._state = "printNext"
    end
  elseif state == "waitScroll" then
    if self:_stepDelayAndScroll() then
      self._state = "printNext"
    end
  elseif state == "waitScrollExit" then
    if self:_stepDelayAndScroll() then
      self._state = "exit"
    end
  elseif state == "waitPreScroll" then
    if self:_stepDelayAndScroll() then
      self:_initMessage()
    end
  elseif state == "waitExit" then
    if self:_stepDelay() then
      self:_completeMessage()
    end
  elseif state == "printNext" then
    local message = self:_currentMessage()
    self._isSecondLine = true
    self._lineIndex = assert(self._lineIndex, "the line printer tracks its line") + 1
    self:_printLine(message.lines[self._lineIndex])
    if self._lineIndex >= #message.lines then
      self._state = message.noScroll == true and "exit" or "waitScrollExit"
    else
      self._state = "waitScroll"
    end
  elseif state == "exit" then
    self:_completeMessage()
  end
end

---@return { emitted: integer, total: integer, complete: boolean, offset: integer, messagesCompleted: integer }
function Printer:state()
  return {
    emitted = assert(self._emitted, "the line printer counts its emissions"),
    total = assert(self._totalLines, "the line printer counts its lines"),
    complete = self._complete == true,
    offset = assert(self._scrollPx, "the line printer tracks its scroll"),
    messagesCompleted = assert(self._messagesCompleted, "the line printer counts its messages"),
  }
end

---@return table<integer, string>
function Printer:displayLines()
  local display = assert(self._display, "the line printer retains its display lines")
  local copy = {}
  for index = 1, assert(self._emitted, "the line printer counts its emissions") do
    copy[#copy + 1] = display[index]
  end
  return copy
end

---@param station integer
---@param hour integer
---@return string
local function translateStation(station, hour)
  assert(
    type(station) == "number" and station % 1 == 0 and station >= STATION_FIRST and station <= STATION_LAST,
    "tuning names a native station"
  )
  assert(type(hour) == "number" and hour % 1 == 0 and hour >= 0 and hour <= 23, "schedules read a civil hour")
  if station == 0 then
    return Music.SHOW_KEY
  end
  if station == 1 then
    return Episodes.TALK_KEY
  end
  if station == 2 then
    if hour % 2 == 0 then
      return Episodes.TRAINER_PROFILES_KEY
    end
    return Episodes.TOWN_PEOPLE_KEY
  end
  if station == 3 then
    local residue = hour % 3
    if residue == 0 then
      return Episodes.SEARCH_PARTY_KEY
    end
    if residue == 1 then
      return Episodes.SERIAL_DRAMA_KEY
    end
    return Episodes.BUENA_KEY
  end
  if station == 4 then
    return Special.POKE_FLUTE_KEY
  end
  if station == 5 then
    return Special.UNOWN_KEY
  end
  if station == 6 then
    return Special.ROCKET_KEY
  end
  assert(station == 7, "tuning names a native station")
  return Special.MAHOGANY_KEY
end

---@param showKey string
---@param services table<string, unknown>
---@return table<string, unknown>
local function openShow(showKey, services)
  if showKey == Music.SHOW_KEY then
    return Music.newShow(showKey, services)
  end
  if EPISODE_KEYS[showKey] == true then
    return Episodes.newShow(showKey, services)
  end
  return Special.newShow(showKey, services)
end

---@param catalog unknown
local function checkCatalog(catalog)
  assert(type(catalog) == "table", "broadcast programs borrow a compiled catalog")
  assert(type(catalog.shows) == "table", "the broadcast catalog carries its show table")
  local keys = {}
  for _, show in ipairs(catalog.shows) do
    assert(type(show) == "table" and type(show.key) == "string", "catalog shows carry semantic keys")
    keys[show.key] = true
  end
  for _, showKey in ipairs(DISPATCH_KEYS) do
    assert(keys[showKey] == true, "the broadcast catalog covers " .. showKey)
  end
end

-- Owns one transient active program over the borrowed companions: the
-- catalog, world facts, civil clock, draw streams, audio facade, and
-- message formatter. The dispatcher mapping is fixed; there is no plugin
-- bus.
---@param opts { catalog: table<string, unknown>, world: table<string, unknown>, clock: table<string, unknown>, random: table<string, unknown>, audio: table<string, unknown>, messages: table<string, unknown>, glyphAdvance: fun(char: string): integer }
---@return RadioProgram
function RadioProgram.new(opts)
  assert(type(opts) == "table", "broadcast programs need their companions")
  checkCatalog(opts.catalog)
  assert(type(opts.world) == "table", "broadcast programs need their world facts")
  assert(
    type(opts.clock) == "table" and type(opts.clock.nowLocal) == "function",
    "broadcast programs need a civil clock"
  )
  assert(
    type(opts.random) == "table" and type(opts.random.lc) == "function" and type(opts.random.mt) == "function",
    "broadcast programs need both draw streams"
  )
  assert(type(opts.glyphAdvance) == "function", "broadcast programs need glyph advances")
  local audio = opts.audio
  assert(type(audio) == "table", "broadcast programs need an audio facade")
  assert(type(audio.playRadio) == "function", "the audio facade starts radio sequences")
  assert(type(audio.currentRadioSequence) == "function", "the audio facade reports its sequence latch")
  assert(type(audio.radioIsPlaying) == "function", "the audio facade reports playback liveness")
  assert(
    type(opts.messages) == "table" and type(opts.messages.line) == "function",
    "broadcast programs need a message formatter"
  )
  return setmetatable({
    _catalog = opts.catalog,
    _world = opts.world,
    _clock = opts.clock,
    _random = opts.random,
    _glyphAdvance = opts.glyphAdvance,
    _audio = audio,
    _messages = opts.messages,
    _signal = SIGNAL_CLEAR,
    _station = 0,
    _active = nil,
    _transition = nil,
    _nextSegment = nil,
    _lastShow = nil,
    _lastEpisodeId = 0,
    _disposed = false,
  }, RadioProgram)
end

function RadioProgram:_clearActive()
  self._active = nil
end

---@param showKey string
---@param signal string
function RadioProgram:_startShow(showKey, signal)
  local printer = newPrinter(signal, self._random, self._glyphAdvance)
  local show = openShow(showKey, {
    messages = self._messages,
    audio = self._audio,
    random = self._random,
    world = self._world,
    clock = self._clock,
    printer = printer,
    station = self._station,
    lastEpisodeId = self._lastEpisodeId,
  })
  assert(type(show) == "table" and show.key == showKey, "show lifecycles open their own program")
  assert(type(show.printer) == "table", "show lifecycles print through the shared printer")
  self._active = show
  if showKey ~= Special.COMMERCIAL_KEY then
    self._lastShow = showKey
    if EPISODE_MEMORY_WRITERS[showKey] == true then
      self._lastEpisodeId = show.episodeId
    end
  end
end

-- Tunes one physical station: a station at or past eight clamps to the
-- music station like the source begin path, the civil hour is sampled
-- once, and the scheduled show opens. Tuning never observes the civil
-- moment into the shared daily identity: the field clock owns day
-- advancement and applies the whole delta when the gear closes (the
-- source field_time_events.c
-- shape). A changed show resets the no-repeat episode memory; retuning
-- tears the previous program down exactly once and never stops
-- surviving audio.
---@param station integer
---@param signal string
function RadioProgram:begin(station, signal)
  assert(self._disposed ~= true, "tuning after disposal is a programming error")
  assert(signal == SIGNAL_CLEAR or signal == SIGNAL_WEAK, "tuning names a native signal")
  assert(type(station) == "number" and station % 1 == 0 and station >= STATION_FIRST, "tuning names a native station")
  if station > STATION_LAST then
    station = 0
  end
  self:_clearActive()
  self._transition = nil
  self._nextSegment = nil
  self._signal = signal
  self._station = station
  local now = self._clock:nowLocal(self._clock)
  assert(type(now) == "table" and type(now.hour) == "number", "civil samples carry their hour")
  local showKey = translateStation(station, now.hour)
  if showKey ~= self._lastShow then
    self._lastEpisodeId = 0
  end
  self:_startShow(showKey, signal)
end

-- Whether the active show's segment ended this tick: episodic shows end
-- when their outro jingle completes, commercials when their line
-- settles, and the music show only when its day changed. Signal shows
-- and looping shows never end a segment from inside the dispatcher.
---@param show table<string, unknown>
---@return boolean
function RadioProgram:_segmentFinished(show)
  if show.loopsForever == true then
    return false
  end
  if EPISODE_KEYS[show.key] == true or show.key == Music.SHOW_KEY or show.key == Special.COMMERCIAL_KEY then
    return show.segmentDone == true
  end
  local printer = show.printer
  assert(type(printer) == "table" and type(printer.state) == "function", "show lifecycles print through the printer")
  return printer.state(printer).complete == true
end

-- Opens the next segment after the scroll-off and delay: a pending
-- commercial, otherwise the tuned station retranslated at the current
-- civil hour (the source RadioShow_BeginSegment shape, which re-reads
-- the clock every segment).
---@param nextSegment string
function RadioProgram:_advanceSegment(nextSegment)
  self:_clearActive()
  if nextSegment == Special.COMMERCIAL_KEY then
    self:_startShow(Special.COMMERCIAL_KEY, self._signal)
    return
  end
  local now = self._clock:nowLocal(self._clock)
  assert(type(now) == "table" and type(now.hour) == "number", "civil samples carry their hour")
  local showKey = translateStation(self._station, now.hour)
  -- The source resets the episode memory whenever a segment begins a
  -- different station than the last one (commercials pass through
  -- without touching it), including an hour rollover on this station.
  if showKey ~= self._lastShow then
    self._lastEpisodeId = 0
  end
  self:_startShow(showKey, self._signal)
end

-- Advances one source tick for the active program only. Render reads never
-- arrive here. A finished segment scrolls off and delays before the next
-- segment opens on the same station; the completed episode triggers
-- exactly one commercial first.
function RadioProgram:updateFixed()
  if self._transition ~= nil then
    self._transition = self._transition - 1
    if self._transition <= 0 then
      local nextSegment = assert(self._nextSegment, "transitions name their next segment")
      self._transition = nil
      self._nextSegment = nil
      self:_advanceSegment(nextSegment)
    end
    return
  end
  local show = self._active
  if show == nil then
    return
  end
  assert(type(show) == "table", "the active program stays a show lifecycle")
  local step = show.update
  assert(type(step) == "function", "show lifecycles advance one source tick")
  step(show)
  local printer = show.printer
  assert(type(printer) == "table" and type(printer.tick) == "function", "show lifecycles print through the printer")
  printer:tick()
  if not self:_segmentFinished(show) then
    return
  end
  if EPISODE_KEYS[show.key] == true then
    self._nextSegment = Special.COMMERCIAL_KEY
  else
    -- Music day rollovers and finished commercials both reopen the
    -- tuned station as a fresh segment.
    self._nextSegment = "station"
  end
  -- The dispatcher settle (RadioShow_Main runState 2-3): the scroll-off
  -- takes one unscrolled first call plus one 2px scroll per/scroll-frame,
  -- then the plain delay; both shapes count their finishing call.
  self._transition = (SCROLL_OFF_FRAMES + 1) + (POST_EPISODE_DELAY_FRAMES + 1)
end

-- Changes reception on the same tuned station without restarting the show
-- or drawing randomness: only future emissions take the new static level.
---@param signal string
function RadioProgram:setSignal(signal)
  assert(signal == SIGNAL_CLEAR or signal == SIGNAL_WEAK, "reception names a native signal")
  if signal == self._signal then
    return
  end
  self._signal = signal
  local show = self._active
  if show == nil then
    return
  end
  local printer = show.printer
  assert(
    type(printer) == "table" and type(printer.setSignal) == "function",
    "show lifecycles print through the printer"
  )
  printer:setSignal(signal)
end

-- Pure snapshot of the running program: show identity, title, host,
-- retained display lines, scroll progress, and the audio latch. No
-- mutation, no parsing, no randomness.
---@return { show: string?, title: string?, host: string?, body: table<integer, string>, scroll: { emitted: integer, total: integer, complete: boolean, offset: integer, messagesCompleted: integer }, sequence: integer|string? }
function RadioProgram:status()
  local latch = self._audio:currentRadioSequence()
  local show = self._active
  if show == nil then
    return {
      show = nil,
      title = nil,
      host = nil,
      body = {},
      scroll = { emitted = 0, total = 0, complete = true, offset = 0, messagesCompleted = 0 },
      sequence = latch,
    }
  end
  local printer = show.printer
  assert(type(printer) == "table", "show lifecycles print through the printer")
  local lines = printer.displayLines
  assert(type(lines) == "function", "the line printer retains its display lines")
  local progress = printer.state
  assert(type(progress) == "function", "the line printer reports its progress")
  local scroll = progress(printer)
  if self._transition ~= nil then
    -- The dispatcher scroll-off replaces the printer offset while the
    -- finished segment settles: one unscrolled first call, then 2px
    -- per scroll frame until both window rows leave the box.
    local total = (SCROLL_OFF_FRAMES + 1) + (POST_EPISODE_DELAY_FRAMES + 1)
    local elapsed = total - assert(self._transition, "transitions count down")
    local scrollTicks = math.max(0, math.min(elapsed - 1, SCROLL_OFF_FRAMES))
    scroll.offset = scrollTicks * 2
  end
  return {
    show = show.key,
    title = show.title,
    host = show.host,
    body = lines(printer),
    scroll = scroll,
    sequence = latch,
  }
end

-- Ends the running program without stopping its surviving audio: the
-- audio service owns the sequence latch. Idempotent.
function RadioProgram:endProgram()
  self:_clearActive()
  self._transition = nil
  self._nextSegment = nil
end

-- Closes the tuned station the way leaving every station does: the show
-- tears down and the source music stop clears the radio latch at once.
-- Idempotent.
function RadioProgram:closeStation()
  self:_clearActive()
  self._transition = nil
  self._nextSegment = nil
  local audio = self._audio
  assert(type(audio) == "table", "station teardown keeps its audio facade")
  local stopRadio = audio.stopRadio
  assert(type(stopRadio) == "function", "the audio facade stops radio sequences")
  stopRadio(audio)
end

-- Releases the dispatcher exactly once. Ending and disposal never stop
-- surviving audio.
function RadioProgram:dispose()
  if self._disposed == true then
    return
  end
  self:_clearActive()
  self._transition = nil
  self._nextSegment = nil
  self._disposed = true
end

return RadioProgram
