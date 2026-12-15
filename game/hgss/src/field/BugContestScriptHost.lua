-- The script-side bug-catching contest service (ScrCmd_BugContestAction,
-- ScrCmd_BufferBugContestWinner, ScrCmd_JudgeBugContest,
-- ScrCmd_BufferBugContestMonNick, ScrCmd_BugContestGetTimeLeft,
-- ScrCmd_IsBugContestantRegistered): native action dispatch into the
-- runtime admission boundary, contestant queries over the live
-- session, winner buffer formatting from judged records, the native
-- judging identities, the held-mon nickname buffer, and the time-left
-- reading. Formatting only; every contest rule stays in the session.

---@class BugContestScriptHost
---@field private _runtime table<string, unknown> borrowed live field runtime
---@field private _packedNameReverse table<integer, string>? memoized charmap reversal for packed trainer names
---@field private _packedNameCharmap table<string, integer>? charmap table the reversal was built from
local BugContestScriptHost = {}
BugContestScriptHost.__index = BugContestScriptHost

-- The native trainer classes behind the ten source contestant
-- identities (sBugContestOpponentClasses), keyed by contestant id.
local OPPONENT_CLASS_NATIVE_IDS = {
  [0] = 6,
  [1] = 6,
  [2] = 25,
  [3] = 20,
  [4] = 6,
  [5] = 4,
  [6] = 5,
  [7] = 6,
  [8] = 2,
  [9] = 60,
}

local CONTESTANT_NAME_BANK = 246
local CONTESTANT_NAME_MESSAGE_BASE = 78
local TRAINER_CLASS_BANK = 730
local SPECIES_NAME_BANK = 237

---@param runtime table<string, unknown> live field runtime owning the contest slot
---@return BugContestScriptHost
function BugContestScriptHost.new(runtime)
  assert(type(runtime) == "table", "the contest script host requires the field runtime")
  return setmetatable({ _runtime = runtime }, BugContestScriptHost)
end

---@return table<string, unknown>? the live contest session owner, nil outside custody
function BugContestScriptHost:_contest()
  local contest = self._runtime.bugContest
  if contest ~= nil then
    assert(type(contest) == "table", "contest script commands require the contest session owner")
  end
  return contest --[[@as table<string, unknown>?]]
end

---@return table<string, unknown>? the mon catalog behind species facts
function BugContestScriptHost:_monCatalog()
  local runtime = self._runtime
  if type(runtime.monCatalog) == "table" then
    return runtime.monCatalog
  end
  local mons = runtime.monService
  if type(mons) == "table" and type(mons.catalog) == "function" then
    return mons:catalog()
  end
  return nil
end

---@return table<string, unknown> the item catalog behind native item identities
function BugContestScriptHost:_itemCatalog()
  local runtime = self._runtime
  if type(runtime.itemCatalog) == "table" and type(runtime.itemCatalog.item) == "function" then
    return runtime.itemCatalog
  end
  local bag = runtime.bagService
  if type(bag) == "table" and type(bag.catalog) == "function" then
    return bag:catalog()
  end
  local catalog = self:_monCatalog()
  assert(catalog ~= nil, "contest judging reads the item catalog")
  return catalog --[[@as table<string, unknown>]]
end

-- Unpacks one TRNAME substitution token (9-bit character codes
-- packed into 15-bit words until the 0x1FF terminator) into its
-- baked display name through the runtime font charmap. Contestant
-- name messages carry their name only in this packed form, so the
-- lossy text rendering of the token cannot stand in for it.
---@param token table<string, unknown> TRNAME substitution token
---@return string nameText
function BugContestScriptHost:_packedTrainerName(token)
  local fontDef = assert(self._runtime.fontDef, "packed trainer names read the runtime font definition")
  local charmap = assert(fontDef.charmap, "packed trainer names read the font charmap")
  local reverse = self._packedNameReverse
  if reverse == nil or self._packedNameCharmap ~= charmap then
    reverse = {}
    for char, code in pairs(charmap) do
      reverse[code] = char
    end
    self._packedNameReverse = reverse
    self._packedNameCharmap = charmap
  end
  assert(type(reverse) == "table")
  local raw = assert(token.raw, "trainer-name tokens carry their packed words")
  local units = {}
  for index = 2, #raw do
    units[#units + 1] = raw[index]
  end
  units[#units + 1] = 0xFFFF
  local function packedChar(bitPosition)
    local unitOffset = math.floor(bitPosition / 15)
    local bitOffset = bitPosition % 15
    local unit = units[unitOffset + 1]
    assert(type(unit) == "number", "packed trainer names end at their terminator")
    local firstBits = math.min(9, 15 - bitOffset)
    local value = math.floor(unit / 2 ^ bitOffset) % 2 ^ firstBits
    if firstBits < 9 then
      local nextUnit = assert(units[unitOffset + 2], "packed trainer names end at their terminator")
      value = value + (nextUnit % 2 ^ (9 - firstBits)) * 2 ^ firstBits
    end
    return value
  end
  local parts = {}
  local bitPosition = 0
  while true do
    local code = packedChar(bitPosition)
    bitPosition = bitPosition + 9
    if code == 0x1FF then
      break
    end
    local char = reverse[code]
    assert(char ~= nil, "packed trainer-name codes carry charmap display text")
    parts[#parts + 1] = char
  end
  return table.concat(parts)
end

-- One localized message by bank and message identity, borrowed only
-- for the read: acquire, extract the display text, and release
-- exactly once so no bank lease outlives the command. Display text
-- materializes from the token stream when one stands (packed
-- trainer names unpack to their baked glyphs); the plain text form
-- answers tokenless providers.
---@param bank integer
---@param messageId integer
---@return string text
function BugContestScriptHost:_messageText(bank, messageId)
  local provider = assert(self._runtime.messageProvider, "contest buffers read the localized message provider")
  local acquired, acquireErr = provider:acquireBank(bank)
  assert(acquired ~= nil, "the contest message bank acquires: " .. tostring(acquireErr))
  local template, templateErr = provider:get(bank, messageId)
  provider:releaseBank(bank)
  template = assert(template, "the contest message publishes: " .. tostring(templateErr))
  if type(template.tokens) ~= "table" then
    return assert(template.text, "the contest message carries display text")
  end
  local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
  local parts = {}
  for _, token in ipairs(template.tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      parts[#parts + 1] = token.text
    elseif token.kind == "substitution" and token.control == FieldMessageText.TRNAME then
      parts[#parts + 1] = self:_packedTrainerName(token)
    elseif token.kind == "line_break" then
      parts[#parts + 1] = "\n"
    elseif token.kind == "prompt_break" then
      parts[#parts + 1] = "\r"
    elseif token.kind == "page_break" then
      parts[#parts + 1] = "\f"
    else
      parts[#parts + 1] = FieldMessageText.marker(token.control, unpack(token.args or {}))
    end
  end
  return table.concat(parts)
end

-- ScrCmd_BugContestAction: action zero admits the session through the
-- runtime boundary, action one finishes it through the same
-- boundary. Any other action byte is a silent no-op, exactly like
-- the native switch.
---@param action integer source action byte, 0 begin or 1 finish
---@param weekday integer evaluated weekday, used only on begin
function BugContestScriptHost:action(action, weekday)
  if action == 0 then
    self._runtime:beginBugContest(weekday)
  elseif action == 1 then
    self._runtime:finishBugContest()
  end
end

-- ScrCmd_IsBugContestantRegistered over the live session contestants.
---@param npcId integer contestant identity
---@return boolean registered true when the identity was drawn
function BugContestScriptHost:isRegistered(npcId)
  local contest = self:_contest()
  if contest == nil then
    return false
  end
  assert(type(contest) == "table")
  for _, entry in ipairs(contest:contestants()) do
    if entry.id == npcId then
      return true
    end
  end
  return false
end

-- ScrCmd_BugContestGetTimeLeft: the session reading, or the native
-- floor of one minute without an owner.
---@return integer minutes left, never below one
function BugContestScriptHost:timeLeft()
  local contest = self:_contest()
  if contest == nil then
    return 1
  end
  return assert(contest --[[@as table<string, unknown>]]):timeLeft()
end

-- ScrCmd_JudgeBugContest: the session judges once and the host maps
-- its prize and species keys to native identities (species zero with
-- no catch, exactly like the native command).
---@return { placement: integer, prize: integer, species: integer } judged native identities
function BugContestScriptHost:judge()
  local contest = assert(self:_contest(), "contest judging requires the contest session owner")
  local judged = contest:judge()
  assert(type(judged) == "table", "contest judging returns its result")
  local prizeKey = judged.prizeKey or judged.prize
  assert(type(prizeKey) == "string", "contest judging names its prize")
  local prize = self:_itemCatalog():item(prizeKey)
  local prizeNativeId = assert(prize.nativeId, "contest prizes carry their native item identity")
  local speciesKey = judged.speciesKey or judged.species
  local speciesNativeId = 0
  if speciesKey ~= nil then
    local catalog = assert(self:_monCatalog(), "contest judging reads the mon catalog")
    local species = catalog:species(speciesKey)
    speciesNativeId = assert(species.nativeId, "contest species carry their native identity")
  end
  return {
    placement = judged.placement,
    prize = prizeNativeId,
    species = speciesNativeId,
  }
end

-- The display species name behind a winner record: through the mon
-- catalog when a species stands, through the native species-name
-- bank at identity zero when none does.
---@param speciesKey string?
---@return string nameText
function BugContestScriptHost:_speciesName(speciesKey)
  if speciesKey == nil then
    return self:_messageText(SPECIES_NAME_BANK, 0)
  end
  local catalog = assert(self:_monCatalog(), "contest winner buffers read the mon catalog")
  local species = catalog:species(speciesKey)
  return assert(species.name, "contest species carry their display name")
end

-- ScrCmd_BufferBugContestWinner records at one zero-based podium
-- rank: slot 0 the player profile name or the opponent's contest-bank
-- name by identity, slot 1 the species name, slot 2 the trainer class
-- for an opponent only (the player winner omits the record), and
-- slot 3 the score left-aligned in the three-wide field.
---@param rank integer zero-based placement rank 0..2
---@return table<integer, string> buffer records keyed 0..3
function BugContestScriptHost:winner(rank)
  local contest = assert(self:_contest(), "contest winner buffers require the contest session owner")
  local record = contest:winner(rank)
  assert(type(record) == "table", "contest winners publish their record")
  local buffers = {}
  if record.isPlayer == true then
    local profile = assert(self._runtime.playerData.profile, "player winners read the profile")
    buffers[0] = assert(profile.name, "the player winner buffers the profile name")
  else
    local opponentId = assert(record.id, "opponent winners name their contestant")
    buffers[0] = self:_messageText(CONTESTANT_NAME_BANK, CONTESTANT_NAME_MESSAGE_BASE + opponentId)
    local classNativeId = OPPONENT_CLASS_NATIVE_IDS[opponentId]
    assert(classNativeId ~= nil, "contestant identities carry their trainer class")
    buffers[2] = self:_messageText(TRAINER_CLASS_BANK, classNativeId)
  end
  buffers[1] = self:_speciesName(record.species)
  buffers[3] = string.format("%-3d", assert(record.score, "contest winners carry their score"))
  return buffers
end

-- ScrCmd_BufferBugContestMonNick: the held catch's display nickname
-- and whether the original party was full. No held catch buffers no
-- text and never reports a full party.
---@return { text: string?, fullParty: boolean } nickname buffer record
function BugContestScriptHost:nicknameBuffer()
  local contest = self:_contest()
  if contest == nil then
    return { fullParty = false }
  end
  local held = contest:heldMon()
  if held == nil then
    return { fullParty = false }
  end
  assert(type(held) == "table")
  local text = held.nickname
  if text == nil then
    text = self:_speciesName(held.species)
  end
  return { text = text, fullParty = contest:originalPartyCount() >= 6 }
end

-- The held-catch facts the nickname task reads: the detached record
-- and the admitted session identity, both forwarded unchanged.
---@return table<string, unknown>? heldMon
function BugContestScriptHost:heldMon()
  local contest = self:_contest()
  if contest == nil then
    return nil
  end
  return contest:heldMon()
end

---@return string? sessionId
function BugContestScriptHost:sessionId()
  local contest = self:_contest()
  if contest == nil then
    return nil
  end
  return contest:sessionId()
end

-- Renames the judged held catch through the session owner only.
---@param sessionId string admitted session identity
---@param personality integer held catch personality
---@param nickname string new display name
---@return table<string, unknown> renamed held record
function BugContestScriptHost:renameHeld(sessionId, personality, nickname)
  local contest = assert(self:_contest(), "held renames require the contest session owner")
  return contest:renameHeld(sessionId, personality, nickname)
end

return BugContestScriptHost
