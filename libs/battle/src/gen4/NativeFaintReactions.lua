-- Resolves faint-triggered battle effects from the current strike ledger.
local BattleContext = require("libs.battle.src.BattleContext")
local BattleState = require("libs.battle.src.BattleState")

local M = {}

---@class NativeFaintReaction
---@field kind "destiny-bond"|"grudge" event kind narrating the reaction
---@field combatant integer bonded user whose knockout triggered the reaction
---@field target integer attacker drained to zero HP or losing its move's PP
---@field damage integer? health Destiny Bond took from the attacker
---@field move string? move whose PP Grudge emptied

--- Runs one knocked-out combatant's CheckDestinyBondGrudge reactions
--- (files/battledata/script/subscript/subscript_0083_CheckDestinyBondGrudge.s):
--- Destiny Bond drains its attacker before Grudge empties the knocking
--- move, both ahead of the bonded user's own faint. Mutations apply now
--- so later knockouts in the same sweep read them; the returned reaction
--- is emitted by `emit` at its place in the faint sequence.
---@param state table<string, unknown> live battle state under faint settlement
---@param faintedId integer zero-HP active whose faint is being settled
---@return NativeFaintReaction|nil reaction to narrate, nil when none applies
function M.resolve(state, faintedId)
  local context = BattleContext.wrap(state)
  local hasDestinyBond = context:hasBattleEffect(faintedId, "destinybond")
  local hasGrudge = context:hasBattleEffect(faintedId, "grudge")
  if not hasDestinyBond and not hasGrudge then
    return nil
  end
  -- Clear the one-turn markers before applying their consequences so a
  -- later faint sweep cannot react to the same knockout again.
  context:removeBattleEffect(faintedId, "destinybond")
  context:removeBattleEffect(faintedId, "grudge")
  local strikes = state.turnStrikes --[[@as table<integer, unknown>]]
  local lastHits = state.lastHits --[[@as table<integer, unknown>]]
  local recorded = type(strikes) == "table" and strikes[faintedId] or nil
  local hit = type(lastHits) == "table" and lastHits[faintedId] or nil
  if type(recorded) ~= "table" or type(hit) ~= "table" then
    return nil
  end
  local strike = recorded --[[@as table<string, unknown>]]
  local received = hit --[[@as table<string, unknown>]]
  local attackerId = received.user
  if type(attackerId) ~= "number" or strike.lastAny ~= attackerId then
    return nil
  end
  local attacker = BattleState.combatant(state, attackerId --[[@as integer]])
  local fainted = BattleState.combatant(state, faintedId)
  local attackerSide = BattleState.participant(state, attacker.participant --[[@as integer]]).side
  local faintedSide = BattleState.participant(state, fainted.participant --[[@as integer]]).side
  if
    attacker.active == nil
    or attacker.hp --[[@as integer]]
      <= 0
    or attackerSide == faintedSide
  then
    return nil
  end
  if hasDestinyBond then
    local drained =
      context:damage(attackerId --[[@as integer]], 999999, { kind = "destinybond", combatant = faintedId })
    return {
      kind = "destiny-bond",
      combatant = faintedId,
      target = attackerId --[[@as integer]],
      damage = drained.before - drained.after,
    }
  end
  local move = received.move
  local lastHitSlots = state.lastHitSlots --[[@as table<integer, integer>]]
  local slot = lastHitSlots[faintedId]
  if move ~= "STRUGGLE" and type(slot) == "number" and slot % 1 == 0 and slot >= 0 then
    local moves = attacker.mon.moves --[[@as table<integer, table<string, unknown>>]]
    local moveSlot = moves[slot + 1]
    assert(type(moveSlot) == "table", "Grudge drains the selected PP owner")
    moveSlot.pp = 0
    return {
      kind = "grudge",
      combatant = faintedId,
      target = attackerId --[[@as integer]],
      move = moveSlot.move --[[@as string]],
    }
  end
  return nil
end

--- Emits one resolved reaction's narration event. Destiny Bond's line
--- precedes the attacker's no-blink health update (BATTLE_STATUS_NO_BLINK
--- before BATTLE_SUBSCRIPT_UPDATE_HP); Grudge's line names the attacker
--- and the emptied move (msg_0197_00568).
---@param state table<string, unknown> live battle state under faint settlement
---@param reaction NativeFaintReaction reaction returned by `resolve`
function M.emit(state, reaction)
  local cause = { kind = reaction.kind == "destiny-bond" and "destinybond" or "grudge", combatant = reaction.combatant }
  local payload = { combatant = reaction.combatant, target = reaction.target } ---@type table<string, unknown>
  if reaction.kind == "destiny-bond" then
    payload.damage = reaction.damage
    payload.noBlink = true
  else
    payload.move = reaction.move
  end
  BattleContext.wrap(state):emit(reaction.kind, cause, payload)
end

return M
