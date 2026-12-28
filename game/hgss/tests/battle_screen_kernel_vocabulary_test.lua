-- Kernel-vocabulary coverage for the visible-cue player: every public
-- kernel event kind the native session actually emits receives an
-- intentional presentation (narration, health motion, or an explicit
-- silent accounting treatment) instead of the unknown-effect placeholder.
-- Synthetic packets use the real kernel payload shapes through the real
-- cue player; end-to-end production delivery is owned by the live screen
-- suite with its real completion.

local Assert = require("tests.support.Assert")
local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")

local T = {}

local TICK = 1 / 60

---@param combatant integer
---@param hp integer
---@param maxHp integer
---@return table checkpoint fragment for one combatant
local function checkpoint(combatant, hp, maxHp)
  return {
    activation = combatant,
    controller = combatant == 1 and "player" or "wild",
    experience = 100,
    form = 0,
    hp = hp,
    maxHp = maxHp,
    participant = combatant,
    position = combatant,
    side = combatant == 1 and 1 or 2,
    species = "EEVEE",
  }
end

---@return table detached dynamic view with a full-health player lead and foe
local function openingView()
  local function record(combatant, hp, own)
    return {
      combatant = combatant,
      participant = combatant == 3 and 2 or combatant,
      side = own and 1 or 2,
      controller = own and "player" or "wild",
      active = true,
      hp = hp,
      maxHp = combatant == 1 and 52 or 57,
      species = "EEVEE",
      form = 0,
      name = own and "LEAD" or "FOE",
      level = 20,
      selector = own and "back" or "front",
      moves = own and { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } } or nil,
      experience = 8000,
    }
  end
  return {
    round = 1,
    status = "running",
    own = { record(1, 52, true) },
    foes = { record(3, 57, false) },
    participants = {},
    environment = {},
  }
end

---@param id integer packet identity under test driving
---@param events table ordered sanitized events under test driving
---@param after table detached after view under test driving
---@return table delivery-shaped packet
local function packet(id, events, after)
  for index, entry in ipairs(events) do
    entry.sequence = index
  end
  return {
    launchId = "vocabulary-probe",
    packetId = id,
    events = events,
    before = openingView(),
    after = after or openingView(),
    request = nil,
    result = nil,
  }
end

---@param kind string kernel event kind under test driving
---@param payload table kernel payload under test driving
---@param afterHp table<integer, integer>? checkpoint health by combatant
---@return table one sanitized event
local function event(kind, payload, afterHp)
  local combatants = {}
  local hp = {}
  for combatant, health in pairs(afterHp or {}) do
    combatants[combatant] = checkpoint(combatant, health, combatant == 1 and 52 or 57)
    hp[combatant] = health
  end
  -- Synthetic emissions carry the same identity facts production
  -- does: the actor behind the cause and the targeted battler resolve
  -- through the event-time views at selection.
  local user = payload.user or payload.combatant
  local target = payload.target or payload.combatant
  return {
    sequence = 1,
    kind = kind,
    cause = { key = "TACKLE" },
    audience = "public",
    actors = { { combatant = type(user) == "number" and user or 1 } },
    targets = { { combatant = type(target) == "number" and target or 3 } },
    payload = payload,
    after = { hp = hp, combatants = combatants },
  }
end

---@param timeline table cue player under test driving
local function drain(timeline)
  for _ = 1, 600 do
    if timeline:settled() then
      return
    end
    timeline:update(TICK, function(_)
      return true
    end)
  end
  error("the cue player never settled", 0)
end

---@param timeline table cue player under test driving
---@return string every narration page shown while draining, joined
local function collectMessages(timeline)
  local seen = {}
  local last = nil
  for _ = 1, 600 do
    local current = timeline:message()
    if current ~= "" and current ~= last then
      seen[#seen + 1] = current
      last = current
    end
    if timeline:settled() then
      return table.concat(seen, "\n")
    end
    timeline:update(TICK, function(_)
      return true
    end)
  end
  error("the cue player never settled", 0)
end

---@param timeline table cue player under test driving
---@param text string forbidden narration fragment
local function assertNoPlaceholder(timeline, text)
  for _, note in ipairs(timeline:diagnostics()) do
    Assert.isTrue(note:find(text, 1, true) == nil, "no diagnostic escapes for ordinary events: " .. tostring(note))
  end
end

function T.missed_attack_narrates_a_miss()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local missed = event("missed", { target = 3 }, { [1] = 52, [3] = 57 })
  missed.actors = { { combatant = 1 } }
  timeline:present(packet(1, { missed }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("miss", 1, true) ~= nil, "a missed attack narrates its miss: " .. messages)
  Assert.isTrue(
    messages:find("unrepresentable", 1, true) == nil,
    "a missed attack never shows the placeholder: " .. messages
  )
  assertNoPlaceholder(timeline, "missed")
end

function T.immune_strike_announces_the_move_then_the_immunity()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local immune = event("immune", { target = 3 }, { [1] = 52, [3] = 57 })
  immune.actors = { { combatant = 1 } }
  timeline:present(packet(1, { immune }))
  -- collectMessages errors when the cue player never settles, so a
  -- stuck immunity line fails here instead of hanging a battle.
  local messages = collectMessages(timeline)
  local usedAt = messages:find("used Tackle!", 1, true)
  local immuneAt = messages:find("affect the wild", 1, true)
  Assert.notNil(usedAt, "an immune strike announces the move it used: " .. messages)
  Assert.notNil(immuneAt, "an immune strike narrates the immunity: " .. messages)
  Assert.isTrue(usedAt < immuneAt, "the move announcement precedes the immunity line: " .. messages)
  assertNoPlaceholder(timeline, "immune")
end

function T.status_infliction_narrates_its_condition()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, { event("status", { target = 3, key = "poison" }, { [1] = 52, [3] = 57 }) }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("FOE", 1, true) ~= nil, "the condition names its battler: " .. messages)
  Assert.isTrue(
    messages:find("unrepresentable", 1, true) == nil,
    "a condition never shows the placeholder: " .. messages
  )
  assertNoPlaceholder(timeline, "status")
end

function T.healing_moves_health_without_placeholder()
  local timeline = BattleTimeline.new({})
  local hurt = openingView()
  hurt.own[1].hp = 20
  timeline:reset(hurt)
  timeline:present(packet(1, { event("healed", { target = 1, restored = 10 }, { [1] = 30, [3] = 57 }) }))
  drain(timeline)
  local shown = nil
  for _, battler in ipairs(timeline:battlers()) do
    if battler.combatant == 1 then
      shown = battler
    end
  end
  Assert.notNil(shown, "the healed battler still plays")
  Assert.equal(shown.hp, 30, "healing animates toward its checkpoint")
  assertNoPlaceholder(timeline, "healed")
end

function T.residual_tick_damages_with_a_message()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, { event("tick", { combatant = 1, key = "poison", amount = 6 }, { [1] = 46, [3] = 57 }) }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("LEAD", 1, true) ~= nil, "residual damage names its battler: " .. messages)
  Assert.isTrue(
    messages:find("unrepresentable", 1, true) == nil,
    "residual damage never shows the placeholder: " .. messages
  )
  local shown = nil
  for _, battler in ipairs(timeline:battlers()) do
    if battler.combatant == 1 then
      shown = battler
    end
  end
  Assert.notNil(shown, "the damaged battler still plays")
  Assert.equal(shown.hp, 46, "residual damage animates toward its checkpoint")
  assertNoPlaceholder(timeline, "tick")
end

function T.binding_tick_names_its_binding_move()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local tick = event("tick", { combatant = 1, key = "bind", amount = 3 }, { [1] = 49, [3] = 57 })
  tick.presentation = { operation = { kind = "residual", effect = "bind", bindingMove = "WRAP" } }
  timeline:present(packet(1, { tick }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("LEAD is hurt by", 1, true) ~= nil, "the binding tick names its battler: " .. messages)
  Assert.isTrue(messages:find("WRAP", 1, true) ~= nil, "the binding tick names its binding move: " .. messages)
end

function T.refused_actions_narrate_their_source_lines()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, {
    event("blocked", { combatant = 1, key = "flinch" }, { [1] = 52, [3] = 57 }),
    event("blocked", { combatant = 1, key = "disable", move = "TACKLE" }, { [1] = 52, [3] = 57 }),
  }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("LEAD flinched!", 1, true) ~= nil, "a flinch narrates: " .. messages)
  Assert.isTrue(messages:find("is disabled!", 1, true) ~= nil, "a disabled move narrates: " .. messages)
  Assert.isTrue(messages:find("Tackle", 1, true) ~= nil, "the refusal names the disabled move: " .. messages)
  Assert.throws(function()
    local unknown = BattleTimeline.new({})
    unknown:reset(openingView())
    unknown:present(packet(1, { event("blocked", { combatant = 1, key = "imaginary" }, { [1] = 52, [3] = 57 }) }))
    drain(unknown)
  end, "an unknown refusal fails instead of narrating nothing")
end

function T.disable_application_names_the_disabled_move()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local used = event("move-used", { user = 3, targets = 1 }, { [1] = 52, [3] = 57 })
  used.cause = { kind = "move", key = "DISABLE", combatant = 3, activation = 3 }
  used.actors = { { combatant = 3 } }
  used.targets = { { combatant = 1 } }
  used.presentation = {
    operation = {
      kind = "disable-applied",
      subject = { combatant = 1, activation = 1 },
      source = { kind = "move", key = "DISABLE", actor = { combatant = 3, activation = 3 } },
      move = "TACKLE",
    },
  }
  timeline:present(packet(1, { used }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("used Disable!", 1, true) ~= nil, "Disable announces itself: " .. messages)
  Assert.isTrue(
    messages:find("LEAD's Tackle is disabled!", 1, true) ~= nil,
    "the application names the disabled move: " .. messages
  )
  assertNoPlaceholder(timeline, "disable")
end

function T.encore_application_names_the_encored_battler()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local used = event("move-used", { user = 3, targets = 1 }, { [1] = 52, [3] = 57 })
  used.cause = { kind = "move", key = "ENCORE", combatant = 3, activation = 3 }
  used.actors = { { combatant = 3 } }
  used.targets = { { combatant = 1 } }
  used.presentation = {
    operation = {
      kind = "encore-applied",
      subject = { combatant = 1, activation = 1 },
      source = { kind = "move", key = "ENCORE", actor = { combatant = 3, activation = 3 } },
      move = "TACKLE",
    },
  }
  timeline:present(packet(1, { used }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("used Encore!", 1, true) ~= nil, "Encore announces itself: " .. messages)
  Assert.isTrue(
    messages:find("LEAD received an encore!", 1, true) ~= nil,
    "the application names the encored battler: " .. messages
  )
  assertNoPlaceholder(timeline, "encore")
end

function T.turn_end_expiries_narrate_or_stay_silent_by_source()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, {
    event("expire", { combatant = 1, key = "bind", move = "WRAP" }, { [1] = 52, [3] = 57 }),
    event("expire", { side = 1, key = "reflect" }, { [1] = 52, [3] = 57 }),
    event("expire", { key = "raindance" }, { [1] = 52, [3] = 57 }),
    event("expire", { combatant = 1, key = "protect" }, { [1] = 52, [3] = 57 }),
  }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("LEAD was freed from WRAP!", 1, true) ~= nil, "a released trap narrates: " .. messages)
  Assert.isTrue(messages:find("Your team's REFLECT wore off!", 1, true) ~= nil, "a side condition ends: " .. messages)
  Assert.isTrue(messages:find("The rain stopped.", 1, true) ~= nil, "weather ends: " .. messages)
  Assert.throws(function()
    local unknown = BattleTimeline.new({})
    unknown:reset(openingView())
    unknown:present(packet(1, { event("expire", { combatant = 1, key = "imaginary" }, { [1] = 52, [3] = 57 }) }))
    drain(unknown)
  end, "an unknown expiry fails instead of narrating nothing")
end

-- subscript_0097_CurseGhost drains the user, then names user and cursed.
function T.ghost_curse_cost_drains_the_user_then_names_both_battlers()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local cost = event("health-cost", { target = 1 }, { [1] = 26, [3] = 57 })
  cost.presentation = {
    operation = {
      kind = "health-cost",
      subject = { combatant = 1, activation = 1 },
      reason = "ghost-curse",
      relation = "follows-owner",
      ownerEventSequence = 1,
      cursed = { combatant = 3, activation = 3 },
    },
  }
  local owner = event("acknowledge", { combatant = 1 }, { [1] = 52, [3] = 57 })
  cost.sequence = 2
  timeline:present(packet(1, { owner, cost }))
  local messages = collectMessages(timeline)
  Assert.isTrue(
    messages:find("LEAD cut its own HP and laid a curse on the wild ", 1, true) ~= nil,
    "the curse names its user and the cursed battler: " .. messages
  )
end

-- subscript_0067_Mimic names the user and the learned move.
function T.mimic_names_the_learned_move()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, { event("mimicked", { user = 1, target = 3, copied = "GROWL", slot = 0 }) }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("LEAD learned GROWL!", 1, true) ~= nil, "Mimic names the learned move: " .. messages)
end

---@return table detached dynamic view with the lead withdrawn and its reserve active
local function arrivedView()
  local after = openingView()
  after.own = {
    {
      combatant = 1,
      participant = 1,
      side = 1,
      controller = "player",
      active = false,
      hp = 0,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "LEAD",
      level = 20,
      selector = "back",
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 8000,
    },
    {
      combatant = 2,
      participant = 1,
      side = 1,
      controller = "player",
      active = true,
      hp = 40,
      maxHp = 40,
      species = "EEVEE",
      form = 0,
      name = "RESERVE",
      level = 18,
      selector = "back",
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 7000,
    },
  }
  return after
end

function T.replacement_switch_reveals_its_arrival()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local after = arrivedView()
  timeline:present(packet(1, { event("switch", { position = 1, from = 1, to = 2 }, { [1] = 0, [3] = 57 }) }, after))
  drain(timeline)
  -- The screen reconciles against timeline order, which the reveal cue
  -- already extended with the arrival.
  local known = {}
  for _, id in ipairs(timeline:order()) do
    known[id] = true
  end
  for _, group in ipairs({ after.own, after.foes }) do
    for _, record in ipairs(group) do
      timeline:reconcileBattler(record, known[record.combatant] == true)
    end
  end
  drain(timeline)
  local states = {}
  for _, battler in ipairs(timeline:battlers()) do
    states[battler.combatant] = battler.visible
  end
  Assert.isFalse(states[1], "the departed battler stays hidden")
  Assert.isTrue(states[2] == true, "the replacement reveals once its cue drains")
  assertNoPlaceholder(timeline, "switch")
end

-- subscript_0175_PivotMove then FaintAfterMove: a U-turn knockout keeps
-- the felled foe on the field through the pivot prompt; the user goes
-- back and its replacement arrives before the foe faints.
function T.knockout_pivot_sends_in_before_the_felled_foe_faints()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local felled = openingView()
  felled.foes[1].hp = 0
  timeline:present(packet(1, { event("switch-ready", { departing = 1, position = 1 }, { [1] = 52, [3] = 0 }) }, felled))
  drain(timeline)
  local function visibility()
    local states = {}
    for _, battler in ipairs(timeline:battlers()) do
      states[battler.combatant] = battler.visible
    end
    return states
  end
  Assert.isTrue(visibility()[3] == true, "the felled foe holds the field through the pivot prompt")
  local arrival = event("switch", { position = 1, from = 1, to = 2 }, { [1] = 52, [2] = 40, [3] = 0 })
  local faint = event("faint", { combatant = 3, position = 2 }, { [2] = 40, [3] = 0 })
  faint.sequence = 2
  local after = arrivedView()
  after.foes[1].hp = 0
  after.foes[1].active = false
  timeline:present(packet(2, { arrival, faint }, after))
  local revealedAt, faintedAt = nil, nil
  for tick = 1, 1200 do
    local states = visibility()
    if revealedAt == nil and states[2] == true then
      revealedAt = tick
    end
    if faintedAt == nil and states[3] == false then
      faintedAt = tick
    end
    if timeline:settled() then
      break
    end
    timeline:update(TICK, function(_)
      return true
    end)
  end
  Assert.notNil(revealedAt, "the replacement arrives")
  Assert.notNil(faintedAt, "the felled foe faints")
  Assert.isTrue(revealedAt < faintedAt, "the replacement arrives before the felled foe faints")
end

function T.accounting_events_stay_silent()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, {
    event("acknowledge", {}, { [1] = 52, [3] = 57 }),
    event("join", { position = 1, combatant = 2, activation = 9 }, { [1] = 52, [3] = 57 }),
  }))
  drain(timeline)
  Assert.equal(timeline:message(), "", "accounting events narrate nothing")
  Assert.equal(#timeline:diagnostics(), 0, "accounting events record no diagnostics")
end

function T.status_gate_block_and_release_narrate_their_moment()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, {
    event("status-gate", { combatant = 3, key = "paralysis", outcome = "blocked" }, { [1] = 52, [3] = 57 }),
    event("status-gate", { combatant = 3, key = "sleep", outcome = "woke" }, { [1] = 52, [3] = 57 }),
  }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("paralyzed", 1, true) ~= nil, "the gate names its block: " .. messages)
  Assert.isTrue(messages:find("woke up", 1, true) ~= nil, "the release narrates: " .. messages)
  assertNoPlaceholder(timeline, "status-gate")
end

function T.forcing_and_item_intents_stay_silent_until_their_result()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local roar = event("switch-intent", { target = 1 }, { [1] = 52, [3] = 57 })
  roar.cause = { key = "ROAR" }
  local trick = event("item-intent", { target = 1 }, { [1] = 52, [3] = 57 })
  trick.cause = { key = "TRICK" }
  timeline:present(packet(1, { roar, trick }))
  local messages = collectMessages(timeline)
  Assert.equal(messages, "", "intent narration belongs to the following source result")
  assertNoPlaceholder(timeline, "intent")
end

function T.broken_substitutes_narrate()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(packet(1, { event("substitute-broke", { target = 3 }, { [1] = 52, [3] = 57 }) }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("substitute", 1, true) ~= nil, "the break narrates: " .. messages)
  assertNoPlaceholder(timeline, "substitute")
end

function T.move_use_announces_its_user()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local used = event("move-used", { user = 3 }, { [1] = 52, [3] = 57 })
  used.cause = { key = "TAIL_WHIP" }
  timeline:present(packet(1, { used }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("FOE", 1, true) ~= nil, "the move use names its user: " .. messages)
  Assert.isTrue(
    messages:find("unrepresentable", 1, true) == nil,
    "a move use never shows the placeholder: " .. messages
  )
  assertNoPlaceholder(timeline, "move-used")
end

-- Marking moves voice their subscript lines behind the use announcement:
-- Foresight, Odor Sleuth, and Miracle Eye voice the identification line
-- (subscript_0100_Foresight and subscript_0158_MiracleEye msg 432) while
-- Lock-On and Mind Reader voice the aim line (subscript_0079_LockOn
-- msg 378); both name the attacker and the defender.
function T.marking_moves_narrate_both_battlers()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local identified = event("identified", { user = 1, target = 3 }, { [1] = 52, [3] = 57 })
  identified.cause = { key = "FORESIGHT" }
  local aimed = event("aimed", { user = 1, target = 3 }, { [1] = 52, [3] = 57 })
  aimed.cause = { key = "LOCK_ON" }
  timeline:present(packet(1, { identified, aimed }))
  local messages = collectMessages(timeline)
  Assert.isTrue(messages:find("LEAD", 1, true) ~= nil, "the marking lines name the attacker: " .. messages)
  Assert.isTrue(messages:find("FOE", 1, true) ~= nil, "the marking lines name the defender: " .. messages)
  Assert.isTrue(
    messages:find("unrepresentable", 1, true) == nil,
    "marking moves never show the placeholder: " .. messages
  )
  assertNoPlaceholder(timeline, "identified")
  assertNoPlaceholder(timeline, "aimed")
end

---@param timeline table cue player under test driving
---@param combatant integer displayed battler under lookup
---@return integer shown health of the battler
local function shownHp(timeline, combatant)
  for _, battler in ipairs(timeline:battlers()) do
    if battler.combatant == combatant then
      return battler.hp
    end
  end
  error("the battler still plays", 0)
end

-- subscript_0083_CheckDestinyBondGrudge prints the took-down line
-- (msg 391-397 by fainted and attacker sides) before the attacker's
-- no-blink bar drain.
function T.destiny_bond_names_both_battlers_before_the_attacker_drains()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local faint = event("faint", { combatant = 1 }, { [1] = 0, [3] = 0 })
  faint.sequence = 2
  timeline:present(packet(1, {
    event("destiny-bond", { combatant = 3, target = 1, damage = 52, noBlink = true }, { [1] = 0, [3] = 0 }),
    faint,
  }))
  local line = "The wild FOE took\nLEAD down with it!"
  -- UPDATE_HP follows the PrintMessage with no Wait: the drain runs
  -- while the line prints, and the Wait behind UpdateHealthBar holds the
  -- faint animation until both the printer and the bar finish.
  local drainedWhilePrinting = false
  local started = false
  local released = nil
  for _ = 1, 600 do
    timeline:update(TICK, function(_)
      return true
    end)
    local printing = timeline:message() ~= line and line:sub(1, #timeline:message()) == timeline:message()
    if timeline:messageActive() and timeline:message() ~= "" then
      started = true
      if printing and shownHp(timeline, 1) < 52 then
        drainedWhilePrinting = true
      end
    elseif started and released == nil then
      released = { message = timeline:message(), hp = shownHp(timeline, 1) }
      break
    end
  end
  Assert.isTrue(drainedWhilePrinting, "the attacker's bar drains while the took-down line prints")
  Assert.notNil(released, "the took-down line releases to the faint")
  Assert.equal(released.message, line, "the faint waits for the whole took-down line")
  Assert.equal(released.hp, 0, "the faint waits for the attacker's bar to empty")
  drain(timeline)
  Assert.equal(shownHp(timeline, 1), 0, "the attacker's bar drains to zero")
  assertNoPlaceholder(timeline, "destiny-bond")
end

-- subscript_0083_CheckDestinyBondGrudge prints msg 568-570 naming the
-- attacker and the move Grudge emptied.
function T.grudge_names_the_attacker_and_its_emptied_move()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  timeline:present(
    packet(1, { event("grudge", { combatant = 1, target = 3, move = "TACKLE" }, { [1] = 0, [3] = 57 }) })
  )
  local messages = collectMessages(timeline)
  Assert.isTrue(
    messages:find("The wild FOE’s\nTackle lost all its PP due to the grudge!", 1, true) ~= nil,
    "Grudge names the attacker and its emptied move: " .. messages
  )
  assertNoPlaceholder(timeline, "grudge")
end

return { tests = T }
