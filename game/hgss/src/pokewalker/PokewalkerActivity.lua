-- One paid stroll attempt (Dowsing, or Radar flowing into its walker
-- battle) plus the pending-result resume that shares the overflow
-- picker, as a firmware-style controller: a per-poll discarded draw
-- before dispatch, poll-counted radar reveals and refresh-counted
-- battle frames, and score IDs loaded at the source transitions.
-- The controller owns no durable state: every money/reward mutation
-- goes through the session callback, which commits before reporting
-- success, and a refusal freezes the boundary (state and generator)
-- in place until a later poll retries exactly that operation (never
-- a reroll). Polls mutate only controller state; the published LCD
-- frame composes exclusively in refresh, so a poll between refreshes
-- is never visible early.

local PokewalkerLcd = require("game.hgss.src.pokewalker.PokewalkerLcd")
local U32 = require("libs.codec.src.U32")

---@class PokewalkerActivity
---@field private _lcd PokewalkerLcd
---@field private _catalog table<string, unknown>
---@field private _visuals table<string, unknown>
---@field private _score PokewalkerScore
---@field private _apply fun(id: integer, operation: table<string, unknown>): table<string, unknown>
---@field private _id integer
---@field private _rng integer
---@field private _hidden integer
---@field private _courseId integer
---@field private _dailySteps integer
---@field private _items table<string, unknown>[]
---@field private _catches table<string, unknown>[]
---@field private _phase string
---@field private _selected integer
---@field private _attempts integer
---@field private _empty integer?
---@field private _revealLeft integer
---@field private _slot integer
---@field private _pendingKind string?
---@field private _offeredIndex integer?
---@field private _error string?
---@field private _errorOp table<string, unknown>?
---@field private _completed boolean
---@field private _closed boolean
---@field private _uiFrame integer
---@field private _frame string
---@field private _scratchLcd PokewalkerLcd detached compositor for the masked throw
---@field private _kind string attempt kind ("dowsing" or "radar")
---@field private _encounters table<string, unknown>[] the fixed chosen trio rows
---@field private _encounterIndex integer? one-based chosen encounter (radar only)
---@field private _bonusItem { itemKey: string, minimumSteps: integer, chance: integer, receipt: integer }? unreceived event-course bonus item (dowsing only)
---@field private _bonusWatts integer? event-course Watts award shown on the found panel
---@field private _bonusCatch boolean whether the pending capture is the event-course encounter
---@field private _round integer? zero-based radar round
---@field private _roundCount integer? required radar rounds
---@field private _activePatch integer active radar patch 0..3
---@field private _radarDelay integer hidden-delay polls left
---@field private _radarResponse integer response-window polls left
---@field private _radarReveal integer reveal polls left (sentinel 1 in transition)
---@field private _radarTransition integer closing-band renders so far
---@field private _battleFrame integer battle animation frame
---@field private _battleLimit integer battle frame limit for the phase
---@field private _playerHp integer? companion HP segments 0..4 in battle
---@field private _opponentHp integer? opponent HP segments 0..4 in battle
---@field private _opponentHpVisible boolean
---@field private _responseRow integer? 0..4 battle response row
---@field private _responseCode integer? 0..2 latest drawn response code
---@field private _playerAction string? "attack" or "evade"
---@field private _playerX integer companion sprite x
---@field private _opponentX integer opponent sprite x (signed)
---@field private _wattsLost integer committed defeat loss
---@field private _capturePasses integer? successful capture checks 0..3
---@field private _finishScore integer|false|nil score for a frozen finish retry (false = none)
---@field private _lastOutcome table<string, unknown>? newest session outcome
local PokewalkerActivity = {}
PokewalkerActivity.__index = PokewalkerActivity

local SCORE_CONFIRM = 0
local SCORE_BACK = 1
local SCORE_MOVE = 2
local SCORE_RADAR_RESPONSE = 3
local SCORE_FAILURE = 4
local SCORE_FOUND = 5
local SCORE_SUCCESS = 7
local SCORE_BATTLE_ENCOUNTER = 10
local SCORE_HIT = 11
local SCORE_DODGE = 12
local SCORE_CRITICAL = 13
local SCORE_ESCAPE = 14
local SCORE_THROW = 15

local MESSAGE_RECEIVED = 15
local MESSAGE_SEARCH = 23
local MESSAGE_FOUND = 24
local MESSAGE_EMPTY = 25
local MESSAGE_NEAR = 26
local MESSAGE_FAR = 27
local MESSAGE_RADAR_SEARCH = 28
local MESSAGE_RADAR_RESPONSE = 29
local MESSAGE_RADAR_ESCAPE = 30
local MESSAGE_BATTLE_ENCOUNTER = 31
local MESSAGE_BATTLE_CAPTURED = 32
local MESSAGE_BATTLE_ESCAPE = 33
local MESSAGE_BATTLE_DEFEAT = 34
local MESSAGE_BATTLE_ATTACK = 35
local MESSAGE_BATTLE_DODGE = 36
local MESSAGE_BATTLE_CRITICAL = 37
local MESSAGE_BATTLE_HIT = 38
local MESSAGE_BATTLE_THROW = 39
local MESSAGE_BATTLE_ALMOST = 40
local MESSAGE_BATTLE_STARE = 41
local MESSAGE_BATTLE_DROPPED = 42

local REVEAL_FRAMES = 4
local MAX_CARRY = 3
local GRASS_SHIFT = { 2, -2, 2, -2 }
local RADAR_RESPONSE_LIMITS = { 64, 48, 32, 24 }
local RADAR_DELAY_RANGES = { 16, 32, 48 }
local RADAR_BUBBLE_BY_ROUND = { 0, 0, 1, 2 }
local RADAR_PATCH_X = { 8, 16, 56, 64 }
local BATTLE_ENTRANCE_X = { -16, -4, 8, 8 }
local PLAYER_TURN_POSITIONS = {
  { 56, 8 },
  { 56, 8 },
  { 54, 8 },
  { 52, 8 },
  { 53, 0 },
  { 54, 0 },
  { 55, 4 },
  { 56, 8 },
  { 56, 8 },
}
local OPPONENT_TURN_POSITIONS = {
  { 56, 8 },
  { 56, 8 },
  { 56, 10 },
  { 56, 12 },
  { 64, 12 },
  { 64, 11 },
  { 64, 10 },
  { 60, 9 },
  { 56, 8 },
}
-- Response weights indexed by row (opening, after-hit, after-
-- critical, after-dodged, after-staredown), columns codes 0/1/2.
local BATTLE_RESPONSE_WEIGHTS = {
  { 45, 35, 20 },
  { 40, 30, 30 },
  { 50, 40, 10 },
  { 60, 30, 10 },
  { 20, 30, 50 },
}
local CAPTURE_THRESHOLDS = { 97, 79, 66, 56 }
-- Ball stations by throw frame: the seven referenced sine-table
-- positions (44 - 4f, 20 - (q11[4f] >> 7)) for frames 0..6.
local THROW_BALL_POSITIONS = {
  { 44, 20 },
  { 40, 14 },
  { 36, 9 },
  { 32, 6 },
  { 28, 4 },
  { 24, 6 },
  { 20, 9 },
}
local CAPTURE_CHECK_BALL_X = { 19, 20, 21, 20 }
-- Battle phase numbers gate opponent-sprite visibility in the source:
-- the sprite draws exactly for phases numerically at most THROW_BALL.
local BATTLE_PHASE_NUMBERS = {
  battle_opening = 0,
  battle_encounter = 1,
  battle_choose = 2,
  battle_player_action = 3,
  battle_opponent_action = 4,
  battle_defeated = 5,
  battle_watts_lost = 6,
  battle_opponent_leaving = 7,
  battle_staredown = 8,
  battle_capture_failed = 9,
  battle_throw = 10,
  battle_ball_close = 11,
  battle_ball_settle = 12,
  battle_capture_check = 13,
  battle_capture_pause = 14,
  battle_capture_stars = 15,
  battle_capture_confirm = 16,
  battle_ball_break = 17,
}
local ALL_BORDERS = PokewalkerLcd.BORDER_TOP
  + PokewalkerLcd.BORDER_BOTTOM
  + PokewalkerLcd.BORDER_LEFT
  + PokewalkerLcd.BORDER_RIGHT

---@param state integer
---@return integer the next generator state (also the drawn value)
local function nextDraw(state)
  return U32.add(U32.mul(state, 1664525), 1013904223)
end

-- ((u8)(((u16)draw << 3) >> 8)) % 6 with C promotion and truncation.
---@param draw integer
---@return integer hidden patch index 0..5
local function hiddenOf(draw)
  return math.floor((draw % 65536) / 32) % 256 % 6
end

---@param value unknown
---@return table<string, unknown>[] detached copy of a carry list
local function copyCarry(value)
  if type(value) ~= "table" then
    return {}
  end
  local out = {}
  for index, entry in ipairs(value) do
    if type(entry) == "table" then
      local cloned = {}
      for key, item in pairs(entry) do
        cloned[key] = item
      end
      out[index] = cloned
    else
      out[index] = entry
    end
  end
  return out
end

---@class PokewalkerActivityOptions
---@field descriptor table<string, unknown>? paid attempt descriptor
---@field pending table<string, unknown>? durable pending reward (resume)
---@field activityId integer? resume attempt identity
---@field seed integer? resume attempt seed
---@field catalog table<string, unknown> full walker manifest
---@field visuals table<string, unknown> prepared detached rasters
---@field score PokewalkerScore controller-owned score timeline
---@field items table<string, unknown>[] carried item keys
---@field catches table<string, unknown>[] carried catch records
---@field apply fun(id: integer, operation: table<string, unknown>): table<string, unknown> session mutation callback

---@param opts PokewalkerActivityOptions
---@return PokewalkerActivity
function PokewalkerActivity.new(opts)
  assert(type(opts) == "table", "a walker activity needs its options")
  assert(type(opts.catalog) == "table" and type(opts.catalog.lcd) == "table", "a walker activity needs the catalog")
  assert(type(opts.visuals) == "table", "a walker activity needs its prepared visuals")
  assert(
    type(opts.visuals.slotStrips) == "table" or type(opts.visuals.catchSlotStrips) == "table",
    "a walker activity needs its carried slot strips"
  )
  assert(
    type(opts.score) == "table" and type(opts.score.play) == "function" and type(opts.score.active) == "function",
    "a walker activity owns one score timeline"
  )
  assert(type(opts.apply) == "function", "a walker activity mutates only through the session callback")
  local self = setmetatable({
    _lcd = PokewalkerLcd.new(opts.catalog.lcd),
    _catalog = opts.catalog,
    _visuals = opts.visuals,
    _score = opts.score,
    _apply = opts.apply,
    _items = copyCarry(opts.items),
    _catches = copyCarry(opts.catches),
    _selected = 0,
    _attempts = 2,
    _empty = nil,
    _revealLeft = 0,
    _slot = 1,
    _pendingKind = nil,
    _offeredIndex = nil,
    _error = nil,
    _errorOp = nil,
    _completed = false,
    _closed = false,
    _uiFrame = 0,
    _frame = "",
    _phase = "select",
    _id = 0,
    _rng = 0,
    _hidden = 0,
    _courseId = 0,
    _dailySteps = 0,
    _scratchLcd = PokewalkerLcd.new(opts.catalog.lcd),
    _kind = "dowsing",
    _encounters = {},
    _encounterIndex = nil,
    _bonusItem = nil,
    _bonusWatts = nil,
    _bonusCatch = false,
    _round = nil,
    _roundCount = nil,
    _activePatch = 0,
    _radarDelay = 0,
    _radarResponse = 0,
    _radarReveal = 0,
    _radarTransition = 0,
    _battleFrame = 0,
    _battleLimit = 0,
    _playerHp = nil,
    _opponentHp = nil,
    _opponentHpVisible = false,
    _responseRow = nil,
    _responseCode = nil,
    _playerAction = nil,
    _playerX = 56,
    _opponentX = -32,
    _wattsLost = 0,
    _capturePasses = nil,
    _finishScore = nil,
    _lastOutcome = nil,
  }, PokewalkerActivity)
  if opts.pending ~= nil then
    local pending = opts.pending
    assert(type(pending) == "table", "a resumed activity needs its pending reward")
    assert(pending.kind == "item" or pending.kind == "catch", "a pending reward names its kind")
    assert(type(opts.activityId) == "number", "a resumed activity names its attempt")
    assert(type(opts.seed) == "number", "a resumed activity names its seed")
    self._id = opts.activityId
    self._rng = opts.seed % 4294967296
    self._pendingKind = pending.kind
    self._offeredIndex = type(pending.index) == "number" and pending.index or nil
    local draw = nextDraw(self._rng)
    self._rng = draw
    self._hidden = hiddenOf(draw)
    if pending.kind == "item" then
      self._selected = self._hidden
      self._phase = #self._items >= MAX_CARRY and "overflow" or "found"
    else
      self._selected = self._hidden
      self._phase = #self._catches >= MAX_CARRY and "overflow" or "caught"
    end
    if self._phase == "overflow" then
      self._slot = 1
    end
    assert(type(pending.courseId) == "number", "a resumed activity names its course")
    self._courseId = pending.courseId
  else
    local descriptor = opts.descriptor
    assert(type(descriptor) == "table", "a paid activity needs its descriptor")
    assert(type(descriptor.id) == "number", "a paid activity names its attempt")
    assert(type(descriptor.seed) == "number", "a paid activity names its seed")
    self._id = descriptor.id
    self._rng = descriptor.seed % 4294967296
    assert(type(descriptor.courseId) == "number", "a paid activity names its course")
    assert(type(descriptor.dailySteps) == "number", "a paid activity names its daily count")
    self._courseId = descriptor.courseId
    self._dailySteps = descriptor.dailySteps
    if descriptor.kind == "radar" then
      self:_initRadar(descriptor)
    else
      if descriptor.bonusItem ~= nil then
        local bonusItem = descriptor.bonusItem
        assert(type(bonusItem) == "table", "a bonus dowsing attempt names its bonus item")
        assert(type(bonusItem.itemKey) == "string" and bonusItem.itemKey ~= "", "the bonus item names its key")
        assert(
          type(bonusItem.minimumSteps) == "number"
            and type(bonusItem.chance) == "number"
            and type(bonusItem.receipt) == "number",
          "the bonus item carries its gates and receipt"
        )
        self._bonusItem = {
          itemKey = bonusItem.itemKey,
          minimumSteps = bonusItem.minimumSteps,
          chance = bonusItem.chance,
          receipt = bonusItem.receipt,
        }
      end
      -- Dowsing rolls the course item table: every row must carry
      -- its step gate and chance before the attempt opens.
      local course = self._catalog.courses[self._courseId]
      assert(type(course) == "table" and type(course.items) == "table", "dowsing needs its course item table")
      for rowIndex = 1, 10 do
        local row = course.items[rowIndex]
        assert(type(row) == "table", "course item rows are present in source order")
        assert(
          type(row.minimumSteps) == "number" and row.minimumSteps % 1 == 0 and row.minimumSteps >= 0,
          "course item rows carry their step gate"
        )
        assert(
          type(row.chance) == "number" and row.chance % 1 == 0 and row.chance >= 0,
          "course item rows carry their chance"
        )
      end
      local draw = nextDraw(self._rng)
      self._rng = draw
      self._hidden = hiddenOf(draw)
      self._phase = "select"
    end
  end
  -- Only the strips the selected attempt can actually draw are
  -- required: Dowsing draws the offered item strip, a resumed catch
  -- draws its saved strip and catch slots, Radar draws its prepared
  -- frames and catch slots (asserted at radar construction).
  if self._kind == "radar" then
    assert(type(self._visuals.catchSlotStrips) == "table", "a radar attempt needs the catch slot strips")
  elseif self._pendingKind == "catch" then
    assert(
      type(self._visuals.catchStrip) == "table" and type(self._visuals.catchSlotStrips) == "table",
      "a resumed catch needs its saved strip and catch slot strips"
    )
  else
    assert(
      type(self._visuals.motif) == "table" and type(self._visuals.itemStrip) == "table",
      "a dowsing attempt needs its motif and offered item strip"
    )
  end
  -- The one explicit first frame: published at construction, after
  -- which only refresh composes.
  self._frame = self:_compose()
  return self
end

-- Holds or resumes score output without touching the logical
-- timeline: a held score sounds nothing while logical time is
-- frozen by the host, and resumes the current note on release.
---@param held boolean
function PokewalkerActivity:setOutputHeld(held)
  if type(self._score.setHeld) == "function" then
    self._score:setHeld(held)
  end
end

-- Applies the explicit no-score setting: no logical score loads
-- while muted (deliberate silence, distinct from device failure,
-- which keeps the timeline running silently per note).
---@param muted boolean
function PokewalkerActivity:setMuted(muted)
  if type(self._score.setMuted) == "function" then
    self._score:setMuted(muted)
  end
end

---@return table<string, unknown>
function PokewalkerActivity:status()
  local inRadar = self._phase:sub(1, 6) == "radar_"
  local inBattle = self._phase:sub(1, 7) == "battle_"
  return {
    phase = self._phase,
    selectedPatch = self._selected,
    attemptsLeft = self._attempts,
    emptyPatch = self._empty == nil and false or self._empty,
    slot = self._slot,
    pendingKind = self._pendingKind,
    error = self._error,
    completed = self._completed,
    encounterIndex = (inRadar or inBattle) and self._encounterIndex or false,
    round = inRadar and self._round or false,
    roundCount = inRadar and self._roundCount or false,
    playerHp = inBattle and self._playerHp or false,
    opponentHp = inBattle and self._opponentHp or false,
    opponentHpVisible = self._opponentHpVisible,
    responseRow = inBattle and self._responseRow or false,
    responseCode = inBattle and self._responseCode ~= nil and self._responseCode or false,
    playerAction = inBattle and self._playerAction or false,
    wattsLost = self._wattsLost,
    capturePasses = inBattle and self._capturePasses or false,
  }
end

-- Radar construction: exactly three draws in source order (the one
-- shared chance roll, the rounds draw off the winning row, the first
-- active patch) with no discarded init draw. The winning row is the
-- first eligible row passing the shared roll, else the fallback
-- third row; rounds run 3 - zeroBasedRow + bit3 of the next draw.
---@param descriptor table<string, unknown>
function PokewalkerActivity:_initRadar(descriptor)
  assert(type(descriptor.encounters) == "table", "a radar attempt carries its fixed encounter trio")
  local function framePair(frames)
    return type(frames) == "table" and type(frames[1]) == "table" and type(frames[2]) == "table"
  end
  assert(
    framePair(self._visuals.companionFrames)
      and type(self._visuals.encounterFrames) == "table"
      and framePair(self._visuals.encounterFrames[1])
      and framePair(self._visuals.encounterFrames[2])
      and framePair(self._visuals.encounterFrames[3])
      and type(self._visuals.companionStrip) == "table"
      and type(self._visuals.encounterStrips) == "table"
      and type(self._visuals.encounterStrips[1]) == "table"
      and type(self._visuals.encounterStrips[2]) == "table"
      and type(self._visuals.encounterStrips[3]) == "table",
    "a radar attempt needs the prepared companion and encounter frames and strips"
  )
  self._kind = "radar"
  self._encounters = copyCarry(descriptor.encounters)
  local encounterIndex = nil
  -- The bonus encounter rolls first only inside its met step gate; a
  -- miss falls through to a fresh ordinary chance draw, exactly as
  -- the firmware branches.
  if descriptor.bonusEncounter ~= nil then
    local bonus = descriptor.bonusEncounter
    assert(type(bonus) == "table" and type(bonus.encounter) == "table", "a bonus radar attempt names its encounter")
    assert(
      type(bonus.minimumSteps) == "number" and type(bonus.chance) == "number" and type(bonus.receipt) == "number",
      "the bonus encounter carries its gates and receipt"
    )
    if self._dailySteps >= bonus.minimumSteps then
      local bonusDraw = nextDraw(self._rng)
      self._rng = bonusDraw
      if bonusDraw % 100 < bonus.chance then
        encounterIndex = 4
        local bonusRecord = {}
        for key, item in pairs(bonus.encounter) do
          bonusRecord[key] = item
        end
        self._encounters[4] = bonusRecord
        assert(
          framePair(self._visuals.encounterFrames[4]) and type(self._visuals.encounterStrips[4]) == "table",
          "a bonus encounter needs its prepared frames and strip"
        )
      end
    end
  end
  if encounterIndex == nil then
    local chanceDraw = nextDraw(self._rng)
    self._rng = chanceDraw
    local chanceRoll = chanceDraw % 100
    for index = 1, 3 do
      local row = self._encounters[index]
      assert(type(row) == "table", "radar encounter rows are present in source order")
      assert(
        type(row.minimumSteps) == "number" and type(row.chance) == "number" and type(row.fixedFacing) == "boolean",
        "radar encounter rows carry their selection fields"
      )
      if self._dailySteps >= row.minimumSteps and chanceRoll < row.chance then
        encounterIndex = index
        break
      end
    end
    encounterIndex = encounterIndex or 3
  end
  local roundsDraw = nextDraw(self._rng)
  self._rng = roundsDraw
  self._encounterIndex = encounterIndex
  if encounterIndex == 4 then
    self._roundCount = 3 + math.floor(roundsDraw / 8) % 2
  else
    self._roundCount = (4 - encounterIndex) + math.floor(roundsDraw / 8) % 2
  end
  local patchDraw = nextDraw(self._rng)
  self._rng = patchDraw
  self._activePatch = math.floor((patchDraw % 65536) / 32) % 4
  self._round = 0
  self._radarDelay = 5
  self._radarResponse = RADAR_RESPONSE_LIMITS[1]
  self._radarReveal = 0
  self._radarTransition = 0
  self._selected = 0
  self._phase = "radar_select"
end

---@return string the last composed logical frame
function PokewalkerActivity:frame()
  return self._frame
end

---@param ticks integer watch ticks to advance the owned score by
function PokewalkerActivity:advance(ticks)
  if self._closed then
    return
  end
  self._score:advance(ticks)
end

function PokewalkerActivity:close()
  if self._closed then
    return
  end
  self._closed = true
  if type(self._score.close) == "function" then
    pcall(function()
      self._score:close()
    end)
  end
end

---@param outcome table<string, unknown>
function PokewalkerActivity:_adoptCarry(outcome)
  local view = outcome.view
  if type(view) == "table" and type(view.active) == "table" then
    if type(view.active.items) == "table" then
      self._items = copyCarry(view.active.items)
    end
    if type(view.active.catches) == "table" then
      self._catches = copyCarry(view.active.catches)
    end
  end
end

---@param operation table<string, unknown>
---@return boolean ok whether the session committed the operation
function PokewalkerActivity:_commit(operation)
  local outcome = self._apply(self._id, operation)
  assert(type(outcome) == "table", "the session callback returns an outcome")
  self._lastOutcome = outcome
  if outcome.ok == true then
    self:_adoptCarry(outcome)
    self._error = nil
    self._errorOp = nil
    return true
  end
  self._error = type(outcome.reason) == "string" and outcome.reason or "save_error"
  self._errorOp = operation
  return false
end

---@return integer chosen course item row index 1..10
function PokewalkerActivity:_chooseItemIndex()
  local courses = self._catalog.courses
  assert(type(courses) == "table", "item selection needs the course catalog")
  local course = courses[self._courseId]
  assert(type(course) == "table" and type(course.items) == "table", "item selection needs the attempt course")
  for index = 1, 10 do
    local row = course.items[index]
    assert(type(row) == "table", "course item rows are present in source order")
    assert(
      type(row.minimumSteps) == "number" and row.minimumSteps % 1 == 0 and row.minimumSteps >= 0,
      "course item rows carry their step gate"
    )
    assert(
      type(row.chance) == "number" and row.chance % 1 == 0 and row.chance >= 0,
      "course item rows carry their chance"
    )
    if self._dailySteps >= row.minimumSteps then
      local draw = nextDraw(self._rng)
      self._rng = draw
      if math.floor(draw / 8) % 256 % 100 < row.chance then
        return index
      end
    end
  end
  return 10
end

function PokewalkerActivity:_complete()
  self._completed = true
  self._phase = "done"
end

-- Commits the finish operation, remembering the acknowledgment
-- score (false for none) so a refused finish retries the same
-- operation with the same cue. Success completes the attempt.
---@param scoreId integer|false|nil
---@param reason string? terminal reason carried into the finish operation
---@return boolean committed
function PokewalkerActivity:_tryFinish(scoreId, reason)
  self._finishScore = scoreId
  if self:_commit({ kind = "finish", reason = reason }) then
    self._finishScore = nil
    if type(scoreId) == "number" then
      self._score:play(scoreId)
    end
    self:_complete()
    return true
  end
  return false
end

---@return integer the committed defeat loss from the newest outcome
function PokewalkerActivity:_committedLoss()
  local outcome = self._lastOutcome
  local result = outcome ~= nil and outcome.result or nil
  local lost = type(result) == "table" and result.lostWatts or nil
  assert(type(lost) == "number", "a committed loss reports the actual Watts lost")
  return lost --[[@as integer]]
end

-- Retries the one frozen operation (a refused offer, loss, or
-- resolution) on this poll, ignoring any new edges: the boundary,
-- not the player, owns a frozen poll.
---@return boolean handled whether a frozen retry consumed the poll
function PokewalkerActivity:_retryFrozen()
  local operation = self._errorOp
  if operation == nil then
    return false
  end
  if operation.kind == "offer_item" then
    if self:_commit(operation) then
      self._pendingKind = "item"
      self._offeredIndex = type(operation.index) == "number" and operation.index or nil
      self._phase = "found"
      self._score:play(SCORE_FOUND)
    end
    return true
  end
  if operation.kind == "offer_bonus_item" then
    if self:_commit(operation) then
      self._offeredIndex = 11
      self._pendingKind = "bonus_item"
      self._phase = "found"
      self._score:play(SCORE_FOUND)
    end
    return true
  end
  if operation.kind == "bonus_watts" then
    if self:_commit(operation) then
      self._bonusWatts = type(operation.amount) == "number" and operation.amount or nil
      self._pendingKind = "bonus_watts"
      self._phase = "found"
      self._score:play(SCORE_FOUND)
    end
    return true
  end
  if operation.kind == "offer_catch" then
    if self:_commit(operation) then
      self._pendingKind = "catch"
      self._offeredIndex = type(operation.index) == "number" and operation.index or nil
      self._bonusCatch = operation.index == 4
      self._score:play(SCORE_CONFIRM)
      self:_enterBattlePhase("battle_capture_stars", 6)
    end
    return true
  end
  if operation.kind == "lose_watts" then
    if self:_commit(operation) then
      self._wattsLost = self:_committedLoss()
      self:_enterBattlePhase("battle_watts_lost", 8)
    end
    return true
  end
  if operation.kind == "resolve_reward" then
    local choice = operation.choice
    if self:_commit(operation) then
      if choice == "decline" then
        self._score:play(SCORE_BACK)
      else
        self._score:play(SCORE_CONFIRM)
      end
      self:_complete()
    end
    return true
  end
  if operation.kind == "finish" or operation.kind == "abandon" then
    if self:_commit(operation) then
      local scoreId = self._finishScore
      self._finishScore = nil
      if scoreId == false then
        -- the frozen boundary carried no acknowledgment cue
      elseif type(scoreId) == "number" then
        self._score:play(scoreId)
      else
        self._score:play(SCORE_CONFIRM)
      end
      self:_complete()
    end
    return true
  end
  return false
end

---@param phase string battle phase name
---@param limit integer frame limit installed with the phase
function PokewalkerActivity:_enterBattlePhase(phase, limit)
  self._phase = phase
  self._battleFrame = 0
  self._battleLimit = limit
end

-- Battle entry at the radar handoff: both sides at four segments,
-- the opponent off-screen, opponent HP hidden, the opening row
-- selected, and the encounter score loaded. No draw, no new fee;
-- the radar encounter carries across unchanged.
function PokewalkerActivity:_battleInit()
  self._playerHp = 4
  self._opponentHp = 4
  self._opponentHpVisible = false
  self._responseRow = 0
  self._responseCode = nil
  self._playerAction = nil
  self._capturePasses = 0
  self._wattsLost = 0
  self._playerX = 56
  self._opponentX = -32
  self._radarReveal = 0
  self:_enterBattlePhase("battle_opening", 6)
  self._score:play(SCORE_BATTLE_ENCOUNTER)
end

---@param edgesLeft boolean
---@param edgesCenter boolean
---@param edgesRight boolean
function PokewalkerActivity:_stepRadar(edgesLeft, edgesCenter, edgesRight)
  local anyEdge = edgesLeft or edgesCenter or edgesRight
  if self._phase == "radar_failure" then
    -- The failure view is ungated: any edge acknowledges home.
    if anyEdge then
      self:_tryFinish(SCORE_FAILURE)
    end
    return
  end
  if self._score:active() then
    return
  end
  if self._phase == "radar_select" then
    if edgesLeft then
      self._selected = (self._selected + 3) % 4
      self._score:play(SCORE_MOVE)
    end
    if edgesRight then
      self._selected = (self._selected + 1) % 4
      self._score:play(SCORE_MOVE)
    end
    if edgesCenter and self._radarResponse ~= 0 then
      if self._selected == self._activePatch then
        self._score:play(SCORE_RADAR_RESPONSE)
        self._phase = "radar_reveal"
        self._radarReveal = 16
        return
      elseif self._round == 0 then
        self._score:play(SCORE_FAILURE)
        return
      else
        self:_radarEscape()
        return
      end
    end
    if self._radarDelay ~= 0 then
      self._radarDelay = self._radarDelay - 1
      return
    end
    if self._radarResponse ~= 0 then
      self._radarResponse = self._radarResponse - 1
      if self._radarResponse ~= 0 then
        return
      end
    end
    self:_radarEscape()
    return
  end
  if self._phase == "radar_reveal" then
    if self._radarReveal == 0 then
      return
    end
    self._radarReveal = self._radarReveal - 1
    if self._radarReveal ~= 0 then
      return
    end
    if self._round >= (self._roundCount or 0) - 1 then
      self._phase = "radar_transition"
      self._radarReveal = 1
      self._radarTransition = 0
      return
    end
    self._phase = "radar_select"
    local delayDraw = nextDraw(self._rng)
    self._rng = delayDraw
    self._radarDelay = math.floor(delayDraw / 4) % 256 % RADAR_DELAY_RANGES[self._round + 1] + 16
    self._round = (self._round or 0) + 1
    self._radarResponse = RADAR_RESPONSE_LIMITS[self._round + 1]
    local patchDraw = nextDraw(self._rng)
    self._rng = patchDraw
    self._activePatch = math.floor(patchDraw / 32) % 4
    return
  end
  if self._phase == "radar_transition" then
    if self._radarTransition <= 4 then
      return
    end
    self:_battleInit()
  end
end

function PokewalkerActivity:_radarEscape()
  self._score:play(SCORE_ESCAPE)
  self._phase = "radar_failure"
end

---@return integer full-width response/capture roll 0..99 (draw >> 3) % 100
function PokewalkerActivity:_battleRoll()
  local draw = nextDraw(self._rng)
  self._rng = draw
  return math.floor(draw / 8) % 100
end

function PokewalkerActivity:_enemyDefeated()
  self._opponentHp = 0
  self._score:play(SCORE_ESCAPE)
  self:_enterBattlePhase("battle_opponent_leaving", 10)
end

---@return boolean committed whether the capped loss landed
function PokewalkerActivity:_tryLoseWatts()
  if self:_commit({ kind = "lose_watts", amount = 10 }) then
    self._wattsLost = self:_committedLoss()
    self:_enterBattlePhase("battle_watts_lost", 8)
    return true
  end
  return false
end

---@return boolean committed whether the catch offer landed
function PokewalkerActivity:_tryOfferCatch()
  local index = self._encounterIndex
  assert(type(index) == "number", "a capture offers the radar chosen encounter")
  if self:_commit({ kind = "offer_catch", index = index }) then
    self._pendingKind = "catch"
    self._offeredIndex = index
    self._bonusCatch = index == 4
    self._score:play(SCORE_CONFIRM)
    self:_enterBattlePhase("battle_capture_stars", 6)
    return true
  end
  return false
end

---@param edgesLeft boolean
---@param edgesCenter boolean
---@param edgesRight boolean
function PokewalkerActivity:_stepBattle(edgesLeft, edgesCenter, edgesRight)
  local anyEdge = edgesLeft or edgesCenter or edgesRight
  local phase = self._phase
  local atLimit = self._battleFrame >= self._battleLimit
  if phase == "battle_opening" then
    if atLimit then
      self:_enterBattlePhase("battle_encounter", 3)
    end
    return
  end
  if phase == "battle_encounter" then
    self._opponentX = BATTLE_ENTRANCE_X[self._battleFrame + 1]
    if not atLimit then
      return
    end
    self._opponentHpVisible = true
    if self._score:active() then
      return
    end
    if anyEdge then
      self._phase = "battle_choose"
    end
    return
  end
  if phase == "battle_choose" then
    if self._score:active() then
      return
    end
    local row = self._responseRow or 0
    local weights = BATTLE_RESPONSE_WEIGHTS[row + 1]
    local roll = self:_battleRoll()
    local code = 0
    if roll < weights[3] then
      code = 2
    elseif roll < weights[3] + weights[2] then
      code = 1
    end
    self._responseCode = code
    if edgesLeft then
      self._playerAction = "attack"
      self:_enterBattlePhase("battle_player_action", 8)
      return
    end
    if edgesRight then
      self._playerAction = "evade"
      if code == 2 then
        self._score:play(SCORE_ESCAPE)
        self:_enterBattlePhase("battle_opponent_leaving", 10)
      elseif code == 1 then
        self._score:play(SCORE_CONFIRM)
        self:_enterBattlePhase("battle_staredown", 6)
      else
        self:_enterBattlePhase("battle_opponent_action", 8)
      end
      return
    end
    if edgesCenter then
      self._score:play(SCORE_THROW)
      self:_enterBattlePhase("battle_throw", 6)
    end
    return
  end
  if phase == "battle_player_action" then
    local positions = PLAYER_TURN_POSITIONS[self._battleFrame + 1]
    self._playerX, self._opponentX = positions[1], positions[2]
    if self._score:active() or not atLimit then
      return
    end
    self._playerX, self._opponentX = 56, 8
    local code = self._responseCode
    local opponentHp = self._opponentHp or 0
    if code == 0 then
      if opponentHp <= 1 then
        self:_enemyDefeated()
        return
      end
      self._opponentHp = opponentHp - 1
      if self._playerAction == "evade" then
        self._phase = "battle_choose"
        self._responseRow = 1
        return
      end
      self:_enterBattlePhase("battle_opponent_action", 8)
    elseif code == 1 then
      self:_enterBattlePhase("battle_opponent_action", 8)
    else
      if opponentHp <= 2 then
        self:_enemyDefeated()
        return
      end
      self._opponentHp = opponentHp - 2
      self:_enterBattlePhase("battle_opponent_action", 8)
    end
    return
  end
  if phase == "battle_opponent_action" then
    local positions = OPPONENT_TURN_POSITIONS[self._battleFrame + 1]
    self._playerX, self._opponentX = positions[1], positions[2]
    if self._score:active() or not atLimit then
      return
    end
    self._playerX, self._opponentX = 56, 8
    if self._playerAction == "attack" then
      local playerHp = (self._playerHp or 0) - 1
      self._playerHp = playerHp
      if playerHp ~= 0 then
        local code = self._responseCode
        self._responseRow = code == 0 and 1 or code == 1 and 3 or 2
        self._phase = "battle_choose"
      else
        self:_enterBattlePhase("battle_defeated", 6)
      end
    else
      self:_enterBattlePhase("battle_player_action", 8)
    end
    return
  end
  if phase == "battle_defeated" then
    if atLimit then
      self:_tryLoseWatts()
    end
    return
  end
  if phase == "battle_watts_lost" then
    if anyEdge then
      self:_tryFinish(false, "defeated")
    end
    return
  end
  if phase == "battle_staredown" then
    if atLimit then
      self._phase = "battle_choose"
      self._responseRow = 4
    end
    return
  end
  if phase == "battle_opponent_leaving" then
    if self._battleFrame <= 3 then
      self._opponentX = BATTLE_ENTRANCE_X[3 - self._battleFrame + 1]
    else
      self._opponentX = -32
    end
    if anyEdge then
      self:_tryFinish(SCORE_FAILURE)
    end
    return
  end
  if phase == "battle_throw" then
    if atLimit then
      self._opponentHpVisible = false
      self:_enterBattlePhase("battle_ball_close", 2)
    end
    return
  end
  if phase == "battle_ball_close" then
    if atLimit then
      self:_enterBattlePhase("battle_ball_settle", 3)
    end
    return
  end
  if phase == "battle_ball_settle" then
    if atLimit then
      self:_enterBattlePhase("battle_capture_check", 4)
    end
    return
  end
  if phase == "battle_capture_check" then
    if atLimit then
      local roll = self:_battleRoll()
      local opponentHp = self._opponentHp or 0
      local threshold = opponentHp > 0 and CAPTURE_THRESHOLDS[opponentHp] or 0
      if roll < threshold then
        self._capturePasses = (self._capturePasses or 0) + 1
        self:_enterBattlePhase("battle_capture_pause", 4)
      else
        self:_enterBattlePhase("battle_ball_break", 1)
      end
    end
    return
  end
  if phase == "battle_capture_pause" then
    if atLimit then
      if (self._capturePasses or 0) < 3 then
        self:_enterBattlePhase("battle_capture_check", 4)
      else
        self:_tryOfferCatch()
      end
    end
    return
  end
  if phase == "battle_capture_stars" then
    if atLimit then
      self._score:play(SCORE_SUCCESS)
      self:_enterBattlePhase("battle_capture_confirm", 6)
    end
    return
  end
  if phase == "battle_capture_confirm" then
    if atLimit and anyEdge then
      if self._bonusCatch then
        self:_complete()
      elseif #self._catches >= MAX_CARRY then
        self._phase = "overflow"
        self._slot = 1
      elseif self:_commit({ kind = "resolve_reward", choice = "accept" }) then
        self:_complete()
      end
    end
    return
  end
  if phase == "battle_ball_break" then
    if atLimit then
      self:_enterBattlePhase("battle_capture_failed", 6)
    end
    return
  end
  if phase == "battle_capture_failed" then
    if atLimit then
      self._score:play(SCORE_ESCAPE)
      self:_enterBattlePhase("battle_opponent_leaving", 10)
    end
    return
  end
end

---@param edges { left: boolean?, center: boolean?, right: boolean? }
---@return table<string, unknown> status after the poll
function PokewalkerActivity:step(edges)
  if self._closed or self._completed then
    return self:status()
  end
  assert(type(edges) == "table", "button edges are a record")
  for _, key in ipairs({ "left", "center", "right" }) do
    assert(edges[key] == nil or type(edges[key]) == "boolean", "button edge " .. key .. " is a boolean")
  end
  local left = edges.left == true
  local center = edges.center == true
  local right = edges.right == true
  -- One pre-dispatch draw per poll, consumed before routing, value
  -- discarded (the firmware update does exactly this). A frozen
  -- refusal boundary is the exception: state and generator both
  -- freeze until the retry lands, so no draw is consumed here.
  if self._errorOp == nil then
    self._rng = nextDraw(self._rng)
  end

  if self._errorOp ~= nil then
    self:_retryFrozen()
  elseif self._phase:sub(1, 6) == "radar_" then
    self:_stepRadar(left, center, right)
  elseif self._phase:sub(1, 7) == "battle_" then
    self:_stepBattle(left, center, right)
  elseif self._phase == "select" then
    if center then
      if self._empty ~= nil and self._selected == self._empty then
        self._score:play(SCORE_BACK)
      else
        self._score:play(SCORE_CONFIRM)
        self._phase = "reveal"
        self._revealLeft = REVEAL_FRAMES
      end
    else
      if left then
        self._selected = (self._selected + 5) % 6
        self._score:play(SCORE_MOVE)
      end
      if right then
        self._selected = (self._selected + 1) % 6
        self._score:play(SCORE_MOVE)
      end
    end
  elseif self._phase == "reveal" then
    if self._revealLeft == 0 and not self._score:active() then
      if self._selected == self._hidden then
        if self._bonusItem ~= nil then
          -- Bonus-course dowsing: the step gate is checked before any
          -- chance draw; a passed roll stores the event item, while a
          -- miss or below-gate find awards the flat Watts and stays on
          -- the received panel until acknowledged.
          local offerItem = false
          if self._dailySteps >= self._bonusItem.minimumSteps then
            local draw = nextDraw(self._rng)
            self._rng = draw
            local roll = math.floor(draw / 8) % 256 % 100
            offerItem = roll < self._bonusItem.chance
          end
          if offerItem then
            if self:_commit({ kind = "offer_bonus_item", index = 11 }) then
              self._offeredIndex = 11
              self._pendingKind = "bonus_item"
              self._phase = "found"
              self._score:play(SCORE_FOUND)
            end
          else
            local amount = self._attempts * 4 + 2
            if self:_commit({ kind = "bonus_watts", amount = amount }) then
              self._bonusWatts = amount
              self._pendingKind = "bonus_watts"
              self._phase = "found"
              self._score:play(SCORE_FOUND)
            end
          end
        else
          -- The offer commits before anything is revealed: on refusal
          -- the controller stays in reveal (the last valid frame)
          -- with the chosen row frozen in the retry operation, and
          -- the found frame, its exact strip, and the success cue
          -- exist only after the session commits the pending record.
          local index = self:_chooseItemIndex()
          if self:_commit({ kind = "offer_item", index = index }) then
            self._offeredIndex = index
            self._pendingKind = "item"
            self._phase = "found"
            self._score:play(SCORE_FOUND)
          end
        end
      else
        self._phase = "empty"
        self._score:play(SCORE_FAILURE)
        if self._attempts == 2 then
          self._empty = self._selected
        end
        self._attempts = self._attempts - 1
      end
    end
  elseif self._phase == "caught" then
    -- A resumed accepted catch shows its own captured result (saved
    -- name and captured message), never the Dowsing found view; one
    -- edge acknowledges into the carry or the overflow picker.
    if left or center or right then
      if #self._catches >= MAX_CARRY then
        self._phase = "overflow"
        self._slot = 1
      elseif self:_commit({ kind = "resolve_reward", choice = "accept" }) then
        self._score:play(SCORE_CONFIRM)
        self:_complete()
      end
    end
  elseif self._phase == "found" then
    if left or center or right then
      if self._pendingKind == "bonus_item" or self._pendingKind == "bonus_watts" then
        self._score:play(SCORE_CONFIRM)
        self:_complete()
      else
        local full = self._pendingKind == "catch" and #self._catches >= MAX_CARRY
          or self._pendingKind ~= "catch" and #self._items >= MAX_CARRY
        if full then
          self._phase = "overflow"
          self._slot = 1
        elseif self:_commit({ kind = "resolve_reward", choice = "accept" }) then
          self._score:play(SCORE_CONFIRM)
          self:_complete()
        end
      end
    end
  elseif self._phase == "empty" then
    if left or center or right then
      if self._attempts == 0 then
        self:_tryFinish(SCORE_CONFIRM)
      else
        self._score:play(SCORE_CONFIRM)
        self._phase = "hint"
      end
    end
  elseif self._phase == "hint" then
    if left or center or right then
      self._score:play(SCORE_CONFIRM)
      self._phase = "select"
    end
  elseif self._phase == "overflow" then
    -- Source order, no else-if: LEFT, then RIGHT, then CENTER in one
    -- poll, with the boundary edges returning early (and so blocking
    -- a simultaneous center).
    if left then
      if self._slot == 0 then
        if self:_commit({ kind = "resolve_reward", choice = "decline" }) then
          self._score:play(SCORE_BACK)
          self:_complete()
        end
        return self:status()
      end
      self._slot = self._slot - 1
      self._score:play(SCORE_MOVE)
    end
    if right then
      if self._slot == 2 then
        self._score:play(SCORE_BACK)
        return self:status()
      end
      self._slot = self._slot + 1
      self._score:play(SCORE_MOVE)
    end
    if center then
      if self:_commit({ kind = "resolve_reward", choice = "replace", slot = self._slot + 1 }) then
        self._score:play(SCORE_CONFIRM)
        self:_complete()
      end
    end
  end
  -- Polls never compose: the published frame changes only in
  -- refresh, at the logical LCD refresh cadence.
  return self:status()
end

---@return string the frame composed by this refresh
function PokewalkerActivity:refresh()
  if self._closed or self._phase == "done" then
    return self._frame
  end
  self._frame = self:_compose(true)
  if self._phase == "radar_transition" then
    self._radarTransition = self._radarTransition + 1
  elseif self._phase:sub(1, 7) == "battle_" then
    self._battleFrame = math.min(self._battleFrame + 1, self._battleLimit)
  elseif self._phase == "reveal" and self._revealLeft > 0 then
    self._revealLeft = self._revealLeft - 1
  end
  self._uiFrame = (self._uiFrame + 1) % 256
  return self._frame
end

function PokewalkerActivity:_composeOverflow(lcd)
  local visuals = self._visuals
  lcd:blit(0, 0, lcd:raster("returnArrow"))
  lcd:blit(8, 0, lcd:raster("confirmationPrompt"))
  lcd:blit(24 + 20 * self._slot, 24, lcd:raster("cursor.down." .. (self._uiFrame % 2)))
  local marker = self._pendingKind == "catch" and lcd:raster("ball") or lcd:raster("treasure")
  lcd:blit(24, 32, marker)
  lcd:blit(44, 32, marker)
  lcd:blit(64, 32, marker)
  local strips = self._pendingKind == "catch" and visuals.catchSlotStrips or visuals.slotStrips
  local strip = strips[self._slot + 1]
  if type(strip) == "table" then
    lcd:nameFrame(true)
    lcd:blit(0, 48, strip)
  end
end

function PokewalkerActivity:_composeDowsing(lcd)
  local visuals = self._visuals
  lcd:blit(64, 0, lcd:raster("digit." .. self._attempts))
  lcd:blit(32, 0, lcd:raster("attemptsLabel"))
  lcd:blit(72, 0, lcd:raster("attemptsSuffix"))
  lcd:blit(0, 0, visuals.motif)
  local grass = lcd:raster("grass")
  local litGrass = lcd:raster("litGrass")
  if self._phase == "reveal" then
    for patch = 0, 5 do
      if self._empty ~= nil and patch == self._empty then
        lcd:blit(16 * patch, 24, litGrass)
      elseif patch ~= self._selected then
        lcd:blit(16 * patch, 24, grass)
      end
    end
    local shifted = PokewalkerLcd.shift(grass, GRASS_SHIFT[(self._uiFrame % 4) + 1])
    lcd:blit(16 * self._selected, 24, shifted)
    lcd:message(48, MESSAGE_SEARCH, ALL_BORDERS, false, self._uiFrame)
    return
  end
  for patch = 0, 5 do
    if not (self._phase == "found" and patch == self._selected) then
      if self._empty ~= nil and patch == self._empty then
        lcd:blit(16 * patch, 24, litGrass)
      else
        lcd:blit(16 * patch, 24, grass)
      end
    end
  end
  if self._phase == "select" then
    lcd:blit(16 * self._selected + 4, 40, lcd:raster("cursor.up." .. (self._uiFrame % 2)))
    lcd:message(48, MESSAGE_SEARCH, ALL_BORDERS, false, self._uiFrame)
  elseif self._phase == "found" then
    lcd:blit(16 * self._selected + 4, 24, lcd:raster("treasure"))
    if self._pendingKind == "bonus_watts" then
      local watts = assert(self._bonusWatts, "a Watts reveal carries its amount")
      lcd:nameFrame(false)
      lcd:fillRect(1, 40, 94, 8, 0)
      lcd:decimal(10, 32, watts, false)
      lcd:blit(18, 32, lcd:raster("watts"))
      lcd:message(
        48,
        MESSAGE_RECEIVED,
        PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT,
        true,
        self._uiFrame
      )
    else
      if self._pendingKind == "catch" then
        lcd:blit(0, 32, visuals.catchStrip)
      else
        lcd:blit(0, 32, visuals.itemStrip)
      end
      lcd:message(
        48,
        MESSAGE_FOUND,
        PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT,
        true,
        self._uiFrame
      )
    end
  elseif self._phase == "empty" then
    lcd:message(48, MESSAGE_EMPTY, ALL_BORDERS, true, self._uiFrame)
    if self._attempts == 0 then
      lcd:blit(16 * self._hidden + 4, 22, lcd:raster("treasure"))
    end
  elseif self._phase == "hint" then
    local near = math.abs(self._selected - self._hidden) < 2
    lcd:message(48, near and MESSAGE_NEAR or MESSAGE_FAR, ALL_BORDERS, true, self._uiFrame)
  end
end

---@param lcd PokewalkerLcd
function PokewalkerActivity:_composeRadar(lcd)
  local grass = lcd:raster("radarGrass")
  if self._phase == "radar_failure" then
    for patch = 0, 3 do
      lcd:blit(RADAR_PATCH_X[patch + 1], 24 * (patch % 2), grass)
    end
    lcd:message(48, MESSAGE_RADAR_ESCAPE, ALL_BORDERS, true, self._uiFrame)
    return
  end
  lcd:blit(
    RADAR_PATCH_X[self._selected + 1] - 8,
    24 * (self._selected % 2) + 8,
    lcd:raster("cursor.right." .. (self._uiFrame % 2))
  )
  for patch = 0, 3 do
    lcd:blit(RADAR_PATCH_X[patch + 1], 24 * (patch % 2), grass)
  end
  local markerX = RADAR_PATCH_X[self._activePatch + 1] + 16
  local markerY = 24 * (self._activePatch % 2)
  if self._radarReveal ~= 0 then
    lcd:blit(markerX, markerY, lcd:raster("revealMarker"))
    if self._phase == "radar_reveal" then
      lcd:message(48, MESSAGE_RADAR_RESPONSE, ALL_BORDERS, false, self._uiFrame)
    elseif self._phase == "radar_transition" then
      local band = self._radarTransition * 8
      lcd:fillRect(0, 0, 96, band, 3)
      lcd:fillRect(0, 64 - band, 96, band, 3)
    end
    return
  end
  lcd:message(48, MESSAGE_RADAR_SEARCH, ALL_BORDERS, false, self._uiFrame)
  if self._radarDelay == 0 then
    local bubble = RADAR_BUBBLE_BY_ROUND[(self._round or 0) + 1]
    lcd:blit(markerX, markerY, lcd:raster("bubble." .. bubble))
  end
end

---@return { width: integer, height: integer, pixels: string } the opponent sprite for this refresh
function PokewalkerActivity:_opponentRaster()
  local index = self._encounterIndex
  assert(type(index) == "number", "battle renders the chosen encounter")
  local frames = self._visuals.encounterFrames[index]
  assert(type(frames) == "table", "battle encounter frames are prepared")
  local raster = frames[(self._uiFrame % 2) + 1]
  assert(type(raster) == "table", "battle encounter frames are prepared")
  local row = self._encounters[index]
  if type(row) == "table" and row.fixedFacing == false then
    raster = PokewalkerLcd.mirror(raster)
  end
  return raster
end

-- The throw reveal: the ball blits plainly first, then the masked
-- composite writes the ball into a detached copy of the opponent
-- raster (clipped to the sprite by extraction), and that sprite
-- blits over the frame. No alpha shortcut.
---@param lcd PokewalkerLcd
---@param opponentRaster { width: integer, height: integer, pixels: string }
---@param opponentX integer opponent sprite x for this frame
function PokewalkerActivity:_composeThrow(lcd, opponentRaster, opponentX)
  local positions = THROW_BALL_POSITIONS[math.min(self._battleFrame + 1, #THROW_BALL_POSITIONS)]
  local ballX, ballY = positions[1], positions[2]
  local ball = lcd:raster("ball")
  lcd:blit(ballX, ballY, ball)
  local scratch = self._scratchLcd
  scratch:clear()
  scratch:blit(0, 0, opponentRaster)
  local masks = self._catalog.lcd.masks
  assert(type(masks) == "table" and type(masks.ballMask) == "string", "the throw mask is catalog art")
  scratch:masked(ballX - opponentX, ballY, ball, masks.ballMask)
  local composed = scratch:frame()
  local pixels = {}
  for y = 0, 23 do
    local base = y * 96
    for x = 0, 31 do
      pixels[#pixels + 1] = string.char(string.byte(composed, base + x + 1))
    end
  end
  lcd:blit(opponentX, 0, { width = 32, height = 24, pixels = table.concat(pixels) })
end

---@param lcd PokewalkerLcd
---@param fromRefresh boolean whether this compose is the refresh render
function PokewalkerActivity:_composeBattle(lcd, fromRefresh)
  local visuals = self._visuals
  local phase = self._phase
  local frame = self._battleFrame
  local companionFrames = visuals.companionFrames
  assert(type(companionFrames) == "table", "battle companion frames are prepared")
  -- Sprite stations are a pure function of the animation frame
  -- (the poll writes the same tables before its compose); deriving
  -- them here keeps refresh-only renders at the source stations.
  local playerX, opponentX = self._playerX, self._opponentX
  if phase == "battle_player_action" then
    local positions = PLAYER_TURN_POSITIONS[frame + 1]
    playerX, opponentX = positions[1], positions[2]
  elseif phase == "battle_opponent_action" then
    local positions = OPPONENT_TURN_POSITIONS[frame + 1]
    playerX, opponentX = positions[1], positions[2]
  elseif phase == "battle_encounter" then
    opponentX = BATTLE_ENTRANCE_X[frame + 1]
  elseif phase == "battle_opponent_leaving" then
    if frame <= 3 then
      opponentX = BATTLE_ENTRANCE_X[3 - frame + 1]
    else
      opponentX = -32
    end
  end
  lcd:blit(playerX, 8, companionFrames[(self._uiFrame % 2) + 1])
  local hpSegment = lcd:raster("hpSegment")
  for segment = 0, (self._playerHp or 0) - 1 do
    lcd:blit(56 + 8 * segment, 0, hpSegment)
  end
  if self._opponentHpVisible then
    for segment = 0, (self._opponentHp or 0) - 1 do
      lcd:blit(8 + 8 * segment, 24, hpSegment)
    end
  end
  local phaseNumber = BATTLE_PHASE_NUMBERS[phase] or 99
  local opponentRaster = nil
  if phaseNumber <= 10 then
    opponentRaster = self:_opponentRaster()
    if phase ~= "battle_throw" then
      lcd:blit(opponentX, 0, opponentRaster)
    end
  end
  local encounterStrip = nil
  local function enemyStrip()
    if encounterStrip == nil then
      local strips = visuals.encounterStrips
      assert(type(strips) == "table" and type(self._encounterIndex) == "number", "encounter name strips are prepared")
      encounterStrip = strips[self._encounterIndex]
    end
    return encounterStrip
  end
  -- Every name strip rides on the driver's full-width name frame:
  -- the frame writes the far-right column and top boundary before
  -- the bordered 80-pixel strip overlays it.
  local function nameStrip(strip)
    lcd:nameFrame(false)
    lcd:blit(0, 32, strip)
  end
  local sideBorders = PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT
  if phase == "battle_opening" then
    if frame < 3 then
      local band = (3 - frame) * 8
      lcd:fillRect(0, 0, 96, band, 3)
      lcd:fillRect(0, 64 - band, 96, band, 3)
    end
  elseif phase == "battle_encounter" then
    if frame >= self._battleLimit and not self._score:active() then
      nameStrip(enemyStrip())
      lcd:message(48, MESSAGE_BATTLE_ENCOUNTER, sideBorders, true, self._uiFrame)
    end
  elseif phase == "battle_choose" then
    lcd:blit(0, 32, lcd:raster("battleMenu"))
  elseif phase == "battle_player_action" then
    local code = self._responseCode or 0
    if frame == 4 and fromRefresh then
      if code == 0 then
        self._score:play(SCORE_HIT)
      elseif code == 1 then
        self._score:play(SCORE_DODGE)
      else
        self._score:play(SCORE_CRITICAL)
      end
    end
    if frame == 4 then
      if code == 0 then
        lcd:blit(40, 0, lcd:raster("hitEffect"))
      elseif code == 2 then
        lcd:blit(40, 0, lcd:raster("criticalHitEffect"))
      end
    end
    if frame >= 4 then
      if code == 0 then
        nameStrip(visuals.companionStrip)
        lcd:message(48, MESSAGE_BATTLE_ATTACK, sideBorders, false, self._uiFrame)
      elseif code == 1 then
        nameStrip(enemyStrip())
        lcd:message(48, MESSAGE_BATTLE_DODGE, sideBorders, false, self._uiFrame)
      else
        lcd:message(
          32,
          MESSAGE_BATTLE_CRITICAL,
          PokewalkerLcd.BORDER_TOP + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT,
          false,
          self._uiFrame
        )
        lcd:message(48, MESSAGE_BATTLE_HIT, sideBorders, false, self._uiFrame)
      end
    end
  elseif phase == "battle_opponent_action" then
    if frame == 4 and fromRefresh then
      if self._playerAction == "attack" then
        self._score:play(SCORE_HIT)
      elseif self._playerAction == "evade" then
        self._score:play(SCORE_DODGE)
      end
    end
    if frame == 4 and self._playerAction == "attack" then
      lcd:blit(40, 0, lcd:raster("hitEffect"))
    end
    if frame >= 4 then
      if self._playerAction == "attack" then
        nameStrip(enemyStrip())
        lcd:message(48, MESSAGE_BATTLE_ATTACK, sideBorders, false, self._uiFrame)
      elseif self._playerAction == "evade" then
        nameStrip(visuals.companionStrip)
        lcd:message(48, MESSAGE_BATTLE_DODGE, sideBorders, false, self._uiFrame)
      end
    end
  elseif phase == "battle_defeated" then
    nameStrip(enemyStrip())
    lcd:message(48, MESSAGE_BATTLE_DEFEAT, sideBorders, false, self._uiFrame)
  elseif phase == "battle_watts_lost" then
    lcd:nameFrame(false)
    lcd:fillRect(1, 40, 94, 8, 0)
    lcd:decimal(10, 32, self._wattsLost)
    local watts = lcd:raster("watts")
    local pixels = {}
    for index = 1, #watts.pixels do
      local value = string.byte(watts.pixels, index)
      if index <= watts.width then
        value = math.max(value, 3)
      end
      pixels[#pixels + 1] = string.char(value)
    end
    lcd:blit(18, 32, { width = watts.width, height = watts.height, pixels = table.concat(pixels) })
    lcd:message(48, MESSAGE_BATTLE_DROPPED, sideBorders, true, self._uiFrame)
  elseif phase == "battle_staredown" then
    lcd:message(48, MESSAGE_BATTLE_STARE, ALL_BORDERS, false, self._uiFrame)
  elseif phase == "battle_opponent_leaving" then
    if frame > 3 then
      nameStrip(enemyStrip())
      lcd:message(48, MESSAGE_BATTLE_ESCAPE, sideBorders, true, self._uiFrame)
    end
  elseif phase == "battle_throw" then
    assert(opponentRaster ~= nil, "the throw composites the opponent sprite")
    self:_composeThrow(lcd, opponentRaster, opponentX)
    lcd:message(48, MESSAGE_BATTLE_THROW, ALL_BORDERS, false, self._uiFrame)
  elseif phase == "battle_ball_close" or phase == "battle_ball_break" then
    lcd:blit(8, 0, lcd:raster("cloud"))
  elseif phase == "battle_ball_settle" or phase == "battle_capture_pause" or phase == "battle_capture_confirm" then
    lcd:blit(20, 12, lcd:raster("ball"))
    if phase == "battle_capture_confirm" then
      nameStrip(enemyStrip())
      lcd:message(48, MESSAGE_BATTLE_CAPTURED, sideBorders, true, self._uiFrame)
    end
  elseif phase == "battle_capture_check" then
    lcd:blit(CAPTURE_CHECK_BALL_X[(self._uiFrame % 4) + 1], 12, lcd:raster("ball"))
  elseif phase == "battle_capture_stars" then
    lcd:blit(20, 12, lcd:raster("ball"))
    local star = lcd:raster("star")
    lcd:blit(12 - frame, 10 - 2 * frame, star)
    lcd:blit(28 + frame, 12 - 2 * frame, star)
  elseif phase == "battle_capture_failed" then
    lcd:message(48, MESSAGE_BATTLE_ALMOST, ALL_BORDERS, false, self._uiFrame)
  end
end

-- The resumed-catch result: the settled ball, the saved catch's
-- name strip, and the original captured message.
---@param lcd PokewalkerLcd
function PokewalkerActivity:_composeCaught(lcd)
  lcd:blit(20, 12, lcd:raster("ball"))
  lcd:nameFrame(false)
  lcd:blit(0, 32, self._visuals.catchStrip)
  lcd:message(
    48,
    MESSAGE_BATTLE_CAPTURED,
    PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT,
    true,
    self._uiFrame
  )
end

---@param fromRefresh boolean?
---@return string
function PokewalkerActivity:_compose(fromRefresh)
  local lcd = self._lcd
  lcd:clear()
  if self._phase == "caught" then
    self:_composeCaught(lcd)
  elseif self._phase == "overflow" then
    self:_composeOverflow(lcd)
  elseif self._phase:sub(1, 6) == "radar_" then
    self:_composeRadar(lcd)
  elseif self._phase:sub(1, 7) == "battle_" then
    self:_composeBattle(lcd, fromRefresh == true)
  else
    self:_composeDowsing(lcd)
  end
  return lcd:frame()
end

return PokewalkerActivity
