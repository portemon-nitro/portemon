-- One paid Dowsing attempt (and the pending-result resume that shares
-- its overflow picker) as a firmware-style controller: a per-poll
-- discarded draw before dispatch, renderer-counted reveal frames, and
-- score IDs loaded at the source transitions. The controller owns no
-- durable state: every money/reward mutation goes through the
-- session callback, which commits before reporting success, and a
-- refusal freezes the boundary in place until a later poll retries
-- exactly that operation (never a reroll). Logical frames compose in
-- refresh (the renderer), never in paint.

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
local PokewalkerActivity = {}
PokewalkerActivity.__index = PokewalkerActivity

local SCORE_CONFIRM = 0
local SCORE_BACK = 1
local SCORE_MOVE = 2
local SCORE_FAILURE = 4
local SCORE_FOUND = 5

local MESSAGE_SEARCH = 23
local MESSAGE_FOUND = 24
local MESSAGE_EMPTY = 25
local MESSAGE_NEAR = 26
local MESSAGE_FAR = 27

local REVEAL_FRAMES = 4
local MAX_CARRY = 3
local GRASS_SHIFT = { 2, -2, 2, -2 }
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
    type(opts.visuals.motif) == "table"
      and type(opts.visuals.itemStrip) == "table"
      and type(opts.visuals.catchStrip) == "table"
      and type(opts.visuals.slotStrips) == "table"
      and type(opts.visuals.catchSlotStrips) == "table",
    "a walker activity needs the full prepared strip set"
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
      self._phase = #self._catches >= MAX_CARRY and "overflow" or "found"
    end
    if self._phase == "overflow" then
      self._slot = 1
    end
    local courseId = type(pending.courseId) == "number" and pending.courseId or 0
    self._courseId = courseId
  else
    local descriptor = opts.descriptor
    assert(type(descriptor) == "table", "a paid activity needs its descriptor")
    assert(type(descriptor.id) == "number", "a paid activity names its attempt")
    assert(type(descriptor.seed) == "number", "a paid activity names its seed")
    self._id = descriptor.id
    self._rng = descriptor.seed % 4294967296
    self._courseId = type(descriptor.courseId) == "number" and descriptor.courseId or 0
    self._dailySteps = type(descriptor.dailySteps) == "number" and descriptor.dailySteps or 0
    local draw = nextDraw(self._rng)
    self._rng = draw
    self._hidden = hiddenOf(draw)
    self._phase = "select"
  end
  self._frame = self:_compose()
  return self
end

---@return table<string, unknown>
function PokewalkerActivity:status()
  return {
    phase = self._phase,
    selectedPatch = self._selected,
    attemptsLeft = self._attempts,
    emptyPatch = self._empty == nil and false or self._empty,
    slot = self._slot,
    pendingKind = self._pendingKind,
    error = self._error,
    completed = self._completed,
  }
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
    if self._dailySteps >= (row.minimumSteps or 0) then
      local draw = nextDraw(self._rng)
      self._rng = draw
      if math.floor(draw / 8) % 256 % 100 < (row.chance or 0) then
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

-- Retries the one frozen operation (a refused offer or resolution) on
-- this poll, ignoring any new edges: the boundary, not the player,
-- owns a frozen poll.
---@return boolean handled whether a frozen retry consumed the poll
function PokewalkerActivity:_retryFrozen()
  local operation = self._errorOp
  if operation == nil then
    return false
  end
  if operation.kind == "offer_item" then
    if self:_commit(operation) then
      self._pendingKind = "item"
      self._score:play(SCORE_FOUND)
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
      self._score:play(SCORE_CONFIRM)
      self:_complete()
    end
    return true
  end
  return false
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
  -- discarded (the firmware update does exactly this, reveal waits
  -- and frozen retries included).
  self._rng = nextDraw(self._rng)

  if self._errorOp ~= nil then
    self:_retryFrozen()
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
        local index = self:_chooseItemIndex()
        self._offeredIndex = index
        self._phase = "found"
        if self:_commit({ kind = "offer_item", index = index }) then
          self._pendingKind = "item"
          self._score:play(SCORE_FOUND)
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
  elseif self._phase == "found" then
    if left or center or right then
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
  elseif self._phase == "empty" then
    if left or center or right then
      if self._attempts == 0 then
        if self:_commit({ kind = "finish" }) then
          self._score:play(SCORE_CONFIRM)
          self:_complete()
        end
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
        self._frame = self:_compose()
        return self:status()
      end
      self._slot = self._slot - 1
      self._score:play(SCORE_MOVE)
    end
    if right then
      if self._slot == 2 then
        self._score:play(SCORE_BACK)
        self._frame = self:_compose()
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
  if self._phase ~= "done" then
    self._frame = self:_compose()
  end
  return self:status()
end

---@return string the frame composed by this refresh
function PokewalkerActivity:refresh()
  if self._closed or self._phase == "done" then
    return self._frame
  end
  self._frame = self:_compose()
  if self._phase == "reveal" and self._revealLeft > 0 then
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

---@return string
function PokewalkerActivity:_compose()
  local lcd = self._lcd
  lcd:clear()
  if self._phase == "overflow" then
    self:_composeOverflow(lcd)
  else
    self:_composeDowsing(lcd)
  end
  return lcd:frame()
end

return PokewalkerActivity
