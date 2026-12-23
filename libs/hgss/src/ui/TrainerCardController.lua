-- The read-only Trainer Card viewer controller: it receives the
-- authoritative player profile and copied card facts at construction so the
-- open card never changes when the caller's profile record is later
-- replaced or mutated. Play time is the one live source observation: the
-- controller samples the injected PlayTime owner on status and advances the
-- source colon blink phase once per fixed tick. Status exposes exactly the
-- implemented front-card facts plus the open flag; no unimplemented card
-- statistic is modeled as a placeholder. The controller owns close input
-- only and has no access to Start Menu internals; a cancel edge returns
-- { kind = "close" } to the FieldApplicationHost exactly once. Every other
-- input — directions, confirm, the synthesized menu edge, and pointers —
-- changes nothing: while a child application is active its own input policy
-- applies and the menu edge must not tear the card down. Pure module: no
-- love, no I/O, no Start Menu internals.

---@class TrainerCardController.Profile
---@field name string
---@field trainerId integer
---@field gender integer
---@field money number

---@alias TrainerCardController.Date { year: integer, month: integer, day: integer }

---@alias TrainerCardController.PlayTime { seconds: fun(self: TrainerCardController.PlayTime): number }

---@class TrainerCardController.Options
---@field profile TrainerCardController.Profile
---@field playTime TrainerCardController.PlayTime
---@field score integer
---@field pokedexObtained boolean
---@field pokedexCount integer
---@field stars integer
---@field adventureStartedAt TrainerCardController.Date|false
---@field effect fun(sequence: string)? source UI sound effect boundary

---@class TrainerCardController.InputProfile
---@field name string?
---@field trainerId integer?
---@field gender integer?
---@field money number?

---@class TrainerCardController.Input
---@field profile TrainerCardController.InputProfile?
---@field playTime TrainerCardController.PlayTime?
---@field score number?
---@field pokedexObtained boolean?
---@field pokedexCount number?
---@field stars number?
---@field adventureStartedAt unknown?
---@field effect fun(sequence: string)?

---@class TrainerCardController
---@field _name string
---@field _trainerId integer
---@field _visibleTrainerId integer
---@field _gender integer
---@field _money integer
---@field _playTime TrainerCardController.PlayTime
---@field _playTimeTick integer
---@field _score integer
---@field _pokedexObtained boolean
---@field _pokedexCount integer
---@field _stars integer
---@field _adventureStartedAt TrainerCardController.Date|false
---@field _effect fun(sequence: string)? source UI sound effect boundary
---@field _result { kind: "close" }?
---@field _closed boolean
local TrainerCardController = {}
TrainerCardController.__index = TrainerCardController
local PlayerData = require("libs.hgss.src.save.PlayerData")

local function isFiniteNonnegative(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value >= 0
end

---@param value unknown
---@param what string
---@return TrainerCardController.Date|false
local function copyDate(value, what)
  if value == false then
    return false
  end
  assert(type(value) == "table", what .. " must be a date record or false")
  ---@cast value table<string, unknown>
  local year, month, day = value.year, value.month, value.day
  assert(
    type(year) == "number"
      and year % 1 == 0
      and year >= 0
      and year <= 9999
      and type(month) == "number"
      and month % 1 == 0
      and month >= 1
      and month <= 12
      and type(day) == "number"
      and day % 1 == 0
      and day >= 1
      and day <= 31,
    what .. " is not a valid civil date"
  )
  return {
    year = year --[[@as integer]],
    month = month --[[@as integer]],
    day = day --[[@as integer]],
  }
end

-- The profile is already canonical before it reaches the controller (the
-- player-data model validates it at the runtime boundary), so construction
-- only asserts the fields the card copies.
---@param opts unknown
---@return TrainerCardController
function TrainerCardController.new(opts)
  assert(type(opts) == "table", "the trainer card controller requires the profile")
  ---@cast opts TrainerCardController.Input
  local profile = opts.profile
  assert(type(profile) == "table", "the trainer card controller requires the profile")
  ---@cast profile TrainerCardController.InputProfile
  assert(
    profile.name ~= nil and profile.trainerId ~= nil and profile.gender ~= nil and profile.money ~= nil,
    "the trainer card requires name, trainerId, gender, and money from the player profile"
  )
  assert(type(profile.name) == "string", "trainer card name is invalid")
  assert(
    type(profile.trainerId) == "number" and profile.trainerId % 1 == 0 and profile.trainerId >= 0,
    "trainer card trainerId is invalid"
  )
  assert(profile.gender == 0 or profile.gender == 1, "trainer card gender is invalid")
  assert(
    type(profile.money) == "number" and profile.money % 1 == 0 and profile.money >= 0,
    "trainer card money is invalid"
  )
  local playTime = opts.playTime
  assert(
    type(playTime) == "table" and type(playTime.seconds) == "function",
    "the trainer card requires a play-time owner"
  )
  local playTimeOwner = playTime --[[@as TrainerCardController.PlayTime]]
  local initialSeconds = playTimeOwner:seconds()
  assert(isFiniteNonnegative(initialSeconds), "trainer card play time is invalid")
  assert(type(opts.score) == "number" and opts.score % 1 == 0 and opts.score >= 0, "trainer card score is invalid")
  assert(type(opts.pokedexObtained) == "boolean", "trainer card pokedex flag is invalid")
  assert(
    type(opts.pokedexCount) == "number" and opts.pokedexCount % 1 == 0 and opts.pokedexCount >= 0,
    "trainer card pokedex count is invalid"
  )
  assert(
    type(opts.stars) == "number" and opts.stars % 1 == 0 and opts.stars >= 0 and opts.stars <= 5,
    "trainer card star count must be 0..5"
  )
  local adventureStartedAt = copyDate(opts.adventureStartedAt, "trainer card adventure start")
  local trainerId = profile.trainerId --[[@as integer]]
  local self = setmetatable({
    _name = profile.name --[[@as string]],
    _trainerId = trainerId,
    _visibleTrainerId = PlayerData.visibleTrainerId(trainerId),
    _gender = profile.gender --[[@as integer]],
    _money = profile.money --[[@as integer]],
    _playTime = playTimeOwner,
    _playTimeTick = 0,
    _score = opts.score --[[@as integer]],
    _pokedexObtained = opts.pokedexObtained,
    _pokedexCount = opts.pokedexCount --[[@as integer]],
    _stars = opts.stars --[[@as integer]],
    _adventureStartedAt = adventureStartedAt,
    _effect = opts.effect,
    _result = nil,
    _closed = false,
  }, TrainerCardController)
  if self._effect then
    self._effect("SEQ_SE_DP_CARD3")
  end
  return self
end

-- One fixed tick. The card consumes its own close edge and the terminal
-- outside dismiss edge; foreign input is ignored (the child-application
-- input policy). An open card advances the live play-time colon phase.
---@param uiInput table[]
function TrainerCardController:updateFixed(uiInput)
  assert(type(uiInput) == "table", "the trainer card input must be an event list")
  if self._closed then
    return
  end
  for _, event in ipairs(uiInput) do
    if not self._closed and type(event) == "table" and (event.type == "cancel" or event.type == "dismiss") then
      self:_close()
    end
  end
  if not self._closed then
    self._playTimeTick = self._playTimeTick + 1
  end
end

-- The close edge records the close state; the host owns the actual return
-- path.
function TrainerCardController:_close()
  if self._effect then
    self._effect("SEQ_SE_GS_GEARCANCEL")
  end
  self._result = { kind = "close" }
  self._closed = true
end

-- The live-time colon phase follows the source timer: the colon draws on the
-- opening frame and for the 15 frames before the 15-frame hidden half-cycle.
---@return boolean
function TrainerCardController:_playTimeColonVisible()
  return self._playTimeTick == 0 or (self._playTimeTick - 1) % 30 < 15
end

-- The presentation snapshot: the copied immutable card facts plus the live
-- play-time sample. Fresh table per call; the caller may not mutate
-- controller state through it.
---@return table<string, unknown>
function TrainerCardController:status()
  if self._closed then
    return { open = false }
  end
  local seconds = self._playTime:seconds()
  assert(isFiniteNonnegative(seconds), "trainer card play time is invalid")
  local adventureStartedAt = self._adventureStartedAt
  if adventureStartedAt ~= false then
    adventureStartedAt = {
      year = adventureStartedAt.year,
      month = adventureStartedAt.month,
      day = adventureStartedAt.day,
    }
  end
  local adventureDate = adventureStartedAt --[[@as TrainerCardController.Date|false]]
  return {
    open = true,
    name = self._name,
    trainerId = self._trainerId,
    visibleTrainerId = self._visibleTrainerId,
    gender = self._gender,
    money = self._money,
    playTimeSeconds = math.floor(seconds),
    playTimeColonVisible = self:_playTimeColonVisible(),
    score = self._score,
    pokedexObtained = self._pokedexObtained,
    pokedexCount = self._pokedexCount,
    stars = self._stars,
    adventureStartedAt = adventureDate,
  }
end

-- The result contract: nil until a cancel edge, then exactly one
-- { kind = "close" }. _close already records the closed state; consuming the
-- result must not re-close.
---@return { kind: "close" }?
function TrainerCardController:takeResult()
  local result = self._result
  self._result = nil
  return result
end

-- Idempotent release of the logical lifetime: the host disposes the active
-- controller on success, cancellation, failure, reset, or runtime disposal.
-- A pending result is discarded (no close is reported after disposal).
function TrainerCardController:dispose()
  self._result = nil
  self._closed = true
end

return TrainerCardController
