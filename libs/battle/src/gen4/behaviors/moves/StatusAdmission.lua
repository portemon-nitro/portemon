-- Shared Generation-IV admission for major conditions from moves and abilities.

local NativePassiveBridge = require("libs.battle.src.gen4.NativePassiveBridge")

local StatusAdmission = {}

---@alias StatusDurationStream BattleRng

---@class MajorStatusAdmission
---@field combatant integer recipient of the condition
---@field activation integer? recipient's current activation
---@field ability string? recipient's effective ability
---@field types string[] recipient's current types
---@field status string condition being applied
---@field source "move"|"ability" source category
---@field weather string effective weather
---@field safeguard boolean whether the recipient side has Safeguard
---@field moldBreaker boolean whether a move source ignores the recipient ability
---@field uproar boolean whether a live battler is making an Uproar

---@param facts MajorStatusAdmission
---@return boolean true when type, ability, or side protection rejects the condition
---@return string? refusal reason ("safeguard", "weather", "uproar", "type", or "ability")
---@return string? preventing ability when the refusal came from an ability
function StatusAdmission.isBlocked(facts)
  local statusAttempt = facts.status == "toxic" and "poison" or facts.status
  if facts.source == "move" and facts.safeguard then
    return true, "safeguard", nil
  end
  if facts.status == "freeze" and facts.weather == "sun" then
    return true, "weather", nil
  end
  if facts.status == "sleep" and facts.uproar and facts.ability ~= "SOUNDPROOF" then
    return true, "uproar", nil
  end
  for _, typeKey in ipairs(facts.types) do
    if
      (statusAttempt == "poison" and (typeKey == "poison" or typeKey == "steel"))
      or (facts.status == "burn" and typeKey == "fire")
      or (facts.status == "freeze" and typeKey == "ice")
    then
      return true, "type", nil
    end
  end
  if facts.ability == nil or (facts.source == "move" and facts.moldBreaker) then
    return false, nil, nil
  end
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = facts.combatant,
    activation = facts.activation,
    ability = facts.ability,
  }, "beforeHit", { statusAttempt = statusAttempt, weather = facts.weather })
  for _, event in ipairs(outcome.events) do
    if event.prevented == true then
      return true, "ability", facts.ability
    end
  end
  return false, nil, nil
end

---@param status string native major condition
---@param stream StatusDurationStream battle stream for a sampled condition duration
---@param cause table<string, unknown> semantic cause for a duration draw
---@return table<string, unknown> fresh state for a new application
function StatusAdmission.freshState(status, stream, cause)
  if status == "sleep" then
    return { turns = 2 + (stream:nextU16("sleep_turns", cause) % 4) }
  end
  if status == "toxic" then
    return { counter = 0 }
  end
  return {}
end

return StatusAdmission
