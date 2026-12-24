-- Bug-catching contest session: replacement of the live party by its first
-- able mon while the original roster and custody rows stay backed up,
-- source opponent and encounter selection, sport-ball and timer accounting,
-- detached capture candidates resolved only by an explicit choice, source
-- judging, and exactly-once restoration of the backed-up roster with the
-- used lead. The session is transient field state: no save bucket ever
-- describes the reduced party. Retail anchors are BugContest_New,
-- BugContest_InitOpponents, BugContest_InitEncounters, and
-- BugContest_Judge in the bug-contest overlay of the pinned decomp.
-- Pure domain module: no love dependency, no reaction to input.

local Boxes = require("libs.mons.src.Boxes")
local Errors = require("libs.errors.src.Errors")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

local CONTEST_WEEKDAYS = { [2] = true, [4] = true, [6] = true }
local SPORT_BALLS = 20
local TIME_LIMIT_MINUTES = 20
local OPPONENT_COUNT = 5
local OPPONENT_TABLE_COUNT = 10
local OPPONENT_RECORDS = 8
local ENCOUNTER_SET_COUNT = 4
local ENCOUNTER_SLOTS = 10

-- First-place stone prizes in source draw order: the first six rides chain
-- from the sun stone and the last four from the shiny stone.
local FIRST_PLACE_PRIZES = {
  "SUN_STONE",
  "MOON_STONE",
  "FIRE_STONE",
  "THUNDERSTONE",
  "WATER_STONE",
  "LEAF_STONE",
  "SHINY_STONE",
  "DUSK_STONE",
  "DAWN_STONE",
  "OVAL_STONE",
}

local ZERO_ROW = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }

local NEXT_SESSION_ID = 0

---@class BugContest
---@field private _mons table<string, unknown>
---@field private _stream unknown
---@field private _weekday integer
---@field private _nationalDex boolean
---@field private _sets table<integer, table<string, unknown>[]>
---@field private _opponents table<integer, table<string, unknown>[]>
---@field private _state string idle|active|ended|judged|finished|cancelled
---@field private _sessionId string?
---@field private _contestants table<string, unknown>[]
---@field private _originalMons table<string, unknown>[]?
---@field private _originalRows table<string, integer>[]?
---@field private _leadSlot integer?
---@field private _sportBalls integer
---@field private _elapsedMinutes integer
---@field private _held table<string, unknown>?
---@field private _pending table<string, unknown>?
---@field private _consumed table<string, boolean>
---@field private _choiceCounter integer
---@field private _result table<string, unknown>?
---@field private _endReason string?
local BugContest = {}
BugContest.__index = BugContest

---@param code string
---@param message string
---@param context table<string, unknown>?
local function fail(code, message, context)
  Errors.raise(code, message, context or {})
end

---@generic T
---@param value T
---@return T
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

-- The compiled contest records carry exactly the canonical producer
-- fields (species, lvlmin, lvlmax, rate, score for slots; species,
-- score, randmod, national, day for opponents). Aliases and plausible
-- defaults are refused: the producer always emits the full shape.
local SLOT_FIELDS = { species = true, lvlmin = true, lvlmax = true, rate = true, score = true }
local OPPONENT_FIELDS = { species = true, score = true, randmod = true, national = true, day = true }

---@param record table<string, unknown>
---@param allowed table<string, boolean>
---@param what string
local function requireExactFields(record, allowed, what)
  for key in pairs(record) do
    if allowed[key] ~= true then
      fail("BUG_CONTEST_INVALID", what .. " carries an unknown field " .. tostring(key), {})
    end
  end
end

---@param slot unknown
---@param what string
---@return table<string, unknown>
local function normalizeSlot(slot, what)
  if type(slot) ~= "table" then
    fail("BUG_CONTEST_INVALID", what .. " must be a record", {})
  end
  assert(type(slot) == "table", "contest slots read as records")
  requireExactFields(slot, SLOT_FIELDS, what)
  local species = slot.species
  local minLevel = slot.lvlmin
  local maxLevel = slot.lvlmax
  local rate = slot.rate
  local score = slot.score
  if
    type(species) ~= "string"
    or species == ""
    or not isInteger(minLevel)
    or not isInteger(maxLevel)
    or minLevel < 0
    or minLevel > 255
    or maxLevel < 1
    or maxLevel < minLevel
    or maxLevel > 255
    or not isInteger(rate)
    or rate < 0
    or rate > 255
    or not isInteger(score)
    or score < 0
    or score > 255
  then
    fail("BUG_CONTEST_INVALID", what .. " carries invalid encounter facts", {})
  end
  assert(type(species) == "string" and type(minLevel) == "number" and type(maxLevel) == "number")
  assert(type(rate) == "number" and type(score) == "number")
  return {
    species = species,
    lvlmin = minLevel,
    lvlmax = maxLevel,
    rate = rate,
    score = score,
  }
end

---@param record unknown
---@param what string
---@return table<string, unknown>
local function normalizeOpponent(record, what)
  if type(record) ~= "table" then
    fail("BUG_CONTEST_INVALID", what .. " must be a record", {})
  end
  assert(type(record) == "table", "contest opponents read as records")
  requireExactFields(record, OPPONENT_FIELDS, what)
  local species = record.species
  local score = record.score
  local randmod = record.randmod
  local national = record.national
  local day = record.day
  -- The source contestant score is an unsigned word drawn inside
  -- score +/- randmod; a base below the modulus would wrap it, so the
  -- compiled facts must keep score >= randmod >= 1.
  if
    type(species) ~= "string"
    or species == ""
    or not isInteger(score)
    or score < 0
    or score > 65535
    or not isInteger(randmod)
    or randmod < 1
    or randmod > 65535
    or score < randmod
    or (national ~= true and national ~= false)
    or not isInteger(day)
    or day < 0
    or day > 7
  then
    fail("BUG_CONTEST_INVALID", what .. " carries invalid opponent facts", {})
  end
  assert(type(species) == "string" and type(score) == "number" and type(randmod) == "number")
  assert(type(day) == "number")
  return {
    species = species,
    score = score,
    randmod = randmod,
    national = national == true,
    day = day,
  }
end

---@param data unknown
---@return table<integer, table<string, unknown>[]>
local function normalizeSets(data)
  if type(data) ~= "table" then
    fail("BUG_CONTEST_INVALID", "contest encounters require the compiled encounter table", {})
  end
  assert(type(data) == "table", "contest encounters read their compiled table")
  local sets = data.sets
  if type(sets) ~= "table" then
    fail("BUG_CONTEST_INVALID", "contest encounters require their source sets", {})
  end
  assert(type(sets) == "table", "contest sets read as a table")
  local normalized = {}
  for set = 0, ENCOUNTER_SET_COUNT - 1 do
    local source = sets[set]
    if type(source) ~= "table" then
      fail("BUG_CONTEST_INVALID", "contest encounters miss source set " .. set, { set = set })
    end
    assert(type(source) == "table", "contest sets read as slot arrays")
    local slots = {}
    for position = 1, ENCOUNTER_SLOTS do
      slots[position] = normalizeSlot(source[position], "contest encounter set " .. set .. " slot " .. position)
    end
    normalized[set] = slots
  end
  return normalized
end

---@param data unknown
---@return table<integer, table<string, unknown>[]>
local function normalizeOpponents(data)
  if type(data) ~= "table" then
    fail("BUG_CONTEST_INVALID", "contest opponents require the compiled opponent table", {})
  end
  assert(type(data) == "table", "contest opponents read their compiled table")
  local opponents = data.opponents
  if type(opponents) ~= "table" then
    fail("BUG_CONTEST_INVALID", "contest opponents require their source lists", {})
  end
  assert(type(opponents) == "table", "contest opponent lists read as a table")
  local normalized = {}
  for id = 0, OPPONENT_TABLE_COUNT - 1 do
    local source = opponents[id]
    if type(source) ~= "table" then
      fail("BUG_CONTEST_INVALID", "contest opponents miss source list " .. id, { opponent = id })
    end
    assert(type(source) == "table", "contest opponent lists read as record arrays")
    local records = {}
    for position = 1, OPPONENT_RECORDS do
      records[position] = normalizeOpponent(source[position], "contest opponent " .. id .. " record " .. position)
    end
    normalized[id] = records
  end
  return normalized
end

---@param args { mons: table<string, unknown>, encounterData: table<string, unknown>, opponentData: table<string, unknown>?, stream: unknown, weekday: integer, nationalDex: boolean? }
---@return BugContest
function BugContest.new(args)
  assert(type(args) == "table", "a contest session requires its collaborators")
  local mons = args.mons
  assert(type(mons) == "table", "a contest session requires the mon service")
  for _, method in ipairs({
    "partyCount",
    "partyMon",
    "partyAprijuice",
    "partyRevision",
    "boxRevision",
    "boxHasSpace",
    "preparePcChanges",
    "preparePartyBatch",
    "derive",
  }) do
    assert(type(mons[method]) == "function", "a contest session requires the mon service " .. method)
  end
  assert(
    type(args.stream) == "table" and type(args.stream.nextU16) == "function",
    "a contest session requires a labeled draw stream"
  )
  assert(isInteger(args.weekday), "a contest session requires its weekday")
  local weekday = args.weekday --[[@as integer]]
  assert(weekday >= 0 and weekday <= 6, "a contest session weekday stays inside the week")
  local nationalDex = args.nationalDex
  if nationalDex == nil then
    nationalDex = false
  end
  assert(type(nationalDex) == "boolean", "a contest session requires its dex fact")
  local encounterData = args.encounterData
  local opponentData = args.opponentData
  assert(type(opponentData) == "table", "a contest session requires its opponent data")
  return setmetatable({
    _mons = mons,
    _stream = args.stream,
    _weekday = weekday,
    _nationalDex = nationalDex,
    _sets = normalizeSets(encounterData),
    _opponents = normalizeOpponents(opponentData),
    _state = "idle",
    _sessionId = nil,
    _contestants = {},
    _originalMons = nil,
    _originalRows = nil,
    _leadSlot = nil,
    _sportBalls = SPORT_BALLS,
    _elapsedMinutes = 0,
    _held = nil,
    _pending = nil,
    _consumed = {},
    _choiceCounter = 0,
    _result = nil,
    _endReason = nil,
  }, BugContest)
end

---@param label string
---@return integer
function BugContest:_draw(label)
  local stream = self._stream
  local draw = stream.nextU16
  local value = draw(stream, label, { kind = "bug_contest" })
  if not isInteger(value) or value < 0 then
    fail("BUG_CONTEST_INVALID", "contest draws return unsigned integers", { label = label })
  end
  return value --[[@as integer]]
end

---@return integer the source encounter set number for this session's facts
function BugContest:_encounterSet()
  if self._nationalDex then
    return math.floor(self._weekday / 2)
  end
  return 0
end

---@return table<string, unknown>[] detached copies of the session encounter slots
function BugContest:encounterSlots()
  local slots = self._sets[self:_encounterSet()]
  assert(type(slots) == "table", "contest slots resolve their source set")
  return copyValue(slots)
end

---@return table<string, unknown>[] detached copies of the five chosen opponents
function BugContest:contestants()
  return copyValue(self._contestants)
end

---@return boolean true while a begun session still owns the reduced party
function BugContest:isActive()
  return self._state == "active" or self._state == "ended" or self._state == "judged"
end

---@return string? the admitted session identity, nil before begin
function BugContest:sessionId()
  return self._sessionId
end

---@return integer sport balls remaining
function BugContest:sportBalls()
  return self._sportBalls
end

-- The special-capture context a contest battle launch must carry:
-- admission proves a live session with sport balls remaining before
-- the battle starts. A launch without it, or with a stale session
-- or counter, refuses before any irreversible battle effect.
---@return table<string, unknown> admitted contest capture context
function BugContest:admitBattle()
  if self._state ~= "active" then
    fail("BUG_CONTEST_INVALID", "contest battle launches admit only inside a live session", {
      state = self._state,
    })
  end
  if self._pending ~= nil then
    fail("BUG_CONTEST_INVALID", "contest battle launches wait for the candidate choice", {})
  end
  if self._sportBalls < 1 then
    fail("BUG_CONTEST_INVALID", "contest battle launches need a remaining sport ball", {
      sportBalls = self._sportBalls,
    })
  end
  return { mode = "contest", sessionId = self._sessionId, ballsRemainingBefore = self._sportBalls }
end

-- True only while the hunt itself is live: an active session with
-- sport balls remaining and no candidate choice awaiting its keeper.
---@return boolean
function BugContest:canHunt()
  return self._state == "active" and self._pending == nil and self._sportBalls > 0
end

-- The detached held catch, or nil when the session holds none (before
-- the first catch and after finishing or cancelling). Callers may
-- mutate the returned record freely; the session record never moves.
---@return table<string, unknown>?
function BugContest:heldMon()
  if self._held == nil then
    return nil
  end
  return copyValue(self._held)
end

-- The detached pending candidate choice awaiting its keeper, or nil
-- when no choice pends. Reading it consumes nothing.
---@return table<string, unknown>?
function BugContest:pendingChoice()
  local pending = self._pending
  if pending == nil then
    return nil
  end
  assert(type(pending) == "table")
  return {
    sessionId = self._sessionId,
    choiceId = pending.choiceId,
    previous = copyValue(pending.previous),
    new = copyValue(pending.new),
    sportBalls = self._sportBalls,
  }
end

-- The party size the session backed up at registration, readable for
-- as long as custody is owned.
---@return integer
function BugContest:originalPartyCount()
  local originals = self._originalMons
  if originals == nil then
    fail("BUG_CONTEST_INVALID", "no contest party is backed up", { state = self._state })
  end
  assert(type(originals) == "table")
  return #originals
end

---@return integer minutes showing, never below one
function BugContest:timeLeft()
  local left = TIME_LIMIT_MINUTES - self._elapsedMinutes
  if left < 1 then
    return 1
  end
  return left
end

---@param record table<string, unknown>
---@return boolean eligible under this session's dex and weekday facts
local function opponentEligible(self, record)
  if record.national == true and self._nationalDex ~= true then
    return false
  end
  if record.day < 7 and record.day ~= self._weekday then
    return false
  end
  return true
end

-- Registers the session: validates every fact before drawing, draws the
-- five opponents in source order, then publishes the reduced party holding
-- only the first able mon with its own custody row. A refusal publishes
-- nothing and draws nothing.
---@param expectedPartyRevision integer
---@param expectedBoxRevision integer
---@return table<string, unknown>
function BugContest:begin(expectedPartyRevision, expectedBoxRevision)
  if self._state ~= "idle" then
    fail("BUG_CONTEST_INVALID", "a contest session begins exactly once", { state = self._state })
  end
  if CONTEST_WEEKDAYS[self._weekday] ~= true then
    fail("BUG_CONTEST_INVALID", "contest registration requires a contest weekday", { weekday = self._weekday })
  end
  local mons = self._mons
  if expectedPartyRevision ~= mons:partyRevision() or expectedBoxRevision ~= mons:boxRevision() then
    fail("BUG_CONTEST_STALE", "contest registration lost its roster revision", {})
  end
  local count = mons:partyCount()
  if count < 1 then
    fail("BUG_CONTEST_INVALID", "contest registration requires a party", {})
  end
  local originalMons = {}
  local originalRows = {}
  for slot0 = 0, count - 1 do
    originalMons[#originalMons + 1] = copyValue(mons:partyMon(slot0))
    originalRows[#originalRows + 1] = copyValue(mons:partyAprijuice(slot0))
  end
  local leadSlot = nil
  for slot0 = 1, count do
    local mon = originalMons[slot0]
    local condition = mon.condition
    if mon.isEgg ~= true and type(condition) == "table" and condition.currentHp > 0 then
      leadSlot = slot0 - 1
      break
    end
  end
  if leadSlot == nil then
    fail("BUG_CONTEST_INVALID", "contest registration requires an able lead", {})
  end
  -- A full party needs storage for the kept catch at finish; the
  -- native reception script gates registration on PC space, and the
  -- session refuses here before any draw instead of stranding a
  -- judged contest at finish.
  if count >= 6 and mons:boxHasSpace() ~= true then
    fail("BUG_CONTEST_INVALID", "contest registration requires storage for a kept catch", {})
  end
  assert(type(leadSlot) == "number")
  local contestants = {}
  local seen = {}
  for _ = 1, OPPONENT_COUNT do
    local id = nil
    repeat
      id = self:_draw("bug_contest:opponent") % OPPONENT_TABLE_COUNT
    until seen[id] ~= true
    seen[id] = true
    assert(type(id) == "number")
    local eligible = {}
    for _, record in ipairs(self._opponents[id]) do
      if opponentEligible(self, record) then
        eligible[#eligible + 1] = record
      end
    end
    if #eligible == 0 then
      fail("BUG_CONTEST_INVALID", "contest opponent " .. id .. " has no eligible record", { opponent = id })
    end
    local record = eligible[self:_draw("bug_contest:opponent_pick") % #eligible + 1]
    assert(type(record) == "table")
    local randmod = record.randmod --[[@as integer]]
    if randmod < 1 then
      fail("BUG_CONTEST_INVALID", "contest opponent records require a score draw modulus", { opponent = id })
    end
    local offset = self:_draw("bug_contest:opponent_score") % (2 * randmod) - randmod
    contestants[#contestants + 1] = {
      id = id,
      species = record.species,
      score = record.score + offset,
    }
  end
  local preparation, reason = mons:preparePcChanges({
    partyRevision = expectedPartyRevision,
    boxRevision = expectedBoxRevision,
  }, {
    party = { copyValue(originalMons[leadSlot + 1]) },
    partyAprijuice = { copyValue(originalRows[leadSlot + 1]) },
    boxUpdates = {},
  })
  if preparation == nil then
    fail("BUG_CONTEST_STALE", "contest registration lost its roster revision: " .. tostring(reason), {})
  end
  assert(preparation ~= nil)
  preparation.publish()
  NEXT_SESSION_ID = NEXT_SESSION_ID + 1
  self._sessionId = "bug-contest#" .. NEXT_SESSION_ID
  self._contestants = contestants
  self._originalMons = originalMons
  self._originalRows = originalRows
  self._leadSlot = leadSlot --[[@as integer]]
  self._sportBalls = SPORT_BALLS
  self._elapsedMinutes = 0
  self._held = nil
  self._pending = nil
  self._consumed = {}
  self._choiceCounter = 0
  self._result = nil
  self._endReason = nil
  self._state = "active"
  return {
    sessionId = self._sessionId,
    sportBalls = self._sportBalls,
    timeLeft = self:timeLeft(),
  }
end

-- Advances the contest clock by whole minutes. Reaching the source limit
-- ends the session for judging; the showing never drops below one minute.
---@param minutes integer
---@return table<string, unknown>
function BugContest:advanceMinutes(minutes)
  if not isInteger(minutes) or minutes < 0 then
    fail("BUG_CONTEST_INVALID", "contest time advances by whole minutes", {})
  end
  if self._state ~= "active" and self._state ~= "ended" then
    fail("BUG_CONTEST_INVALID", "contest time advances only inside a live session", { state = self._state })
  end
  self._elapsedMinutes = self._elapsedMinutes + minutes
  if self._state == "ended" then
    -- Already terminal for another reason: the preserved reason
    -- stands and the answer stays ended, never continue.
    return {
      kind = "ended",
      reason = self._endReason or "time",
      sportBalls = self._sportBalls,
      timeLeft = self:timeLeft(),
    }
  end
  if self._elapsedMinutes >= TIME_LIMIT_MINUTES then
    if self._state == "active" then
      self._state = "ended"
      self._endReason = "time"
    end
    -- A session that already ended keeps its earlier terminal reason;
    -- a late clock observation never overwrites it.
    return {
      kind = "ended",
      reason = self._endReason or "time",
      sportBalls = self._sportBalls,
      timeLeft = self:timeLeft(),
    }
  end
  return { kind = "continue", sportBalls = self._sportBalls, timeLeft = self:timeLeft() }
end

-- Consumes one committed contest receipt exactly once. The committer
-- already published the used-lead party update and derived the ball
-- counter from the battle's real capture attempts; this owner settles
-- only the session facts riding that receipt (balls, held candidate,
-- terminal routing) and never restages the lead. Losses and ball
-- exhaustion end the session for judging instead of any ordinary
-- field recovery.
---@param receipt table<string, unknown>
---@return table<string, unknown>
function BugContest:applyBattleReceipt(receipt)
  if self._state ~= "active" then
    fail("BUG_CONTEST_INVALID", "battle receipts land only inside a live contest", { state = self._state })
  end
  if type(receipt) ~= "table" then
    fail("BUG_CONTEST_INVALID", "battle receipts arrive as records", {})
  end
  assert(type(receipt) == "table", "battle receipts read as records")
  if receipt.sessionId == nil or tostring(receipt.sessionId) ~= tostring(self._sessionId) then
    fail("BUG_CONTEST_STALE", "battle receipts name another contest session", {})
  end
  if receipt.outcomeId == nil or tostring(receipt.outcomeId) == "" then
    fail("BUG_CONTEST_INVALID", "battle receipts carry their launch identity", {})
  end
  local launchKey = tostring(receipt.outcomeId)
  if self._consumed[launchKey] == true then
    fail("BUG_CONTEST_STALE", "battle receipt " .. launchKey .. " was already consumed", {})
  end
  if self._pending ~= nil then
    fail("BUG_CONTEST_INVALID", "the held candidate choice resolves before another battle receipt", {})
  end
  if receipt.mode ~= "contest" then
    fail("BUG_CONTEST_INVALID", "battle receipts carry the contest capture mode", { mode = receipt.mode })
  end
  if type(receipt.candidates) ~= "table" then
    fail("BUG_CONTEST_INVALID", "battle receipts carry their held candidates", {})
  end
  assert(type(receipt.candidates) == "table", "battle receipts read their candidates")
  if #receipt.candidates > 1 then
    fail("BUG_CONTEST_INVALID", "battle receipts carry at most one held candidate", {})
  end
  local caught = nil
  local candidate = receipt.candidates[1]
  if candidate ~= nil then
    if type(candidate) ~= "table" or type(candidate.mon) ~= "table" then
      fail("BUG_CONTEST_INVALID", "a caught contest candidate carries its mon", {})
    end
    assert(type(candidate) == "table")
    caught = copyValue(candidate.mon)
  end
  local remaining = receipt.ballsRemaining
  if not isInteger(remaining) or remaining < 0 or remaining > self._sportBalls then
    fail("BUG_CONTEST_INVALID", "battle receipts carry the admitted sport-ball counter", {})
  end
  local newBalls = remaining --[[@as integer]]
  -- Battle receipts answer in the executor's result vocabulary; an
  -- unknown word (or none) refuses before the launch is consumed or
  -- any ball is spent, exactly like the other receipt guards.
  local receiptResult = receipt.result
  if
    receiptResult ~= "win"
    and receiptResult ~= "capture"
    and receiptResult ~= "flee"
    and receiptResult ~= "fled"
    and receiptResult ~= "loss"
    and receiptResult ~= "draw"
  then
    fail("BUG_CONTEST_INVALID", "battle receipts carry a known battle result", { result = receiptResult })
  end
  self._consumed[launchKey] = true
  self._sportBalls = newBalls
  if caught ~= nil then
    self._choiceCounter = self._choiceCounter + 1
    local choiceId = tostring(self._sessionId) .. ":choice:" .. self._choiceCounter
    local previous = copyValue(self._held)
    self._pending = { choiceId = choiceId, previous = copyValue(self._held), new = copyValue(caught) }
    if self._sportBalls == 0 then
      self._state = "ended"
      self._endReason = "final_ball_caught"
    end
    return {
      kind = "candidate_choice",
      sessionId = self._sessionId,
      choiceId = choiceId,
      previous = previous,
      new = copyValue(caught),
      sportBalls = self._sportBalls,
    }
  end
  local result = receipt.result
  if result == "loss" or result == "draw" then
    self._state = "ended"
    self._endReason = "loss"
    return { kind = "ended", reason = "loss", sportBalls = self._sportBalls }
  end
  if self._sportBalls == 0 then
    self._state = "ended"
    self._endReason = "balls"
    return { kind = "ended", reason = "balls", sportBalls = self._sportBalls }
  end
  return { kind = "continue", sportBalls = self._sportBalls }
end

-- Resolves the pending candidate choice with the caller's explicit keeper.
-- A refused choice keeps the pending choice intact.
---@param choiceId string
---@param choice string keep_previous|keep_new
---@return table<string, unknown>
function BugContest:resolveCandidate(choiceId, choice)
  local pending = self._pending
  if pending == nil then
    fail("BUG_CONTEST_INVALID", "no candidate choice is pending", {})
  end
  assert(type(pending) == "table")
  if tostring(choiceId) ~= tostring(pending.choiceId) then
    fail("BUG_CONTEST_STALE", "candidate choices name the pending choice", {})
  end
  if choice == "keep_new" then
    self._held = copyValue(pending.new)
  elseif choice == "keep_previous" then
    if pending.previous == nil then
      fail("BUG_CONTEST_INVALID", "keeping a previous candidate requires a held candidate", {})
    end
    self._held = copyValue(pending.previous)
  else
    fail("BUG_CONTEST_INVALID", "candidate choices keep the previous or the new catch", { choice = choice })
  end
  self._pending = nil
  if self._state == "ended" then
    return {
      kind = "ended",
      choice = choice,
      reason = self._endReason or "final_ball_caught",
      sportBalls = self._sportBalls,
    }
  end
  return { kind = "continue", choice = choice, sportBalls = self._sportBalls }
end

---@return integer the held candidate's source judging score
function BugContest:_playerScore()
  local held = self._held
  if held == nil then
    return 0
  end
  assert(type(held) == "table")
  local slot = nil
  for _, entry in ipairs(self._sets[self:_encounterSet()]) do
    if entry.species == held.species then
      slot = entry
      break
    end
  end
  if slot == nil then
    -- The native judge asserts on a species outside the contest set;
    -- a held catch there is corruption, never a zero score.
    fail("BUG_CONTEST_INVALID", "the held catch is outside the contest encounter set", { species = held.species })
  end
  assert(type(slot) == "table")
  local derived = self._mons:derive(held)
  local ivs = assert(held.ivs, "contest candidates carry individual values")
  local ivTotal = ivs.hp + ivs.attack + ivs.defense + ivs.speed + ivs.specialAttack + ivs.specialDefense
  local condition = assert(held.condition, "contest candidates carry health")
  local lvlmax = slot.lvlmax --[[@as integer]]
  local maxHp = derived.maxHp
  return slot.score
    + math.floor(derived.level * 100 / lvlmax)
    + math.floor(ivTotal * 100 / 186)
    + math.floor(condition.currentHp * 100 / maxHp)
end

-- Judges the held candidate once with the source score terms, the
-- later-equal-wins selection scan, and the placement prize. The prize item
-- itself is granted by the field script, never here.
---@return table<string, unknown>
function BugContest:judge()
  if self._state ~= "active" and self._state ~= "ended" then
    fail("BUG_CONTEST_INVALID", "a contest judges only inside a live session", { state = self._state })
  end
  if self._result ~= nil then
    fail("BUG_CONTEST_INVALID", "a contest is judged exactly once", {})
  end
  if self._pending ~= nil then
    fail("BUG_CONTEST_INVALID", "the candidate choice resolves before judging", {})
  end
  local playerScore = self:_playerScore()
  local scores = {}
  for index, contestant in ipairs(self._contestants) do
    scores[index] = contestant.score
  end
  scores[OPPONENT_COUNT + 1] = playerScore
  local ranking = {}
  for index = 1, OPPONENT_COUNT + 1 do
    ranking[index] = index
  end
  for i = 1, OPPONENT_COUNT do
    local current = i
    local best = scores[ranking[i]]
    for j = i + 1, OPPONENT_COUNT + 1 do
      local candidate = scores[ranking[j]]
      if candidate >= best then
        current = j
        best = candidate
      end
    end
    ranking[i], ranking[current] = ranking[current], ranking[i]
  end
  local placement = 3
  for position = 1, OPPONENT_COUNT + 1 do
    if ranking[position] == OPPONENT_COUNT + 1 then
      if position <= 3 then
        placement = position - 1
      end
      break
    end
  end
  local prize = nil
  if placement == 0 then
    local drawValue = 0
    if self._nationalDex then
      drawValue = self:_draw("bug_contest:prize") % 10
    end
    prize = FIRST_PLACE_PRIZES[drawValue + 1]
  elseif placement == 1 then
    prize = "EVERSTONE"
  elseif placement == 2 then
    prize = "SITRUS_BERRY"
  else
    prize = "SHED_SHELL"
  end
  local sourceRanking = {}
  for index, entry in ipairs(ranking) do
    sourceRanking[index] = entry - 1
  end
  local speciesKey = self._held ~= nil and self._held.species or nil
  local result = {
    placement = placement,
    prizeKey = prize,
    prize = prize,
    speciesKey = speciesKey,
    species = speciesKey,
    score = playerScore,
    ranking = sourceRanking,
  }
  self._result = copyValue(result)
  self._state = "judged"
  return result
end

-- The judged placement record at a zero-based podium rank: the source
-- opponent identity and species for an opponent, or the player with
-- no opponent identity and the held species (nil without a catch).
-- Published only after judging; every read is a fresh detached record.
---@param rank integer zero-based placement rank 0..2
---@return table<string, unknown>
function BugContest:winner(rank)
  local result = self._result
  if result == nil then
    fail("BUG_CONTEST_INVALID", "contest winners publish only after judging", { state = self._state })
  end
  assert(type(result) == "table")
  if not isInteger(rank) or rank < 0 or rank > 2 then
    fail("BUG_CONTEST_INVALID", "contest winner ranks run from zero to two", { rank = rank })
  end
  local ranking = result.ranking --[[@as integer[] ]]
  local sourceIndex = ranking[rank + 1] --[[@as integer]]
  if sourceIndex == OPPONENT_COUNT then
    return {
      isPlayer = true,
      species = result.species,
      score = result.score,
    }
  end
  local contestant = self._contestants[sourceIndex + 1]
  assert(type(contestant) == "table", "judged winners name their contestant")
  return {
    isPlayer = false,
    id = contestant.id,
    species = contestant.species,
    score = contestant.score,
  }
end

-- Renames the judged held catch under the native ten-glyph nickname
-- rule: an empty name restores the unnamed record. Only the judged
-- session owning the exact personality may rename, and a refusal
-- changes nothing.
---@param sessionId string
---@param personality integer
---@param nickname string
---@return table<string, unknown> detached held record after renaming
function BugContest:renameHeld(sessionId, personality, nickname)
  local held = self._held
  if self._state ~= "judged" or held == nil then
    fail("BUG_CONTEST_INVALID", "only a judged held catch renames", { state = self._state })
  end
  assert(type(held) == "table")
  if tostring(sessionId) ~= tostring(self._sessionId) then
    fail("BUG_CONTEST_STALE", "held renames name another contest session", {})
  end
  if personality ~= held.personality then
    fail("BUG_CONTEST_STALE", "held renames name another personality", {})
  end
  if type(nickname) ~= "string" then
    fail("BUG_CONTEST_INVALID", "held nicknames arrive as text", {})
  end
  local glyphs = 0
  for _ in Utf8Glyphs.iter(nickname) do
    glyphs = glyphs + 1
  end
  if glyphs > 10 then
    fail("BUG_CONTEST_INVALID", "held nicknames run to ten glyphs", { glyphs = glyphs })
  end
  held.nickname = glyphs > 0 and nickname or nil
  return copyValue(held)
end

---@return table<string, unknown>[] restored mons with the used lead at its original slot
---@return table<string, integer>[] parallel restored custody rows
function BugContest:_restoredRoster()
  local originalMons = assert(self._originalMons, "contest restoration requires the backed-up roster")
  local originalRows = assert(self._originalRows, "contest restoration requires the backed-up rows")
  local leadSlot = assert(self._leadSlot, "contest restoration requires the original lead slot")
  local roster = copyValue(originalMons)
  local rows = copyValue(originalRows)
  if self._mons:partyCount() > 0 then
    roster[leadSlot + 1] = copyValue(self._mons:partyMon(0))
    rows[leadSlot + 1] = copyValue(self._mons:partyAprijuice(0))
  end
  return roster, rows
end

---@param expectedPartyRevision integer
---@param expectedBoxRevision integer
---@return table<string, unknown>
function BugContest:finish(expectedPartyRevision, expectedBoxRevision)
  if self._state == "finished" or self._state == "cancelled" or self._state == "idle" then
    fail("BUG_CONTEST_INVALID", "a contest finishes exactly once", { state = self._state })
  end
  if expectedPartyRevision ~= self._mons:partyRevision() or expectedBoxRevision ~= self._mons:boxRevision() then
    fail("BUG_CONTEST_STALE", "contest finishing lost its roster revision", {})
  end
  if self._result == nil then
    fail("BUG_CONTEST_INVALID", "a contest is judged before it finishes", {})
  end
  if self._pending ~= nil then
    fail("BUG_CONTEST_INVALID", "the candidate choice resolves before finishing", {})
  end
  local roster, rows = self:_restoredRoster()
  local boxUpdates, placedInBox = self:_placeHeldCatch(roster, rows)
  local preparation, reason = self._mons:preparePcChanges({
    partyRevision = expectedPartyRevision,
    boxRevision = expectedBoxRevision,
  }, { party = roster, partyAprijuice = rows, boxUpdates = boxUpdates })
  if preparation == nil then
    fail("BUG_CONTEST_STALE", "contest finishing lost its roster revision: " .. tostring(reason), {})
  end
  assert(preparation ~= nil)
  preparation.publish()
  local result = self._result
  assert(type(result) == "table")
  self._state = "finished"
  self._originalMons = nil
  self._originalRows = nil
  self._held = nil
  return {
    kind = "finished",
    committed = true,
    placement = result.placement,
    prizeKey = result.prizeKey,
    placedInBox = placedInBox,
  }
end

-- Places the held catch into the restored roster copies: appended to
-- a party with room, else into the first empty box slot scanning from
-- the active box with wrap. Fails while custody is retained when no
-- storage exists. Returns the box updates and the placed-in-box flag.
---@param roster table<string, unknown>[]
---@param rows table<string, integer>[]
---@return table<string, unknown>[] boxUpdates, boolean placedInBox
function BugContest:_placeHeldCatch(roster, rows)
  if self._held == nil then
    return {}, false
  end
  if #roster < 6 then
    roster[#roster + 1] = copyValue(self._held)
    rows[#rows + 1] = copyValue(ZERO_ROW)
    return {}, false
  end
  local boxCount = self._mons:boxCount()
  local activeBox = self._mons:activeBox()
  local freeBox, freeSlot = nil, nil
  for offset = 0, boxCount - 1 do
    local box = (activeBox + offset) % boxCount
    for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
      if self._mons:boxMon(box, slot) == nil then
        freeBox, freeSlot = box, slot
        break
      end
    end
    if freeBox ~= nil then
      break
    end
  end
  if freeBox == nil then
    fail("BUG_CONTEST_INVALID", "finishing requires storage for the kept catch", {})
  end
  assert(type(freeBox) == "number" and type(freeSlot) == "number")
  return { { box = freeBox, slot = freeSlot, mon = copyValue(self._held) } }, true
end

-- Cancels the session with the backed-up roster and the used lead
-- state, granting the held catch exactly like the native contest
-- deletion (BugContest_Delete restores the party and retrieves the
-- caught mon) but running no judging. A pending candidate is not yet
-- kept, so only the previously held catch is granted.
---@return table<string, unknown>
function BugContest:cancel()
  if self._state == "idle" or self._state == "finished" or self._state == "cancelled" then
    fail("BUG_CONTEST_INVALID", "only a live contest cancels", { state = self._state })
  end
  local roster, rows = self:_restoredRoster()
  local boxUpdates, placedInBox = self:_placeHeldCatch(roster, rows)
  local preparation, reason = self._mons:preparePcChanges({
    partyRevision = self._mons:partyRevision(),
    boxRevision = self._mons:boxRevision(),
  }, { party = roster, partyAprijuice = rows, boxUpdates = boxUpdates })
  if preparation == nil then
    fail("BUG_CONTEST_STALE", "contest cancellation lost its roster revision: " .. tostring(reason), {})
  end
  assert(preparation ~= nil)
  preparation.publish()
  self._state = "cancelled"
  self._originalMons = nil
  self._originalRows = nil
  self._held = nil
  self._pending = nil
  return { kind = "cancelled", committed = true, placedInBox = placedInBox }
end

return BugContest
