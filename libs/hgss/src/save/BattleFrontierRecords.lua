-- Strict source-record owner for the five Battle Frontier Trainer Card counters
-- and the Battle Tower record-milestone claim flags (frontier_field_support.c:
-- BattleTower_GetRecordMilestone / BattleTower_ClaimRecordMilestone read the
-- streak counter for record 0 and FrontierData flags 0, 1, 2, 3, 13, 14).
local Errors = require("libs.errors.src.Errors")

---@class BattleFrontierRecords
---@field private _streaks integer[]
---@field private _milestoneFlags boolean[] milestone claim flags in MILESTONE_FLAG_ORDER order
local BattleFrontierRecords = {}
BattleFrontierRecords.__index = BattleFrontierRecords

BattleFrontierRecords.SCHEMA = "hgss-battle-frontier-records-v2"
BattleFrontierRecords.STATE_VERSION = 2
BattleFrontierRecords.LEGACY_V1_SCHEMA = "hgss-battle-frontier-records-v1"
BattleFrontierRecords.LEGACY_V1_STATE_VERSION = 1
BattleFrontierRecords.COUNTER_COUNT = 5

-- The FrontierData flag indexes the milestone claim ladder reads, stored as
-- one boolean per index in this order.
local MILESTONE_FLAG_ORDER = { 0, 1, 2, 3, 13, 14 }

---@param flagIndex integer retail FrontierData flag index
---@return integer position in MILESTONE_FLAG_ORDER
local function milestoneFlagPosition(flagIndex)
  for position, indexed in ipairs(MILESTONE_FLAG_ORDER) do
    if indexed == flagIndex then
      return position
    end
  end
  error("unknown battle tower milestone flag " .. tostring(flagIndex))
end

-- Retail Trainer Card reads record IDs 0, 2, 4, 6, and 8; array slots
-- preserve that source order without exposing raw IDs to the runtime API.
local SOURCE_RECORD_IDS = { 0, 2, 4, 6, 8 }

---@param streaks unknown
---@return integer[]
local function validateStreaks(streaks)
  if type(streaks) ~= "table" or #streaks ~= BattleFrontierRecords.COUNTER_COUNT then
    Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "five battle frontier streaks are required", {})
  end
  local copy = {}
  for index = 1, BattleFrontierRecords.COUNTER_COUNT do
    local value = streaks[index]
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 0xFFFF then
      Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier streak is outside u16", { index = index })
    end
    copy[index] = value
  end
  for key in pairs(streaks) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > BattleFrontierRecords.COUNTER_COUNT then
      Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier streaks contain an unknown entry", { key = key })
    end
  end
  return copy
end

---@param flags unknown
---@return boolean[]
local function validateMilestoneFlags(flags)
  if type(flags) ~= "table" or #flags ~= #MILESTONE_FLAG_ORDER then
    Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle tower milestone flags are required", {})
  end
  local copy = {}
  for position = 1, #MILESTONE_FLAG_ORDER do
    local value = flags[position]
    if type(value) ~= "boolean" then
      Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle tower milestone flag is not boolean", {
        flag = MILESTONE_FLAG_ORDER[position],
      })
    end
    copy[position] = value
  end
  for key in pairs(flags) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #MILESTONE_FLAG_ORDER then
      Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle tower milestone flags contain an unknown entry", {
        key = key,
      })
    end
  end
  return copy
end

---@return boolean[]
local function clearedMilestoneFlags()
  return { false, false, false, false, false, false }
end

---@param streaks integer[]
---@param milestoneFlags boolean[]
---@return BattleFrontierRecords
local function withState(streaks, milestoneFlags)
  return setmetatable({ _streaks = streaks, _milestoneFlags = milestoneFlags }, BattleFrontierRecords)
end

---@return BattleFrontierRecords
function BattleFrontierRecords.new()
  return withState({ 0, 0, 0, 0, 0 }, clearedMilestoneFlags())
end

---@param bucket unknown
---@return BattleFrontierRecords
function BattleFrontierRecords.restore(bucket)
  if type(bucket) ~= "table" then
    Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier record bucket is required", {})
  end
  local function checkFields(allowed, expectedCount)
    local fields = 0
    for key in pairs(bucket) do
      if not allowed[key] then
        Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier record bucket has an unknown field", {
          field = key,
        })
      end
      fields = fields + 1
    end
    if fields ~= expectedCount then
      Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier record bucket is incomplete", {})
    end
  end
  if bucket.schema == BattleFrontierRecords.SCHEMA then
    checkFields({ schema = true, stateVersion = true, streaks = true, milestoneFlags = true }, 4)
    if bucket.stateVersion ~= BattleFrontierRecords.STATE_VERSION then
      Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier record version is invalid", {})
    end
    return withState(validateStreaks(bucket.streaks), validateMilestoneFlags(bucket.milestoneFlags))
  elseif bucket.schema == BattleFrontierRecords.LEGACY_V1_SCHEMA then
    -- The v1 bucket predates the milestone claim flags: every claim starts
    -- unclaimed, exactly like a fresh FrontierData flag set.
    checkFields({ schema = true, stateVersion = true, streaks = true }, 3)
    if bucket.stateVersion ~= BattleFrontierRecords.LEGACY_V1_STATE_VERSION then
      Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier record version is invalid", {})
    end
    return withState(validateStreaks(bucket.streaks), clearedMilestoneFlags())
  end
  Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "battle frontier record schema is invalid", {})
  error("unreachable", 0)
end

---@param index integer one of the five records read by the source helper
---@param streak integer
function BattleFrontierRecords:record(index, streak)
  assert(index >= 1 and index <= BattleFrontierRecords.COUNTER_COUNT and index % 1 == 0, "record index must be 1..5")
  assert(streak >= 0 and streak <= 0xFFFF and streak % 1 == 0, "streak must be a u16")
  self._streaks[index] = math.max(self._streaks[index], streak)
end

---@param sourceRecordId integer retail record identifier
---@param streak integer
function BattleFrontierRecords:recordSourceId(sourceRecordId, streak)
  for slot, recordId in ipairs(SOURCE_RECORD_IDS) do
    if recordId == sourceRecordId then
      self:record(slot, streak)
      return
    end
  end
  Errors.raise("BATTLE_FRONTIER_RECORDS_INVALID", "unknown source battle frontier record", {
    sourceRecordId = sourceRecordId,
  })
end

---@return boolean
function BattleFrontierRecords:qualifiesForTrainerCardStar()
  for _, streak in ipairs(self._streaks) do
    if streak >= 100 then
      return true
    end
  end
  return false
end

---@param flagIndex integer retail FrontierData flag index
---@return boolean
function BattleFrontierRecords:_milestoneFlag(flagIndex)
  return self._milestoneFlags[milestoneFlagPosition(flagIndex)]
end

---@param flagIndex integer retail FrontierData flag index
function BattleFrontierRecords:_setMilestoneFlag(flagIndex)
  self._milestoneFlags[milestoneFlagPosition(flagIndex)] = true
end

-- BattleTower_GetRecordMilestone: the pending record milestone for the
-- player's best streak, or 0 when no prize waits. Tiers 1/2/3 are the
-- unclaimed 20/50/100-win prizes; 4/5/6 report a tier whose prize path
-- already ran through the flag-14/2/3 side doors.
---@return integer
function BattleFrontierRecords:milestone()
  local stat = self._streaks[1]
  if stat < 20 then
    return 0
  end
  local flag13 = self:_milestoneFlag(13)
  local flag0 = self:_milestoneFlag(0)
  local flag1 = self:_milestoneFlag(1)
  if flag13 and flag0 and flag1 then
    return 0
  end
  if not flag13 then
    return self:_milestoneFlag(14) and 4 or 1
  end
  if stat < 50 then
    return 0
  end
  if not flag0 then
    return self:_milestoneFlag(2) and 5 or 2
  end
  if stat < 100 or flag1 then
    return 0
  end
  if self:_milestoneFlag(3) then
    return 6
  end
  return 3
end

-- BattleTower_ClaimRecordMilestone: claim the next pending tier prize,
-- recording its flag so the ladder advances; returns the claimed tier.
---@return integer
function BattleFrontierRecords:claimMilestone()
  local stat = self._streaks[1]
  if stat < 20 then
    return 0
  end
  local flag13 = self:_milestoneFlag(13)
  local flag0 = self:_milestoneFlag(0)
  local flag1 = self:_milestoneFlag(1)
  if flag13 and flag0 and flag1 then
    return 0
  end
  if not flag13 then
    self:_setMilestoneFlag(13)
    return 1
  end
  if stat < 50 then
    return 0
  end
  if not flag0 then
    self:_setMilestoneFlag(0)
    return 2
  end
  if stat < 100 or flag1 then
    return 0
  end
  self:_setMilestoneFlag(1)
  return 3
end

---@return table<string, unknown>
function BattleFrontierRecords:bucket()
  local streaks = {}
  for index, streak in ipairs(self._streaks) do
    streaks[index] = streak
  end
  local milestoneFlags = {}
  for position, flag in ipairs(self._milestoneFlags) do
    milestoneFlags[position] = flag
  end
  return {
    schema = BattleFrontierRecords.SCHEMA,
    stateVersion = BattleFrontierRecords.STATE_VERSION,
    streaks = streaks,
    milestoneFlags = milestoneFlags,
  }
end

return BattleFrontierRecords
