-- Mid-battle trainer messages against src/battle/battle_util.c
-- CheckTrainerMessage: one message per check in source order, each kind
-- gated on the trainer's message table, the first-hit message once per
-- battle on a battler hit exactly once, and the half-health and last-mon
-- messages once per enemy send-in with their shared msgFlag bits.

local Assert = require("tests.support.Assert")
local BattleTrainerMessages = require("game.hgss.src.battle.BattleTrainerMessages")

local T = {}

local FIRST_HIT = BattleTrainerMessages.HIT_POKE_FIRST_TIME
local HALF = BattleTrainerMessages.CURRENT_POKE_HALF
local LAST = BattleTrainerMessages.LAST_POKE
local LAST_HALF = BattleTrainerMessages.LAST_POKE_HALF

-- A single trainer battle snapshot: the player's lead on side 1 and the
-- enemy roster on side 2 with one active battler.
---@param foe { active: integer, activation: integer, hp: integer[], maxHp: integer }
---@return table<string, unknown>
local function snapshot(foe)
  local combatants = {
    [1] = { hp = 40, maxHp = 40, active = { activation = 1, position = 1 } },
  }
  local roster = {}
  for index, hp in ipairs(foe.hp) do
    local id = 10 + index
    roster[#roster + 1] = id
    combatants[id] = { hp = hp, maxHp = foe.maxHp }
  end
  combatants[10 + foe.active].active = { activation = foe.activation, position = 2 }
  return {
    participants = {
      [1] = { side = 1, roster = { 1 } },
      [2] = { side = 2, roster = roster },
    },
    combatants = combatants,
  }
end

---@param target integer struck combatant
---@param activation integer struck battler's entry token
---@param opts { substitute: boolean?, delayed: boolean?, damage: integer? }?
---@return table<string, unknown>
local function struck(target, activation, opts)
  local options = opts or {}
  local damage = options.damage or 5
  return {
    kind = "struck",
    payload = { target = target, damage = damage, calculated = damage, delayed = options.delayed },
    targets = { { combatant = target, activation = activation } },
    presentation = {
      healthChanges = { { kind = options.substitute and "substitute" or "body", combatant = target } },
    },
  }
end

function T.each_kind_fires_only_when_the_trainer_carries_it()
  local silent = BattleTrainerMessages.new({ 0, 1, 2 })
  silent:observe({ struck(11, 2) })
  Assert.isNil(
    silent:check(snapshot({ active = 1, activation = 2, hp = { 10 }, maxHp = 40 })),
    "a trainer without mid-battle messages never interjects"
  )
  local messages = BattleTrainerMessages.new({ FIRST_HIT, HALF, LAST, LAST_HALF })
  messages:observe({ struck(11, 2) })
  local state = snapshot({ active = 1, activation = 2, hp = { 10 }, maxHp = 40 })
  Assert.equal(messages:check(state), FIRST_HIT, "the first connecting hit leads the source order")
  Assert.equal(messages:check(state), HALF, "the half-health message follows on the next check")
  Assert.equal(messages:check(state), LAST_HALF, "the half message silences the last-mon message")
  Assert.isNil(messages:check(state), "every message fires once")
end

function T.first_hit_needs_exactly_one_hit_on_the_current_battler()
  local messages = BattleTrainerMessages.new({ FIRST_HIT })
  messages:observe({ struck(11, 2), struck(11, 2) })
  Assert.isNil(
    messages:check(snapshot({ active = 1, activation = 2, hp = { 30, 30 }, maxHp = 40 })),
    "a battler struck twice before the check stays silent"
  )
  messages:observe({ struck(11, 2, { substitute = true }), struck(12, 3, { delayed = true }) })
  Assert.isNil(
    messages:check(snapshot({ active = 2, activation = 3, hp = { 30, 30 }, maxHp = 40 })),
    "substitute hits and delayed strikes are not counted"
  )
  messages:observe({ struck(12, 3) })
  local state = snapshot({ active = 2, activation = 3, hp = { 30, 30 }, maxHp = 40 })
  Assert.equal(messages:check(state), FIRST_HIT, "the next battler's single hit speaks")
  messages:observe({ struck(12, 4) })
  Assert.isNil(
    messages:check(snapshot({ active = 2, activation = 4, hp = { 30, 30 }, maxHp = 40 })),
    "the first-hit message is shown once per battle"
  )
end

function T.half_and_last_messages_reset_with_each_send_in()
  local messages = BattleTrainerMessages.new({ HALF, LAST, LAST_HALF })
  Assert.isNil(
    messages:check(snapshot({ active = 1, activation = 2, hp = { 22, 40 }, maxHp = 43 })),
    "health above half with reserves stays silent"
  )
  Assert.equal(
    messages:check(snapshot({ active = 1, activation = 2, hp = { 21, 40 }, maxHp = 43 })),
    HALF,
    "health at the floored half speaks"
  )
  Assert.isNil(
    messages:check(snapshot({ active = 1, activation = 2, hp = { 10, 40 }, maxHp = 43 })),
    "the half message is marked on its battler"
  )
  local last = snapshot({ active = 2, activation = 3, hp = { 0, 40 }, maxHp = 40 })
  Assert.equal(messages:check(last), LAST, "the last conscious send-in announces itself")
  Assert.isNil(messages:check(last), "the last-mon message is marked on its battler")
  Assert.equal(
    messages:check(snapshot({ active = 2, activation = 3, hp = { 0, 20 }, maxHp = 40 })),
    LAST_HALF,
    "the last battler at half health speaks once more"
  )
  Assert.isNil(
    messages:check(snapshot({ active = 2, activation = 3, hp = { 0, 5 }, maxHp = 40 })),
    "the last battler has nothing left to say"
  )
end

return { tests = T }
