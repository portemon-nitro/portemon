-- The opposing trainer's mid-battle interjections in a single trainer
-- battle: src/battle/battle_util.c CheckTrainerMessage, run by
-- BattleControllerPlayer_TrainerMessage after the opening send-out and
-- at every turn end, and src/battle/battle_controller_player.c
-- BattleControllerPlayer_HpCalc, which counts the connecting hits each
-- enemy battler takes. One check selects at most one message in source
-- order and marks it shown: the battle-wide first-hit flag, or the
-- current enemy battler's message bits (reset on every send-in). A kind
-- the trainer's message table does not carry never fires or marks.

---@class BattleTrainerMessages
---@field _kinds table<integer, true> TRMSG kinds the trainer's message table carries
---@field _firstHitShown boolean BATTLE_STATUS2_FIRST_DAMAGE_MESSAGE
---@field _hits table<integer, integer> connecting hits per enemy activation token
---@field _shown table<integer, { half: boolean, lastHalf: boolean }> msgFlag marks per enemy activation token
local BattleTrainerMessages = {}
BattleTrainerMessages.__index = BattleTrainerMessages

-- Source TRMSG_* kinds (include/constants/trainers.h).
BattleTrainerMessages.HIT_POKE_FIRST_TIME = 13
BattleTrainerMessages.CURRENT_POKE_HALF = 14
BattleTrainerMessages.LAST_POKE = 15
BattleTrainerMessages.LAST_POKE_HALF = 16

-- The battle-local foe side of a single trainer battle.
local FOE_SIDE = 2

---@param kinds integer[] TRMSG kinds the opposing trainer's message table carries
---@return BattleTrainerMessages
function BattleTrainerMessages.new(kinds)
  assert(type(kinds) == "table", "trainer messages read the trainer's message kinds")
  local set = {}
  for _, kind in ipairs(kinds) do
    assert(type(kind) == "number" and kind % 1 == 0 and kind >= 0, "trainer message kinds are source TRMSG kinds")
    set[kind] = true
  end
  return setmetatable({ _kinds = set, _firstHitShown = false, _hits = {}, _shown = {} }, BattleTrainerMessages)
end

-- Counts the connecting move hits in one mechanics frame. HpCalc counts
-- only nonzero move damage that reaches the battler itself: a substitute
-- absorbing the hit and a delayed Future Sight/Doom Desire strike never
-- count.
---@param events table<integer, table<string, unknown>> ordered kernel events of one frame
function BattleTrainerMessages:observe(events)
  for _, event in ipairs(events) do
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "struck" and payload.delayed ~= true then
      local damage = payload.calculated or payload.damage
      assert(type(damage) == "number", "strikes carry their damage")
      local absorbed = false
      local presentation = event.presentation --[[@as table<string, unknown>?]]
      local changes = type(presentation) == "table" and presentation.healthChanges or nil
      if type(changes) == "table" then
        for _, change in
          ipairs(changes --[[@as table<integer, table<string, unknown>>]])
        do
          absorbed = absorbed or change.kind == "substitute"
        end
      end
      if damage > 0 and not absorbed then
        for _, target in
          ipairs(event.targets --[[@as table<integer, table<string, unknown>>]])
        do
          local activation = target.activation
          if target.combatant == payload.target and type(activation) == "number" then
            self._hits[activation] = math.min(255, (self._hits[activation] or 0) + 1)
          end
        end
      end
    end
  end
end

---@param snapshot table<string, unknown> privileged battle snapshot at the check point
---@return table<string, unknown> active enemy combatant record
---@return integer conscious enemy party members
local function foeStanding(snapshot)
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>]]
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local active, alive = nil, 0
  for _, participant in pairs(participants) do
    if participant.side == FOE_SIDE then
      for _, combatantId in
        ipairs(participant.roster --[[@as integer[] ]])
      do
        local combatant = assert(combatants[combatantId], "enemy rosters name their combatants")
        if
          combatant.hp --[[@as integer]]
          > 0
        then
          alive = alive + 1
        end
        if combatant.active ~= nil then
          assert(active == nil, "single trainer battles field one enemy battler")
          active = combatant
        end
      end
    end
  end
  return assert(active, "trainer messages check an active enemy battler"), alive
end

-- One CheckTrainerMessage pass: the first eligible message kind in
-- source order, marking it shown, or nil.
---@param snapshot table<string, unknown> privileged battle snapshot at the check point
---@return integer? kind TRMSG kind to print
function BattleTrainerMessages:check(snapshot)
  local foe, alive = foeStanding(snapshot)
  local entry = foe.active --[[@as table<string, unknown>]]
  local activation = entry.activation --[[@as integer]]
  local hp = foe.hp --[[@as integer]]
  local maxHp = foe.maxHp
  assert(type(maxHp) == "number", "the active enemy battler carries its maximum health")
  local halved = hp <= math.floor(maxHp / 2)
  -- msgFlag bit 2 marks the half-health message; the last-mon message
  -- sets bits 1 and 2 together and requires both clear, so either one
  -- silences the other for this battler. Bit 4 marks the last-mon
  -- half-health message.
  local shown = self._shown[activation]
  if shown == nil then
    shown = { half = false, lastHalf = false }
    self._shown[activation] = shown
  end
  local kinds = self._kinds
  if self._hits[activation] == 1 and not self._firstHitShown and kinds[BattleTrainerMessages.HIT_POKE_FIRST_TIME] then
    self._firstHitShown = true
    return BattleTrainerMessages.HIT_POKE_FIRST_TIME
  end
  if not shown.half and halved and kinds[BattleTrainerMessages.CURRENT_POKE_HALF] then
    shown.half = true
    return BattleTrainerMessages.CURRENT_POKE_HALF
  end
  if not shown.half and alive == 1 and kinds[BattleTrainerMessages.LAST_POKE] then
    shown.half = true
    return BattleTrainerMessages.LAST_POKE
  end
  if not shown.lastHalf and alive == 1 and halved and kinds[BattleTrainerMessages.LAST_POKE_HALF] then
    shown.lastHalf = true
    return BattleTrainerMessages.LAST_POKE_HALF
  end
  return nil
end

return BattleTrainerMessages
