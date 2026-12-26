-- Owns the app's selected-edition title and menu audio lifetime.

local GameAudio = require("game.hgss.src.audio.GameAudio")
local SourceTick = require("libs.hgss.src.field.SourceTick")

---@class StartupAudioComposition
---@field sound table<string, function>
---@field sink table<string, function>|nil
---@field dispose (fun(self: StartupAudioComposition))?

---@class StartupAudioSession
---@field versionId string
---@field titleRecord { crySpeciesId: integer }?
---@field sound table<string, function>|nil
---@field sink table<string, function>|nil
---@field accumulator number
---@field fadeTicks integer|nil
---@field openingStarted boolean
---@field titleStarted boolean
---@field skipNotified boolean
---@field fadeStarted boolean
---@field disposed boolean
---@field diagnostic string|nil
---@field private _ownedComposition StartupAudioComposition? composition this session built and therefore owns, nil for a borrowed one
---@field private _openingVoiceAccepted boolean|nil
local StartupAudioSession = {}
StartupAudioSession.__index = StartupAudioSession

local MAX_SOURCE_TICKS_PER_UPDATE = 8
local OPENING_THEME = "SEQ_GS_TITLE"
local TITLE_THEME = "SEQ_GS_POKEMON_THEME"
local MENU_SELECT = "SEQ_SE_DP_SELECT"
local FADE_TICKS = 60

---@param options { versionId: string, cacheFs: table<string, unknown>?, assetRuntime: table<string, unknown>, audioComposition: StartupAudioComposition?, titleRecord: { crySpeciesId: integer }? } cacheFs is the selected epoch's installed generated view; assetRuntime is the borrowed selected CPU runtime
---@return StartupAudioSession
function StartupAudioSession.new(options)
  assert(type(options) == "table", "startup audio requires options")
  assert(type(options.versionId) == "string" and options.versionId ~= "", "startup audio requires a version")
  local cacheFs = options.cacheFs
  local titleRecord = options.titleRecord
  local composition = options.audioComposition
  local ownsComposition = composition == nil
  assert(
    titleRecord == nil or (type(titleRecord) == "table" and type(titleRecord.crySpeciesId) == "number"),
    "startup title audio needs its normalized cry species"
  )
  if composition == nil then
    local assetRuntime = assert(options.assetRuntime, "startup audio needs the selected CPU runtime")
    composition = GameAudio.compose({
      cacheFs = assert(cacheFs, "startup audio needs the selected epoch's installed generated view"),
      outputRate = 32768,
      assetPreparation = assetRuntime.preparationQueue,
      acquireSource = function(reference)
        return assetRuntime.preparationQueue:acquireSource(reference)
      end,
    }) --[[@as StartupAudioComposition]]
  end
  assert(type(composition) == "table" and type(composition.sound) == "table", "startup audio composition is invalid")
  local sound = composition.sound
  assert(
    type(sound.play) == "function"
      and type(sound.playMusic) == "function"
      and type(sound.playCry) == "function"
      and type(sound.fadeMusicOut) == "function"
      and type(sound.stopMusic) == "function"
      and type(sound.updateSoundFrame) == "function",
    "startup audio needs a usable GameSound"
  )
  local sink = composition.sink
  assert(
    sink == nil or (type(sink) == "table" and type(sink.update) == "function" and type(sink.release) == "function")
  )
  return setmetatable({
    versionId = options.versionId,
    titleRecord = titleRecord,
    sound = sound,
    sink = sink,
    accumulator = 0,
    fadeTicks = nil,
    openingStarted = false,
    titleStarted = false,
    skipNotified = false,
    fadeStarted = false,
    disposed = false,
    diagnostic = nil,
    _ownedComposition = ownsComposition and composition or nil,
  }, StartupAudioSession)
end

-- Binds the selected edition cry once. Repeating the same species is a
-- no-op; a different species for the same selection is a programming error.
function StartupAudioSession:bindTitleRecord(record)
  assert(
    type(record) == "table" and type(record.crySpeciesId) == "number",
    "startup title audio needs its normalized cry species"
  )
  if self.titleRecord ~= nil then
    assert(
      self.titleRecord.crySpeciesId == record.crySpeciesId,
      "the bound title cry cannot drift within its selected edition"
    )
    return
  end
  self.titleRecord = { crySpeciesId = record.crySpeciesId }
end

-- Restarts the per-entry music/skip/fade latches for another movie/title
-- pass without clearing the bound cry. Cancels a pending fade so its
-- delayed stop cannot fire after the next entry starts. Discards prior
-- title output so the next movie admission primes its own track.
function StartupAudioSession:beginMovieCycle()
  if self.disposed then
    return
  end
  self.openingStarted = false
  self._openingVoiceAccepted = nil
  self.titleStarted = false
  self.skipNotified = false
  self.fadeStarted = false
  self.fadeTicks = nil
  if self.sink ~= nil and type(self.sink.resetForNewTrack) == "function" then
    self.sink:resetForNewTrack()
  end
end

-- Starts the opening movie track exactly once. A session created after the
-- movie already ended never replays it; the title entry replaces it below.
-- Confirms only a successful start: a rejected play stays unlatched for
-- retry, an unprimed host stays unlatched without restarting the accepted
-- voice, a disposed or title-born session refuses.
---@return boolean acknowledged
---@return string? reason
function StartupAudioSession:beginOpening()
  if self.disposed or self.titleStarted then
    return false
  end
  if self.openingStarted then
    return true
  end
  if not self._openingVoiceAccepted then
    local accepted = self.sound:playMusic(OPENING_THEME)
    if accepted ~= true then
      return false, "opening soundtrack voice not accepted"
    end
    self._openingVoiceAccepted = true
  end
  if self.sink == nil then
    return false, "opening soundtrack output not primed"
  end
  local primed = self.sink:update()
  if primed ~= true then
    return false, "opening soundtrack output not primed"
  end
  self.openingStarted = true
  return true
end

function StartupAudioSession:beginTitle(record)
  if self.disposed then
    return
  end
  if record ~= nil then
    self:bindTitleRecord(record)
  end
  if self.titleStarted then
    return
  end
  self.titleStarted = true
  self.sound:playMusic(TITLE_THEME)
end

function StartupAudioSession:notifySkip(record)
  if self.disposed then
    return
  end
  if record ~= nil then
    self:bindTitleRecord(record)
  end
  if self.skipNotified then
    return
  end
  self.skipNotified = true
  local titleRecord = assert(self.titleRecord, "title skip needs its normalized audio record")
  self.sound:playCry(titleRecord.crySpeciesId, 0)
end

function StartupAudioSession:beginFade()
  if self.disposed or self.fadeStarted then
    return
  end
  self.fadeStarted = true
  self.fadeTicks = FADE_TICKS
  self.sound:fadeMusicOut({ target = 0, durationTicks = FADE_TICKS })
end

---@param _ string semantic menu action; all currently map to the source menu select effect
function StartupAudioSession:playMenuCue(_)
  if self.disposed then
    return
  end
  self.sound:play(MENU_SELECT)
end

---@param dt number host frame duration in seconds
function StartupAudioSession:update(dt)
  if self.disposed then
    return
  end
  assert(type(dt) == "number" and dt >= 0, "startup audio update needs a non-negative duration")
  self.accumulator = self.accumulator + math.min(dt, MAX_SOURCE_TICKS_PER_UPDATE * SourceTick.DT) * SourceTick.HZ
  local ticks = math.min(math.floor(self.accumulator), MAX_SOURCE_TICKS_PER_UPDATE)
  self.accumulator = self.accumulator - ticks
  for _ = 1, ticks do
    self.sound:updateSoundFrame()
    if self.fadeTicks ~= nil then
      self.fadeTicks = self.fadeTicks - 1
      if self.fadeTicks == 0 then
        self.sound:stopMusic()
        self.fadeTicks = nil
      end
    end
  end
  if self.sink ~= nil then
    local ok, failure = pcall(self.sink.update, self.sink)
    if not ok then
      self.diagnostic = tostring(failure)
      local sink = assert(self.sink)
      self.sink = nil
      pcall(sink.release, sink)
    end
  end
end

function StartupAudioSession:dispose()
  if self.disposed then
    return
  end
  self.disposed = true
  local owned = self._ownedComposition
  self._ownedComposition = nil
  if owned ~= nil and type(owned.dispose) == "function" then
    -- The owned composition teardown is the only disposal that stops every
    -- voice, returns each voice's sample acquisition to the shared decoded
    -- owner, and releases the audio provider; a sink-only release would
    -- leave those source interests lent past selection retirement.
    self.sound, self.sink = nil, nil
    pcall(owned.dispose, owned)
    return
  end
  local sound, sink = self.sound, self.sink
  self.sound, self.sink = nil, nil
  if sound ~= nil then
    pcall(sound.stopMusic, sound)
  end
  if sink ~= nil then
    pcall(sink.release, sink)
  end
end

return StartupAudioSession
