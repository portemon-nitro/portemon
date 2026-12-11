-- Battle Bag item planning and execution over caller-owned battle state.
-- A choice names an inventory owner, an item key, and a combatant holder.
-- Planning validates the choice against declared stock minus outstanding
-- reservations and reports a deterministic consumption checkpoint with
-- its effect operations; PP servings use semantic move facts to cap
-- restoration at each move's native maximum. It
-- never consumes, books hidden reservations,
-- touches the live Bag, or draws. Execution revalidates the plan against
-- live battle state at the native checkpoint, consumes exactly one unit
-- into the battle-owned ledger, applies the planned operations, and
-- stamps the plan so rerunning it fails. Refused, stale, repeated, and
-- malformed plans raise typed failures with zero ledger, stock, random,
-- or live side effects.

local Errors = require("libs.errors.src.Errors")
local BattleErrors = require("libs.battle.src.errors")
local BattleContext = require("libs.battle.src.BattleContext")
local CaptureContext = require("libs.battle.src.gen4.CaptureContext")
local CaptureFormats = require("libs.battle.src.gen4.formats.CaptureFormats")
local Friendship = require("libs.mons.src.gen4.Friendship")
local NativeEffectHandlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
local Moves = require("libs.mons.src.gen4.Moves")
local PartyUse = require("libs.items.src.PartyUse")
local StatStages = require("libs.battle.src.gen4.StatStages")
local Status = require("libs.battle.src.gen4.Status")

local ItemUse = {}

ItemUse.CONSUMPTION_CHECKPOINT = "item_use"

---@class BattleItemTarget
---@field kind string target vocabulary, combatant for holder use
---@field combatant integer? holder identity for combatant targets

---@class BattleItemChoice
---@field inventoryId string battle inventory owner of the shared stack
---@field item string item key requested from the shared stack
---@field target BattleItemTarget chosen holder
---@field moveSlot integer? zero-based move slot for PP use

---@class BattleItemEffectOperation
---@field kind string operation vocabulary, restore and cure for servings, capture for thrown balls, flee for escape dolls
---@field amount integer? computed restoration of restore operations, nil otherwise
---@field slot integer? zero-based move slot for PP restoration
---@field maximum integer? maximum PP for PP restoration
---@field key string? persistent condition removed by cure operations, nil otherwise
---@field target BattleItemTarget holder the operation applies to

---@class ItemUsePlan
---@field item string? requested item key, nil for malformed choices
---@field inventoryId string? requested inventory owner, nil for malformed choices
---@field target BattleItemTarget detached copy of the chosen holder
---@field effectOperations BattleItemEffectOperation[] planned operations, empty when refused
---@field consumptionCheckpoint string checkpoint stamping the later consumption
---@field failureReason string? refusal code, nil for executable plans
---@field executed boolean? exactly-once stamp written by execution
---@field noEffect boolean? admitted native trainer no-effect serving, consumed without stat change
---@field friendshipBand integer? tier-selected item friendship band, nil without item flags or holder facts
---@field friendshipMood integer? source item mood beside the serving, 0 when the item names none
---@field friendshipBoost boolean? true while the holder's item boosts friendship gains

---@param target unknown candidate holder target under inspection
---@return BattleItemTarget detached copy of the holder target
local function copyTarget(target)
  assert(type(target) == "table", "battle item targets travel as records")
  local copied = target --[[@as BattleItemTarget]]
  return { kind = copied.kind, combatant = copied.combatant }
end

---@param view table<string, unknown> declared battle state under inspection
---@param inventoryId string inventory owner under inspection
---@param item string item key under inspection
---@return integer units still plannable after outstanding reservations
local function plannableUnits(view, inventoryId, item)
  local outstanding = view.outstanding
  if type(outstanding) ~= "table" then
    return 0
  end
  local reserved = 0
  for _, plan in
    ipairs(outstanding --[[@as ItemUsePlan[] ]])
  do
    if
      type(plan) == "table"
      and plan --[[@as ItemUsePlan]].failureReason == nil
      and plan --[[@as ItemUsePlan]].inventoryId == inventoryId
      and plan --[[@as ItemUsePlan]].item == item
    then
      reserved = reserved + 1
    end
  end
  return reserved
end

---@param choice unknown candidate item choice under inspection
---@param view unknown candidate declared battle state under inspection
---@return string? refusal code, nil when the choice is executable
local function refusalReason(choice, view)
  if
    type(choice) ~= "table" or type(choice --[[@as BattleItemChoice]].inventoryId) ~= "string"
  then
    return "unknown_inventory"
  end
  local named = choice --[[@as BattleItemChoice]]
  if type(named.item) ~= "string" then
    return "unknown_item"
  end
  if type(view) ~= "table" then
    return "unknown_inventory"
  end
  local declared = view --[[@as table<string, unknown>]]
  if type(declared.inventories) ~= "table" then
    return "unknown_inventory"
  end
  local inventories = declared.inventories --[[@as table<string, unknown>]]
  local stock = inventories[named.inventoryId]
  if type(stock) ~= "table" then
    return "unknown_inventory"
  end
  local quantities = stock --[[@as table<string, unknown>]].quantities
  if type(quantities) ~= "table" then
    return "unknown_inventory"
  end
  -- A special-capture mode's own ball is planned against the battle
  -- counter the mode owns, never against ordinary bag stock: the
  -- counter is the availability authority from admission to
  -- settlement, so an exhausted counter refuses the plan before any
  -- throw executes.
  local specialCounter = nil
  local declaredMode = declared.mode
  if type(declaredMode) == "string" and CaptureContext.isBall(named.item) then
    local okPolicy, policy = pcall(CaptureFormats.policyFor, CaptureFormats.register(), declaredMode)
    if okPolicy then
      -- A mode that owns a special ball (or an admitted-ball list)
      -- refuses every other ball at planning time, so the wrong
      -- throw is a refused decision here, never a mid-flight
      -- execution failure behind a special receipt.
      if policy.specialBall ~= nil and named.item ~= policy.specialBall then
        return "wrong_ball"
      end
      if policy.allowedBalls ~= nil then
        local admitted = false
        for _, allowed in ipairs(policy.allowedBalls) do
          admitted = admitted or allowed == named.item
        end
        if not admitted then
          return "wrong_ball"
        end
      end
      if policy.counter ~= nil and policy.specialBall == named.item then
        specialCounter = policy.counter --[[@as string]]
      end
    end
  end
  if specialCounter ~= nil then
    local counter = declared[specialCounter]
    if type(counter) ~= "number" or counter - plannableUnits(declared, named.inventoryId, named.item) < 1 then
      return "empty"
    end
  else
    local units = (quantities --[[@as table<string, integer>]])[named.item]
    if units == nil then
      return "unknown_item"
    end
    if type(units) ~= "number" then
      return "empty"
    end
    local available = units - plannableUnits(declared, named.inventoryId, named.item)
    if available < 1 then
      return "empty"
    end
  end
  if type(named.target) ~= "table" then
    return "invalid_target"
  end
  local target = named.target --[[@as BattleItemTarget]]
  if target.kind ~= "combatant" or type(target.combatant) ~= "number" then
    return "invalid_target"
  end
  if type(declared.combatants) ~= "table" then
    return "invalid_target"
  end
  local combatants = declared.combatants --[[@as table<integer, unknown>]]
  local holder = combatants[
    target.combatant --[[@as integer]]
  ]
  if holder == nil then
    return "invalid_target"
  end
  if named.moveSlot ~= nil then
    local slot = named.moveSlot
    local mon = type(holder) == "table" and (holder --[[@as table<string, unknown>]]).mon or nil
    local moves = type(mon) == "table" and (mon --[[@as table<string, unknown>]]).moves or nil
    if
      type(slot) ~= "number"
      or slot % 1 ~= 0
      or slot < 0
      or type(moves) ~= "table"
      or (moves --[[@as table<integer, unknown>]])[slot + 1] == nil
    then
      return "invalid_move"
    end
  end
  return nil
end

---@param code string refusal code under report
---@return Errors.Error typed failure carrying the refusal code
local function refusal(code)
  local messages = {
    unknown_inventory = "the battle inventory owner is unknown",
    unknown_item = "the battle inventory carries no such item",
    empty = "the shared stack has no plannable unit left",
    wrong_ball = "the capture mode admits only its own ball",
    invalid_target = "the chosen holder is not on the field",
    invalid_move = "the chosen move slot is not held by the holder",
    no_effect = "the serving would change neither health nor condition",
    invalid_plan = "battle item plans carry their declared choice",
    already_executed = "battle item plans execute exactly once",
  }
  return Errors.new(code, messages[code] or "the battle item choice is refused", { code = code })
end

--- Validates a choice against declared stock and outstanding plans.
--- Returns true for executable choices, or nil plus the typed refusal.
---@param choice BattleItemChoice candidate item choice under validation
---@param view table<string, unknown> declared battle state under validation
---@return boolean? true when the choice is executable
---@return Errors.Error? typed refusal when the choice cannot execute
function ItemUse.validateChoice(choice, view)
  local reason = refusalReason(choice, view)
  if reason ~= nil then
    return nil, refusal(reason)
  end
  return true
end

--- Resolves the generated semantic entry for a serving: absent fact
--- maps and absent entries raise missing behavior before anything is
--- consumed. Entries may carry the serving party use beside battle-use
--- riders, held-throw facts, and the trainer serving gate; each consumer
--- reads its own facts while genuinely foreign fields still fail.
---@param item string non-ball item key under classification
---@param itemFacts unknown immutable semantic facts by item key under inspection
---@return table<string, unknown> generated fact entry for the serving
local function semanticEntry(item, itemFacts)
  if type(itemFacts) ~= "table" then
    error(BattleErrors.missingBehavior("battle servings read their immutable item facts", { item = item }))
  end
  local entry = (itemFacts --[[@as table<string, unknown>]])[item]
  if type(entry) ~= "table" then
    error(BattleErrors.missingBehavior("battle servings read their immutable item facts", { item = item }))
  end
  for key in
    pairs(entry --[[@as table<string, unknown>]])
  do
    if
      key ~= "partyUse"
      and key ~= "battleUse"
      and key ~= "heldBehavior"
      and key ~= "naturalGift"
      and key ~= "fling"
      and key ~= "lowHpOnly"
      and key ~= "battleUseFunc"
      and key ~= "pocket"
    then
      error(BattleErrors.missingBehavior("battle item facts carry only their generated facts", {
        item = item,
        fact = tostring(key),
      }))
    end
  end
  return entry --[[@as table<string, unknown>]]
end

--- Reports whether a serving restores one chosen move: the native Restore
--- PP page asks for that move before the serving can be chosen, so its
--- choices carry a zero-based move slot while every other item carries none.
--- Absent facts classify as no selection; planning reports them as missing.
---@param item string item key under classification
---@param itemFacts table<string, unknown> immutable semantic facts by item key
---@return boolean true for one-move PP servings
function ItemUse.selectsMove(item, itemFacts)
  assert(type(itemFacts) == "table", "move selection reads the immutable item facts")
  local entry = itemFacts[item]
  local partyUse = type(entry) == "table" and (entry --[[@as table<string, unknown>]]).partyUse or nil
  return type(partyUse) == "table"
    and (partyUse --[[@as table<string, unknown>]]).kind == "pp"
    and (partyUse --[[@as table<string, unknown>]]).target == "one"
end

---@param restore unknown generated restore record under validation
---@param item string non-ball item key under the error context
local function checkRestoreShape(restore, item)
  if restore == nil then
    return
  end
  if type(restore) ~= "table" then
    error(BattleErrors.missingBehavior("battle servings carry their generated restore shape", { item = item }))
  end
  local record = restore --[[@as table<string, unknown>]]
  if record.kind == "full" or record.kind == "half" or record.kind == "quarter" then
    return
  end
  if record.kind == "fixed" then
    local amount = record.amount
    if type(amount) == "number" and amount % 1 == 0 and amount >= 1 then
      return
    end
  end
  error(BattleErrors.missingBehavior("battle servings carry their generated restore shape", { item = item }))
end

---@param partyUse table<string, unknown> generated party-use record under validation
---@param item string non-ball item key under the error context
local function checkMedicineShape(partyUse, item)
  if partyUse.kind ~= "medicine" then
    error(BattleErrors.missingBehavior("the battle models only ordinary living medicine", { item = item }))
  end
  if partyUse.revive ~= "none" then
    error(BattleErrors.missingBehavior("the battle models no revival servings", { item = item }))
  end
  local cures = partyUse.cures
  if cures ~= nil then
    if type(cures) ~= "table" then
      error(BattleErrors.missingBehavior("battle servings carry their generated cure flags", { item = item }))
    end
    for flag, enabled in
      pairs(cures --[[@as table<string, unknown>]])
    do
      if type(flag) ~= "string" or (enabled ~= true and enabled ~= false) then
        error(BattleErrors.missingBehavior("battle servings carry their generated cure flags", { item = item }))
      end
    end
  end
  checkRestoreShape(partyUse.restore, item)
end

---@param partyUse table<string, unknown> generated PP-use record under validation
---@param item string non-ball item key under the error context
local function checkPpShape(partyUse, item)
  if partyUse.target ~= "one" and partyUse.target ~= "all" then
    error(BattleErrors.missingBehavior("battle PP servings name one move or all moves", { item = item }))
  end
  if partyUse.boost ~= nil then
    error(BattleErrors.missingBehavior("battle bag use does not support PP boosts", { item = item }))
  end
  local restore = partyUse.restore
  if restore ~= "full" and (type(restore) ~= "number" or restore % 1 ~= 0 or restore < 1) then
    error(BattleErrors.missingBehavior("battle PP servings carry a valid restore amount", { item = item }))
  end
end

-- The shared poison cure clears either persistent record: the generated
-- poison flag names the cure family while the holder carries the
-- concrete record. Every other cure flag maps one-to-one to its holder
-- record.
---@param flag string generated cure flag under expansion
---@return string[] holder condition keys the flag may clear
local function cureTargets(flag)
  if flag == "poison" then
    return { "poison", "toxic" }
  end
  return { flag }
end

---@param holder unknown holder combatant under inspection
---@return table<string, boolean> persistent condition keys carried by the holder mon
local function holderConditions(holder)
  local present = {} ---@type table<string, boolean>
  if type(holder) ~= "table" then
    return present
  end
  local mon = (holder --[[@as table<string, unknown>]]).mon
  if type(mon) ~= "table" then
    return present
  end
  local condition = (mon --[[@as table<string, unknown>]]).condition
  if type(condition) ~= "table" then
    return present
  end
  local effects = (condition --[[@as table<string, unknown>]]).effects
  if type(effects) ~= "table" then
    return present
  end
  for _, effect in
    ipairs(effects --[[@as table<integer, unknown>]])
  do
    if type(effect) == "table" then
      local key = (effect --[[@as table<string, unknown>]]).key
      if type(key) == "string" then
        present[
          key --[[@as string]]
        ] = true
      end
    end
  end
  return present
end

---@param holder unknown holder combatant under inspection
---@return integer? current health, absent without a numeric record
---@return integer? maximum health, absent without a numeric record
local function holderHealth(holder)
  if type(holder) ~= "table" then
    return nil, nil
  end
  local record = holder --[[@as table<string, unknown>]]
  if type(record.hp) ~= "number" or type(record.maxHp) ~= "number" then
    return nil, nil
  end
  return record.hp, --[[@as integer]]
    record.maxHp --[[@as integer]]
end

-- Battle stage identities the generated battle use may raise, in stable
-- planning order.
local BATTLE_STAGE_ORDER = {
  "attack",
  "defense",
  "specialAttack",
  "specialDefense",
  "speed",
  "accuracy",
  "critical",
}

---@param holder unknown holder combatant under inspection
---@return table<string, integer> battle-local stages, flat when unreadable
local function holderStages(holder)
  if type(holder) ~= "table" then
    return {}
  end
  local stages = (holder --[[@as table<string, unknown>]]).stages
  if type(stages) ~= "table" then
    return {}
  end
  return stages --[[@as table<string, integer>]]
end

--- Plans one battle-only serving from its generated battle use without
--- mutating: nonzero stage flags plan one stage each while headroom
--- lasts, the critical flag plans focus only while the holder carries
--- no focus, the guard flag plans the side screen only while the
--- holder side carries no screen, and true cure flags plan volatile
--- clearing only while the holder carries the volatile. Stages gate on
--- visible headroom while focus, guard, and cures read the same live
--- battle-local effects execution uses, so servings without any
--- applicable effect plan nothing. Servings whose party use is not
--- deferred battle-only, or that carry no battle use, raise missing
--- behavior instead of guessing.
---@param item string non-ball item key under planning
---@param target BattleItemTarget detached holder target under planning
---@param view table<string, unknown> declared battle state under planning
---@param entry table<string, unknown> generated fact entry for the serving
---@return BattleItemEffectOperation[] planned battle operations, empty without effect
local function planBattleServing(item, target, view, entry)
  local partyUse = entry.partyUse --[[@as table<string, unknown>]]
  if partyUse.kind ~= "deferred" then
    error(BattleErrors.missingBehavior("the battle models only ordinary living medicine", { item = item }))
  end
  local battleUse = entry.battleUse
  if type(battleUse) ~= "table" then
    error(BattleErrors.missingBehavior("the battle models only ordinary living medicine", { item = item }))
  end
  local riders = battleUse --[[@as table<string, unknown>]]
  local operations = {} ---@type BattleItemEffectOperation[]
  local combatants = (view --[[@as table<string, unknown>]]).combatants --[[@as table<integer, unknown>]]
  local holder = type(combatants) == "table" and combatants[
    target.combatant --[[@as integer]]
  ] or nil
  local active = type(holder) == "table" and (holder --[[@as table<string, unknown>]]).active ~= nil
  local holderId = target.combatant --[[@as integer]]
  local context = BattleContext.wrap(view)
  local stages = holderStages(holder)
  local flags = riders.stages
  if type(flags) == "table" then
    local decoded = flags --[[@as table<string, integer>]]
    for _, stat in ipairs(BATTLE_STAGE_ORDER) do
      if stat ~= "critical" and type(decoded[stat]) == "number" and decoded[stat] ~= 0 and active then
        local current = stages[stat]
        if type(current) ~= "number" or current < StatStages.MAX then
          operations[#operations + 1] = { kind = "stage", stat = stat, target = copyTarget(target) }
        end
      end
    end
    if type(decoded.critical) == "number" and decoded.critical ~= 0 and active then
      if not context:hasBattleEffect(holderId, "focusenergy") then
        operations[#operations + 1] = { kind = "focus", target = copyTarget(target) }
      end
    end
  end
  if riders.guardSpec == true and active then
    local side = context:entryOf(holderId).side --[[@as integer]]
    if context:sideEffect(side, "mist") == nil then
      operations[#operations + 1] = { kind = "guard", target = copyTarget(target) }
    end
  end
  local cures = riders.cures
  if type(cures) == "table" and active then
    for _, flag in ipairs({ "confusion", "infatuation" }) do
      if
        (cures --[[@as table<string, unknown>]])[flag] == true and context:hasBattleEffect(holderId, flag)
      then
        operations[#operations + 1] = { kind = "cure", key = flag, target = copyTarget(target) }
      end
    end
  end
  return operations
end

---@param item string non-ball item key under planning
---@param target BattleItemTarget holder target under planning
---@param view table<string, unknown> declared battle state under planning
---@param partyUse table<string, unknown> generated PP-use facts for the serving
---@param moveFacts table<string, table<string, unknown>>? semantic move facts under PP planning
---@param moveSlot integer? zero-based slot chosen for one-move restorations
---@return BattleItemEffectOperation[] planned PP restorations, empty when no move can recover PP
local function planPpServing(item, target, view, partyUse, moveFacts, moveSlot)
  checkPpShape(partyUse, item)
  if type(moveFacts) ~= "table" then
    error(BattleErrors.missingBehavior("battle PP servings read their semantic move facts", { item = item }))
  end
  local combatants = (view --[[@as table<string, unknown>]]).combatants
  local holder = type(combatants) == "table"
      and (combatants --[[@as table<integer, unknown>]])[
        target.combatant --[[@as integer]]
      ]
    or nil
  local mon = type(holder) == "table" and (holder --[[@as table<string, unknown>]]).mon or nil
  local moves = type(mon) == "table" and (mon --[[@as table<string, unknown>]]).moves or nil
  if type(moves) ~= "table" then
    error(BattleErrors.missingBehavior("battle PP servings read the holder's move slots", { item = item }))
  end

  local slots = {} ---@type integer[]
  if partyUse.target == "all" then
    for slot in
      ipairs(moves --[[@as table<integer, unknown>]])
    do
      slots[#slots + 1] = slot - 1
    end
  else
    if type(moveSlot) ~= "number" or moveSlot % 1 ~= 0 or moveSlot < 0 then
      error(BattleErrors.missingBehavior("battle PP servings carry the selected move slot", { item = item }))
    end
    slots[1] = moveSlot
  end

  local operations = {} ---@type BattleItemEffectOperation[]
  for _, slot in ipairs(slots) do
    local move = (moves --[[@as table<integer, unknown>]])[slot + 1]
    if type(move) == "table" then
      local record = move --[[@as table<string, unknown>]]
      local key, current, ups = record.move, record.pp, record.ppUps
      if
        type(key) ~= "string"
        or type(current) ~= "number"
        or current % 1 ~= 0
        or current < 0
        or type(ups) ~= "number"
        or ups % 1 ~= 0
      then
        error(BattleErrors.missingBehavior("battle PP servings read complete move slots", { item = item }))
      end
      local facts = moveFacts[key]
      if type(facts) ~= "table" or type(facts.basePp) ~= "number" then
        error(BattleErrors.missingBehavior("battle PP servings read their move's base PP", { item = item, move = key }))
      end
      local maximum = Moves.maxPp(facts.basePp --[[@as integer]], ups --[[@as integer]])
      if current < maximum then
        local amount = partyUse.restore
        if amount == "full" then
          amount = maximum
        end
        assert(type(amount) == "number", "PP restoration facts carry a numeric amount after expansion")
        operations[#operations + 1] = {
          kind = "restore_pp",
          slot = slot,
          amount = amount --[[@as integer]],
          maximum = maximum,
          target = copyTarget(target),
        }
      end
    end
  end
  return operations
end

--- Plans one serving from its generated semantics without mutating: cure
--- operations name the concrete holder record each true cure flag
--- clears, restoration carries the exact generated amount, and PP
--- operations cap at the semantic maximum. Empty
--- operations report a serving with no effect. Battle-only servings
--- plan their stages, focus, guard, and volatile cures from the
--- generated battle use instead of medicine.
---@param item string non-ball item key under planning
---@param target BattleItemTarget detached holder target under planning
---@param view table<string, unknown> declared battle state under planning
---@param itemFacts table<string, unknown>? immutable semantic facts by item key under planning
---@param moveFacts table<string, table<string, unknown>>? immutable semantic move facts by key under planning
---@param moveSlot integer? zero-based slot chosen for one-move PP servings
---@return BattleItemEffectOperation[] planned serving operations, empty without effect
local function planServing(item, target, view, itemFacts, moveFacts, moveSlot)
  local entry = semanticEntry(item, itemFacts)
  local partyUse = entry.partyUse
  if type(partyUse) ~= "table" then
    error(BattleErrors.missingBehavior("battle servings carry their generated party use", { item = item }))
  end
  local record = partyUse --[[@as table<string, unknown>]]
  if record.kind == "pp" then
    return planPpServing(item, target, view, record, moveFacts, moveSlot)
  end
  if record.kind ~= "medicine" then
    return planBattleServing(item, target, view, entry)
  end
  checkMedicineShape(record, item)
  local operations = {} ---@type BattleItemEffectOperation[]
  local combatants = (view --[[@as table<string, unknown>]]).combatants --[[@as table<integer, unknown>]]
  local holder = type(combatants) == "table" and combatants[
    target.combatant --[[@as integer]]
  ] or nil
  local conditions = holderConditions(holder)
  local cures = partyUse.cures
  if type(cures) == "table" then
    local flags = {} ---@type string[]
    for flag, enabled in
      pairs(cures --[[@as table<string, unknown>]])
    do
      if enabled == true then
        flags[#flags + 1] = flag --[[@as string]]
      end
    end
    table.sort(flags)
    for _, flag in ipairs(flags) do
      for _, key in ipairs(cureTargets(flag)) do
        if conditions[key] == true then
          operations[#operations + 1] = { kind = "cure", key = key, target = copyTarget(target) }
          break
        end
      end
    end
  end
  local hp, maxHp = holderHealth(holder)
  if partyUse.restore ~= nil and hp ~= nil and maxHp ~= nil and hp > 0 and hp < maxHp then
    operations[#operations + 1] = {
      kind = "restore",
      amount = PartyUse.restoreAmount(maxHp, partyUse.restore --[[@as table<string, unknown>]]),
      target = copyTarget(target),
    }
  end
  return operations
end

--- Resolves the friendship facts for one planned serving from its
--- generated semantics and the holder's current record (the retail
--- battle item write in src/battle/battle_system.c): the tier-selected
--- band from the item's own low/mid/high parameters, the source item
--- mood, and whether the held item boosts friendship gains through its
--- canonical held behavior. Facts resolve at plan time from the same
--- holder state execution mutates; missing holder facts plan no band
--- instead of guessing.
---@param target BattleItemTarget detached holder target under planning
---@param view table<string, unknown> declared battle state under planning
---@param itemFacts table<string, unknown>? immutable semantic facts by item key under planning
---@param entry table<string, unknown> generated fact entry for the serving
---@return integer? band tier-selected item friendship band, nil without flags or facts
---@return integer mood source item mood beside the serving, 0 when unnamed
---@return boolean boost true while the held item boosts friendship gains
local function planFriendship(target, view, itemFacts, entry)
  local mood = 0
  local partyUse = entry.partyUse
  if type(partyUse) == "table" and type(partyUse.mood) == "number" then
    mood = partyUse.mood --[[@as integer]]
  end
  local band = nil
  local boost = false
  local combatants = (view --[[@as table<string, unknown>]]).combatants
  local holder = type(combatants) == "table"
      and (combatants --[[@as table<integer, unknown>]])[
        target.combatant --[[@as integer]]
      ]
    or nil
  local mon = type(holder) == "table" and (holder --[[@as table<string, unknown>]]).mon or nil
  if type(mon) ~= "table" then
    return band, mood, boost
  end
  local record = mon --[[@as table<string, unknown>]]
  if type(record.friendship) == "number" then
    local bands = type(partyUse) == "table" and (partyUse --[[@as table<string, unknown>]]).friendship or nil
    if type(bands) == "table" then
      band = Friendship.tierBand(bands --[[@as table<string, integer>]], record.friendship --[[@as integer]])
    end
    local held = record.heldItem
    if type(held) == "string" and type(itemFacts) == "table" then
      local heldEntry = (itemFacts --[[@as table<string, unknown>]])[held]
      if type(heldEntry) == "table" then
        local behavior = (heldEntry --[[@as table<string, unknown>]]).heldBehavior
        if
          type(behavior) == "table" and (behavior --[[@as table<string, unknown>]]).key == "friendship_up"
        then
          boost = true
        end
      end
    end
  end
  return band, mood, boost
end

--- Plans a choice without consuming: executable plans carry the
--- deterministic checkpoint and their effect operations, refused plans
--- carry the refusal code with no operations. Servings classify from the
--- immutable semantic facts: balls keep their capture plan while medicine
--- plans its generated restoration and persistent cures, servings without
--- effect refuse, and absent or unmodeled semantics raise missing
--- behavior. Neither touches live state.
---@param choice BattleItemChoice candidate item choice under planning
---@param view table<string, unknown> declared battle state under planning
---@param itemFacts table<string, unknown>? immutable semantic facts by item key for servings
---@param moveFacts table<string, table<string, unknown>>? immutable semantic move facts by key for PP servings
---@return ItemUsePlan detached plan for the choice
function ItemUse.plan(choice, view, itemFacts, moveFacts)
  local named = choice
  local item = nil
  local inventoryId = nil
  if type(named) == "table" then
    local specified = named --[[@as BattleItemChoice]]
    item = specified.item
    inventoryId = specified.inventoryId
  end
  local target = {}
  if
    type(named) == "table" and type(named --[[@as BattleItemChoice]].target) == "table"
  then
    target = copyTarget(named --[[@as BattleItemChoice]].target)
  end
  local reason = refusalReason(choice, view)
  if reason ~= nil then
    return {
      item = item,
      inventoryId = inventoryId,
      target = target,
      effectOperations = {},
      consumptionCheckpoint = ItemUse.CONSUMPTION_CHECKPOINT,
      failureReason = reason,
    }
  end
  local operations = {} ---@type BattleItemEffectOperation[]
  if CaptureContext.isBall(item) then
    operations[#operations + 1] = { kind = "capture", target = copyTarget(target) }
  else
    -- Retail escape dolls (battle_controller_player.c ~1747,
    -- BATTLE_SUBSCRIPT_ESCAPE_ITEM): wild use consumes one unit and
    -- flees outright. The generated battle use-function names them
    -- (dolls ride 3, servings 2, battle-only stats 0); party use stays
    -- "none" so only this branch classifies them.
    local entry = semanticEntry(item --[[@as string]], itemFacts)
    if entry.battleUseFunc == 3 then
      operations[#operations + 1] = { kind = "flee", target = copyTarget(target) }
    else
      local moveSlot = type(named) == "table" and (named --[[@as BattleItemChoice]]).moveSlot or nil
      operations =
        planServing(item --[[@as string]], target --[[@as BattleItemTarget]], view, itemFacts, moveFacts, moveSlot)
      if #operations == 0 then
        return {
          item = item,
          inventoryId = inventoryId,
          target = target,
          effectOperations = {},
          consumptionCheckpoint = ItemUse.CONSUMPTION_CHECKPOINT,
          failureReason = "no_effect",
        }
      end
      local band, mood, boost = planFriendship(target, view, itemFacts, entry)
      return {
        item = item,
        inventoryId = inventoryId,
        target = target,
        effectOperations = operations,
        consumptionCheckpoint = ItemUse.CONSUMPTION_CHECKPOINT,
        failureReason = nil,
        friendshipBand = band,
        friendshipMood = mood,
        friendshipBoost = boost,
      }
    end
  end
  return {
    item = item,
    inventoryId = inventoryId,
    target = target,
    effectOperations = operations,
    consumptionCheckpoint = ItemUse.CONSUMPTION_CHECKPOINT,
    failureReason = nil,
  }
end

--- Admits an explicitly requested native trainer no-effect serving: the
--- choice already validated stock, target, and move-slot ownership through
--- plan (failureReason no_effect with a clean refusal reason), so the
--- admitted plan carries empty effect operations with no failure and reuses
--- the single execute consumption transaction. Malformed stock, target, or
--- ledger state still fails in execute before any partial mutation. Player
--- no-effect refusals never pass through here.
---@param plan table<string, unknown> no-effect plan under admission
---@return table<string, unknown> executable admitted plan with empty effects and noEffect set
function ItemUse.admitTrainerNoEffect(plan)
  assert(type(plan) == "table", "trainer no-effect admission requires its plan")
  local admitted = plan --[[@as table<string, unknown>]]
  if admitted.failureReason ~= "no_effect" then
    error(refusal("invalid_plan"))
  end
  if type(admitted.item) ~= "string" or type(admitted.inventoryId) ~= "string" then
    error(refusal("invalid_plan"))
  end
  if type(admitted.target) ~= "table" then
    error(refusal("invalid_target"))
  end
  return {
    item = admitted.item,
    inventoryId = admitted.inventoryId,
    target = copyTarget(admitted.target --[[@as BattleItemTarget]]),
    moveSlot = admitted.moveSlot,
    effectOperations = {},
    consumptionCheckpoint = ItemUse.CONSUMPTION_CHECKPOINT,
    failureReason = nil,
    noEffect = true,
  }
end

---@param plan unknown candidate plan under execution
---@param battle unknown candidate battle-owned execution state
---@return table<string, unknown> battle inventory stock record under execution
local function checkStock(plan, battle)
  local executable = plan --[[@as ItemUsePlan]]
  assert(type(battle) == "table", "battle item execution owns its battle state")
  local owned = battle --[[@as table<string, unknown>]]
  assert(type(owned.inventories) == "table", "battle item execution owns its battle stock")
  local inventories = owned.inventories --[[@as table<string, unknown>]]
  local stock = inventories[
    executable.inventoryId --[[@as string]]
  ]
  if type(stock) ~= "table" then
    error(refusal("unknown_inventory"))
  end
  return stock --[[@as table<string, unknown>]]
end

--- Applies one serving plan to its live holder: restoration heals toward
--- the ceiling, PP restoration uses the move owner, and persistent cures
--- remove their named condition through the status owner. Battle
--- operations (stages, focus, guard, volatile cures) apply through their
--- own owner beside this one; unknown operation kinds never execute.
--- Both live health mirrors agree afterwards. Reports whether any serving
--- operation took effect at execution: retail gates the friendship and mood
--- writes on exactly this signal (battle_system.c ret == TRUE), so a planned
--- serving whose operations all no-op against live state writes neither fact.
---@param executable ItemUsePlan executable serving plan under execution
---@param battle table<string, unknown> battle-owned state under mutation
---@param holder table<string, unknown> live holder combatant under mutation
---@return integer actual health gained after ceiling capping
---@return integer actual PP restored across addressed moves
---@return boolean effected true when at least one serving operation took effect
local function applyServing(executable, battle, holder)
  local hp = holder.hp
  local maxHp = holder.maxHp
  assert(type(hp) == "number" and type(maxHp) == "number", "servings apply to a recorded holder")
  local gained = 0
  local gainedPp = 0
  local effected = false
  local context = BattleContext.wrap(battle)
  for _, operation in
    ipairs(executable.effectOperations --[[@as BattleItemEffectOperation[] ]])
  do
    local effect = operation --[[@as BattleItemEffectOperation]]
    if effect.kind == "restore" then
      local amount = effect.amount
      assert(type(amount) == "number", "restore operations carry their computed amount")
      local capped = math.min(maxHp --[[@as integer]], hp --[[@as integer]] + amount --[[@as integer]])
      local delta = capped - hp --[[@as integer]]
      gained = gained + delta
      if delta > 0 then
        effected = true
      end
      hp = capped
    elseif effect.kind == "restore_pp" then
      local slot, amount, maximum = effect.slot, effect.amount, effect.maximum
      assert(
        type(slot) == "number" and type(amount) == "number" and type(maximum) == "number",
        "PP restoration operations carry slot, amount, and maximum"
      )
      local restored = context:restorePp(
        executable.target.combatant --[[@as integer]],
        slot --[[@as integer]],
        amount --[[@as integer]],
        maximum --[[@as integer]]
      )
      gainedPp = gainedPp + restored
      if restored > 0 then
        effected = true
      end
    elseif effect.kind == "cure" and effect.key ~= "confusion" and effect.key ~= "infatuation" then
      local mon = holder.mon
      if type(mon) ~= "table" then
        error(BattleErrors.invalidState("battle servings cure their holder record", {}))
      end
      if
        Status.cure(mon --[[@as table<string, unknown>]], effect.key --[[@as string]])
      then
        effected = true
      end
    elseif effect.kind ~= "stage" and effect.kind ~= "focus" and effect.kind ~= "guard" and effect.kind ~= "cure" then
      error(refusal("invalid_plan"))
    end
  end
  holder.hp = hp
  local mon = holder.mon
  if type(mon) == "table" then
    local condition = (mon --[[@as table<string, unknown>]]).condition
    if type(condition) == "table" then
      (condition --[[@as table<string, unknown>]]).currentHp = hp
    end
  end
  return gained, gainedPp, effected
end

--- Applies the planned friendship band and source mood to the holder's
--- mon record (the retail battle item write beside a successful
--- serving): the band resolves through the shared item write with the
--- luxury, same-section, and held-boost bonuses against the live battle
--- location, and the mood clamps to the signed byte. Holders without a
--- mon record or without numeric friendship/mood facts keep their
--- history: servings on partial records still heal and cure. Like the
--- source battle write, eggs are not singled out here.
---@param executable ItemUsePlan executable serving plan under execution
---@param battle table<string, unknown> battle-owned execution state under mutation
---@param holder table<string, unknown> live holder combatant under mutation
local function applyFriendshipAndMood(executable, battle, holder)
  local mon = holder.mon
  if type(mon) ~= "table" then
    return
  end
  local record = mon --[[@as table<string, unknown>]]
  local band = executable.friendshipBand
  if band ~= nil and type(record.friendship) == "number" then
    assert(type(band) == "number" and band % 1 == 0, "planned friendship bands are integers")
    local origin = record.origin
    local egg = record.egg
    record.friendship = Friendship.applyItem({
      friendship = record.friendship --[[@as integer]],
      ball = type(origin) == "table" and (origin --[[@as table<string, unknown>]]).ball or nil,
      eggLocation = type(egg) == "table" and (egg --[[@as table<string, unknown>]]).location or nil,
      heldBoost = executable.friendshipBoost == true,
    }, band --[[@as integer]], battle.location --[[@as integer|nil]])
  end
  local mood = executable.friendshipMood
  if mood ~= nil and mood ~= 0 and type(record.mood) == "number" then
    assert(type(mood) == "number" and mood % 1 == 0, "planned item moods are integers")
    record.mood = Friendship.applyMood(record.mood --[[@as integer]], mood --[[@as integer]])
  end
end

--- Applies the battle operations of one serving plan through the
--- battle-local owners: stages climb one step through the stage owner,
--- focus roots the focus-energy volatile, guard screens the holder side
--- with mist, and volatile cures lift confusion and infatuation.
--- Already-focused holders and screened sides stay untouched; missing
--- volatiles clear to nothing. Only plans carrying battle operations
--- reach this owner. Reports whether any operation took effect, the same
--- execution-time signal the serving owner reports for the friendship
--- and mood gate.
---@param executable ItemUsePlan executable serving plan under execution
---@param battle table<string, unknown> battle-owned execution state under mutation
---@param holder table<string, unknown> live holder combatant under mutation
---@return boolean effected true when at least one battle operation took effect
local function applyBattleUse(executable, battle, holder)
  local target = executable.target --[[@as BattleItemTarget]]
  local holderId = target.combatant --[[@as integer]]
  local cause = { kind = "item", item = executable.item, combatant = holderId }
  local context = BattleContext.wrap(battle)
  local effected = false
  for _, operation in
    ipairs(executable.effectOperations --[[@as BattleItemEffectOperation[] ]])
  do
    local effect = operation --[[@as BattleItemEffectOperation]]
    if effect.kind == "stage" then
      local stages = holder.stages --[[@as table<string, integer>]]
      local stat = effect.stat --[[@as string]]
      local next = StatStages.change(stages[stat] --[[@as integer]], 1)
      if next ~= stages[stat] then
        context:changeStage(holderId, stat, next, cause)
        effected = true
      end
    elseif effect.kind == "focus" then
      if not context:hasBattleEffect(holderId, "focusenergy") then
        local entry = context:entryOf(holderId)
        if entry.activation == nil then
          error(BattleErrors.invalidState("battle servings focus a live entry", { combatant = holderId }))
        end
        context:addBattleEffect(
          NativeEffectHandlers.definitionFor("focusenergy"),
          { kind = "active", combatant = holderId, activation = entry.activation },
          cause,
          { version = 1 }
        )
        effected = true
      end
    elseif effect.kind == "guard" then
      local side = context:entryOf(holderId).side
      if
        context:sideEffect(side --[[@as integer]], "mist") == nil
      then
        context:addBattleEffect(
          NativeEffectHandlers.definitionFor("mist"),
          { kind = "side", side = side },
          cause,
          { version = 1, turns = 5 }
        )
        effected = true
      end
    elseif effect.kind == "cure" and (effect.key == "confusion" or effect.key == "infatuation") then
      if
        context:removeBattleEffect(holderId, effect.key --[[@as string]])
      then
        effected = true
      end
    end
  end
  return effected
end

---@param operations table<integer, table<string, unknown>> planned effect operations under inspection
---@return boolean true when at least one operation needs the battle-local owners
local function hasBattleOperations(operations)
  for _, operation in ipairs(operations) do
    local effect = operation --[[@as BattleItemEffectOperation]]
    if
      effect.kind == "stage"
      or effect.kind == "focus"
      or effect.kind == "guard"
      or (effect.kind == "cure" and (effect.key == "confusion" or effect.key == "infatuation"))
    then
      return true
    end
  end
  return false
end

--- Executes a plan exactly once at its checkpoint: one unit leaves battle
--- stock, one delta enters the battle ledger, servings apply their planned
--- restoration and persistent cures to the holder while battle operations
--- apply through the battle-local owners, and the plan is stamped. Ball plans spend the same owned unit
--- and return the capture outcome shape for the capture owner to settle:
--- the session routes ball plans to the capture path with full battle and
--- stream context, which this planner never fabricates. Refused, stale,
--- repeated, and malformed plans raise their typed failure before any
--- mutation.
---@param plan ItemUsePlan executable plan under execution
---@param battle table<string, unknown> battle-owned execution state being consumed
---@param rng table<string, unknown>? accepted battle stream, never drawn by deterministic use
---@return table<string, unknown> execution outcome marking the consumption, the actual restoration, and the holder
function ItemUse.execute(plan, battle, rng)
  assert(rng == nil or type(rng) == "table", "battle item execution accepts the battle stream")
  if type(plan) ~= "table" then
    error(refusal("invalid_plan"))
  end
  local executable = plan --[[@as ItemUsePlan]]
  if type(executable.item) ~= "string" or type(executable.inventoryId) ~= "string" then
    error(refusal("invalid_plan"))
  end
  if executable.failureReason ~= nil then
    error(refusal(executable.failureReason))
  end
  if executable.executed == true then
    error(refusal("already_executed"))
  end
  local stock = checkStock(plan, battle)
  local quantities = stock.quantities
  if type(quantities) ~= "table" then
    error(refusal("unknown_inventory"))
  end
  local units = (quantities --[[@as table<string, integer>]])[
    executable.item --[[@as string]]
  ]
  if units == nil then
    error(refusal("unknown_item"))
  end
  if type(units) ~= "number" or units < 1 then
    error(refusal("empty"))
  end
  local owned = battle --[[@as table<string, unknown>]]
  if type(executable.target) ~= "table" then
    error(refusal("invalid_target"))
  end
  local target = executable.target --[[@as BattleItemTarget]]
  if target.kind ~= "combatant" or type(target.combatant) ~= "number" then
    error(refusal("invalid_target"))
  end
  if type(owned.combatants) ~= "table" then
    error(refusal("invalid_target"))
  end
  local combatants = owned.combatants --[[@as table<integer, table<string, unknown>>]]
  local holder = combatants[
    target.combatant --[[@as integer]]
  ]
  if type(holder) ~= "table" then
    error(refusal("invalid_target"))
  end
  if type(holder.hp) ~= "number" or type(holder.maxHp) ~= "number" or holder.hp <= 0 then
    error(refusal("invalid_target"))
  end
  assert(type(owned.ledger) == "table", "battle item execution owns its outcome ledger")
  local ledger = owned.ledger; --[[@as table<integer, table<string, unknown>>]]
  (quantities --[[@as table<string, integer>]])[
    executable.item --[[@as string]]
  ] = units - 1
  ledger[#ledger + 1] = {
    inventoryId = executable.inventoryId,
    item = executable.item,
    delta = -1,
    checkpoint = executable.consumptionCheckpoint,
  }
  -- Admitted native trainer no-effect servings consume one unit through
  -- the same transaction with no stat change: empty effect operations are
  -- valid only under explicit admission, never for player refusals.
  if executable.noEffect == true then
    if #executable.effectOperations ~= 0 then
      error(refusal("invalid_plan"))
    end
    executable.executed = true
    return { consumed = true, noEffect = true, target = copyTarget(target) }
  end
  if CaptureContext.isBall(executable.item) then
    executable.executed = true
    return { consumed = true, result = { ball = executable.item, target = target.combatant } }
  end
  for _, operation in
    ipairs(executable.effectOperations --[[@as BattleItemEffectOperation[] ]])
  do
    local effect = operation --[[@as BattleItemEffectOperation]]
    if effect.kind == "flee" then
      executable.executed = true
      return { consumed = true, fled = true, target = copyTarget(target) }
    end
  end
  local restored, restoredPp, servingEffected = applyServing(executable, battle, holder)
  local battleEffected = false
  if
    hasBattleOperations(executable.effectOperations --[[@as table<integer, table<string, unknown>>]])
  then
    battleEffected = applyBattleUse(executable, battle, holder)
  end
  -- Successful servings write friendship and mood beside the effect
  -- (battle_system.c gates both writes on its ret signal); a planned
  -- serving whose operations all no-op against live state writes neither
  -- fact. Admitted no-effect servings return before this point, so only
  -- effected servings reach the write.
  if servingEffected or battleEffected then
    applyFriendshipAndMood(executable, battle, holder)
  end
  executable.executed = true
  return { consumed = true, restored = restored, restoredPp = restoredPp, target = copyTarget(target) }
end

return ItemUse
