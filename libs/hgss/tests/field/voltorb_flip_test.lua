-- Voltorb Flip session rules: board generation from the source draw order,
-- memo and reveal play, round history and difficulty, and exactly-once coin
-- settlement against the live player profile. Boards are fixed vectors
-- derived from the retail algorithm and its board tables; the draw streams
-- are scripted collaborators, and one vector drives the real source MT
-- stream. Faces below use 0 for a Voltorb and 1, 2 or 3 for multipliers.

local Assert = require("tests.support.Assert")
local PlayerData = require("libs.hgss.src.save.PlayerData")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")

-- Loaded lazily so a missing session model reports as the missing behavior
-- under test rather than as a suite load failure.
local loadOk, VoltorbFlip = pcall(require, "libs.hgss.src.field.VoltorbFlip")
if not loadOk then
  VoltorbFlip = nil
end

local T = {}

local PLACEMENT = { 14, 15, 12, 3, 22, 16, 7, 21, 10, 2, 18, 4, 19, 17, 1, 20, 5, 24, 8, 6, 11, 9, 0, 23, 13 }

local BOARDS = {
  [0] = { 1, 1, 3, 0, 1, 1, 1, 2, 1, 1, 2, 1, 0, 1, 0, 0, 0, 1, 1, 1, 1, 2, 0, 1, 1 },
  [1] = { 1, 1, 1, 0, 1, 1, 1, 3, 1, 1, 3, 1, 0, 1, 0, 0, 0, 1, 1, 1, 1, 3, 0, 1, 1 },
  [9] = { 1, 1, 2, 0, 1, 1, 1, 2, 1, 1, 2, 1, 0, 1, 0, 0, 0, 1, 3, 1, 1, 2, 0, 1, 1 },
  [10] = { 1, 1, 3, 0, 1, 1, 1, 0, 1, 1, 3, 1, 0, 1, 0, 0, 0, 1, 3, 1, 1, 2, 0, 1, 1 },
  [20] = { 1, 1, 2, 0, 3, 1, 1, 0, 1, 1, 2, 1, 0, 1, 0, 0, 0, 1, 3, 3, 1, 0, 0, 1, 1 },
  [30] = { 1, 1, 2, 0, 3, 1, 1, 0, 1, 1, 2, 1, 0, 1, 0, 0, 0, 3, 2, 3, 1, 0, 0, 1, 1 },
  [40] = { 1, 2, 0, 0, 2, 2, 1, 0, 1, 1, 0, 1, 0, 1, 0, 0, 0, 2, 2, 2, 2, 0, 0, 1, 3 },
  [42] = { 1, 3, 0, 0, 3, 1, 1, 0, 1, 1, 0, 1, 0, 1, 0, 0, 0, 3, 2, 3, 3, 0, 0, 1, 1 },
  [50] = { 1, 3, 0, 0, 2, 3, 1, 0, 1, 1, 0, 1, 0, 1, 0, 0, 0, 3, 2, 2, 3, 0, 0, 1, 1 },
  [60] = { 1, 2, 0, 0, 2, 2, 1, 0, 3, 1, 0, 1, 0, 1, 0, 0, 0, 2, 2, 2, 2, 0, 0, 1, 3 },
  [70] = { 1, 3, 0, 0, 3, 3, 1, 0, 1, 1, 0, 1, 0, 1, 0, 0, 0, 3, 3, 3, 3, 0, 0, 1, 1 },
}

-- {voltorbs, twos, threes} per board id, transcribed from sBoardConfigs.
local CONFIGS = {
  { 6, 3, 1 },
  { 6, 0, 3 },
  { 6, 5, 0 },
  { 6, 2, 2 },
  { 6, 4, 1 },
  { 6, 3, 1 },
  { 6, 0, 3 },
  { 6, 5, 0 },
  { 6, 2, 2 },
  { 6, 4, 1 },
  { 7, 1, 3 },
  { 7, 6, 0 },
  { 7, 3, 2 },
  { 7, 0, 4 },
  { 7, 5, 1 },
  { 7, 1, 3 },
  { 7, 6, 0 },
  { 7, 3, 2 },
  { 7, 0, 4 },
  { 7, 5, 1 },
  { 8, 2, 3 },
  { 8, 7, 0 },
  { 8, 4, 2 },
  { 8, 1, 4 },
  { 8, 6, 1 },
  { 8, 2, 3 },
  { 8, 7, 0 },
  { 8, 4, 2 },
  { 8, 1, 4 },
  { 8, 6, 1 },
  { 8, 3, 3 },
  { 8, 0, 5 },
  { 10, 8, 0 },
  { 10, 5, 2 },
  { 10, 2, 4 },
  { 8, 3, 3 },
  { 8, 0, 5 },
  { 10, 8, 0 },
  { 10, 5, 2 },
  { 10, 2, 4 },
  { 10, 7, 1 },
  { 10, 4, 3 },
  { 10, 1, 5 },
  { 10, 9, 0 },
  { 10, 6, 2 },
  { 10, 7, 1 },
  { 10, 4, 3 },
  { 10, 1, 5 },
  { 10, 9, 0 },
  { 10, 6, 2 },
  { 10, 3, 4 },
  { 10, 0, 6 },
  { 10, 8, 1 },
  { 10, 5, 3 },
  { 10, 2, 5 },
  { 10, 3, 4 },
  { 10, 0, 6 },
  { 10, 8, 1 },
  { 10, 5, 3 },
  { 10, 2, 5 },
  { 10, 7, 2 },
  { 10, 4, 4 },
  { 13, 1, 6 },
  { 13, 9, 1 },
  { 10, 6, 3 },
  { 10, 7, 2 },
  { 10, 4, 4 },
  { 13, 1, 6 },
  { 13, 9, 1 },
  { 10, 6, 3 },
  { 10, 0, 7 },
  { 10, 8, 2 },
  { 10, 5, 4 },
  { 10, 2, 6 },
  { 10, 7, 3 },
  { 10, 0, 7 },
  { 10, 8, 2 },
  { 10, 5, 4 },
  { 10, 2, 6 },
  { 10, 7, 3 },
}

-- {maxFreePerRowCol, maxFreeTotal} per board id, transcribed from
-- sBoardConfigs alongside CONFIGS above.
local BOUNDS = {
  { 3, 3 }, { 2, 2 }, { 3, 4 }, { 3, 3 }, { 3, 4 }, { 3, 3 }, { 2, 2 }, { 3, 4 }, { 3, 3 }, { 3, 4 },
  { 2, 3 }, { 3, 4 }, { 2, 3 }, { 2, 3 }, { 3, 4 }, { 2, 2 }, { 3, 3 }, { 2, 2 }, { 2, 2 }, { 3, 3 },
  { 2, 3 }, { 3, 4 }, { 3, 4 }, { 2, 3 }, { 4, 3 }, { 2, 2 }, { 3, 3 }, { 3, 3 }, { 2, 2 }, { 3, 3 },
  { 4, 3 }, { 2, 3 }, { 4, 5 }, { 3, 4 }, { 3, 4 }, { 3, 3 }, { 2, 2 }, { 4, 4 }, { 3, 3 }, { 3, 3 },
  { 4, 5 }, { 3, 4 }, { 3, 4 }, { 4, 5 }, { 4, 5 }, { 4, 4 }, { 3, 3 }, { 3, 3 }, { 4, 4 }, { 4, 4 },
  { 3, 4 }, { 3, 4 }, { 4, 5 }, { 4, 5 }, { 3, 4 }, { 3, 3 }, { 3, 3 }, { 4, 4 }, { 4, 4 }, { 3, 3 },
  { 4, 5 }, { 4, 5 }, { 3, 4 }, { 5, 6 }, { 4, 5 }, { 4, 4 }, { 4, 4 }, { 3, 3 }, { 5, 5 }, { 4, 4 },
  { 3, 4 }, { 5, 6 }, { 4, 5 }, { 4, 5 }, { 5, 6 }, { 3, 3 }, { 5, 5 }, { 4, 4 }, { 4, 4 }, { 5, 5 },
}

local MT_BOARD = { 1, 1, 1, 1, 1, 1, 1, 1, 2, 0, 1, 2, 1, 1, 2, 0, 1, 1, 1, 0, 3, 0, 1, 0, 0 }

local function newSession(draw)
  Assert.isTrue(VoltorbFlip ~= nil, "a Voltorb Flip session model exists to construct with an injected source draw")
  return VoltorbFlip.new(draw)
end

local function checkLabel(label)
  Assert.isTrue(type(label) == "string" and label ~= "", "every source draw carries a non-empty label")
end

-- A draw stream that returns a fixed queue of full-width values.
local function queueStream(values)
  local stream = { count = 0, index = 1, values = values }
  function stream.draw(label)
    checkLabel(label)
    stream.count = stream.count + 1
    local value = stream.values[stream.index]
    Assert.isTrue(value ~= nil, "the scripted draw stream is not exhausted")
    stream.index = stream.index + 1
    return value
  end
  return stream
end

-- A draw stream whose first draw of each round is the queued board-selection
-- value and whose placement draws follow one fixed placement order, so any
-- board in the fixture set is generated without a retry.
local function placementStream()
  local stream = { count = 0, selection = nil, place = 1, overdrawn = false }
  function stream.beginRound(selection)
    stream.selection = selection
    stream.place = 1
    stream.overdrawn = false
  end
  function stream.draw(label)
    checkLabel(label)
    stream.count = stream.count + 1
    if stream.selection ~= nil then
      local selection = stream.selection
      stream.selection = nil
      return selection
    end
    local value = PLACEMENT[stream.place]
    if value == nil then
      stream.overdrawn = true
      value = PLACEMENT[((stream.place - 1) % #PLACEMENT) + 1]
    end
    stream.place = stream.place + 1
    return value
  end
  return stream
end

local function drawOf(stream)
  return function(label)
    return stream.draw(label)
  end
end

local function roundParts(first, second)
  local roundId, view
  if type(first) == "number" then
    roundId, view = first, second
  elseif type(first) == "table" and (first.cards ~= nil or first.state ~= nil) then
    view = first
  elseif type(first) == "table" then
    roundId = first.roundId or first.id or first.round
    view = first.view or first
  end
  if view ~= nil and roundId == nil then
    roundId = view.roundId or view.id or view.round
  end
  Assert.isTrue(type(roundId) == "number", "starting a round publishes a numeric round identity")
  Assert.isTrue(type(view) == "table", "starting a round publishes a detached view")
  return roundId, view
end

local function startRound(session, stream, selection)
  if stream.beginRound ~= nil and selection ~= nil then
    stream.beginRound(selection)
  end
  return roundParts(session:newRound())
end

local function getView(session)
  local view = session:view()
  Assert.isTrue(type(view) == "table", "the session publishes a detached view")
  return view
end

local function rowsOf(view)
  local rows = view.rows or view.rowHints or view.row
  if rows == nil and type(view.hints) == "table" then
    rows = view.hints.rows
  end
  Assert.isTrue(type(rows) == "table" and #rows == 5, "the view carries five row hints")
  return rows
end

local function colsOf(view)
  local cols = view.cols or view.colHints or view.columns or view.col
  if cols == nil and type(view.hints) == "table" then
    cols = view.hints.cols or view.hints.columns
  end
  Assert.isTrue(type(cols) == "table" and #cols == 5, "the view carries five column hints")
  return cols
end

local function payoutOf(view)
  local payout = view.payout
  if payout == nil then
    payout = view.pendingPayout or view.pending or view.earned
  end
  Assert.isTrue(type(payout) == "number", "the view carries the pending payout")
  return payout
end

local function stateOf(view)
  Assert.isTrue(type(view.state) == "string", "the view carries the round state")
  return view.state
end

local function cardAt(view, cardId)
  Assert.isTrue(type(view.cards) == "table", "the view carries the card descriptors")
  local card = view.cards[cardId + 1]
  if card == nil then
    card = view.cards[cardId]
  end
  Assert.isTrue(type(card) == "table", "card " .. tostring(cardId) .. " has a descriptor")
  return card
end

local function normalizeFace(raw)
  if type(raw) == "number" then
    if raw == 0 or raw == 4 then
      return "voltorb"
    end
    return raw
  end
  if type(raw) == "string" then
    local lowered = raw:lower()
    if lowered:find("voltorb", 1, true) ~= nil or lowered:find("bomb", 1, true) ~= nil then
      return "voltorb"
    end
    local digits = lowered:gsub("[^0-9]", "")
    if digits ~= "" then
      return tonumber(digits)
    end
    if lowered:find("one", 1, true) ~= nil then
      return 1
    end
    if lowered:find("two", 1, true) ~= nil then
      return 2
    end
    if lowered:find("three", 1, true) ~= nil then
      return 3
    end
  end
  return raw
end

local function faceOf(card)
  local raw = card.face
  if raw == nil then
    raw = card.value or card.type
  end
  if raw == nil then
    return nil
  end
  local face = normalizeFace(raw)
  if face == "none" then
    return nil
  end
  return face
end

local MEMO_BITS = { voltorb = 1, one = 2, two = 4, three = 8 }

local function memoList(card)
  local memo = card.memo
  local flags = {}
  if type(memo) == "number" then
    for name, bit in pairs(MEMO_BITS) do
      if memo % (bit * 2) >= bit then
        flags[#flags + 1] = name
      end
    end
  elseif type(memo) == "table" then
    for key, value in pairs(memo) do
      if type(key) == "string" and value then
        local normalized = normalizeFace(key)
        flags[#flags + 1] = type(normalized) == "number" and ({ [1] = "one", [2] = "two", [3] = "three" })[normalized]
          or normalized
      elseif type(value) == "string" then
        local normalized = normalizeFace(value)
        flags[#flags + 1] = type(normalized) == "number" and ({ [1] = "one", [2] = "two", [3] = "three" })[normalized]
          or normalized
      elseif type(value) == "number" then
        for name, bit in pairs(MEMO_BITS) do
          if value == bit then
            flags[#flags + 1] = name
          end
        end
      end
    end
  elseif type(memo) == "string" and memo ~= "" then
    flags[#flags + 1] = memo
  end
  table.sort(flags)
  return flags
end

local function snapshot(view)
  local snap = {
    level = view.level,
    roundId = view.roundId or view.id or view.round,
    state = stateOf(view),
    payout = payoutOf(view),
    rows = {},
    cols = {},
    cards = {},
  }
  for axis = 1, 5 do
    local row = rowsOf(view)[axis]
    snap.rows[axis] = { points = row.points, voltorbs = row.voltorbs }
    local col = colsOf(view)[axis]
    snap.cols[axis] = { points = col.points, voltorbs = col.voltorbs }
  end
  for cardId = 0, 24 do
    local card = cardAt(view, cardId)
    snap.cards[cardId + 1] = {
      flipped = card.flipped == true,
      face = faceOf(card),
      memo = memoList(card),
    }
  end
  return snap
end

local function isRefusalResult(first, second)
  if first == false or first == nil then
    return true
  end
  if type(first) == "table" then
    if first.ok == false or first.accepted == false or first.error ~= nil or first.refused == true then
      return true
    end
    if first.state == nil and first.cards == nil and second == nil then
      return true
    end
  end
  return false
end

local function expectRefused(fn, message)
  local ok, first, second = pcall(fn)
  if ok and not isRefusalResult(first, second) then
    Assert.isTrue(false, message)
  end
end

local function expectOk(fn, message)
  local ok, first, second = pcall(fn)
  if not ok then
    Assert.isTrue(false, message .. ": " .. tostring(first))
  end
  if isRefusalResult(first, second) and first ~= nil and type(first) ~= "table" then
    Assert.isTrue(false, message)
  end
  return first, second
end

local function assertHints(view, board)
  local rows, cols = rowsOf(view), colsOf(view)
  for axis = 0, 4 do
    local rowPoints, rowVoltorbs, colPoints, colVoltorbs = 0, 0, 0, 0
    for offset = 0, 4 do
      local rowValue = board[axis * 5 + offset + 1]
      rowPoints = rowPoints + rowValue
      if rowValue == 0 then
        rowVoltorbs = rowVoltorbs + 1
      end
      local colValue = board[offset * 5 + axis + 1]
      colPoints = colPoints + colValue
      if colValue == 0 then
        colVoltorbs = colVoltorbs + 1
      end
    end
    Assert.equal(rows[axis + 1].points, rowPoints, "row " .. axis .. " points match the board")
    Assert.equal(rows[axis + 1].voltorbs, rowVoltorbs, "row " .. axis .. " voltorbs match the board")
    Assert.equal(cols[axis + 1].points, colPoints, "column " .. axis .. " points match the board")
    Assert.equal(cols[axis + 1].voltorbs, colVoltorbs, "column " .. axis .. " voltorbs match the board")
  end
end

local function maxPayout(board)
  local payout = 1
  for _, value in ipairs(board) do
    if value ~= 0 then
      payout = payout * value
    end
  end
  return math.min(50000, payout)
end

local function positionsWhere(board, keep)
  local positions = {}
  for index, value in ipairs(board) do
    if keep(value) then
      positions[#positions + 1] = index - 1
    end
  end
  return positions
end

local function expectedFace(boardValue)
  if boardValue == 0 then
    return "voltorb"
  end
  return boardValue
end

local function flipExpect(session, roundId, cardId, board)
  expectOk(function()
    return session:flip(roundId, cardId)
  end, "flipping card " .. cardId .. " is accepted")
  local card = cardAt(getView(session), cardId)
  Assert.isTrue(card.flipped == true, "card " .. cardId .. " is revealed after its flip")
  Assert.equal(faceOf(card), expectedFace(board[cardId + 1]), "card " .. cardId .. " shows its board face")
end

local function playWin(session, roundId, board)
  local payout = 0
  for _, cardId in
    ipairs(positionsWhere(board, function(value)
      return value ~= 0 and value ~= 1
    end))
  do
    flipExpect(session, roundId, cardId, board)
    local value = board[cardId + 1]
    if payout == 0 then
      payout = value
    else
      payout = math.min(50000, payout * value)
    end
    Assert.equal(payoutOf(getView(session)), payout, "the payout multiplies through each multiplier")
  end
  Assert.equal(stateOf(getView(session)), "won", "finding every multiplier wins the round")
  Assert.equal(payout, maxPayout(board), "the winning payout is the board maximum")
  return payout
end

local function profile(coins)
  return { money = 3000, coins = coins }
end

local function settleExpect(session, roundId, prof, outcome, earned)
  local receipt = expectOk(function()
    return session:settle(roundId, prof)
  end, "settling a terminal round is accepted")
  Assert.isTrue(type(receipt) == "table", "settlement publishes a receipt")
  local gotOutcome = receipt.outcome
  if gotOutcome == "win" then
    gotOutcome = "won"
  elseif gotOutcome == "lose" or gotOutcome == "loss" then
    gotOutcome = "lost"
  end
  Assert.equal(gotOutcome, outcome, "the receipt carries the round outcome")
  Assert.equal(receipt.earned, earned, "the receipt carries the earned payout")
  Assert.isTrue(type(receipt.credited) == "number", "the receipt carries the credited delta")
  Assert.isTrue(type(receipt.balance) == "number", "the receipt carries the resulting balance")
  Assert.equal(receipt.balance, prof.coins, "the receipt balance is the profile balance after settlement")
  Assert.equal(stateOf(getView(session)), "settled", "a settled round reports the settled state")
  return receipt
end

local function revealViewExpect(session, roundId, message)
  Assert.isTrue(type(session.revealView) == "function", "the session exposes a terminal reveal view")
  local ok, revealed = pcall(function()
    return session:revealView(roundId)
  end)
  if not ok then
    Assert.isTrue(false, message .. ": " .. tostring(revealed))
  end
  Assert.isTrue(type(revealed) == "table", message .. ": the terminal reveal publishes a view")
  return revealed
end

local function revealRefusedExpect(session, roundId, message)
  Assert.isTrue(type(session.revealView) == "function", "the session exposes a terminal reveal view")
  local ok, result, reason = pcall(function()
    return session:revealView(roundId)
  end)
  Assert.isTrue(ok, message .. ": the refusal is returned, not raised: " .. tostring(result))
  Assert.isTrue(result == false, message)
  Assert.isTrue(type(reason) == "string" and reason ~= "", message .. ": the refusal carries a reason")
end

local function assertRevealMatchesBoard(revealed, board, ordinary)
  assertHints(revealed, board)
  local ordinarySnap = snapshot(ordinary)
  local revealedSnap = snapshot(revealed)
  Assert.equal(revealedSnap.level, ordinarySnap.level, "the terminal reveal keeps the round level")
  Assert.equal(revealedSnap.roundId, ordinarySnap.roundId, "the terminal reveal keeps the round identity")
  Assert.equal(revealedSnap.state, ordinarySnap.state, "the terminal reveal keeps the round state")
  Assert.equal(revealedSnap.payout, ordinarySnap.payout, "the terminal reveal keeps the pending payout")
  for cardId = 0, 24 do
    local revealedCard = revealedSnap.cards[cardId + 1]
    local ordinaryCard = ordinarySnap.cards[cardId + 1]
    Assert.equal(
      revealedCard.face,
      expectedFace(board[cardId + 1]),
      "card " .. cardId .. " shows its board face in the terminal reveal"
    )
    Assert.equal(
      revealedCard.flipped,
      ordinaryCard.flipped,
      "card " .. cardId .. " keeps its gameplay flipped history in the terminal reveal"
    )
    Assert.deepEqual(
      revealedCard.memo,
      ordinaryCard.memo,
      "card " .. cardId .. " keeps its memo history in the terminal reveal"
    )
    if not ordinaryCard.flipped then
      Assert.isNil(ordinaryCard.face, "the ordinary view still conceals card " .. cardId)
    end
  end
end

-- The source MT trace at a fixed seed selects the first level-one board on
-- its first generation attempt, rejects that board at the free-multiplier
-- threshold, and accepts the regenerated board: hints, revealed faces and
-- the exact draw count all follow the same stream.
function T.board_from_the_source_mt_trace_matches_the_source_generation()
  local calls = 0
  local function tracedSession()
    local rng = PokegearRandom.new(987654321)
    local before = calls
    local session = newSession(function(label)
      checkLabel(label)
      calls = calls + 1
      return rng:mt(label)
    end)
    Assert.equal(calls, before, "constructing a session draws nothing")
    return session
  end

  local session = tracedSession()
  local roundId, view = roundParts(session:newRound())
  Assert.equal(view.level, 1, "a fresh session opens at level 1")
  Assert.equal(calls, 22, "the traced generation consumes the selection and both generation attempts")
  assertHints(view, MT_BOARD)
  Assert.deepEqual(snapshot(view).cards[1].memo, {}, "a fresh card carries no memo")
  Assert.isNil(cardAt(view, 8).face, "an unrevealed card shows no face")

  local payout = playWin(session, roundId, MT_BOARD)
  Assert.equal(payout, 24, "the traced board maximum is 24")
  Assert.equal(calls, 24, "revealing the multipliers burns only their two suspense draws")

  local second = tracedSession()
  local secondRound = roundParts(second:newRound())
  flipExpect(second, secondRound, 9, MT_BOARD)
  Assert.equal(stateOf(getView(second)), "lost", "the same trace places a Voltorb at card 9")
  Assert.equal(calls, 47, "the replayed trace consumes the same draws plus the Voltorb flip's suspense draw")
end

-- Board selection walks the cumulative distribution in source order: the
-- boundary values 0 and 99 (and the 9/10 rollover) pick the first and last
-- boards of the opening level.
function T.board_selection_honours_the_distribution_boundaries()
  local cases = {
    { selection = 0, boardId = 0 },
    { selection = 9, boardId = 0 },
    { selection = 10, boardId = 1 },
    { selection = 99, boardId = 9 },
  }
  for _, case in ipairs(cases) do
    local stream = placementStream()
    local session = newSession(drawOf(stream))
    local _, view = startRound(session, stream, case.selection)
    Assert.equal(view.level, 1, "a fresh session opens at level 1")
    assertHints(view, BOARDS[case.boardId])
    Assert.isFalse(stream.overdrawn, "the selected board needs no regeneration")
  end
end

-- A board whose free multipliers reach the configured threshold is rejected
-- wholesale and regenerated from fresh draws; the accepted board is the
-- second generation, at the exact total draw count.
function T.a_board_at_the_free_multiplier_threshold_is_regenerated()
  local values = { 0 }
  for _, position in ipairs({ 20, 21, 22, 23, 24, 15, 0, 1, 2, 3 }) do
    values[#values + 1] = position
  end
  for index = 1, 10 do
    values[#values + 1] = PLACEMENT[index]
  end
  -- One further value for the flip's suspense draw below.
  values[#values + 1] = 0
  local stream = queueStream(values)
  local session = newSession(drawOf(stream))
  local roundId, view = roundParts(session:newRound())
  Assert.equal(stream.count, 21, "the rejected generation and its replacement both draw")
  assertHints(view, BOARDS[0])
  flipExpect(session, roundId, 2, BOARDS[0])
end

-- A draw stream that always collides on a placed Voltorb exhausts the
-- 100-attempt placement bound for that card type, and the resulting board
-- keeps failing the free-multiplier retry until the 1000-generation bound
-- accepts the last board as the bounded fallback.
function T.pathological_draws_respect_the_placement_and_generation_bounds()
  local stream = { count = 0 }
  local cycle = {}
  cycle[1] = 12
  for index = 2, 101 do
    cycle[index] = 12
  end
  cycle[102] = 0
  cycle[103] = 1
  cycle[104] = 2
  cycle[105] = 3
  function stream.draw(label)
    checkLabel(label)
    stream.count = stream.count + 1
    if stream.count == 1 then
      return 0
    end
    return cycle[((stream.count - 2) % 105) + 1]
  end
  local fallbackBoard = {}
  for index = 1, 25 do
    fallbackBoard[index] = 1
  end
  fallbackBoard[13] = 0
  fallbackBoard[1] = 2
  fallbackBoard[2] = 2
  fallbackBoard[3] = 2
  fallbackBoard[4] = 3

  local session = newSession(drawOf(stream))
  local roundId, view = roundParts(session:newRound())
  Assert.equal(stream.count, 105001, "1000 bounded generations of 101 placement draws follow the selection draw")
  assertHints(view, fallbackBoard)
  flipExpect(session, roundId, 0, fallbackBoard)
  flipExpect(session, roundId, 3, fallbackBoard)
  Assert.equal(payoutOf(getView(session)), 6, "the fallback board still pays by its revealed faces")
end

-- Memo toggles and reveals: memo bits toggle per flag without draws or
-- payout changes, a reveal clears that card's memo and multiplies the
-- payout, and finding the last multiplier wins before every safe card is
-- revealed. Invalid and duplicate actions leave the round untouched.
function T.memo_reveal_and_payout_follow_the_round_rules()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId, view = startRound(session, stream, 0)
  Assert.equal(stream.count, 11, "one selection draw and ten placement draws open the round")
  Assert.equal(stateOf(view), "playing", "a fresh round is playing")
  Assert.equal(payoutOf(view), 0, "a fresh round has no payout")

  view.cards[1].flipped = "mutated"
  rowsOf(view)[1].points = 999
  colsOf(view)[1].voltorbs = 999
  view.level = 99
  local clean = getView(session)
  Assert.equal(clean.level, 1, "mutating a returned view does not reach the session")
  Assert.isFalse(cardAt(clean, 0).flipped, "cards start unrevealed")
  assertHints(clean, BOARDS[0])

  local pristine = snapshot(clean)
  expectRefused(function()
    return session:flip(roundId + 999, 0)
  end, "a flip under a stale round identity is refused")
  expectRefused(function()
    return session:flip(roundId, -1)
  end, "a negative card identity is refused")
  expectRefused(function()
    return session:flip(roundId, 25)
  end, "an out-of-board card identity is refused")
  expectRefused(function()
    return session:toggleMemo(roundId, 0, "bogus")
  end, "an unknown memo flag is refused")
  Assert.deepEqual(snapshot(getView(session)), pristine, "refused actions leave the round unchanged")

  expectOk(function()
    return session:toggleMemo(roundId, 0, "voltorb")
  end, "toggling a memo flag is accepted")
  expectOk(function()
    return session:toggleMemo(roundId, 0, "one")
  end, "toggling a second memo flag is accepted")
  Assert.deepEqual(memoList(cardAt(getView(session), 0)), { "one", "voltorb" }, "both memo flags are set")
  expectOk(function()
    return session:toggleMemo(roundId, 0, "voltorb")
  end, "toggling a memo flag off is accepted")
  Assert.deepEqual(memoList(cardAt(getView(session), 0)), { "one" }, "the toggled flag clears")
  Assert.equal(stream.count, 11, "memo work draws nothing")
  Assert.equal(payoutOf(getView(session)), 0, "memo work never pays")

  flipExpect(session, roundId, 0, BOARDS[0])
  Assert.equal(payoutOf(getView(session)), 1, "the first revealed face sets the payout")
  Assert.deepEqual(memoList(cardAt(getView(session), 0)), {}, "a reveal clears the card memo")

  local afterReveal = snapshot(getView(session))
  expectRefused(function()
    return session:flip(roundId, 0)
  end, "revealing a card twice is refused")
  expectRefused(function()
    return session:toggleMemo(roundId, 0, "two")
  end, "memo on a revealed card is refused")
  expectRefused(function()
    return session:newRound()
  end, "a new round cannot start during play")
  Assert.deepEqual(snapshot(getView(session)), afterReveal, "duplicate actions leave the round unchanged")
  Assert.equal(stream.count, 12, "duplicate actions draw nothing beyond the first flip's suspense draw")

  flipExpect(session, roundId, 2, BOARDS[0])
  Assert.equal(payoutOf(getView(session)), 3, "a multiplier multiplies the payout")
  flipExpect(session, roundId, 7, BOARDS[0])
  flipExpect(session, roundId, 10, BOARDS[0])
  flipExpect(session, roundId, 21, BOARDS[0])
  local won = getView(session)
  Assert.equal(stateOf(won), "won", "the last multiplier wins the round")
  Assert.equal(payoutOf(won), 24, "the winning payout is the board maximum")
  Assert.isFalse(cardAt(won, 1).flipped, "the win does not require revealing every safe card")
  Assert.equal(stream.count, 15, "winning draws only the flips' suspense draws beyond the round opening")
end

-- A declined quit leaves the round fully in play; a confirmed quit carries
-- the earned payout to settlement; revealing a Voltorb loses with no award
-- and no further play in the round.
function T.quit_and_loss_end_the_round_by_their_own_rules()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId = startRound(session, stream, 0)

  expectOk(function()
    return session:quit(roundId, false)
  end, "declining a quit is an accepted decision")
  Assert.equal(stateOf(getView(session)), "playing", "a declined quit keeps playing")
  flipExpect(session, roundId, 0, BOARDS[0])
  expectOk(function()
    return session:quit(roundId, false)
  end, "declining a quit after earning is accepted")
  Assert.equal(payoutOf(getView(session)), 1, "a declined quit preserves the payout")

  flipExpect(session, roundId, 3, BOARDS[0])
  Assert.equal(stateOf(getView(session)), "lost", "revealing a Voltorb loses the round")
  local lost = snapshot(getView(session))
  expectRefused(function()
    return session:flip(roundId, 1)
  end, "no card flips after a loss")
  expectRefused(function()
    return session:toggleMemo(roundId, 1, "one")
  end, "no memo changes after a loss")
  expectRefused(function()
    return session:newRound()
  end, "a new round cannot start before the loss is settled")
  Assert.deepEqual(snapshot(getView(session)), lost, "post-loss actions leave the round unchanged")

  local quitStream = placementStream()
  local quitSession = newSession(drawOf(quitStream))
  local quitRound = startRound(quitSession, quitStream, 0)
  expectOk(function()
    return quitSession:quit(quitRound, true)
  end, "confirming a quit before any reveal is accepted")
  Assert.equal(stateOf(getView(quitSession)), "quit", "a confirmed early quit ends the round as quit")
  Assert.equal(payoutOf(getView(quitSession)), 0, "an early quit has nothing to pay")

  local earnStream = placementStream()
  local earnSession = newSession(drawOf(earnStream))
  local earnRound = startRound(earnSession, earnStream, 0)
  flipExpect(earnSession, earnRound, 0, BOARDS[0])
  flipExpect(earnSession, earnRound, 7, BOARDS[0])
  expectOk(function()
    return earnSession:quit(earnRound, true)
  end, "confirming a quit after earning is accepted")
  Assert.equal(stateOf(getView(earnSession)), "quit", "a confirmed quit ends the round as quit")
  Assert.equal(payoutOf(getView(earnSession)), 2, "a confirmed quit carries the earned payout")
end

-- The Voltorb that ends a round is not counted in the history's flipped
-- count: losing at the second level after one safe reveal drops back to
-- the first level instead of holding the second.
function T.the_bomb_flip_is_not_counted_in_the_round_history()
  local stream = placementStream()
  local session = newSession(drawOf(stream))

  local firstRound = startRound(session, stream, 0)
  playWin(session, firstRound, BOARDS[0])
  local prof = profile(0)
  settleExpect(session, firstRound, prof, "won", 24)

  local secondRound, secondView = startRound(session, stream, 0)
  Assert.equal(secondView.level, 2, "winning the opening round reaches level 2")
  flipExpect(session, secondRound, 0, BOARDS[10])
  flipExpect(session, secondRound, 3, BOARDS[10])
  Assert.equal(stateOf(getView(session)), "lost", "the Voltorb ends the level-two round")
  settleExpect(session, secondRound, prof, "lost", 0)
  Assert.equal(prof.coins, 24, "the loss grants nothing beyond the earlier win")

  local _, thirdView = startRound(session, stream, 0)
  Assert.equal(thirdView.level, 1, "one safe reveal plus the bomb does not hold level 2")
end

-- The suspense draws a flip sequence burns: one per flipped card
-- whose row and column both hold a Voltorb on the known board.
local function suspenseDraws(board, cardIds)
  local voltorbRows, voltorbCols = {}, {}
  for cardId = 0, 24 do
    if board[cardId + 1] == 0 then
      voltorbRows[math.floor(cardId / 5)] = true
      voltorbCols[cardId % 5] = true
    end
  end
  local draws = 0
  for _, cardId in ipairs(cardIds) do
    if voltorbRows[math.floor(cardId / 5)] and voltorbCols[cardId % 5] then
      draws = draws + 1
    end
  end
  return draws
end

local function playJourneyRound(session, stream, plan)
  local board = BOARDS[plan.boardId]
  local before = stream.count
  local roundId, view = startRound(session, stream, plan.selection)
  Assert.equal(view.level, plan.level, "the round opens at level " .. plan.level)
  assertHints(view, board)
  local placements = 0
  for _, value in ipairs(board) do
    if value ~= 1 then
      placements = placements + 1
    end
  end
  Assert.equal(stream.count - before, placements + 1, "the round draws its selection and placements once")
  Assert.isFalse(stream.overdrawn, "the journey boards need no regeneration")

  local earned
  local flippedCards = {}
  if plan.action == "win" then
    flippedCards = positionsWhere(board, function(value)
      return value ~= 0 and value ~= 1
    end)
    earned = playWin(session, roundId, board)
  else
    local payout = 0
    local flipped = 0
    for _, cardId in
      ipairs(positionsWhere(board, function(value)
        return value ~= 0
      end))
    do
      if flipped >= plan.safe then
        break
      end
      flippedCards[#flippedCards + 1] = cardId
      flipExpect(session, roundId, cardId, board)
      local value = board[cardId + 1]
      if payout == 0 then
        payout = value
      else
        payout = math.min(50000, payout * value)
      end
      flipped = flipped + 1
    end
    Assert.equal(flipped, plan.safe, "the quit round reveals the planned safe cards")
    Assert.equal(stateOf(getView(session)), "playing", "the planned safe reveals do not end the round early")
    earned = payout
    expectOk(function()
      return session:quit(roundId, true)
    end, "confirming the planned quit is accepted")
    Assert.equal(stateOf(getView(session)), "quit", "the planned round ends as quit")
  end

  Assert.equal(
    stream.count - before,
    placements + 1 + suspenseDraws(board, flippedCards),
    "play draws only the flips' suspense draws"
  )
  local prof = profile(0)
  local receipt = settleExpect(session, roundId, prof, plan.action == "win" and "won" or "quit", earned)
  Assert.equal(receipt.credited, earned, "an empty wallet credits the full earned payout")
  Assert.equal(prof.coins, earned, "the earned payout reaches the profile")
end

-- Difficulty follows the source calculation through a full journey: wins
-- climb one level at a time, safe-reveal counts hold or drop one level at a
-- time down a staircase, five non-lost rounds of eight or more reveals from
-- level 5 reach level 8, and a level-8 win stays at level 8.
function T.level_progression_covers_every_difficulty_branch()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local plan = {
    { level = 1, boardId = 0, action = "win" },
    { level = 2, boardId = 10, action = "win" },
    { level = 3, boardId = 20, action = "win" },
    { level = 4, boardId = 30, action = "win" },
    { level = 5, boardId = 40, action = "win" },
    { level = 6, boardId = 50, action = "win" },
    { level = 7, boardId = 60, action = "quit", safe = 7 },
    { level = 7, boardId = 60, action = "quit", safe = 6 },
    { level = 6, boardId = 50, action = "quit", safe = 5 },
    { level = 5, boardId = 40, action = "quit", safe = 4 },
    { level = 4, boardId = 30, action = "quit", safe = 3 },
    { level = 3, boardId = 20, action = "quit", safe = 2 },
    { level = 2, boardId = 10, action = "quit", safe = 1 },
    { level = 1, boardId = 0, action = "win" },
    { level = 2, boardId = 10, action = "win" },
    { level = 3, boardId = 20, action = "win" },
    { level = 4, boardId = 30, action = "win" },
    { level = 5, boardId = 42, action = "quit", safe = 8, selection = 20 },
    { level = 5, boardId = 42, action = "quit", safe = 8, selection = 20 },
    { level = 5, boardId = 42, action = "quit", safe = 8, selection = 20 },
    { level = 5, boardId = 42, action = "quit", safe = 8, selection = 20 },
    { level = 5, boardId = 42, action = "quit", safe = 8, selection = 20 },
    { level = 8, boardId = 70, action = "win" },
  }
  for _, step in ipairs(plan) do
    step.selection = step.selection or 0
    playJourneyRound(session, stream, step)
  end

  local _, view = startRound(session, stream, 0)
  Assert.equal(view.level, 8, "winning at level 8 keeps the next round at level 8")
  expectOk(function()
    return session:close()
  end, "closing a session after settlement is accepted")
  expectRefused(function()
    return session:newRound()
  end, "a closed session starts no further rounds")
end

-- Every board id at every level generates its configured card counts,
-- and the selection boundaries (0/9/10/99) pick the first, first,
-- second, and last boards of each level. Counts are the contract for
-- boards without a fixed face fixture, with hints cross-checked
-- against the revealed faces.
function T.every_board_id_generates_its_configured_counts()
  local function sessionAtLevel(level)
    local stream = placementStream()
    local session = newSession(drawOf(stream))
    if level == 8 then
      -- Level 8 is reached by the sustained branch: five non-lost
      -- rounds of eight safe reveals from a level-5 board.
      for climb = 1, 4 do
        playJourneyRound(session, stream, { level = climb, boardId = (climb - 1) * 10, action = "win", selection = 0 })
      end
      for _ = 1, 5 do
        playJourneyRound(session, stream, { level = 5, boardId = 42, action = "quit", safe = 8, selection = 20 })
      end
      return session, stream
    end
    for climb = 1, level - 1 do
      playJourneyRound(session, stream, { level = climb, boardId = (climb - 1) * 10, action = "win", selection = 0 })
    end
    return session, stream
  end
  local function generateAndCount(session, stream, selection, level)
    local roundId, view = startRound(session, stream, selection)
    Assert.equal(view.level, level, "the round opens at level " .. level)
    expectOk(function()
      return session:quit(roundId, true)
    end, "quitting the generated round settles its board")
    local revealed = session:revealView(roundId)
    Assert.isTrue(type(revealed) == "table", "the finished round reveals its faces")
    local faces, counts = {}, { [0] = 0, [1] = 0, [2] = 0, [3] = 0 }
    for cardId = 0, 24 do
      local face = revealed.cards[cardId + 1].face
      Assert.isTrue(type(face) == "number", "the reveal exposes every face")
      faces[cardId + 1] = face
      counts[face] = counts[face] + 1
    end
    assertHints(view, faces)
    return counts
  end

  for level = 1, 8 do
    local boundaryCases = {
      { selection = 0, boardId = (level - 1) * 10 },
      { selection = 9, boardId = (level - 1) * 10 },
      { selection = 10, boardId = (level - 1) * 10 + 1 },
      { selection = 99, boardId = level * 10 - 1 },
    }
    for _, case in ipairs(boundaryCases) do
      local session, stream = sessionAtLevel(level)
      local counts = generateAndCount(session, stream, case.selection, level)
      local config = CONFIGS[case.boardId + 1]
      Assert.equal(counts[0], config[1], "board " .. case.boardId .. " places its Voltorbs")
      Assert.equal(counts[2], config[2], "board " .. case.boardId .. " places its twos")
      Assert.equal(counts[3], config[3], "board " .. case.boardId .. " places its threes")
    end
    for position = 0, 9 do
      local boardId = (level - 1) * 10 + position
      local session, stream = sessionAtLevel(level)
      local counts = generateAndCount(session, stream, position * 10 + 5, level)
      local config = CONFIGS[boardId + 1]
      Assert.equal(counts[0], config[1], "board " .. boardId .. " places its Voltorbs")
      Assert.equal(counts[2], config[2], "board " .. boardId .. " places its twos")
      Assert.equal(counts[3], config[3], "board " .. boardId .. " places its threes")
      Assert.equal(
        counts[1],
        25 - config[1] - config[2] - config[3],
        "board " .. boardId .. " fills the rest with ones"
      )
    end
  end
end

-- The traced generation draws in source order: the selection first,
-- then Voltorb placement, then two placement, then three placement,
-- per generation attempt.
function T.traced_generation_draws_in_source_label_order()
  local labels = {}
  local rng = PokegearRandom.new(987654321)
  local session = newSession(function(label)
    labels[#labels + 1] = label
    return rng:mt(label)
  end)
  local _ = roundParts(session:newRound())
  Assert.equal(labels[1], "voltorb_flip.board_selection", "selection draws first")
  local stageOf = {
    ["voltorb_flip.place_voltorb"] = 1,
    ["voltorb_flip.place_two"] = 2,
    ["voltorb_flip.place_three"] = 3,
  }
  local stage = 1
  local counts = {}
  for index = 2, #labels do
    local label = labels[index]
    counts[label] = (counts[label] or 0) + 1
    local labelStage = assert(stageOf[label], "placement draws carry a placement label")
    if labelStage < stage then
      -- A new generation restarts at the Voltorb placement.
      Assert.equal(labelStage, 1, "placement draws stay in Voltorb/two/three order within a generation")
      stage = 1
    else
      stage = labelStage
    end
  end
  Assert.isTrue((counts["voltorb_flip.place_voltorb"] or 0) >= 6, "the trace places Voltorbs")
  Assert.isTrue((counts["voltorb_flip.place_two"] or 0) >= 3, "the trace places twos")
  Assert.isTrue((counts["voltorb_flip.place_three"] or 0) >= 1, "the trace places threes")
end

local function wonBoard0Session()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId = startRound(session, stream, 0)
  playWin(session, roundId, BOARDS[0])
  return session, roundId
end

-- Settlement credits the capped delta exactly once: near the cap only the
-- fitting part lands, a full wallet credits nothing, a replay never pays
-- twice, and stale or premature settlement changes neither profile nor round.
function T.settlement_credits_the_capped_delta_exactly_once()
  local session, roundId = wonBoard0Session()
  local prof = profile(0)
  local receipt = settleExpect(session, roundId, prof, "won", 24)
  Assert.equal(receipt.credited, 24, "an empty wallet credits the whole win")
  Assert.equal(payoutOf(getView(session)), 0, "settlement retires the pending payout")
  local settled = snapshot(getView(session))
  expectRefused(function()
    return session:settle(roundId, prof)
  end, "replaying a settlement is refused or reports the same receipt")
  Assert.equal(prof.coins, 24, "a replayed settlement pays nothing more")
  Assert.deepEqual(snapshot(getView(session)), settled, "a replayed settlement changes nothing")

  local cappedSession, cappedRound = wonBoard0Session()
  local capped = profile(49990)
  local cappedReceipt = settleExpect(cappedSession, cappedRound, capped, "won", 24)
  Assert.equal(cappedReceipt.credited, 10, "only the part of the win fitting the wallet is credited")
  Assert.equal(capped.coins, 50000, "the wallet stops at the source cap")

  local fullSession, fullRound = wonBoard0Session()
  local full = profile(50000)
  local fullReceipt = settleExpect(fullSession, fullRound, full, "won", 24)
  Assert.equal(fullReceipt.credited, 0, "a full wallet credits nothing")
  Assert.equal(full.coins, 50000, "a full wallet is unchanged by the award")
  expectRefused(function()
    return fullSession:settle(fullRound, full)
  end, "a consumed award cannot settle again")
  Assert.equal(full.coins, 50000, "the consumed award stays consumed")

  local staleStream = placementStream()
  local staleSession = newSession(drawOf(staleStream))
  local staleRound = startRound(staleSession, staleStream, 0)
  flipExpect(staleSession, staleRound, 0, BOARDS[0])
  local staleProf = profile(100)
  expectRefused(function()
    return staleSession:settle(staleRound, staleProf)
  end, "settling a round still in play is refused")
  Assert.equal(staleProf.coins, 100, "a premature settlement pays nothing")
  Assert.equal(stateOf(getView(staleSession)), "playing", "a premature settlement leaves the round in play")
  playWin(staleSession, staleRound, BOARDS[0])
  expectRefused(function()
    return staleSession:settle(staleRound + 999, staleProf)
  end, "settling under a stale round identity is refused")
  Assert.equal(staleProf.coins, 100, "a stale settlement pays nothing")
  expectRefused(function()
    return staleSession:settle(staleRound, {})
  end, "settling against a malformed profile is refused")
  Assert.equal(stateOf(getView(staleSession)), "won", "a refused settlement does not consume the award")
  settleExpect(staleSession, staleRound, staleProf, "won", 24)
  Assert.equal(staleProf.coins, 124, "the award lands once the profile is valid")

  local quitStream = placementStream()
  local quitSession = newSession(drawOf(quitStream))
  local quitRound = startRound(quitSession, quitStream, 0)
  flipExpect(quitSession, quitRound, 0, BOARDS[0])
  flipExpect(quitSession, quitRound, 7, BOARDS[0])
  expectOk(function()
    return quitSession:quit(quitRound, true)
  end, "confirming the settlement quit is accepted")
  local quitProf = profile(0)
  local quitReceipt = settleExpect(quitSession, quitRound, quitProf, "quit", 2)
  Assert.equal(quitReceipt.credited, 2, "a confirmed quit pays exactly the earned payout")
end

-- A loss pays nothing at settlement, and a confirmed quit at zero pays
-- nothing either; both retire the round exactly once.
function T.loss_and_empty_quit_settle_without_payment()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId = startRound(session, stream, 0)
  flipExpect(session, roundId, 0, BOARDS[0])
  flipExpect(session, roundId, 3, BOARDS[0])
  local prof = profile(40)
  local receipt = settleExpect(session, roundId, prof, "lost", 0)
  Assert.equal(receipt.credited, 0, "a loss credits nothing")
  Assert.equal(prof.coins, 40, "a loss leaves the wallet alone")
  expectRefused(function()
    return session:settle(roundId, prof)
  end, "a settled loss cannot settle again")
  Assert.equal(prof.coins, 40, "the settled loss stays unpaid")

  local quitStream = placementStream()
  local quitSession = newSession(drawOf(quitStream))
  local quitRound = startRound(quitSession, quitStream, 0)
  expectOk(function()
    return quitSession:quit(quitRound, true)
  end, "confirming an empty quit is accepted")
  local quitProf = profile(40)
  settleExpect(quitSession, quitRound, quitProf, "quit", 0)
  Assert.equal(quitProf.coins, 40, "an empty quit pays nothing")
end

local CHARMAP = { G = 305, O = 313, L = 310, D = 302, H = 306, I = 307, K = 309, A = 299, R = 316 }

local function canonicalRecord(coins)
  return {
    profile = {
      name = "GOLD",
      rivalName = "HIKARI",
      gender = 0,
      trainerId = 1,
      money = 3000,
      coins = coins,
      badges = {},
      nationalDex = false,
      runningShoes = false,
      runningShoesLock = false,
      unionAvatar = 0,
    },
    options = {
      textFrame = 0,
      textSpeed = "mid",
      battleStyle = "shift",
      battleScene = true,
      soundMode = "stereo",
      battleSpeed = 1,
    },
  }
end

-- The credited balance survives the canonical profile validation a save
-- round trip applies, and reopening a fresh session starts a clean round
-- with no board state carried over or paid.
function T.settled_coins_survive_canonical_validation_and_reopening_starts_clean()
  local context = { charmap = CHARMAP, frameIndexes = { [0] = true, [1] = true, [2] = true } }
  local validated = PlayerData.validate(canonicalRecord(49980), context)
  Assert.isTrue(validated ~= nil, "the canonical profile validates")
  local prof = validated.profile

  local session, roundId = wonBoard0Session()
  local receipt = settleExpect(session, roundId, prof, "won", 24)
  Assert.equal(receipt.credited, 20, "the capped credit is the fitting delta")
  local roundTripped = PlayerData.validate({ profile = prof, options = validated.options }, context)
  Assert.isTrue(roundTripped ~= nil, "the settled profile still validates canonically")
  Assert.equal(roundTripped.profile.coins, 50000, "the settled balance survives validation")

  expectOk(function()
    return session:close()
  end, "closing the settled session is accepted")
  expectRefused(function()
    return session:flip(roundId, 1)
  end, "a closed session takes no further play")

  local stream = placementStream()
  local reopened = newSession(drawOf(stream))
  local _, view = startRound(reopened, stream, 0)
  Assert.equal(view.level, 1, "a reopened session starts again at level 1")
  Assert.equal(stateOf(view), "playing", "a reopened session starts in play")
  Assert.equal(payoutOf(view), 0, "a reopened session carries no payout")
  for cardId = 0, 24 do
    local card = cardAt(view, cardId)
    Assert.isFalse(card.flipped, "a reopened session starts with every card down")
    Assert.deepEqual(memoList(card), {}, "a reopened session starts with no memo")
  end
  Assert.equal(prof.coins, 50000, "reopening pays nothing")
end

-- A terminal reveal publishes every board face as a detached snapshot:
-- play conceals its faces, a quit/loss/win exposes all 25 without rewriting
-- flipped or memo history, mutating a snapshot reaches neither the session
-- nor settlement, and the same faces remain available after settling.
function T.terminal_reveal_exposes_every_face_without_changing_play_history()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId = startRound(session, stream, 0)
  Assert.equal(stream.count, 11, "one selection draw and ten placement draws open the round")
  flipExpect(session, roundId, 0, BOARDS[0])
  flipExpect(session, roundId, 2, BOARDS[0])
  expectOk(function()
    return session:toggleMemo(roundId, 1, "one")
  end, "toggling a memo flag before the quit is accepted")
  expectOk(function()
    return session:toggleMemo(roundId, 8, "two")
  end, "toggling a second memo flag before the quit is accepted")

  local playingSnap = snapshot(getView(session))
  revealRefusedExpect(session, roundId, "revealing the board during play is refused")
  Assert.deepEqual(snapshot(getView(session)), playingSnap, "a refused reveal during play leaves the round unchanged")
  Assert.equal(stream.count, 13, "a refused reveal during play draws nothing beyond the flips' suspense draws")

  expectOk(function()
    return session:quit(roundId, true)
  end, "confirming the quit is accepted")
  local quitSnap = snapshot(getView(session))
  Assert.equal(quitSnap.state, "quit", "the confirmed quit ends the round as quit")
  local first = revealViewExpect(session, roundId, "a quit round can be revealed")
  assertRevealMatchesBoard(first, BOARDS[0], getView(session))
  Assert.deepEqual(snapshot(getView(session)), quitSnap, "the terminal reveal does not rewrite gameplay history")

  cardAt(first, 0).face = 99
  cardAt(first, 1).flipped = true
  cardAt(first, 1).memo.one = false
  rowsOf(first)[1].points = 999
  first.payout = 999
  local second = revealViewExpect(session, roundId, "a quit round can be revealed twice")
  Assert.isTrue(first ~= second, "repeated terminal reveals publish independent views")
  Assert.isTrue(cardAt(first, 0) ~= cardAt(second, 0), "repeated terminal reveals publish independent cards")
  assertRevealMatchesBoard(second, BOARDS[0], getView(session))
  Assert.deepEqual(snapshot(getView(session)), quitSnap, "mutating a terminal reveal does not reach the session")
  Assert.equal(stream.count, 13, "terminal reveals draw nothing beyond the flips' suspense draws")

  local prof = profile(10)
  local receipt = settleExpect(session, roundId, prof, "quit", 3)
  Assert.equal(receipt.credited, 3, "the quit pays the earned payout despite the mutated reveal")
  Assert.equal(prof.coins, 13, "the quit payout reaches the profile exactly once")
  local settled = revealViewExpect(session, roundId, "a settled round remains revealable")
  assertRevealMatchesBoard(settled, BOARDS[0], getView(session))
  Assert.equal(stream.count, 13, "revealing a settled round draws nothing beyond the flips' suspense draws")

  local loseStream = placementStream()
  local loseSession = newSession(drawOf(loseStream))
  local loseRound = startRound(loseSession, loseStream, 0)
  flipExpect(loseSession, loseRound, 0, BOARDS[0])
  expectOk(function()
    return loseSession:toggleMemo(loseRound, 1, "one")
  end, "toggling a memo flag before the loss is accepted")
  flipExpect(loseSession, loseRound, 3, BOARDS[0])
  Assert.equal(stateOf(getView(loseSession)), "lost", "the Voltorb ends the round as a loss")
  local lost = revealViewExpect(loseSession, loseRound, "a lost round can be revealed")
  assertRevealMatchesBoard(lost, BOARDS[0], getView(loseSession))
  local loseProf = profile(40)
  local loseReceipt = settleExpect(loseSession, loseRound, loseProf, "lost", 0)
  Assert.equal(loseReceipt.credited, 0, "a revealed loss settled at zero credits nothing")
  Assert.equal(loseProf.coins, 40, "a revealed loss leaves the wallet alone")
  local lostSettled = revealViewExpect(loseSession, loseRound, "a settled loss remains revealable")
  assertRevealMatchesBoard(lostSettled, BOARDS[0], getView(loseSession))
  Assert.equal(loseStream.count, 13, "loss reveals and settlement draw nothing beyond the flips' suspense draws")

  local winStream = placementStream()
  local winSession = newSession(drawOf(winStream))
  local winRound = startRound(winSession, winStream, 0)
  playWin(winSession, winRound, BOARDS[0])
  Assert.equal(stateOf(getView(winSession)), "won", "finding every multiplier wins the round")
  local won = revealViewExpect(winSession, winRound, "a won round can be revealed")
  assertRevealMatchesBoard(won, BOARDS[0], getView(winSession))
  cardAt(won, 3).face = 99
  local fullProf = profile(50000)
  local fullReceipt = settleExpect(winSession, winRound, fullProf, "won", 24)
  Assert.equal(fullReceipt.credited, 0, "a full wallet credits nothing for the won round")
  Assert.equal(fullProf.coins, 50000, "a full wallet stays at the cap after the won round")
  local wonSettled = revealViewExpect(winSession, winRound, "a settled win remains revealable")
  assertRevealMatchesBoard(wonSettled, BOARDS[0], getView(winSession))
  Assert.equal(winStream.count, 14, "win reveals and settlement draw nothing beyond the flips' suspense draws")

  local emptyStream = placementStream()
  local emptySession = newSession(drawOf(emptyStream))
  local emptyRound = startRound(emptySession, emptyStream, 0)
  expectOk(function()
    return emptySession:quit(emptyRound, true)
  end, "confirming an immediate quit is accepted")
  local empty = revealViewExpect(emptySession, emptyRound, "an immediate quit can be revealed")
  assertRevealMatchesBoard(empty, BOARDS[0], getView(emptySession))
  local emptyProf = profile(40)
  local emptyReceipt = settleExpect(emptySession, emptyRound, emptyProf, "quit", 0)
  Assert.equal(emptyReceipt.credited, 0, "an immediate quit settled at zero credits nothing")
  Assert.equal(emptyProf.coins, 40, "an immediate quit leaves the wallet alone")
  local emptySettled = revealViewExpect(emptySession, emptyRound, "a settled immediate quit remains revealable")
  assertRevealMatchesBoard(emptySettled, BOARDS[0], getView(emptySession))
  Assert.equal(emptyStream.count, 11, "immediate-quit reveals and settlement draw nothing")
end

-- Terminal reveal is bound to the live round identity and lifecycle: idle,
-- stale, in-play, invalid and closed refusals return a reason, draw
-- nothing, and leave the current round exactly as it was.
function T.terminal_reveal_refuses_idle_stale_invalid_and_closed_rounds()
  local idleStream = placementStream()
  local idleSession = newSession(drawOf(idleStream))
  revealRefusedExpect(idleSession, 1, "revealing before any round is refused")
  Assert.equal(idleStream.count, 0, "an idle reveal refusal draws nothing")

  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId = startRound(session, stream, 0)
  flipExpect(session, roundId, 0, BOARDS[0])
  flipExpect(session, roundId, 2, BOARDS[0])
  expectOk(function()
    return session:toggleMemo(roundId, 1, "one")
  end, "toggling a memo flag before the quit is accepted")
  expectOk(function()
    return session:quit(roundId, true)
  end, "confirming the quit is accepted")
  local terminal = revealViewExpect(session, roundId, "the terminal round can be revealed")
  assertRevealMatchesBoard(terminal, BOARDS[0], getView(session))
  local prof = profile(0)
  settleExpect(session, roundId, prof, "quit", 3)
  Assert.equal(stream.count, 13, "the terminal reveal and settlement draw nothing beyond the flips' suspense draws")

  local nextRoundId = startRound(session, stream, 0)
  Assert.isTrue(nextRoundId ~= roundId, "the next round takes a new identity")
  Assert.equal(stream.count, 24, "the next round draws its selection and placements once")
  local nextSnap = snapshot(getView(session))
  revealRefusedExpect(session, roundId, "revealing a superseded round by its stale identity is refused")
  revealRefusedExpect(session, nextRoundId, "revealing the next round during play is refused")
  revealRefusedExpect(session, nextRoundId + 999, "revealing under an unknown identity is refused")
  revealRefusedExpect(session, nil, "revealing under a missing identity is refused")
  revealRefusedExpect(session, nextRoundId + 0.5, "revealing under a fractional identity is refused")
  Assert.deepEqual(snapshot(getView(session)), nextSnap, "refused reveals leave the current round unchanged")
  Assert.equal(stream.count, 24, "refused reveals draw nothing")

  expectOk(function()
    return session:close()
  end, "closing the session is accepted")
  Assert.equal(stateOf(getView(session)), "idle", "a closed session projects the idle view, not the abandoned round")
  revealRefusedExpect(session, nextRoundId, "revealing after close is refused")
  revealRefusedExpect(session, roundId, "revealing a stale round after close is refused")
  Assert.equal(stateOf(getView(session)), "idle", "closed-session reveal refusals leave the idle view unchanged")
  Assert.equal(stream.count, 24, "closed-session reveal refusals draw nothing")
end

---@param session table
---@param roundId integer
---@param prof table
---@param mode string?
---@return table receipt
local function settleStepExpect(session, roundId, prof, mode)
  local receipt = expectOk(function()
    return session:settle(roundId, prof, mode)
  end, "settling one award step is accepted")
  Assert.isTrue(type(receipt) == "table", "an award step publishes a receipt")
  return receipt
end

-- Incremental settlement grants one coin per step into the live wallet:
-- the receipt's cumulative credit, balance and remainder move together,
-- the round stays unsettled (and unrestartable) until one further step
-- finalizes it with no grant, history lands once, and no step draws.
function T.step_settlement_grants_one_coin_per_tick_and_finalizes_on_the_following_tick()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId = startRound(session, stream, 0)
  playWin(session, roundId, BOARDS[0])
  local prof = profile(100)
  local draws = stream.count
  for tick = 1, 24 do
    local receipt = settleStepExpect(session, roundId, prof, "step")
    Assert.equal(receipt.outcome, "won", "an award step carries the round outcome")
    Assert.equal(receipt.earned, 24, "an award step preserves the full earned payout")
    Assert.equal(receipt.credited, tick, "an award step reports cumulative credit")
    Assert.equal(receipt.balance, 100 + tick, "an award step balance is the live wallet")
    Assert.equal(receipt.remaining, 24 - tick, "an award step reports the unpaid remainder")
    Assert.isFalse(receipt.done, "granting a coin never finalizes the award on the same tick")
    Assert.equal(prof.coins, 100 + tick, "each award step lands in the live wallet")
    Assert.equal(payoutOf(getView(session)), 24 - tick, "the pending payout is the live remainder")
    Assert.equal(stateOf(getView(session)), "won", "a pending award has not settled")
    if tick == 1 then
      expectRefused(function()
        return session:newRound()
      end, "no new round starts while an award is pending")
    end
  end
  Assert.equal(stream.count, draws, "award steps draw nothing")
  local final = settleStepExpect(session, roundId, prof, "step")
  Assert.isTrue(final.done, "the tick after the last coin finalizes the award")
  Assert.equal(final.credited, 24, "finalization credits nothing further")
  Assert.equal(final.balance, 124, "finalization leaves the live wallet alone")
  Assert.equal(final.remaining, 0, "finalization clears the remainder")
  Assert.equal(final.earned, 24, "finalization preserves the earned payout")
  Assert.equal(stateOf(getView(session)), "settled", "finalization settles the round")
  Assert.equal(payoutOf(getView(session)), 0, "settlement retires the pending payout")
  expectRefused(function()
    return session:settle(roundId, prof, "step")
  end, "a finalized award cannot step again")
  expectRefused(function()
    return session:settle(roundId, prof, "finish")
  end, "a finalized award cannot finish again")
  Assert.equal(prof.coins, 124, "the finalized award pays exactly once")
  local _, nextView = startRound(session, stream, 0)
  Assert.equal(nextView.level, 2, "the single history entry advances the next round one level")

  local cappedSession, cappedRound = wonBoard0Session()
  local capped = profile(49998)
  local first = settleStepExpect(cappedSession, cappedRound, capped, "step")
  Assert.equal(first.balance, 49999, "the first capped step lands one fitting coin")
  Assert.equal(first.remaining, 23, "the first capped step leaves the rest unpaid")
  Assert.equal(first.credited, 1, "the first capped step credits one coin")
  Assert.isFalse(first.done, "the first capped step does not finalize")
  local second = settleStepExpect(cappedSession, cappedRound, capped, "step")
  Assert.equal(second.balance, 50000, "the second capped step fills the wallet")
  Assert.equal(second.remaining, 22, "the second capped step leaves the overflow unpaid")
  Assert.equal(second.credited, 2, "the second capped step credits two coins in total")
  Assert.isFalse(second.done, "reaching the cap does not finalize on the granting tick")
  local cappedFinal = settleStepExpect(cappedSession, cappedRound, capped, "step")
  Assert.isTrue(cappedFinal.done, "the tick after the wallet fills finalizes the capped award")
  Assert.equal(cappedFinal.credited, 2, "capped finalization credits nothing beyond the cap")
  Assert.equal(cappedFinal.earned, 24, "capped finalization preserves the earned payout")
  Assert.equal(cappedFinal.remaining, 0, "capped finalization discards the overflow remainder")
  Assert.equal(capped.coins, 50000, "the capped wallet stops at the cap")
  expectRefused(function()
    return cappedSession:settle(cappedRound, capped, "step")
  end, "a finalized capped award cannot step again")
  Assert.equal(capped.coins, 50000, "the finalized capped award pays nothing more")
end

-- Finishing after one step (the skip path) grants the whole fitting
-- remainder at once, including remainders wider than one byte: a payout
-- of 384 credits 384 in total, never a narrowed residue.
function T.finish_after_a_step_grants_the_whole_fitting_remainder()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local climb = {
    { level = 1, boardId = 0 },
    { level = 2, boardId = 10 },
    { level = 3, boardId = 20 },
    { level = 4, boardId = 30 },
  }
  for _, plan in ipairs(climb) do
    playJourneyRound(session, stream, { level = plan.level, boardId = plan.boardId, action = "win", selection = 0 })
  end
  local roundId, view = startRound(session, stream, 0)
  Assert.equal(view.level, 5, "the wide payout round opens at level five")
  playWin(session, roundId, BOARDS[40])
  Assert.equal(payoutOf(getView(session)), 384, "the level-five board earns more than 255 coins")
  local prof = profile(100)
  local first = settleStepExpect(session, roundId, prof, "step")
  Assert.equal(first.credited, 1, "the first step credits one coin of the wide payout")
  Assert.equal(first.balance, 101, "the first step lands in the live wallet")
  Assert.equal(first.remaining, 383, "the first step leaves the wide remainder pending")
  Assert.isFalse(first.done, "the first step of the wide payout does not finalize")
  local finished = settleStepExpect(session, roundId, prof, "finish")
  Assert.isTrue(finished.done, "finishing a stepped award finalizes it")
  Assert.equal(finished.earned, 384, "finishing preserves the full earned payout")
  Assert.equal(finished.credited, 384, "finishing credits the full fitting remainder without narrowing")
  Assert.equal(finished.balance, 484, "finishing lands the whole payout in the live wallet")
  Assert.equal(finished.remaining, 0, "finishing clears the wide remainder")
  Assert.equal(prof.coins, 484, "the wallet holds the whole wide payout")
  expectRefused(function()
    return session:settle(roundId, prof, "finish")
  end, "a finished wide award cannot settle again")
  Assert.equal(prof.coins, 484, "the finished wide award pays exactly once")
end

-- A step refused after partial grants (wrong or invalid profile, unknown
-- mode, stale identity) changes nothing: the granted coins stay live,
-- the remainder stays pending, and a later finish still lands exactly
-- once. Closing after a partial grant likewise never completes it.
function T.a_refused_step_after_partial_grants_changes_no_settlement_state()
  local session, roundId = wonBoard0Session()
  local prof = profile(100)
  local other = profile(0)
  local first = settleStepExpect(session, roundId, prof, "step")
  Assert.equal(first.balance, 101, "the first grant lands before the refusals")
  expectRefused(function()
    return session:settle(roundId, other, "step")
  end, "a step bound to a different profile is refused")
  expectRefused(function()
    return session:settle(roundId, {}, "step")
  end, "a step against an invalid profile is refused")
  expectRefused(function()
    return session:settle(roundId, prof, "bogus")
  end, "an unknown settlement mode is refused")
  expectRefused(function()
    return session:settle(roundId + 999, prof, "step")
  end, "a step under a stale identity is refused")
  Assert.equal(prof.coins, 101, "refused steps grant no further coins")
  Assert.equal(other.coins, 0, "refused steps pay no other profile")
  Assert.equal(payoutOf(getView(session)), 23, "refused steps leave the remainder pending")
  Assert.equal(stateOf(getView(session)), "won", "refused steps do not settle the round")
  local finished = settleStepExpect(session, roundId, prof, "finish")
  Assert.isTrue(finished.done, "a finish after refused steps still finalizes")
  Assert.equal(finished.credited, 24, "the finish credits the earned payout exactly once")
  Assert.equal(finished.balance, 124, "the finish lands in the original wallet")
  Assert.equal(prof.coins, 124, "the refused steps consumed no part of the award")
  expectRefused(function()
    return session:settle(roundId, prof, "finish")
  end, "the finished award cannot settle again after refused steps")
  Assert.equal(prof.coins, 124, "nothing more is paid after the finish")

  local closedSession, closedRound = wonBoard0Session()
  local closedProf = profile(100)
  settleStepExpect(closedSession, closedRound, closedProf, "step")
  Assert.equal(closedProf.coins, 101, "the closed session keeps its first grant")
  expectOk(function()
    return closedSession:close()
  end, "closing a session mid-award is accepted")
  expectRefused(function()
    return closedSession:settle(closedRound, closedProf, "finish")
  end, "a closed session finishes no pending award")
  expectRefused(function()
    return closedSession:settle(closedRound, closedProf, "step")
  end, "a closed session steps no pending award")
  Assert.equal(closedProf.coins, 101, "closing grants none of the remaining award")
end

-- The suspense draw belongs to the flip itself: revealing a card whose
-- row and column both hold a Voltorb consumes exactly one draw under
-- the suspense label before the reveal, and a flip whose row or
-- column is Voltorb-free draws nothing. A direct model consumer must
-- reproduce the retail draw stream without the presentation layer.
function T.flip_consumes_the_suspense_draw_when_both_axes_hold_voltorbs()
  local stream = placementStream()
  local labels = {}
  local session = newSession(function(label)
    labels[#labels + 1] = label
    return stream.draw(label)
  end)
  local roundId = startRound(session, stream, 0)
  local before = stream.count
  local labelCount = #labels
  flipExpect(session, roundId, 0, BOARDS[0])
  Assert.equal(stream.count - before, 1, "board 0 card 0 sits in a Voltorb row and column: one suspense draw")
  Assert.equal(labels[labelCount + 1], "voltorb_flip.suspense", "the flip draw carries the suspense label")
  before = stream.count
  flipExpect(session, roundId, 7, BOARDS[0])
  Assert.equal(stream.count - before, 0, "board 0 card 7 sits in a Voltorb-free row: no suspense draw")
end

-- A closed session projects the idle zero view, never the abandoned
-- round: teardown is not a retail reset, but nothing playable may
-- remain visible through a dead session.
function T.closed_session_projects_the_idle_view()
  local stream = placementStream()
  local session = newSession(drawOf(stream))
  local roundId = startRound(session, stream, 0)
  flipExpect(session, roundId, 0, BOARDS[0])
  expectOk(function()
    return session:close()
  end, "closing a live session is accepted")
  local view = getView(session)
  Assert.equal(stateOf(view), "idle", "a closed session reads idle, not the abandoned round")
  Assert.equal(payoutOf(view), 0, "a closed session carries no pending payout")
  Assert.equal(#view.cards, 0, "a closed session exposes no cards")
  Assert.equal(rowsOf(view)[1].points, 0, "a closed session zeroes the row hints")
end

-- History entries carry the level the round was played at, matching
-- the source RoundSummary fields the level-gain calculation reads.
function T.history_entries_carry_the_round_level()
  local session, roundId = wonBoard0Session()
  local prof = profile(0)
  settleExpect(session, roundId, prof, "won", 24)
  local found = nil
  for _, entry in ipairs(session._history) do
    if type(entry) == "table" and entry.outcome == "won" then
      found = entry
    end
  end
  Assert.isTrue(found ~= nil, "the settled round lands in history")
  Assert.equal(found.level, 1, "the history entry records the level the round was played at")
  Assert.equal(found.boardId, 0, "the history entry records the board")
  Assert.equal(found.cardsFlipped, 4, "the history entry records the safe reveal count")
end

-- Every board id rejects a generation whose free-multiplier counts
-- reach its configured bounds and accepts the boundary generation
-- just below them: both bound fields of sBoardConfigs are pinned
-- behaviorally for all eighty ids, not only the counts.
function T.every_board_id_enforces_its_free_multiplier_bounds()
  local function placementsFor(config, bounds, kind)
    local voltorbs, twos, threes = config[1], config[2], config[3]
    local perRowCol, total = bounds[1], bounds[2]
    -- Voltorb cells cover every column inside the Voltorb rows
    -- first, so every Voltorb row and column holds a Voltorb:
    -- multipliers placed in those rows are never free, and only
    -- the free-row placements count. Boards whose remaining
    -- multipliers cannot all hide in three Voltorb rows leave only
    -- row 0 free; the rest leave rows 0 and 1 free.
    local firstVoltorbRow = (voltorbs > 10 or (twos + threes) - (total - 1) > 15 - voltorbs) and 1 or 2
    local voltorbCells = {}
    for col = 0, 4 do
      voltorbCells[#voltorbCells + 1] = (firstVoltorbRow + col % (5 - firstVoltorbRow)) * 5 + col
    end
    for row = firstVoltorbRow, 4 do
      for col = 0, 4 do
        local cardId = row * 5 + col
        local seen = false
        for _, existing in ipairs(voltorbCells) do
          seen = seen or existing == cardId
        end
        if not seen then
          voltorbCells[#voltorbCells + 1] = cardId
        end
      end
    end
    local voltorbPositions = {}
    for index = 1, voltorbs do
      voltorbPositions[index] = voltorbCells[index]
    end
    local used = {}
    for _, cardId in ipairs(voltorbPositions) do
      used[cardId] = true
    end
    local freePositions = {}
    if firstVoltorbRow == 1 then
      -- One free row: the free count is also the per-row count, so
      -- the boundary generation sits just below both bounds and
      -- the rejected generation reaches the per-row bound.
      local count = kind == "accept" and math.min(perRowCol, total) - 1 or perRowCol
      for col = 0, count - 1 do
        freePositions[#freePositions + 1] = col
      end
    elseif kind == "accept" then
      local row0 = math.min(perRowCol, total) - 1
      local row1 = (total - 1) - row0
      for col = 0, row0 - 1 do
        freePositions[#freePositions + 1] = col
      end
      for col = row0, row0 + row1 - 1 do
        freePositions[#freePositions + 1] = 5 + col
      end
    else
      for col = 0, perRowCol - 1 do
        freePositions[#freePositions + 1] = col
      end
      for col = 0, math.max(0, total - perRowCol) - 1 do
        freePositions[#freePositions + 1] = 5 + col
      end
    end
    local restPositions = {}
    for row = firstVoltorbRow, 4 do
      for col = 0, 4 do
        local cardId = row * 5 + col
        if not used[cardId] then
          restPositions[#restPositions + 1] = cardId
        end
      end
    end
    local multiplierPositions = {}
    for _, cardId in ipairs(freePositions) do
      multiplierPositions[#multiplierPositions + 1] = cardId
      used[cardId] = true
    end
    for _, cardId in ipairs(restPositions) do
      if #multiplierPositions >= twos + threes then
        break
      end
      multiplierPositions[#multiplierPositions + 1] = cardId
    end
    Assert.equal(#multiplierPositions, twos + threes, "the crafted generation places every multiplier")
    local faces = {}
    for cardId = 0, 24 do
      faces[cardId + 1] = 1
    end
    for _, cardId in ipairs(voltorbPositions) do
      faces[cardId + 1] = 0
    end
    local twoPositions, threePositions = {}, {}
    for index, cardId in ipairs(multiplierPositions) do
      if index <= twos then
        twoPositions[#twoPositions + 1] = cardId
        faces[cardId + 1] = 2
      else
        threePositions[#threePositions + 1] = cardId
        faces[cardId + 1] = 3
      end
    end
    return voltorbPositions, twoPositions, threePositions, faces
  end
  local function queueFor(selection, placements)
    local queue = { selection }
    for _, group in ipairs(placements) do
      for _, cardId in ipairs(group) do
        queue[#queue + 1] = cardId
      end
    end
    return queue
  end
  local function sessionAtLevel(level)
    local inner = placementStream()
    local stream = { count = 0, queue = nil, overdrawn = false }
    function stream.draw(label)
      checkLabel(label)
      stream.count = stream.count + 1
      if stream.queue ~= nil then
        local value = stream.queue[1]
        Assert.isTrue(value ~= nil, "the bounds generation queue is not exhausted early")
        table.remove(stream.queue, 1)
        return value
      end
      return inner.draw(label)
    end
    function stream.beginRound(selection)
      inner.beginRound(selection)
    end
    local session = newSession(drawOf(stream))
    if level == 8 then
      for climb = 1, 4 do
        playJourneyRound(session, stream, { level = climb, boardId = (climb - 1) * 10, action = "win", selection = 0 })
      end
      for _ = 1, 5 do
        playJourneyRound(session, stream, { level = 5, boardId = 42, action = "quit", safe = 8, selection = 20 })
      end
      return session, stream
    end
    for climb = 1, level - 1 do
      playJourneyRound(session, stream, { level = climb, boardId = (climb - 1) * 10, action = "win", selection = 0 })
    end
    return session, stream
  end
  for level = 1, 8 do
    for position = 0, 9 do
      local boardId = (level - 1) * 10 + position
      local config = CONFIGS[boardId + 1]
      local bounds = BOUNDS[boardId + 1]
      Assert.isTrue(type(config) == "table" and type(bounds) == "table", "board " .. boardId .. " carries its fixture")
      local acceptV, acceptT, acceptS, acceptFaces = placementsFor(config, bounds, "accept")
      local rejectV, rejectT, rejectS = placementsFor(config, bounds, "reject")
      local selection = position * 10 + 5
      local placements = config[1] + config[2] + config[3]
      local session, stream = sessionAtLevel(level)
      stream.queue = queueFor(selection, { acceptV, acceptT, acceptS })
      local before = stream.count
      local _, view = roundParts(session:newRound())
      Assert.equal(stream.count - before, placements + 1, "board " .. boardId .. " accepts the boundary generation")
      Assert.equal(#stream.queue, 0, "board " .. boardId .. " consumes exactly the boundary generation")
      assertHints(view, acceptFaces)
      expectOk(function()
        return session:quit(view.roundId, true)
      end, "the boundary round settles for the next case")
      settleExpect(session, view.roundId, profile(0), "quit", 0)
      local rejectedSession, rejectedStream = sessionAtLevel(level)
      rejectedStream.queue = queueFor(selection, { rejectV, rejectT, rejectS, acceptV, acceptT, acceptS })
      before = rejectedStream.count
      local _, rejectedView = roundParts(rejectedSession:newRound())
      Assert.equal(
        rejectedStream.count - before,
        2 * placements + 1,
        "board " .. boardId .. " regenerates past its free-multiplier bounds"
      )
      Assert.equal(#rejectedStream.queue, 0, "board " .. boardId .. " consumes the rejected and boundary generations")
      assertHints(rejectedView, acceptFaces)
    end
  end
end

return { tests = T }
