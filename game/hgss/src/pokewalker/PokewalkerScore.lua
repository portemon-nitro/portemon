-- Accessory score timeline over normalized catalog events: exact
-- watch-tick durations, rests and separators, legato pitch retention,
-- repeat loops, and replacement. An unmuted logical timeline always
-- runs to completion on its own; the optional output adapter only
-- sounds it, so a missing or failing device never changes when a
-- score finishes. The explicit no-score setting only stores the
-- output mode on the device (BeepSetOutputMode): a load while
-- muted returns without touching the selection, and a selected
-- score keeps its logical timeline running unsounded until its
-- natural end. Each event also carries its Timer W compare-A
-- period in watch ticks (GRA+1). The firmware's score-active task
-- sleeps until that compare interrupt only while GRA is non-zero;
-- a zero-compare rest never sleeps, so its period is an interrupt
-- cadence for the buzzer ISR, not a foreground wake. Loading a score
-- likewise does not interpret its first record until the retained
-- GRA of the previous selection has counted out from TCNT=0 (zero
-- at boot, hence an immediate first interpretation there).

---@class PokewalkerScore
---@field private _scores table<integer, table<string, unknown>>
---@field private _output table<string, unknown>?
---@field private _muted boolean explicit no-score setting (emission suppressed; the logical timeline runs on)
---@field private _held boolean output held while logical time is frozen by the host
---@field private _closed boolean
---@field private _active boolean
---@field private _scoreId integer?
---@field private _events table<string, unknown>[]?
---@field private _ticks integer[]
---@field private _periods integer[] Timer W compare-A period per event, in watch ticks
---@field private _repeatFrom integer?
---@field private _eventIndex integer
---@field private _eventElapsed integer
---@field private _elapsed integer
---@field private _sounding boolean
---@field private _frequency number? currently programmed tone frequency
---@field private _gra integer retained Timer W compare A of the last started event (0 at boot)
---@field private _initialTicks integer ticks until the loaded score's first event is interpreted
local PokewalkerScore = {}
PokewalkerScore.__index = PokewalkerScore

local WATCH_CLOCK_HZ = 32768

---@param value unknown
---@param name string
---@return integer
local function requireInteger(value, name)
  assert(
    type(value) == "number" and value % 1 == 0 and value == value and value ~= math.huge and value ~= -math.huge,
    name .. " must be an integer"
  )
  return value --[[@as integer]]
end

---@param event table<string, unknown>
---@return integer duration in watch ticks
local function eventTicks(event)
  local numerator = requireInteger(event.durationNumerator, "score event duration numerator")
  local denominator = requireInteger(event.durationDenominator, "score event duration denominator")
  assert(numerator >= 1 and denominator >= 1, "score event durations are positive")
  local ticks = numerator * WATCH_CLOCK_HZ / denominator
  assert(ticks % 1 == 0 and ticks >= 1, "score event durations land on whole watch ticks")
  return ticks --[[@as integer]]
end

---@class PokewalkerScoreOptions
---@field scores table<integer, table<string, unknown>> normalized scores keyed 0..15
---@field output { note: fun(freq: number), stop: fun() }? plain-function sound adapter
---@field muted boolean? explicit no-score setting: emission suppressed, loads leave the selection untouched

---@param opts PokewalkerScoreOptions
---@return PokewalkerScore
function PokewalkerScore.new(opts)
  assert(type(opts) == "table", "a walker score needs its options")
  assert(type(opts.scores) == "table", "a walker score needs the normalized score catalog")
  return setmetatable({
    _scores = opts.scores,
    _output = opts.output,
    _muted = opts.muted == true,
    _held = false,
    _closed = false,
    _active = false,
    _scoreId = nil,
    _events = nil,
    _ticks = {},
    _periods = {},
    _repeatFrom = nil,
    _eventIndex = 1,
    _eventElapsed = 0,
    _elapsed = 0,
    _sounding = false,
    _frequency = nil,
    _gra = 0,
    _initialTicks = 0,
  }, PokewalkerScore)
end

function PokewalkerScore:_emitNote(frequency)
  if self._muted or self._held then
    return
  end
  local output = self._output
  if output ~= nil and type(output.note) == "function" then
    local note = output.note --[[@as fun(freq: number)]]
    pcall(note, frequency)
  end
end

function PokewalkerScore:_emitStop()
  if self._muted or self._held then
    return
  end
  local output = self._output
  if output ~= nil and type(output.stop) == "function" then
    local stop = output.stop --[[@as fun()]]
    pcall(stop)
  end
end

---@param index integer 1-based event index
function PokewalkerScore:_startEvent(index)
  -- Starting an event programs its compare (retained across scores
  -- and rests exactly as TW.GRA survives on the device).
  self._gra = (self._periods[index] or 1) - 1
  local event = assert(self._events, "a playing score carries its events")[index]
  local frequency = event.frequency
  assert(type(frequency) == "number" and frequency >= 0, "score event frequency is exact")
  if frequency > 0 then
    -- The preceding record's legato bit gates pitch reprogramming on
    -- the device: a retained-pitch successor keeps the continuous
    -- tone without a stop or retrigger, while a changed frequency
    -- re-programs the same timer in place.
    if not self._sounding or frequency ~= self._frequency then
      self:_emitNote(frequency)
    end
    self._frequency = frequency
    -- Sounding tracks audible output, not the logical event: while
    -- muted or held nothing sounds, so release can resume it.
    self._sounding = not (self._muted or self._held)
  else
    if self._sounding then
      self:_emitStop()
    end
    self._sounding = false
    self._frequency = nil
  end
end

-- The Timer W compare-A period of one event in watch ticks: the
-- catalog period when present (pitched compare+1, rest 1 == GRA 0,
-- separator 321 in generated catalogs); hand-built events derive it
-- from the frequency rounded to whole watch ticks, and a silent
-- event without a period only bounds the event end.
---@param event table<string, unknown>
---@param eventTicksValue integer
---@return integer
local function eventPeriodTicks(event, eventTicksValue)
  local period = event.periodTicks
  if period ~= nil then
    period = requireInteger(period, "score event period")
    assert(period >= 1, "score event periods are positive")
    return period --[[@as integer]]
  end
  local frequency = event.frequency
  assert(type(frequency) == "number" and frequency >= 0, "score event frequency is exact")
  if frequency > 0 then
    return math.max(1, math.floor(WATCH_CLOCK_HZ / frequency + 0.5))
  end
  return eventTicksValue
end

-- Holds or releases physical output while the host freezes logical
-- time (a modal dialog, suspension): holding silences the current
-- looping note at once, releasing resumes it from the held
-- timeline position. The logical timeline never advances here.
---@param held boolean
function PokewalkerScore:setHeld(held)
  held = held == true
  if held == self._held then
    return
  end
  if held then
    self._held = true
    -- Bypass the held suppression for this one stop.
    local output = self._output
    if self._sounding and not self._muted and output ~= nil and type(output.stop) == "function" then
      local stop = output.stop --[[@as fun()]]
      pcall(stop)
    end
    self._sounding = false
  else
    self._held = false
    self:_resumeCurrent()
  end
end

-- Applies the explicit no-score setting, mirroring the device:
-- BeepSetOutputMode only stores the mode byte, so muting silences
-- the current note but the selected score and its timeline keep
-- running to natural completion (still gating polls), and
-- unmuting resumes the current pitched event. This matches a
-- failing device, which likewise keeps the timeline running
-- silently per note.
---@param muted boolean
function PokewalkerScore:setMuted(muted)
  muted = muted == true
  if muted == self._muted then
    return
  end
  if muted then
    if self._sounding and not self._held then
      local output = self._output
      if output ~= nil and type(output.stop) == "function" then
        local stop = output.stop --[[@as fun()]]
        pcall(stop)
      end
    end
    self._muted = true
    self._sounding = false
  else
    self._muted = false
    self:_resumeCurrent()
  end
end

-- Resumes the current pitched event after a hold/mute release.
function PokewalkerScore:_resumeCurrent()
  if self._muted or self._held or not self._active or self._events == nil or self._initialTicks > 0 then
    return
  end
  local event = self._events[self._eventIndex]
  if event ~= nil and type(event.frequency) == "number" and event.frequency > 0 and not self._sounding then
    self:_emitNote(event.frequency)
    self._frequency = event.frequency
    self._sounding = true
  end
end

---@param scoreId integer
function PokewalkerScore:play(scoreId)
  assert(not self._closed, "a closed score cannot play")
  scoreId = requireInteger(scoreId, "score id")
  local score = self._scores[scoreId]
  assert(type(score) == "table", "unknown score id " .. tostring(scoreId))
  assert(type(score.events) == "table" and #score.events >= 1, "score " .. tostring(scoreId) .. " carries events")
  if self._muted then
    -- BeepLoadScore returns before reading the score while the
    -- output mode is off: any previously selected score keeps
    -- running untouched (and with no prior selection, none starts).
    return
  end
  local ticks = {}
  local periods = {}
  for index, event in ipairs(score.events) do
    assert(type(event) == "table", "score events are records")
    ticks[index] = eventTicks(event)
    periods[index] = eventPeriodTicks(event, ticks[index])
  end
  local repeatFrom = score.repeatFrom
  assert(
    repeatFrom == false
      or (type(repeatFrom) == "number" and repeatFrom % 1 == 0 and repeatFrom >= 1 and repeatFrom <= #score.events),
    "score repeat marking is well formed"
  )
  if self._active then
    self:_emitStop()
  end
  self._active = true
  self._scoreId = scoreId
  self._events = score.events
  self._ticks = ticks
  self._periods = periods
  self._repeatFrom = repeatFrom ~= false and repeatFrom or nil
  self._eventIndex = 1
  self._eventElapsed = 0
  self._elapsed = 0
  self._sounding = false
  -- The compare ISR interprets the first record only after the
  -- retained GRA counts out from TCNT=0; with GRA 0 (boot, or a
  -- preceding rest) that first wake is immediate.
  self._initialTicks = self._gra > 0 and self._gra + 1 or 0
  if self._initialTicks == 0 then
    self:_startEvent(1)
  end
end

---@return boolean
function PokewalkerScore:active()
  return self._active and not self._closed
end

---@return { scoreId: integer, eventIndex: integer, elapsedTicks: integer, remainingTicks: integer, pollInTicks: integer, periodTicks: integer, foregroundWakes: boolean }?
function PokewalkerScore:position()
  if not self:active() then
    return nil
  end
  local remaining = self._initialTicks - self._eventElapsed
  for index = self._eventIndex, #self._ticks do
    remaining = remaining + self._ticks[index]
  end
  if self._initialTicks > 0 then
    return {
      scoreId = self._scoreId, --[[@as integer]]
      eventIndex = self._eventIndex,
      elapsedTicks = self._elapsed,
      remainingTicks = remaining,
      pollInTicks = self._initialTicks,
      periodTicks = self._gra + 1,
      foregroundWakes = true,
    }
  end
  local period = self._periods[self._eventIndex] or self._ticks[self._eventIndex]
  return {
    scoreId = self._scoreId, --[[@as integer]]
    eventIndex = self._eventIndex,
    elapsedTicks = self._elapsed,
    remainingTicks = remaining,
    pollInTicks = period - (self._eventElapsed % period),
    periodTicks = period,
    -- A zero compare (GRA 0, a rest) interrupts the buzzer ISR every
    -- tick but never sleeps the foreground task, so it is not a
    -- foreground wake source.
    foregroundWakes = period > 1,
  }
end

---@param ticks integer watch ticks to advance
function PokewalkerScore:advance(ticks)
  assert(not self._closed, "a closed score cannot advance")
  ticks = requireInteger(ticks, "score advance")
  assert(ticks >= 0, "negative time travel is refused")
  if not self._active then
    return
  end
  local remaining = ticks
  while remaining > 0 and self._active do
    if self._initialTicks > 0 then
      local consumed = math.min(remaining, self._initialTicks)
      self._initialTicks = self._initialTicks - consumed
      self._elapsed = self._elapsed + consumed
      remaining = remaining - consumed
      if self._initialTicks == 0 then
        self:_startEvent(self._eventIndex)
      end
    end
    if remaining <= 0 or not self._active then
      break
    end
    local leftInEvent = self._ticks[self._eventIndex] - self._eventElapsed
    if remaining < leftInEvent then
      self._eventElapsed = self._eventElapsed + remaining
      self._elapsed = self._elapsed + remaining
      remaining = 0
    else
      remaining = remaining - leftInEvent
      self._elapsed = self._elapsed + leftInEvent
      self._eventElapsed = 0
      if self._eventIndex < #self._ticks then
        self._eventIndex = self._eventIndex + 1
        self:_startEvent(self._eventIndex)
      elseif self._repeatFrom ~= nil then
        -- BeepAdvance rewires g_note to the score start on REPEAT
        -- and returns; the first record is interpreted only at the
        -- next compare, with GRA still holding the last programmed
        -- compare. Mirror that one-period wait via the retained
        -- compare instead of restarting at this boundary.
        self._eventIndex = self._repeatFrom
        self._eventElapsed = 0
        self._initialTicks = self._gra + 1
      else
        self._active = false
        self._sounding = false
        self:_emitStop()
      end
    end
  end
end

function PokewalkerScore:close()
  if self._closed then
    return
  end
  if self._active then
    self:_emitStop()
  end
  self._active = false
  self._sounding = false
  self._closed = true
end

-- One bounded square-wave output over a host audio/sound namespace
-- pair: each distinct frequency synthesizes its looping buffer once
-- per admission cache (replacement and eviction stop and release the
-- evicted source exactly once); every device failure is swallowed so
-- the logical timeline above is never the device's prisoner.
---@param host { audio: table<string, unknown>, sound: table<string, unknown> }?
---@return { note: fun(freq: number), stop: fun(), release: fun() }?
function PokewalkerScore.synthesizeOutput(host)
  if type(host) ~= "table" or type(host.audio) ~= "table" or type(host.sound) ~= "table" then
    return nil
  end
  local audio = host.audio
  local sound = host.sound
  if type(audio.newSource) ~= "function" or type(sound.newSoundData) ~= "function" then
    return nil
  end
  local sampleRate = 22050
  local cache = {}
  local order = {}
  local current = nil
  local released = false

  local function releaseSource(source)
    if source ~= nil and type(source.release) == "function" then
      pcall(function()
        source:release()
      end)
    end
  end

  local function createSource(frequency)
    local samplesPerCycle = math.max(1, math.floor(sampleRate / frequency + 0.5))
    local frames = math.min(8192, math.max(64, samplesPerCycle * 8))
    local dataOk, data = pcall(sound.newSoundData, frames, sampleRate, 16, 1)
    if not dataOk or type(data) ~= "table" and type(data) ~= "userdata" then
      return nil
    end
    if type(data.setSample) ~= "function" then
      return nil
    end
    for index = 0, frames - 1 do
      local high = (index % samplesPerCycle) * 2 < samplesPerCycle
      local okSample = pcall(function()
        data:setSample(index, high and 0.25 or -0.25)
      end)
      if not okSample then
        if type(data.release) == "function" then
          pcall(function()
            data:release()
          end)
        end
        return nil
      end
    end
    local sourceOk, source = pcall(audio.newSource, data)
    if type(data.release) == "function" then
      pcall(function()
        data:release()
      end)
    end
    if not sourceOk or (type(source) ~= "table" and type(source) ~= "userdata") then
      return nil
    end
    if type(source.setLooping) == "function" then
      pcall(function()
        source:setLooping(true)
      end)
    end
    return source
  end

  local function stopCurrent()
    if current ~= nil and type(current.stop) == "function" then
      pcall(function()
        current:stop()
      end)
    end
    current = nil
  end

  local function playNote(frequency)
    if released or type(frequency) ~= "number" or frequency <= 0 then
      return
    end
    local source = cache[frequency]
    if source == nil then
      source = createSource(frequency)
      if source == nil then
        return
      end
      cache[frequency] = source
      order[#order + 1] = frequency
      while #order > 24 do
        local evicted = table.remove(order, 1)
        local evictedSource = cache[evicted]
        cache[evicted] = nil
        if evictedSource ~= nil then
          if evictedSource == current then
            stopCurrent()
          end
          releaseSource(evictedSource)
        end
      end
    end
    if current ~= nil and current ~= source and type(current.stop) == "function" then
      pcall(function()
        current:stop()
      end)
    end
    current = source
    if type(source.play) == "function" then
      pcall(function()
        source:play()
      end)
    end
  end

  local function stopOutput()
    stopCurrent()
  end

  local function releaseOutput()
    if released then
      return
    end
    released = true
    stopCurrent()
    for _, source in pairs(cache) do
      releaseSource(source)
    end
    cache = {}
    order = {}
  end

  return {
    note = playNote,
    stop = stopOutput,
    release = releaseOutput,
  }
end

return PokewalkerScore
