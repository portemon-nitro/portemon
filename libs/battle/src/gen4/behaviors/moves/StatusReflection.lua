-- One Synchronize recipient gate and reflected status application owner.

local StatusAdmission = require("libs.battle.src.gen4.behaviors.moves.StatusAdmission")

local StatusReflection = {}

---@class StatusReflectionFacts
---@field holder integer Synchronize holder that owns the reflected condition
---@field recipient integer combatant receiving the reflected condition
---@field status string native condition produced by Synchronize
---@field ability string? recipient's effective ability
---@field types string[] recipient's current types
---@field weather string effective weather
---@field safeguard boolean whether the recipient side has Safeguard
---@field uproar boolean whether a live battler is making Uproar
---@field cause table<string, unknown> semantic cause for the reflected write

---@param ctx BattleContext active battle mutation context
---@param facts StatusReflectionFacts source and recipient facts for one reflection
---@return boolean true when the reflected condition was applied
function StatusReflection.apply(ctx, facts)
  local recipientEntry = ctx:entryOf(facts.recipient)
  local holderEntry = ctx:entryOf(facts.holder)
  assert(recipientEntry.activation ~= nil, "Synchronize recipients are live battlers")
  assert(holderEntry.activation ~= nil, "Synchronize holders are live battlers")
  if
    ctx:statusOf(facts.recipient) ~= nil
    or StatusAdmission.isBlocked({
      combatant = facts.recipient,
      activation = recipientEntry.activation,
      ability = facts.ability,
      types = facts.types,
      status = facts.status,
      source = "ability",
      weather = facts.weather,
      safeguard = facts.safeguard,
      moldBreaker = false,
      uproar = facts.uproar,
    })
  then
    return false
  end
  local applied = ctx:applyStatus(facts.recipient, facts.status, {}, facts.cause, {
    operation = {
      kind = "status-applied",
      subject = { combatant = facts.recipient, activation = recipientEntry.activation },
      source = {
        kind = "ability",
        key = "SYNCHRONIZE",
        actor = { combatant = facts.holder, activation = holderEntry.activation },
      },
      condition = facts.status,
      application = "standard",
    },
  })
  if applied then
    ctx:emit("ability", { kind = "ability", key = "SYNCHRONIZE", combatant = facts.holder }, {
      key = "SYNCHRONIZE",
      combatant = facts.holder,
      target = facts.recipient,
      reflected = facts.status,
    })
  end
  return applied
end

return StatusReflection
