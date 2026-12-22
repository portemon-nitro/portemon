-- Usable-move, forced-action, and obedience checks: selection separates
-- the requested move from the executing move and the power-point owner,
-- prevention gates reject at their source checkpoints without random or
-- power-point side effects, and struggle is an explicit native action for
-- selections with no usable move. Obedience runs at the before-action
-- checkpoint from owner facts and fixed random state, never asking the
-- interface to decide. Source references:
-- src/battle/battle_controller_player.c and src/battle/battle_command.c.

local BattleErrors = require("libs.battle.src.errors")

---@class MoveSelection
local MoveSelection = {}

-- Status-category vocabulary blocked by taunt. Damaging moves stay
-- usable; everything here names a non-damaging move identity.
local STATUS_MOVES = {
  TOXIC = true,
  POISON_POWDER = true,
  POISON_GAS = true,
  STUN_SPORE = true,
  SLEEP_POWDER = true,
  SPORE = true,
  THUNDER_WAVE = true,
  GLARE = true,
  LOVELY_KISS = true,
  SING = true,
  HYPNOSIS = true,
  YAWN = true,
  DARK_VOID = true,
  GRASS_WHISTLE = true,
  CONFUSE_RAY = true,
  SUPERSONIC = true,
  SWEET_KISS = true,
  TEETER_DANCE = true,
  FLATTER = true,
  SWAGGER = true,
  ATTRACT = true,
  CAPTIVATE = true,
  WILL_O_WISP = true,
  LEECH_SEED = true,
  CURSE = true,
  NIGHTMARE = true,
  DISABLE = true,
  ENCORE = true,
  TAUNT = true,
  TORMENT = true,
  IMPRISON = true,
  HEAL_BLOCK = true,
  SLEEP_TALK = true,
  FORESIGHT = true,
  ODOR_SLEUTH = true,
  MIRACLE_EYE = true,
  MEAN_LOOK = true,
  SPIDER_WEB = true,
  BLOCK = true,
  SPITE = true,
  DEFOG = true,
  SPLASH = true,
  MEMENTO = true,
  PAIN_SPLIT = true,
  PERISH_SONG = true,
  METRONOME = true,
  ASSIST = true,
  MIRROR_MOVE = true,
  COPYCAT = true,
  ME_FIRST = true,
  NATURE_POWER = true,
  MIMIC = true,
  TRANSFORM = true,
  SKETCH = true,
}

---@param moves unknown persistent move entries under selection
---@param slot integer zero-based move slot under test
---@return table<string, unknown> the move entry owning the slot
local function entryAt(moves, slot)
  if type(moves) ~= "table" then
    error(BattleErrors.input("move selection reads its move entries", {}))
  end
  local entries = moves --[[@as table<integer, unknown>]]
  local entry = entries[slot + 1]
  if type(entry) ~= "table" then
    error(BattleErrors.input("move selection names a known move slot", { slot = slot }))
  end
  return entry --[[@as table<string, unknown>]]
end

---@param inputs table<string, unknown> selection inputs under the choice query
---@return integer chosen zero-based move slot under the query
local function choiceSlot(inputs)
  local choice = inputs.choice
  if type(choice) ~= "table" then
    error(BattleErrors.input("move choices name their move slot", {}))
  end
  local slot = (choice --[[@as table<string, unknown>]]).moveSlot
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
    error(BattleErrors.input("move choices name a non-negative move slot", {}))
  end
  entryAt(inputs.moves, slot --[[@as integer]])
  return slot --[[@as integer]]
end

---@param moves table<integer, unknown> persistent move entries under selection
---@param prevention table<string, unknown> gate state under selection
---@param slot integer zero-based move slot under the query
---@return integer effective power points for the slot
local function effectivePp(moves, prevention, slot)
  local pinned = prevention.pp
  if
    type(pinned) == "table" and type((pinned --[[@as table<integer, unknown>]])[slot]) == "number"
  then
    return (pinned --[[@as table<integer, integer>]])[slot]
  end
  local entry = moves[slot + 1] --[[@as table<string, unknown>]]
  if type(entry.pp) == "number" then
    return entry.pp --[[@as integer]]
  end
  return 0
end

--- Answers whether the chosen move is usable, naming the prevention gate
--- on rejection. Queries never draw and never spend power points.
---@param inputs table<string, unknown> selection inputs carrying actor, moves, prevention, stream, and choice
---@return table<string, unknown> verdict carrying usable plus the rejection reason
function MoveSelection.choices(inputs)
  assert(type(inputs) == "table", "usable-move checks read their selection inputs")
  local prevention = inputs.prevention
  if type(prevention) ~= "table" then
    error(BattleErrors.input("usable-move checks read their prevention state", {}))
  end
  local gates = prevention --[[@as table<string, unknown>]]
  local moves = inputs.moves --[[@as table<integer, unknown>]]
  local slot = choiceSlot(inputs)
  local entry = moves[slot + 1] --[[@as table<string, unknown>]]
  if effectivePp(moves, gates, slot) <= 0 then
    return { usable = false, reason = "no-pp" }
  end
  local disabled = gates.disabled
  if
    type(disabled) == "table" and (disabled --[[@as table<integer, unknown>]])[slot] == true
  then
    return { usable = false, reason = "disabled" }
  end
  if gates.encore ~= nil and gates.encore ~= slot then
    return { usable = false, reason = "encore" }
  end
  if gates.choiceLock ~= nil and gates.choiceLock ~= slot then
    return { usable = false, reason = "choice-lock" }
  end
  if
    gates.taunt == true and STATUS_MOVES[
      entry.move --[[@as string]]
    ] == true
  then
    return { usable = false, reason = "taunt" }
  end
  local imprisoned = gates.imprisoned
  if
    type(imprisoned) == "table"
    and (imprisoned --[[@as table<string, unknown>]])[
      entry.move --[[@as string]]
    ] == true
  then
    return { usable = false, reason = "imprison" }
  end
  return { usable = true, moveSlot = slot }
end

---@param inputs table<string, unknown> execution inputs under resolution
---@return table<string, unknown> validated execution inputs for the transition
local function checkResolveInputs(inputs)
  assert(type(inputs) == "table", "execution resolution reads its inputs")
  if type(inputs.actor) ~= "table" then
    error(BattleErrors.input("execution resolution names its actor", {}))
  end
  if type(inputs.requestedMove) ~= "string" or inputs.requestedMove == "" then
    error(BattleErrors.input("execution resolution names its requested move", {}))
  end
  if type(inputs.moves) ~= "table" then
    error(BattleErrors.input("execution resolution reads its move entries", {}))
  end
  if type(inputs.stream) ~= "table" then
    error(BattleErrors.input("execution resolution reads its battle stream", {}))
  end
  return inputs
end

--- Resolves the requested selection into its executing plan, keeping the
--- requested move, the executing move, and the power-point owner apart. A
--- called move executes the drawn identity while the owner stays on the
--- calling slot; an empty selection resolves to struggle as an explicit
--- action. Re-resolution preserves an already drawn move instead of
--- drawing again. Rejections raise typed input errors with no
--- random or power-point side effects.
---@param inputs table<string, unknown> execution inputs carrying actor, slots, moves, stream, and calling facts
---@return table<string, unknown> execution plan for the action-to-move transition
function MoveSelection.resolveExecution(inputs)
  local record = checkResolveInputs(inputs)
  if record.requestedMove == "STRUGGLE" then
    local struggle = {}
    for key, value in pairs(record) do
      struggle[key] = value
    end
    struggle.executingMove = "STRUGGLE"
    struggle.ppOwnerSlot = nil
    struggle.calledBy = nil
    return struggle
  end
  local slot = record.requestedSlot
  if slot ~= nil then
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
      error(BattleErrors.input("execution resolution names a non-negative requested slot", {}))
    end
    local entry = entryAt(record.moves, slot --[[@as integer]])
    if entry.move ~= record.requestedMove then
      error(BattleErrors.input("the requested move must own its requested slot", { slot = slot }))
    end
  end
  local plan = {}
  for key, value in pairs(record) do
    plan[key] = value
  end
  if plan.executingMove == nil then
    plan.executingMove = plan.requestedMove
  end
  if record.requestedMove == "SLEEP_TALK" and plan.executingMove == "SLEEP_TALK" then
    -- Sleep Talk draws at execution like every other calling move:
    -- the selection only tags the caller identity and leaves the
    -- drawn move, its gesture, and any failure to the shared
    -- continuation, so waking callers fail closed through the same
    -- failed-selection path as every other illegal call.
    if plan.calledBy == nil then
      plan.calledBy = "SLEEP_TALK"
    end
  end
  return plan
end

---@param badges unknown open badge set of the player profile
---@return integer? obedient level cap, nil when the badge count obeys at every level
local function obedienceCap(badges)
  if type(badges) ~= "table" then
    error(BattleErrors.input("obedience reads an open badge set", {}))
  end
  local count = 0
  for key, owned in pairs(badges) do
    if type(key) ~= "string" or key == "" or owned ~= true then
      error(BattleErrors.input("obedience reads an open badge set", {}))
    end
    count = count + 1
  end
  -- PlayerProfile_CountBadges counts every owned badge; the Fog (Johto
  -- index 3) and Mineral (index 5) tiers test their own flags.
  if count >= 8 then
    return nil
  end
  local cap = 10
  if count >= 1 then
    cap = 20
  end
  if count >= 2 then
    cap = 30
  end
  if badges.fog == true then
    cap = 50
  end
  if badges.mineral == true then
    cap = 70
  end
  return cap
end

--- Ports TryDisobedience (battle_controller_player.c) for a mon whose
--- before-action gates already passed. A traded mon above its badge cap
--- rolls (Random & 0xFF) * (level + cap) >> 8 against the cap; on a
--- defiance a sleeping Snore or Sleep Talk user ignores orders while
--- asleep, a second low roll uses a random selectable slot (Random & 3
--- redrawn past the ordered and unselectable slots, or nothing when none
--- remains), and otherwise Random & 0xFF against the level gap naps,
--- hits itself, or does nothing. Doing nothing also draws the
--- DisobeyNothing line variant (Random 3, 0). The executing slot's
--- target draw and every applied effect stay with the caller.
---@param inputs table<string, unknown> requested move and slot, move keys by slot, unselectable zero-based slots, level, traded, badges, asleep, napAllowed, and stream
---@return table<string, unknown> outcome naming obeys, asleep, orders, nap, hit-self, or nothing with its variant or drawn slot
function MoveSelection.obey(inputs)
  assert(type(inputs) == "table", "obedience reads its checkpoint inputs")
  if type(inputs.requestedMove) ~= "string" or inputs.requestedMove == "" then
    error(BattleErrors.input("obedience names its requested move", {}))
  end
  if type(inputs.traded) ~= "boolean" then
    error(BattleErrors.input("obedience reads its traded origin fact", {}))
  end
  if type(inputs.level) ~= "number" then
    error(BattleErrors.input("obedience reads its mon level", {}))
  end
  if type(inputs.moves) ~= "table" or type(inputs.unselectable) ~= "table" then
    error(BattleErrors.input("obedience reads the selectable move slots", {}))
  end
  local stream = inputs.stream --[[@as table<string, unknown>]]
  if type(stream) ~= "table" or type(stream.nextU16) ~= "function" then
    error(BattleErrors.input("obedience draws from the battle stream", {}))
  end
  local cap = obedienceCap(inputs.badges)
  local level = inputs.level --[[@as integer]]
  if inputs.traded ~= true or cap == nil or level <= cap then
    return { outcome = "obeys" }
  end
  local cause = { key = "OBEDIENCE" }
  local function scaledRoll()
    return math.floor((stream:nextU16("obedience", cause) % 256) * (level + cap) / 256)
  end
  local function nothing()
    return { outcome = "nothing", variant = stream:nextU16("obedience_variant", cause) % 4 }
  end
  if scaledRoll() < cap then
    return { outcome = "obeys" }
  end
  local requested = inputs.requestedMove
  if inputs.asleep == true and (requested == "SNORE" or requested == "SLEEP_TALK") then
    return { outcome = "asleep" }
  end
  if scaledRoll() < cap then
    local moves = inputs.moves --[[@as table<integer, string>]]
    local unselectable = inputs.unselectable --[[@as table<integer, boolean>]]
    local function blocked(slot)
      local move = moves[slot + 1]
      return slot == inputs.moveSlot or unselectable[slot] == true or type(move) ~= "string" or move == "NONE"
    end
    if blocked(0) and blocked(1) and blocked(2) and blocked(3) then
      return nothing()
    end
    local slot
    repeat
      slot = stream:nextU16("obedience_move", cause) % 4
    until not blocked(slot)
    return { outcome = "orders", moveSlot = slot, executingMove = moves[slot + 1] }
  end
  local gap = level - cap
  local roll = stream:nextU16("obedience_gap", cause) % 256
  if roll < gap and inputs.napAllowed == true then
    return { outcome = "nap" }
  end
  if roll - gap < gap then
    return { outcome = "hit-self" }
  end
  return nothing()
end

return MoveSelection
