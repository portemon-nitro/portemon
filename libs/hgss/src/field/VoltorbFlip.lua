-- The Voltorb Flip session rules: the source board configurations and
-- cumulative selection, bounded board generation and free-multiplier
-- retry, the five-round history behind level progression, memo and reveal
-- play, and exactly-once coin settlement through the live player profile.
-- The caller supplies the source-width draw stream; reads, memo work
-- and settlement never draw, but a flip whose row and column both
-- hold a Voltorb burns the one source suspense draw inside flip
-- itself, so direct model consumers reproduce the retail draw
-- stream. No board state is persisted (src/voltorb_flip/
-- voltorb_flip_game.c VoltorbFlipGameState_*; the memo flags are
-- MEMO_VOLTORB/MEMO_ONE/MEMO_TWO/MEMO_THREE from src/voltorb_flip/
-- voltorb_flip.c). Pure domain module: no love dependency.

local PlayerData = require("libs.hgss.src.save.PlayerData")

---@class VoltorbFlipRound
---@field id integer
---@field boardId integer
---@field level integer display level 1..8
---@field faces integer[] 25 card values 0..3 in row-major order (0 is a Voltorb)
---@field flipped boolean[]
---@field memoBits integer[]
---@field payout integer the unpaid remainder once an award is paying out
---@field award { earned: integer, credited: integer, profile: table<string, unknown> }? partial settlement progress
---@field maxPayout integer
---@field cardsFlipped integer safe reveals only; the Voltorb that ends a round is not counted
---@field state string playing|won|lost|quit|settled

---@class VoltorbFlip
---@field private _draw fun(label: string): integer
---@field private _closed boolean
---@field private _roundCounter integer
---@field private _round VoltorbFlipRound?
---@field private _history { outcome: string, cardsFlipped: integer, boardId: integer, level: integer }[]
---@field private _historyHead integer zero-based index of the next history slot
local VoltorbFlip = {}
VoltorbFlip.__index = VoltorbFlip

local MAX_PAYOUT = 50000
local BOARD_SIDE = 5
local CARD_COUNT = 25
local MAX_GENERATIONS = 1000
local MAX_PLACEMENT_ATTEMPTS = 100

-- Board configurations in source board-id order: voltorb count, two count,
-- three count, the free-multiplier row/column bound and the free-multiplier
-- total bound (src/voltorb_flip/voltorb_flip_game.c sBoardConfigs). Each
-- level owns ten consecutive ids and budgets increase for later ids.
local BOARD_CONFIGS = {
  { 6, 3, 1, 3, 3 },
  { 6, 0, 3, 2, 2 },
  { 6, 5, 0, 3, 4 },
  { 6, 2, 2, 3, 3 },
  { 6, 4, 1, 3, 4 },
  { 6, 3, 1, 3, 3 },
  { 6, 0, 3, 2, 2 },
  { 6, 5, 0, 3, 4 },
  { 6, 2, 2, 3, 3 },
  { 6, 4, 1, 3, 4 },
  { 7, 1, 3, 2, 3 },
  { 7, 6, 0, 3, 4 },
  { 7, 3, 2, 2, 3 },
  { 7, 0, 4, 2, 3 },
  { 7, 5, 1, 3, 4 },
  { 7, 1, 3, 2, 2 },
  { 7, 6, 0, 3, 3 },
  { 7, 3, 2, 2, 2 },
  { 7, 0, 4, 2, 2 },
  { 7, 5, 1, 3, 3 },
  { 8, 2, 3, 2, 3 },
  { 8, 7, 0, 3, 4 },
  { 8, 4, 2, 3, 4 },
  { 8, 1, 4, 2, 3 },
  { 8, 6, 1, 4, 3 },
  { 8, 2, 3, 2, 2 },
  { 8, 7, 0, 3, 3 },
  { 8, 4, 2, 3, 3 },
  { 8, 1, 4, 2, 2 },
  { 8, 6, 1, 3, 3 },
  { 8, 3, 3, 4, 3 },
  { 8, 0, 5, 2, 3 },
  { 10, 8, 0, 4, 5 },
  { 10, 5, 2, 3, 4 },
  { 10, 2, 4, 3, 4 },
  { 8, 3, 3, 3, 3 },
  { 8, 0, 5, 2, 2 },
  { 10, 8, 0, 4, 4 },
  { 10, 5, 2, 3, 3 },
  { 10, 2, 4, 3, 3 },
  { 10, 7, 1, 4, 5 },
  { 10, 4, 3, 3, 4 },
  { 10, 1, 5, 3, 4 },
  { 10, 9, 0, 4, 5 },
  { 10, 6, 2, 4, 5 },
  { 10, 7, 1, 4, 4 },
  { 10, 4, 3, 3, 3 },
  { 10, 1, 5, 3, 3 },
  { 10, 9, 0, 4, 4 },
  { 10, 6, 2, 4, 4 },
  { 10, 3, 4, 3, 4 },
  { 10, 0, 6, 3, 4 },
  { 10, 8, 1, 4, 5 },
  { 10, 5, 3, 4, 5 },
  { 10, 2, 5, 3, 4 },
  { 10, 3, 4, 3, 3 },
  { 10, 0, 6, 3, 3 },
  { 10, 8, 1, 4, 4 },
  { 10, 5, 3, 4, 4 },
  { 10, 2, 5, 3, 3 },
  { 10, 7, 2, 4, 5 },
  { 10, 4, 4, 4, 5 },
  { 13, 1, 6, 3, 4 },
  { 13, 9, 1, 5, 6 },
  { 10, 6, 3, 4, 5 },
  { 10, 7, 2, 4, 4 },
  { 10, 4, 4, 4, 4 },
  { 13, 1, 6, 3, 3 },
  { 13, 9, 1, 5, 5 },
  { 10, 6, 3, 4, 4 },
  { 10, 0, 7, 3, 4 },
  { 10, 8, 2, 5, 6 },
  { 10, 5, 4, 4, 5 },
  { 10, 2, 6, 4, 5 },
  { 10, 7, 3, 5, 6 },
  { 10, 0, 7, 3, 3 },
  { 10, 8, 2, 5, 5 },
  { 10, 5, 4, 4, 4 },
  { 10, 2, 6, 4, 4 },
  { 10, 7, 3, 5, 5 },
}

-- Memo flags in source bit order.
local MEMO_BITS = { voltorb = 1, one = 2, two = 4, three = 8 }

-- The cumulative selection threshold for one board id at a display level:
-- the level's own ten ids carry 10, 20, ..., 100 in order and every other
-- id carries 0 (src/voltorb_flip/voltorb_flip_game.c sBoardIdDistribution,
-- indexed by the reversed internal level).
---@param displayLevel integer
---@param boardId integer zero-based
---@return integer
local function distributionThreshold(displayLevel, boardId)
  local offset = (displayLevel - 1) * 10
  if boardId < offset or boardId > offset + 9 then
    return 0
  end
  return (boardId - offset + 1) * 10
end

---@param draw fun(label: string): integer the source-width draw from the caller
---@return VoltorbFlip
function VoltorbFlip.new(draw)
  assert(type(draw) == "function", "a Voltorb Flip session starts from the caller's source draw")
  local history = {}
  for index = 1, 5 do
    history[index] = { outcome = "none", cardsFlipped = 0, boardId = 0, level = 1 }
  end
  return setmetatable({
    _draw = draw,
    _closed = false,
    _roundCounter = 0,
    _round = nil,
    _history = history,
    _historyHead = 0,
  }, VoltorbFlip)
end

---@param label string
---@return integer
function VoltorbFlip:_drawValue(label)
  local value = self._draw(label)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 0xFFFFFFFF,
    "the caller's source draw returns a full-width unsigned integer"
  )
  return value
end

-- The most recent history entry, mirroring the ring's head-minus-one read.
---@return { outcome: string, cardsFlipped: integer, boardId: integer, level: integer }
function VoltorbFlip:_historyTop()
  local topIndex = self._historyHead == 0 and 5 or self._historyHead
  return self._history[topIndex]
end

-- The next display level from the settled history, following
-- CalcNextLevel: a level-8-board win and five non-lost rounds of eight or
-- more safe reveals from a level-5-or-higher board both reach level 8,
-- otherwise wins climb and safe-reveal counts hold one level at a time.
---@return integer display level 1..8
function VoltorbFlip:_nextLevel()
  local previous = self:_historyTop()
  local won = previous.outcome == "won"
  if won and previous.boardId >= 70 then
    return 8
  end
  if previous.boardId >= 40 then
    local sustained = true
    for _, entry in ipairs(self._history) do
      if entry.cardsFlipped < 8 or entry.outcome == "lost" then
        sustained = false
        break
      end
    end
    if sustained then
      return 8
    end
  end
  if (previous.boardId >= 60 and previous.cardsFlipped >= 7) or (previous.boardId >= 50 and won) then
    return 7
  end
  if (previous.boardId >= 50 and previous.cardsFlipped >= 6) or (previous.boardId >= 40 and won) then
    return 6
  end
  if (previous.boardId >= 40 and previous.cardsFlipped >= 5) or (previous.boardId >= 30 and won) then
    return 5
  end
  if (previous.boardId >= 30 and previous.cardsFlipped >= 4) or (previous.boardId >= 20 and won) then
    return 4
  end
  if (previous.boardId >= 20 and previous.cardsFlipped >= 3) or (previous.boardId >= 10 and won) then
    return 3
  end
  if (previous.boardId >= 10 and previous.cardsFlipped >= 2) or won then
    return 2
  end
  return 1
end

---@param displayLevel integer
---@return integer zero-based board id
function VoltorbFlip:_selectBoardId(displayLevel)
  local roll = self:_drawValue("voltorb_flip.board_selection") % 100
  for boardId = 0, 79 do
    if roll < distributionThreshold(displayLevel, boardId) then
      return boardId
    end
  end
  error("board selection found no board for the roll", 0)
end

-- Places one card kind onto the one-valued cards only. The collision
-- counter is cumulative within the call and bounds it at 100 collisions.
---@param faces integer[]
---@param face integer
---@param count integer
---@param label string
local function placeCards(self, faces, face, count, label)
  local attempts = 0
  local placed = 0
  while placed < count do
    local cardId = self:_drawValue(label) % CARD_COUNT
    if faces[cardId + 1] == 1 then
      faces[cardId + 1] = face
      placed = placed + 1
    else
      attempts = attempts + 1
      if attempts >= MAX_PLACEMENT_ATTEMPTS then
        break
      end
    end
  end
end

-- Whether the generated board must be regenerated: a free multiplier is a
-- multiplier card in a row or column holding no Voltorb, and reaching
-- either configured bound rejects the board.
---@param faces integer[]
---@param config integer[]
---@return boolean
local function mustRegenerate(faces, config)
  local voltorbsPerRow = { 0, 0, 0, 0, 0 }
  local voltorbsPerCol = { 0, 0, 0, 0, 0 }
  for index, face in ipairs(faces) do
    if face == 0 then
      local offset = index - 1
      voltorbsPerRow[math.floor(offset / 5) + 1] = voltorbsPerRow[math.floor(offset / 5) + 1] + 1
      voltorbsPerCol[(offset % 5) + 1] = voltorbsPerCol[(offset % 5) + 1] + 1
    end
  end
  local freePerRow = { 0, 0, 0, 0, 0 }
  local freePerCol = { 0, 0, 0, 0, 0 }
  local freeTotal = 0
  for index, face in ipairs(faces) do
    if face == 2 or face == 3 then
      local offset = index - 1
      local row = math.floor(offset / 5) + 1
      local col = (offset % 5) + 1
      if voltorbsPerRow[row] == 0 or voltorbsPerCol[col] == 0 then
        freePerRow[row] = freePerRow[row] + 1
        freePerCol[col] = freePerCol[col] + 1
        freeTotal = freeTotal + 1
      end
    end
  end
  if config[5] <= freeTotal then
    return true
  end
  for axis = 1, 5 do
    if config[4] <= freePerRow[axis] or config[4] <= freePerCol[axis] then
      return true
    end
  end
  return false
end

-- Builds one board for the configuration: every card starts at one, then
-- Voltorbs, twos and threes are placed in that order, regenerating the
-- whole board while the free-multiplier retry fires, bounded at 1000
-- generations with the last board kept as the bounded fallback.
---@param boardId integer
---@return integer[] faces
function VoltorbFlip:_generateBoard(boardId)
  local config = BOARD_CONFIGS[boardId + 1]
  local faces = {}
  for _ = 1, MAX_GENERATIONS do
    for index = 1, CARD_COUNT do
      faces[index] = 1
    end
    placeCards(self, faces, 0, config[1], "voltorb_flip.place_voltorb")
    placeCards(self, faces, 2, config[2], "voltorb_flip.place_two")
    placeCards(self, faces, 3, config[3], "voltorb_flip.place_three")
    if not mustRegenerate(faces, config) then
      break
    end
  end
  return faces
end

---@param faces integer[]
---@return integer capped product of the safe faces
local function boardMaxPayout(faces)
  local payout = 1
  for _, face in ipairs(faces) do
    if face ~= 0 then
      payout = payout * face
    end
  end
  return math.min(MAX_PAYOUT, payout)
end

-- The detached public view of the current round: hints derive from the
-- final board, faces show only on revealed cards, and the pending payout
-- reads zero outside play and after settlement.
---@return table<string, unknown>
function VoltorbFlip:view()
  local rows = {}
  local cols = {}
  for axis = 1, BOARD_SIDE do
    rows[axis] = { points = 0, voltorbs = 0 }
    cols[axis] = { points = 0, voltorbs = 0 }
  end
  local cards = {}
  -- A closed session is retired, not mid-round: it projects the idle
  -- zero view and never the abandoned round (close is host teardown,
  -- not the retail reset, which also pushes history).
  local round = self._round
  if self._closed then
    round = nil
  end
  if round ~= nil then
    for offset = 0, CARD_COUNT - 1 do
      local face = round.faces[offset + 1]
      local row = math.floor(offset / 5) + 1
      local col = (offset % 5) + 1
      rows[row].points = rows[row].points + face
      cols[col].points = cols[col].points + face
      if face == 0 then
        rows[row].voltorbs = rows[row].voltorbs + 1
        cols[col].voltorbs = cols[col].voltorbs + 1
      end
      local bits = round.memoBits[offset + 1]
      local card = {
        flipped = round.flipped[offset + 1],
        memo = {
          voltorb = bits % 2 >= 1,
          one = math.floor(bits / 2) % 2 == 1,
          two = math.floor(bits / 4) % 2 == 1,
          three = math.floor(bits / 8) % 2 == 1,
        },
      }
      if round.flipped[offset + 1] then
        card.face = face
      end
      cards[offset + 1] = card
    end
  end
  return {
    level = round ~= nil and round.level or self:_nextLevel(),
    roundId = round ~= nil and round.id or self._roundCounter,
    state = round ~= nil and round.state or "idle",
    payout = round ~= nil and round.payout or 0,
    rows = rows,
    cols = cols,
    cards = cards,
  }
end

---@param reason string
---@return boolean, string
local function refuse(reason)
  return false, reason
end

---@param roundId integer
---@return string?
function VoltorbFlip:_liveRoundRefusal(roundId)
  if self._closed then
    return "the session is closed"
  end
  local round = self._round
  if round == nil then
    return "no round is in progress"
  end
  if roundId ~= round.id then
    return "stale round identity"
  end
  return nil
end

---@param cardId unknown
---@return boolean
local function isCardId(cardId)
  return type(cardId) == "number" and cardId % 1 == 0 and cardId >= 0 and cardId < CARD_COUNT
end

-- Starts the next round once the previous one is settled (or closed by a
-- fresh session): one selection draw and the bounded board generation.
-- The full-wallet launch gate lives in the caller, which owns the
-- profile; the model itself never refuses a round on balance.
---@return integer|boolean roundId, table<string, unknown>|string view
function VoltorbFlip:newRound()
  if self._closed then
    return refuse("the session is closed")
  end
  if self._round ~= nil and self._round.state ~= "settled" then
    return refuse("the current round has not been settled")
  end
  local level = self:_nextLevel()
  local boardId = self:_selectBoardId(level)
  local faces = self:_generateBoard(boardId)
  self._roundCounter = self._roundCounter + 1
  local flipped = {}
  local memoBits = {}
  for index = 1, CARD_COUNT do
    flipped[index] = false
    memoBits[index] = 0
  end
  self._round = {
    id = self._roundCounter,
    boardId = boardId,
    level = level,
    faces = faces,
    flipped = flipped,
    memoBits = memoBits,
    payout = 0,
    maxPayout = boardMaxPayout(faces),
    cardsFlipped = 0,
    state = "playing",
  }
  return self._round.id, self:view()
end

-- Reveals one card: a safe face clears the card memo, counts toward the
-- history and multiplies the payout (the first face sets it), winning at
-- the board maximum; a Voltorb loses the round without award or count.
---@param roundId integer
---@param cardId integer zero-based 0..24
---@return table<string, unknown>|boolean, string? reason
function VoltorbFlip:flip(roundId, cardId)
  local refusal = self:_liveRoundRefusal(roundId)
  if refusal ~= nil then
    return false, refusal
  end
  local round = self._round
  assert(round ~= nil)
  if round.state ~= "playing" then
    return refuse("the round is not in play")
  end
  if not isCardId(cardId) then
    return refuse("invalid card identity")
  end
  local index = cardId + 1
  if round.flipped[index] then
    return refuse("the card is already revealed")
  end
  -- The suspense burn: one source draw when the card's row and column
  -- both hold at least one Voltorb, consumed before the reveal (the
  -- presentation decides its fanfare from the same hints).
  local row, col = math.floor(cardId / BOARD_SIDE), cardId % BOARD_SIDE
  local rowVoltorbs, colVoltorbs = 0, 0
  for offset = 1, CARD_COUNT do
    if round.faces[offset] == 0 then
      if math.floor((offset - 1) / BOARD_SIDE) == row then
        rowVoltorbs = rowVoltorbs + 1
      end
      if (offset - 1) % BOARD_SIDE == col then
        colVoltorbs = colVoltorbs + 1
      end
    end
  end
  if rowVoltorbs >= 1 and colVoltorbs >= 1 then
    self:_drawValue("voltorb_flip.suspense")
  end
  round.flipped[index] = true
  round.memoBits[index] = 0
  local face = round.faces[index]
  if face == 0 then
    round.payout = 0
    round.state = "lost"
  else
    round.cardsFlipped = round.cardsFlipped + 1
    if round.payout == 0 then
      round.payout = face
    else
      round.payout = math.min(MAX_PAYOUT, round.payout * face)
    end
    if round.payout == round.maxPayout then
      round.state = "won"
    end
  end
  return self:view()
end

-- Toggles one memo flag on an unrevealed card; memo work never draws,
-- pays, or changes counters.
---@param roundId integer
---@param cardId integer zero-based 0..24
---@param flag string voltorb|one|two|three
---@return table<string, unknown>|boolean, string? reason
function VoltorbFlip:toggleMemo(roundId, cardId, flag)
  local refusal = self:_liveRoundRefusal(roundId)
  if refusal ~= nil then
    return false, refusal
  end
  local round = self._round
  assert(round ~= nil)
  if round.state ~= "playing" then
    return refuse("the round is not in play")
  end
  if not isCardId(cardId) then
    return refuse("invalid card identity")
  end
  local bit = MEMO_BITS[flag]
  if bit == nil then
    return refuse("unknown memo flag")
  end
  local index = cardId + 1
  if round.flipped[index] then
    return refuse("a revealed card carries no memo")
  end
  local bits = round.memoBits[index]
  if bits % (bit * 2) >= bit then
    round.memoBits[index] = bits - bit
  else
    round.memoBits[index] = bits + bit
  end
  return self:view()
end

-- Ends the round by the player's decision: a declined quit leaves play
-- untouched, a confirmed quit carries the earned payout to settlement.
---@param roundId integer
---@param confirmed boolean
---@return table<string, unknown>|boolean, string? reason
function VoltorbFlip:quit(roundId, confirmed)
  local refusal = self:_liveRoundRefusal(roundId)
  if refusal ~= nil then
    return false, refusal
  end
  local round = self._round
  assert(round ~= nil)
  if round.state ~= "playing" then
    return refuse("the round is not in play")
  end
  if type(confirmed) ~= "boolean" then
    return refuse("the quit decision must be confirmed or declined")
  end
  if confirmed then
    round.state = "quit"
  end
  return self:view()
end

-- The detached full-board view of a finished round for the terminal
-- reveal: every card carries its face while flipped and memo flags stay
-- as gameplay history, and the authoritative board is never touched.
---@param roundId integer
---@return table<string, unknown>|boolean, string? reason
function VoltorbFlip:revealView(roundId)
  local refusal = self:_liveRoundRefusal(roundId)
  if refusal ~= nil then
    return false, refusal
  end
  local round = self._round
  assert(round ~= nil)
  if round.state == "playing" then
    return refuse("the round is not finished")
  end
  local revealed = self:view()
  for index = 1, CARD_COUNT do
    revealed.cards[index].face = round.faces[index]
  end
  return revealed
end

-- Settles a terminal round exactly once. The default finish mode credits
-- the fitting remainder in one call (a loss earns nothing); step mode pays
-- one coin per call into the live wallet, leaves the unpaid remainder in
-- the round payout, and finalizes on a later call that grants nothing.
-- Either way the fitting part goes through the profile coin owner, the
-- history entry lands once on finalization, and the receipt reports the
-- cumulative credit, the live balance, and the remaining payout.
---@param roundId integer
---@param profile table<string, unknown>
---@param mode string? nil or "finish" for one-call settlement, "step" for one coin
---@return { outcome: string, earned: integer, credited: integer, balance: integer, remaining: integer, done: boolean }|boolean, string? reason
function VoltorbFlip:settle(roundId, profile, mode)
  local refusal = self:_liveRoundRefusal(roundId)
  if refusal ~= nil then
    return false, refusal
  end
  local round = self._round
  assert(round ~= nil)
  if round.state ~= "won" and round.state ~= "lost" and round.state ~= "quit" then
    return refuse("only a finished round settles")
  end
  if mode ~= nil and mode ~= "finish" and mode ~= "step" then
    return refuse("unknown settlement mode")
  end
  local award = round.award
  if award ~= nil and award.profile ~= profile then
    return refuse("the award is bound to a different profile")
  end
  local balanceOk, balance = pcall(PlayerData.validateCoinBalance, profile)
  if not balanceOk then
    return refuse("the profile carries no valid coin balance")
  end
  local earned = award ~= nil and award.earned or (round.state == "lost" and 0 or round.payout)
  local credited = award ~= nil and award.credited or 0
  local remaining = round.payout
  if mode == "step" and remaining > 0 and balance < PlayerData.MAX_COINS then
    if not PlayerData.giveCoins(profile, 1) then
      return refuse("the coin grant was refused")
    end
    credited = credited + 1
    remaining = remaining - 1
    round.payout = remaining
    round.award = { earned = earned, credited = credited, profile = profile }
    return {
      outcome = round.state,
      earned = earned,
      credited = credited,
      balance = PlayerData.coinBalance(profile),
      remaining = remaining,
      done = false,
    }
  end
  -- Deliberate deviation from the retail bulk path: Coins_Add wraps
  -- its u16 sum before capping, but the fitting grant here caps at
  -- the wallet maximum. Reachable retail sums stay below the wrap
  -- (balances below 50000 plus board payouts of at most 3456), so
  -- only the unwrapped cap is observable in ordinary play.
  local fitting = math.min(remaining, PlayerData.MAX_COINS - balance)
  if fitting > 0 and not PlayerData.giveCoins(profile, fitting) then
    return refuse("the coin grant was refused")
  end
  credited = credited + fitting
  local outcome = round.state
  self._history[self._historyHead + 1] = {
    outcome = outcome,
    cardsFlipped = round.cardsFlipped,
    boardId = round.boardId,
    level = round.level,
  }
  self._historyHead = (self._historyHead + 1) % 5
  round.state = "settled"
  round.payout = 0
  round.award = nil
  return {
    outcome = outcome,
    earned = earned,
    credited = credited,
    balance = PlayerData.coinBalance(profile),
    remaining = 0,
    done = true,
  }
end

-- Retires the session without creating an award; a closed session takes
-- no further actions. Closing mid-award abandons the unpaid remainder:
-- finishing an in-flight award before close is the host's teardown
-- duty, not the model's (retail has no mid-award exit at all).
---@return boolean
function VoltorbFlip:close()
  self._closed = true
  if self._round ~= nil then
    self._round.award = nil
  end
  return true
end

return VoltorbFlip
