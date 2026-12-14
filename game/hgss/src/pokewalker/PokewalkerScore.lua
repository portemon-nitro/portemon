-- Accessory score timeline over normalized catalog events: exact
-- watch-tick durations, rests and separators, legato pitch retention,
-- repeat loops, and replacement. The logical timeline always runs to
-- completion on its own; the optional output adapter only sounds it,
-- so a missing or failing device never changes when a score finishes.

---@class PokewalkerScore
---@field private _scores table<integer, table<string, unknown>>
---@field private _output table<string, unknown>?
---@field private _closed boolean
---@field private _active boolean
---@field private _scoreId integer?
---@field private _events table<string, unknown>[]?
---@field private _ticks integer[]
---@field private _repeatFrom integer?
---@field private _eventIndex integer
---@field private _eventElapsed integer
---@field private _elapsed integer
---@field private _sounding boolean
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

---@param opts PokewalkerScoreOptions
---@return PokewalkerScore
function PokewalkerScore.new(opts)
  assert(type(opts) == "table", "a walker score needs its options")
  assert(type(opts.scores) == "table", "a walker score needs the normalized score catalog")
  return setmetatable({
    _scores = opts.scores,
    _output = opts.output,
    _closed = false,
    _active = false,
    _scoreId = nil,
    _events = nil,
    _ticks = {},
    _repeatFrom = nil,
    _eventIndex = 1,
    _eventElapsed = 0,
    _elapsed = 0,
    _sounding = false,
  }, PokewalkerScore)
end

function PokewalkerScore:_emitNote(frequency)
  local output = self._output
  if output ~= nil and type(output.note) == "function" then
    local note = output.note --[[@as fun(freq: number)]]
    pcall(note, frequency)
  end
end

function PokewalkerScore:_emitStop()
  local output = self._output
  if output ~= nil and type(output.stop) == "function" then
    local stop = output.stop --[[@as fun()]]
    pcall(stop)
  end
end

---@param index integer 1-based event index
function PokewalkerScore:_startEvent(index)
  local event = assert(self._events, "a playing score carries its events")[index]
  local frequency = event.frequency
  assert(type(frequency) == "number" and frequency >= 0, "score event frequency is exact")
  if frequency > 0 then
    if self._sounding and event.legato ~= true then
      self:_emitStop()
    end
    self:_emitNote(frequency)
    self._sounding = true
  else
    if self._sounding then
      self:_emitStop()
    end
    self._sounding = false
  end
end

---@param scoreId integer
function PokewalkerScore:play(scoreId)
  assert(not self._closed, "a closed score cannot play")
  scoreId = requireInteger(scoreId, "score id")
  local score = self._scores[scoreId]
  assert(type(score) == "table", "unknown score id " .. tostring(scoreId))
  assert(type(score.events) == "table" and #score.events >= 1, "score " .. tostring(scoreId) .. " carries events")
  local ticks = {}
  for index, event in ipairs(score.events) do
    assert(type(event) == "table", "score events are records")
    ticks[index] = eventTicks(event)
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
  self._repeatFrom = repeatFrom ~= false and repeatFrom or nil
  self._eventIndex = 1
  self._eventElapsed = 0
  self._elapsed = 0
  self._sounding = false
  self:_startEvent(1)
end

---@return boolean
function PokewalkerScore:active()
  return self._active and not self._closed
end

---@return { scoreId: integer, eventIndex: integer, elapsedTicks: integer, remainingTicks: integer }?
function PokewalkerScore:position()
  if not self:active() then
    return nil
  end
  local remaining = -self._eventElapsed
  for index = self._eventIndex, #self._ticks do
    remaining = remaining + self._ticks[index]
  end
  return {
    scoreId = self._scoreId, --[[@as integer]]
    eventIndex = self._eventIndex,
    elapsedTicks = self._elapsed,
    remainingTicks = remaining,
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
        self._eventIndex = self._repeatFrom
        self:_startEvent(self._eventIndex)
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
