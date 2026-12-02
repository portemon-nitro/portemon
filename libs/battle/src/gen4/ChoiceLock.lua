-- Activation-scoped Choice lock (native moveNoChoice): one narrow owner for
-- both action admission and AI scoring. Native moveNoChoice lives on the
-- battler slot (battleMons[battler].moveEffectData), so it resets on
-- replacement; keying by activation token gives the same lifecycle without
-- a roster-keyed map that survives switch-out. Snapshot carries the map,
-- entry assigns a fresh token, and leave prunes the departed token.

local BattleState = require("libs.battle.src.BattleState")

---@class ChoiceLock
local ChoiceLock = {}

local CHOICE_EFFECTS = { CHOICE_BAND = true, CHOICE_SCARF = true, CHOICE_SPECS = true }

---@param state table<string, unknown> live battle state under inspection
---@return table<integer, string> activation-keyed lock map, created when absent
local function locksOf(state)
  local locks = state.choiceLocks
  if type(locks) ~= "table" then
    locks = {}
    state.choiceLocks = locks
  end
  return locks --[[@as table<integer, string>]]
end

---@param state table<string, unknown> live battle state under inspection
---@param combatantId integer acting combatant under the lock query
---@return integer? live activation token for the entry, nil when benched
local function activationOf(state, combatantId)
  local ok, combatant = pcall(BattleState.combatant, state, combatantId)
  if not ok or type(combatant) ~= "table" then
    return nil
  end
  local active = (combatant --[[@as table<string, unknown>]]).active
  if type(active) ~= "table" then
    return nil
  end
  local activation = (active --[[@as table<string, unknown>]]).activation
  if type(activation) ~= "number" then
    return nil
  end
  return activation --[[@as integer]]
end

--- Reads the effective holding through the passive bridge without failing
--- the caller when the bridge is unavailable (synthetic harnesses).
---@param state table<string, unknown> live battle state under inspection
---@param combatantId integer holder under the read
---@return string? effective held item key, nil when none or unreadable
local function effectiveHeld(state, combatantId)
  local okBridge, NativePassiveBridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
  if not (okBridge and type(NativePassiveBridge) == "table" and type(NativePassiveBridge.wrap) == "function") then
    return nil
  end
  local okW, bridge = pcall(NativePassiveBridge.wrap, state)
  if not (okW and type(bridge) == "table" and type(bridge.effectiveHeldItem) == "function") then
    return nil
  end
  local okEff, effective = pcall(bridge.effectiveHeldItem, bridge, combatantId)
  if okEff and type(effective) == "string" and effective ~= "" and effective ~= "NONE" then
    return effective
  end
  return nil
end

--- Returns the locked move key for one combatant, or nil when unlocked.
--- Read-time validation mirrors native StruggleCheck: the effective
--- holding must be a Choice item and the stored move must still name a
--- live moveset slot. Stale entries clear eagerly so a later item loss
--- or moveset change cannot constrain the entry. Missing state (no
--- activation, no Choice, absent move) is unlocked, never an error.
---@param state table<string, unknown> live battle state under inspection
---@param combatantId integer acting combatant under the lock query
---@return string? locked move key, nil when unlocked
function ChoiceLock.get(state, combatantId)
  if type(state) ~= "table" then
    return nil
  end
  local activation = activationOf(state, combatantId)
  if activation == nil then
    return nil
  end
  local locks = state.choiceLocks
  if type(locks) ~= "table" then
    return nil
  end
  local key = (locks --[[@as table<integer, string>]])[activation]
  if type(key) ~= "string" or key == "" then
    return nil
  end
  -- Enforcement requires the effective Choice holding.
  local held = effectiveHeld(state, combatantId)
  if held == nil or CHOICE_EFFECTS[held] ~= true then
    locks[activation] = nil
    return nil
  end
  -- Native BattleMon_GetMoveIndex == 4 clears the stored value: the
  -- locked move must still name a live slot.
  local ok, combatant = pcall(BattleState.combatant, state, combatantId)
  if not ok or type(combatant) ~= "table" then
    return nil
  end
  local mon = (combatant --[[@as table<string, unknown>]]).mon
  if type(mon) ~= "table" then
    return nil
  end
  local moves = (mon --[[@as table<string, unknown>]]).moves
  if type(moves) ~= "table" then
    locks[activation] = nil
    return nil
  end
  for _, entry in
    ipairs(moves --[[@as table<integer, unknown>]])
  do
    if
      type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == key
    then
      return key
    end
  end
  locks[activation] = nil
  return nil
end

--- Returns the locked move slot (zero-based) for admission checks, or nil
--- when unlocked or when the lock names Struggle (Struggle has no slot).
---@param state table<string, unknown> live battle state under inspection
---@param combatantId integer acting combatant under the lock query
---@return integer? locked zero-based move slot, nil when unlocked
function ChoiceLock.lockedSlot(state, combatantId)
  local key = ChoiceLock.get(state, combatantId)
  if key == nil or key == "STRUGGLE" then
    return nil
  end
  local ok, combatant = pcall(BattleState.combatant, state, combatantId)
  if not ok or type(combatant) ~= "table" then
    return nil
  end
  local moves = ((combatant --[[@as table<string, unknown>]]).mon --[[@as table<string, unknown>]]).moves
  if type(moves) ~= "table" then
    return nil
  end
  for index, entry in
    ipairs(moves --[[@as table<integer, unknown>]])
  do
    if
      type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == key
    then
      return index - 1
    end
  end
  return nil
end

--- Stores the lock for the actor's live activation. Called only under
--- the native update gates (charge-turn or attack-message display, own
--- selected move, non-Struggle, non-successful-pivot, Choice held).
---@param state table<string, unknown> live battle state under mutation
---@param activation integer live activation token owning the lock
---@param moveKey string executed move identity to lock
function ChoiceLock.set(state, activation, moveKey)
  assert(type(activation) == "number" and activation % 1 == 0, "choice locks key their live activation")
  assert(type(moveKey) == "string" and moveKey ~= "", "choice locks name their move")
  locksOf(state)[activation] = moveKey
end

--- Clears the lock for one activation token. Safe when absent.
---@param state table<string, unknown> live battle state under mutation
---@param activation integer activation token to clear
function ChoiceLock.clearActivation(state, activation)
  if type(state) ~= "table" or type(activation) ~= "number" then
    return
  end
  local locks = state.choiceLocks
  if type(locks) == "table" then
    (locks --[[@as table<integer, string>]])[activation] = nil
  end
  -- Legacy roster-keyed map from the previous amendment: prune the same
  -- combatant entry when its activation is known, so pre-existing
  -- snapshots cannot re-constrain through the old shape.
  if type(state.moveNoChoice) == "table" then
    for combatantId, _ in
      pairs(state.moveNoChoice --[[@as table<integer, unknown>]])
    do
      if activationOf(state, combatantId) == activation then
        (state.moveNoChoice --[[@as table<integer, string>]])[combatantId] = nil
      end
    end
  end
end

--- Clears the lock for one combatant's live activation. Safe when
--- benched or unlocked.
---@param state table<string, unknown> live battle state under mutation
---@param combatantId integer combatant whose live entry unlocks
function ChoiceLock.clearCombatant(state, combatantId)
  local activation = activationOf(state, combatantId)
  if activation ~= nil then
    ChoiceLock.clearActivation(state, activation)
  end
  if type(state.moveNoChoice) == "table" then
    (state.moveNoChoice --[[@as table<integer, string>]])[combatantId] = nil
  end
end

return ChoiceLock
