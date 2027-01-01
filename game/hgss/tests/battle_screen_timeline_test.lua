-- Unit coverage for the ordered visible-cue player behind the battle
-- screen: event order without read-ahead, per-event checkpoints, bounded
-- clocks, one-shot sound intents, duplicate rejection, held images,
-- multi-segment experience, and loud failures for unknown effects.
-- Headless: packets are plain records shaped like the detached delivery
-- boundary, and sounds drain into a recording sink.

local Assert = require("tests.support.Assert")
local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")
local BattleTimelineCore = require("game.hgss.src.battle.BattleTimeline")
local MonCache = require("libs.assets.src.MonCache")
local SourceTick = require("libs.hgss.src.field.SourceTick")

local T = {}
local TICK = SourceTick.DT

function T.narration_hold_advances_once_per_source_tick_without_drift()
  local timeline = BattleTimeline.new({ textSpeed = "fastest" })
  timeline:announce("A", false, 350)
  timeline:update(SourceTick.DT)
  Assert.isTrue(timeline:ack(), "an explicit non-miss hold consumes acknowledgement input")
  for _ = 1, 348 do
    timeline:update(SourceTick.DT)
  end
  Assert.isFalse(timeline:settled(), "the 350-tick hold is still active after 349 source ticks")
  timeline:update(SourceTick.DT)
  Assert.isTrue(timeline:settled(), "the hold completes on its 350th source tick")
end

---@param sounds table<string, boolean>? names the sink must refuse (muted)
---@return table recording sound-cue sink
local function sink(muted)
  local records = { played = {}, muted = muted or {} }
  function records.sound(cue)
    records.played[#records.played + 1] = cue
  end
  function records.countCry(species, foe)
    local total = 0
    for _, played in ipairs(records.played) do
      if type(played) == "table" and played.kind == "cry" and played.species == species and played.foe == foe then
        total = total + 1
      end
    end
    return total
  end
  function records.countEffect(symbol)
    local total = 0
    for _, played in ipairs(records.played) do
      if type(played) == "table" and played.kind == "effect" and played.symbol == symbol then
        total = total + 1
      end
    end
    return total
  end
  return records
end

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
  local function record(combatant, hp, active, own)
    return {
      combatant = combatant,
      participant = combatant,
      side = own and 1 or 2,
      controller = own and "player" or "wild",
      active = active or nil,
      hp = hp,
      maxHp = combatant == 1 and 52 or 57,
      species = "EEVEE",
      form = 0,
      name = own and "LEAD" or "FOE",
      ballKey = "POKE_BALL",
      level = 20,
      selector = own and "back" or "front",
      portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false, own and "back" or nil),
      moves = own and { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } } or nil,
      experience = 8000,
    }
  end
  return {
    round = 1,
    status = "running",
    own = { record(1, 52, true, true) },
    foes = { record(3, 57, true, false) },
    participants = {},
    environment = {},
    playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" },
  }
end

---@param id integer packet identity under test driving
---@param events table ordered sanitized events under test driving
---@param after table detached after view under test driving
---@return table delivery-shaped packet
local function packet(id, events, after)
  return {
    launchId = "timeline-probe",
    packetId = id,
    events = events,
    before = openingView(),
    after = after,
    request = nil,
    result = nil,
  }
end

---@param kind string
---@param payload table
---@param afterHp table<integer, integer>
---@return table one sanitized event
local function event(kind, payload, afterHp)
  local combatants = {}
  for combatant, hp in pairs(afterHp) do
    combatants[combatant] = checkpoint(combatant, hp, combatant == 1 and 52 or 57)
  end
  -- Synthetic emissions carry the same identity facts production
  -- does: the actor behind the cause and the targeted battler resolve
  -- through the event-time views at selection. Reached strikes also
  -- carry their producer execution moment with the payload hit
  -- ordinal, so the selector admits the executed move instead of
  -- guessing from the kind.
  local user = payload.user or payload.combatant
  local target = payload.target or payload.combatant
  local actorId = type(user) == "number" and user or 1
  local targetId = type(target) == "number" and target or 3
  local record = {
    sequence = 1,
    kind = kind,
    cause = { key = "TACKLE" },
    audience = "public",
    actors = { { combatant = actorId } },
    targets = { { combatant = targetId } },
    payload = payload,
    after = { hp = afterHp, combatants = combatants },
  }
  if kind == "struck" then
    local ordinal = payload.hitIndex or 1
    record.presentation = {
      context = {},
      execution = {
        selectedMove = "TACKLE",
        executedMove = "TACKLE",
        moment = "use",
        branch = "default",
        attacker = { combatant = actorId, activation = actorId },
        defender = { combatant = targetId, activation = targetId },
        targets = { { combatant = targetId, activation = targetId } },
        damage = -(payload.damage or 0),
        power = 35,
        friendship = 70,
        hitOrdinal = ordinal,
        hitCount = ordinal,
        hitCycle = ordinal,
      },
    }
  end
  return record
end

---@param timeline table cue player under test driving
---@param seconds number accepted presentation time under test driving
local function advance(timeline, seconds)
  timeline:update(seconds, function(_)
    return true
  end)
end

function T.trace_ability_uses_the_selected_opponent_and_catalog_ability_name()
  local timeline = BattleTimeline.new({ textSpeed = "fastest" })
  local after = openingView()
  local trace = event("ability", {
    key = "TRACE",
    combatant = 1,
    target = 3,
    copiedAbility = "PRESSURE",
  }, { [1] = 52, [3] = 57 })
  Assert.isTrue(timeline:present(packet(1, { trace }, after)), "the Trace event is accepted")
  for _ = 1, 80 do
    advance(timeline, TICK)
  end
  local message = timeline:message()
  Assert.isTrue(
    type(message) == "string" and message:find("LEAD traced FOE’s PRESSURE!", 1, true) ~= nil,
    "Trace names the chosen donor and copied ability"
  )
end

function T.scouting_abilities_render_their_source_names_and_arguments()
  for _, case in ipairs({
    {
      payload = { key = "ANTICIPATION", combatant = 1 },
      expected = "LEAD’s ANTICIPATION made it shudder!",
    },
    {
      payload = { key = "FOREWARN", combatant = 1, move = "TACKLE" },
      expected = "LEAD’s FOREWARN alerted it to Tackle!",
    },
    {
      payload = { key = "FRISK", combatant = 1, item = "ORAN_BERRY" },
      expected = "LEAD frisked its foe and found one ORAN_BERRY!",
    },
  }) do
    local timeline = BattleTimeline.new({ textSpeed = "fastest" })
    local activated = event("ability", case.payload, { [1] = 52, [3] = 57 })
    Assert.isTrue(timeline:present(packet(1, { activated }, openingView())), "the scouting activation is accepted")
    for _ = 1, 80 do
      advance(timeline, TICK)
    end
    local message = timeline:message()
    Assert.isTrue(
      type(message) == "string" and message:find(case.expected, 1, true) ~= nil,
      case.payload.key .. " uses its source name and placeholder order"
    )
  end
end

function T.unknown_ability_events_stay_silent_and_malformed_trace_fails()
  local timeline = BattleTimeline.new({ textSpeed = "fastest" })
  local unknown = event("ability", { key = "UNMAPPED_ABILITY", combatant = 1 }, { [1] = 52, [3] = 57 })
  Assert.isTrue(
    timeline:present(packet(1, { unknown }, openingView())),
    "unknown event is accepted without inventing text"
  )
  for _ = 1, 80 do
    advance(timeline, TICK)
  end
  Assert.isFalse(timeline:messageActive(), "an unmapped ability has no generic activation banner")

  local malformed = event("ability", { key = "TRACE", combatant = 1 }, { [1] = 52, [3] = 57 })
  malformed.sequence = 2
  local accepted, failure = pcall(function()
    timeline:present(packet(2, { malformed }, openingView()))
  end)
  Assert.isFalse(accepted, "known Trace events require their selected donor")
  Assert.isTrue(tostring(failure):find("selected opponent", 1, true) ~= nil, "failure names the missing producer fact")
end

function T.residual_ability_events_without_combatant_stay_silent()
  for _, key in ipairs({ "SHED_SKIN", "HYDRATION", "SPEED_BOOST" }) do
    local selected = {}
    local timeline = BattleTimeline.new({
      textSpeed = "fastest",
      abilityName = function(ability)
        return ability
      end,
      messageText = function(_, messageKey, substitutions)
        selected[#selected + 1] = { key = messageKey, substitutions = substitutions }
        return messageKey
      end,
    })
    timeline:reset(openingView())
    local residual = event("ability", { key = key, target = 3, cured = key == "SPEED_BOOST" and nil or "sleep" }, {
      [1] = 52,
      [3] = 57,
    })
    residual.cause = { kind = "residual", key = key }
    residual.actors = { { combatant = 3 } }
    residual.targets = { { combatant = 3 } }
    Assert.isTrue(
      timeline:present(packet(1, { residual }, openingView())),
      key .. " residual ability event is accepted"
    )
    for _ = 1, 80 do
      advance(timeline, TICK)
    end
    Assert.equal(#selected, 0, key .. " residual ability has no generic activation banner")
    Assert.isFalse(timeline:messageActive(), key .. " residual ability stays silent")
  end
end

function T.residual_bad_dreams_tick_names_holder_and_victim()
  local selected = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    abilityName = function(ability)
      return ability
    end,
    messageText = function(_, key, substitutions)
      selected[#selected + 1] = { key = key, substitutions = substitutions }
      return key
    end,
  })
  timeline:reset(openingView())
  local tick = event("tick", { key = "BAD_DREAMS", target = 3, source = 1, amount = 5 }, { [1] = 52, [3] = 52 })
  tick.cause = { kind = "residual", key = "BAD_DREAMS" }
  tick.actors = { { combatant = 3 } }
  tick.targets = { { combatant = 3 } }
  Assert.isTrue(timeline:present(packet(1, { tick }, openingView())), "Bad Dreams tick is accepted")
  for _ = 1, 200 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#selected, 1, "Bad Dreams prints its source line")
  Assert.equal(selected[1].key, "battle/ability/bad-dreams/own/wild", "Bad Dreams selects the holder/victim sides")
  Assert.deepEqual(
    selected[1].substitutions,
    { "FOE", "LEAD", "BAD_DREAMS" },
    "Bad Dreams names the sleeping victim, holder, and ability"
  )
end

function T.residual_held_item_ticks_and_activations_name_their_item()
  for _, case in ipairs({
    {
      kind = "tick",
      payload = { key = "BLACK_SLUDGE", target = 3, amount = 5 },
      expectedKey = "battle/narration/residual/held-item/wild",
      expectedSubstitutions = { "FOE", "BLACK_SLUDGE" },
    },
    {
      kind = "restored",
      payload = { key = "WHITE_HERB", target = 1 },
      expectedKey = "battle/narration/held-item/status-restored/own",
      expectedSubstitutions = { "LEAD", "WHITE_HERB" },
    },
    {
      kind = "charged",
      payload = { key = "POWER_HERB", target = 1 },
      expectedKey = "battle/narration/held-item/charged/own",
      expectedSubstitutions = { "LEAD", "POWER_HERB" },
    },
    {
      kind = "accuracy",
      payload = { key = "MICLE_BERRY", target = 1 },
      expectedKey = "battle/narration/held-item/accuracy-boosted/own",
      expectedSubstitutions = { "LEAD", "MICLE_BERRY" },
    },
    {
      kind = "critical",
      payload = { key = "LANSAT_BERRY", target = 1 },
      expectedKey = "battle/narration/held-item/pumped/own",
      expectedSubstitutions = { "LEAD", "LANSAT_BERRY" },
    },
    {
      kind = "pp",
      payload = { key = "LEPPA_BERRY", target = 1, move = "TACKLE" },
      expectedKey = "battle/narration/held-item/pp-restored/own",
      expectedSubstitutions = { "LEAD", "Tackle", "LEPPA_BERRY" },
    },
    {
      kind = "healed",
      payload = { key = "SITRUS_BERRY", target = 1, restored = 13 },
      expectedKey = "battle/narration/held-item/healed/own",
      expectedSubstitutions = { "LEAD", "SITRUS_BERRY" },
    },
    {
      kind = "healed",
      payload = { key = "FIGY_BERRY", target = 3, restored = 7 },
      expectedKey = "battle/narration/held-item/healed/wild",
      expectedSubstitutions = { "FOE", "FIGY_BERRY" },
    },
    {
      kind = "healed",
      payload = { key = "ENIGMA_BERRY", target = 1, restored = 13 },
      cause = { kind = "move", key = "EMBER" },
      expectedKey = "battle/narration/held-item/healed/own",
      expectedSubstitutions = { "LEAD", "ENIGMA_BERRY" },
    },
    {
      kind = "healed",
      payload = { key = "LEFTOVERS", target = 1, restored = 3 },
      expectedKey = "battle/narration/held-item/gradual-heal/own",
      expectedSubstitutions = { "LEAD", "LEFTOVERS" },
    },
    {
      kind = "cured",
      payload = { key = "CHERI_BERRY", target = 3, cured = "paralysis" },
      expectedKey = "battle/narration/held-item/cured-paralysis/wild",
      expectedSubstitutions = { "FOE", "CHERI_BERRY" },
    },
    {
      kind = "cured",
      payload = { key = "PECHA_BERRY", target = 1, cured = "poison" },
      expectedKey = "battle/narration/held-item/cured-poison/own",
      expectedSubstitutions = { "LEAD", "PECHA_BERRY" },
    },
    {
      kind = "cured",
      payload = { key = "RAWST_BERRY", target = 1, cured = "burn" },
      expectedKey = "battle/narration/held-item/cured-burn/own",
      expectedSubstitutions = { "LEAD", "RAWST_BERRY" },
    },
    {
      kind = "cured",
      payload = { key = "ASPEAR_BERRY", target = 1, cured = "freeze" },
      expectedKey = "battle/narration/held-item/thawed/own",
      expectedSubstitutions = { "LEAD", "ASPEAR_BERRY" },
    },
    {
      kind = "cured",
      payload = { key = "CHESTO_BERRY", target = 1, cured = "sleep" },
      expectedKey = "battle/narration/held-item/woke-up/own",
      expectedSubstitutions = { "LEAD", "CHESTO_BERRY" },
    },
    {
      kind = "cured",
      payload = { key = "PERSIM_BERRY", target = 1, cured = "confusion" },
      expectedKey = "battle/narration/held-item/confusion-cured/own",
      expectedSubstitutions = { "LEAD", "PERSIM_BERRY" },
    },
    {
      kind = "cured",
      payload = { key = "LUM_BERRY", target = 1, cured = "poison" },
      expectedKey = "battle/narration/held-item/cure-all/own",
      expectedSubstitutions = { "LEAD", "LUM_BERRY" },
    },
    {
      kind = "cured",
      payload = { key = "LUM_BERRY", target = 1, cured = "confusion" },
      expectedKey = "battle/narration/held-item/confusion-cured/own",
      expectedSubstitutions = { "LEAD", "LUM_BERRY" },
    },
    {
      kind = "resisted",
      payload = { key = "OCCA_BERRY", target = 3, user = 1, move = "TACKLE" },
      expectedKey = "battle/narration/held-item/weakened",
      expectedSubstitutions = { "OCCA_BERRY", "Tackle" },
    },
    {
      kind = "damaged",
      payload = { key = "JABOCA_BERRY", target = 1, source = 3, amount = 5 },
      expectedKey = "battle/narration/held-item/recoil-when-hit/own/wild",
      expectedSubstitutions = { "LEAD", "FOE", "JABOCA_BERRY" },
    },
  }) do
    local selected = {}
    local timeline = BattleTimeline.new({
      textSpeed = "fastest",
      itemName = function(item)
        return item
      end,
      moveName = function(move)
        return move == "TACKLE" and "Tackle" or move
      end,
      messageText = function(_, key, substitutions)
        selected[#selected + 1] = { key = key, substitutions = substitutions }
        return key
      end,
    })
    timeline:reset(openingView())
    local residual = event(case.kind, case.payload, { [1] = 52, [3] = 57 })
    residual.cause = case.cause or { kind = "residual", key = case.payload.key }
    residual.actors = { { combatant = case.payload.target } }
    residual.targets = { { combatant = case.payload.target } }
    Assert.isTrue(
      timeline:present(packet(1, { residual }, openingView())),
      case.kind .. " residual item event is accepted"
    )
    for _ = 1, 200 do
      advance(timeline, TICK)
      if timeline:settled() then
        break
      end
    end
    Assert.equal(#selected, 1, case.kind .. " prints one source line")
    Assert.equal(selected[1].key, case.expectedKey, case.kind .. " selects its source record")
    Assert.deepEqual(
      selected[1].substitutions,
      case.expectedSubstitutions,
      case.kind .. " names its source arguments"
    )
  end
end

function T.starf_berry_sharply_raises_with_its_item_line()
  local selected = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    itemName = function(item)
      return item
    end,
    messageText = function(_, key, substitutions)
      if key:sub(1, 13) == "battle/narrat" then
        selected[#selected + 1] = { key = key, substitutions = substitutions }
      end
      return key
    end,
  })
  timeline:reset(openingView())
  local stage = event("stage", { target = 1, stat = "attack", before = 0, after = 2 }, { [1] = 52, [3] = 57 })
  stage.cause = { kind = "item", key = "STARF_BERRY", combatant = 1 }
  stage.actors = { { combatant = 1 } }
  stage.targets = { { combatant = 1 } }
  Assert.isTrue(timeline:present(packet(1, { stage }, openingView())), "the Starf stage event is accepted")
  for _ = 1, 200 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#selected, 1, "Starf prints one source line")
  Assert.equal(selected[1].key, "battle/narration/trainer-stat-raised/sharp/own", "Starf selects the sharp item line")
  Assert.deepEqual(
    selected[1].substitutions,
    { "STARF_BERRY", "LEAD", "battle/stat/attack" },
    "Starf names its item, holder, and stat"
  )
end

function T.intimidate_prevention_messages_distinguish_mist_and_protective_abilities()
  for _, case in ipairs({
    {
      key = "INTIMIDATE_BLOCKED_MIST",
      payload = { key = "INTIMIDATE_BLOCKED_MIST", combatant = 3 },
      expected = "FOE is protected by Mist!",
    },
    {
      key = "INTIMIDATE_BLOCKED_ABILITY",
      payload = {
        key = "INTIMIDATE_BLOCKED_ABILITY",
        combatant = 3,
        source = 1,
        ability = "CLEAR_BODY",
      },
      expected = "FOE’s CLEAR_BODY suppressed LEAD’s INTIMIDATE!",
    },
  }) do
    local timeline = BattleTimeline.new({ textSpeed = "fastest" })
    local blocked = event("ability", case.payload, { [1] = 52, [3] = 57 })
    Assert.isTrue(timeline:present(packet(1, { blocked }, openingView())), case.key .. " event is accepted")
    for _ = 1, 80 do
      advance(timeline, TICK)
    end
    local message = timeline:message()
    Assert.isTrue(
      type(message) == "string" and message:find(case.expected, 1, true) ~= nil,
      case.key .. " selects its source prevention message"
    )
  end
end

function T.intimidate_and_download_stage_changes_use_their_ability_messages()
  for _, case in ipairs({
    {
      key = "INTIMIDATE",
      cause = { kind = "ability", key = "INTIMIDATE", combatant = 1 },
      before = 0,
      after = -1,
      expected = "LEAD’s INTIMIDATE lowered FOE’s Attack!",
    },
    {
      key = "DOWNLOAD",
      cause = { kind = "ability", key = "DOWNLOAD", combatant = 1 },
      before = 0,
      after = 1,
      expected = "LEAD’s DOWNLOAD raised its Attack!",
    },
  }) do
    local timeline = BattleTimeline.new({ textSpeed = "fastest" })
    local after = openingView()
    local change = event("stage", {
      target = case.key == "DOWNLOAD" and 1 or 3,
      stat = "attack",
      before = case.before,
      after = case.after,
    }, { [1] = 52, [3] = 57 })
    change.cause = case.cause
    Assert.isTrue(timeline:present(packet(1, { change }, after)), case.key .. " stage is accepted")
    for _ = 1, 80 do
      advance(timeline, TICK)
    end
    local message = timeline:message()
    Assert.isTrue(
      type(message) == "string" and message:find(case.expected, 1, true) ~= nil,
      case.key .. " uses its source ability wording"
    )
  end
end

---@param presentation table<string, unknown>? opening presentation under inspection
---@param combatant integer recalled battler
---@return table<string, unknown>? the battler's mode-5 recall ball actor
local function recallBallOf(presentation, combatant)
  local balls = type(presentation) == "table" and presentation.recallBalls or nil
  return type(balls) == "table" and balls[combatant] or nil
end

---@param battlers table displayed battler facts under inspection
---@param combatant integer
---@return table the displayed facts for one combatant
local function battler(battlers, combatant)
  for _, entry in ipairs(battlers) do
    if entry.combatant == combatant then
      return entry
    end
  end
  error("no displayed battler " .. tostring(combatant), 0)
end

-- Damage lands as ordered checkpoints: the strike message shows first,
-- the health fact moves only through its own cue, and the later
-- checkpoint never appears before the earlier one finishes.
function T.strike_plays_message_then_health_without_read_ahead()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 43
  local strike = event("struck", { target = 3, damage = 14, hitIndex = 1 }, { [1] = 52, [3] = 43 })
  strike.actors = { { combatant = 1 } }
  Assert.isTrue(timeline:present(packet(1, { strike }, after)), "the first packet is accepted")
  Assert.isFalse(timeline:settled(), "the strike leaves cues pending")
  advance(timeline, TICK)
  local firstMessage = timeline:message()
  Assert.isTrue(firstMessage ~= nil and firstMessage ~= "", "the strike narrates before touching health")
  Assert.equal(battler(timeline:battlers(), 3).hp, 57, "no read-ahead: the foe health waits for its cue")
  local seenMessageChange = false
  local movedAt = nil
  for tick = 1, 300 do
    advance(timeline, TICK)
    if battler(timeline:battlers(), 3).hp ~= 57 and movedAt == nil then
      movedAt = tick
    end
    if timeline:message() ~= firstMessage then
      seenMessageChange = true
    end
  end
  Assert.notNil(movedAt, "the health checkpoint lands through its cue")
  Assert.isTrue(timeline:settled(), "the strike drains fully")
  Assert.equal(battler(timeline:battlers(), 3).hp, 43, "the exact final health applies at completion")
  Assert.equal(battler(timeline:battlers(), 1).hp, 52, "untouched health never moves")
end

function T.hp_updates_flicker_six_times_at_three_tick_intervals()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 40
  timeline:present(packet(1, { event("struck", { target = 3, damage = 17 }, { [1] = 52, [3] = 40 }) }, after))
  local ticks = 0
  while not (timeline._active ~= nil and timeline._active.kind == "hp") do
    advance(timeline, TICK)
    ticks = ticks + 1
    Assert.isTrue(ticks < 100, "the damaged health cue follows its attack message")
  end
  Assert.isFalse(battler(timeline:battlers(), 3).visible, "the first flicker hides the struck picture")
  for _, visible in ipairs({ true, false, true, false, true }) do
    for _ = 1, 3 do
      advance(timeline, TICK)
    end
    Assert.equal(battler(timeline:battlers(), 3).visible, visible, "each flicker toggle is three source ticks apart")
  end
  Assert.equal(battler(timeline:battlers(), 3).hp, 57, "the bar holds through FlickerMon before UpdateHealthBar")
  advance(timeline, TICK)
  Assert.isTrue(battler(timeline:battlers(), 3).visible, "the picture is restored after the sixth toggle")
  local drained = 0
  while battler(timeline:battlers(), 3).hp > 40 do
    advance(timeline, TICK)
    drained = drained + 1
    Assert.isTrue(drained < 100, "the bar drains after the flicker")
  end
  Assert.equal(drained, 17, "the drain then steps one HP per source tick")
end

-- Each UpdateHealthBar steps from the bar's live value: a second hit on
-- the same battler in one batch drains only its own HP delta.
function T.consecutive_hp_updates_drain_from_the_live_bar()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 7
  local second = event("struck", { target = 3, damage = 33 }, { [1] = 52, [3] = 7 })
  second.sequence = 2
  timeline:present(packet(1, { event("struck", { target = 3, damage = 17 }, { [1] = 52, [3] = 40 }), second }, after))
  local durations = {}
  local seen = nil
  for _ = 1, 600 do
    advance(timeline, TICK)
    local active = timeline._active
    if active ~= nil and active.kind == "hp" and active ~= seen then
      seen = active
      durations[#durations + 1] = active.duration
    end
  end
  Assert.deepEqual(durations, { 17, 33 }, "each drain lasts its own HP delta")
  Assert.equal(battler(timeline:battlers(), 3).hp, 7, "the second drain lands on its checkpoint")
end

function T.small_hp_updates_finish_the_full_flicker_task()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 56
  timeline:present(packet(1, { event("struck", { target = 3, damage = 1 }, { [1] = 52, [3] = 56 }) }, after))
  for ticks = 1, 100 do
    advance(timeline, TICK)
    if timeline._active ~= nil and timeline._active.kind == "hp" then
      break
    end
    Assert.isTrue(ticks < 100, "a short health change keeps its flicker cue active")
  end
  Assert.isFalse(battler(timeline:battlers(), 3).visible, "the first flicker hides the picture")
  for _ = 1, 16 do
    advance(timeline, TICK)
  end
  Assert.isTrue(
    battler(timeline:battlers(), 3).visible,
    "the short HP bar still runs all six toggles and restores visibility"
  )
end

function T.failed_move_announces_without_starting_a_visual()
  local selected = {}
  local started = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    messageText = function(_, key, substitutions)
      selected[#selected + 1] = { key = key, substitutions = substitutions }
      return key == "battle/narration/move-failed" and "staged move-failed narration" or "staged move-use narration"
    end,
    effects = {
      start = function(cue)
        started[#started + 1] = cue
        return { phase = "complete" }
      end,
      status = function(handle)
        return handle.phase
      end,
    },
  })
  timeline:reset(openingView())
  local failed = event("move-failed", { target = 3, reason = "failed" }, { [1] = 52, [3] = 57 })
  failed.actors = { { combatant = 1 } }
  Assert.isTrue(timeline:present(packet(1, { failed }, openingView())), "the failed-move packet is accepted")
  for _ = 1, 200 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#selected, 2, "the failed move announces its name before reporting failure")
  Assert.equal(selected[1].key, "battle/move-use/TACKLE/own", "the failed move announces its move name first")
  Assert.equal(selected[2].key, "battle/narration/move-failed", "the failure result follows its announcement")
  Assert.equal(#started, 0, "the failed move starts no visual")
  Assert.isTrue(timeline:settled(), "the failed-move narration drains")
  Assert.equal(battler(timeline:battlers(), 3).hp, 57, "the failed move changes neither health bar")
end

-- subscript_0281_NoTarget prints the attack message, then msg_0197_01234,
-- without a move animation.
function T.targetless_move_announces_then_reports_no_target()
  local selected = {}
  local started = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    messageText = function(_, key, substitutions)
      selected[#selected + 1] = { key = key, substitutions = substitutions }
      return "staged " .. key
    end,
    effects = {
      start = function(cue)
        started[#started + 1] = cue
        return { phase = "complete" }
      end,
      status = function(handle)
        return handle.phase
      end,
    },
  })
  timeline:reset(openingView())
  local stranded = event("move-failed", { user = 1, reason = "no-target" }, { [1] = 52, [3] = 57 })
  stranded.actors = { { combatant = 1 } }
  Assert.isTrue(timeline:present(packet(1, { stranded }, openingView())), "the targetless packet is accepted")
  for _ = 1, 200 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#selected, 2, "the targetless move prints its two source lines")
  Assert.equal(selected[1].key, "battle/move-use/TACKLE/own", "the attack message comes first")
  Assert.equal(selected[2].key, "battle/narration/no-target", "the no-target line follows")
  Assert.equal(#started, 0, "the targetless move starts no visual")
end

function T.residual_uproar_wake_prints_its_source_line()
  local selected = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    messageText = function(_, key, substitutions)
      selected[#selected + 1] = { key = key, substitutions = substitutions }
      return key
    end,
  })
  timeline:reset(openingView())
  local cured = event("cured", { target = 1, key = "sleep" }, { [1] = 52, [3] = 57 })
  cured.cause = { kind = "uproar", combatant = 3 }
  Assert.isTrue(timeline:present(packet(1, { cured }, openingView())), "the residual Uproar wake is accepted")
  for _ = 1, 200 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#selected, 1, "the residual Uproar wake prints one source line")
  Assert.equal(
    selected[1].key,
    "battle/narration/status-gate/woke-uproar/own",
    "the residual Uproar wake selects the uproar wording"
  )
  Assert.deepEqual(selected[1].substitutions, { "LEAD" }, "the wake line names the awakened battler")
end

function T.rest_narrates_its_sleep_variant_and_regained_health()
  for _, case in ipairs({
    { cured = false, key = "battle/narration/rest-sleep/own" },
    { cured = true, key = "battle/narration/rest-healed/own" },
  }) do
    local selected = {}
    local timeline = BattleTimeline.new({
      textSpeed = "fastest",
      messageText = function(_, key, substitutions)
        selected[#selected + 1] = { key = key, substitutions = substitutions }
        return key
      end,
    })
    timeline:reset(openingView())
    local status = event("status", { target = 1, key = "sleep" }, { [1] = 52, [3] = 57 })
    status.cause = { kind = "move", key = "REST" }
    status.presentation = {
      context = {},
      operation = {
        kind = "status-applied",
        subject = { combatant = 1, activation = 1 },
        source = { kind = "move", key = "REST", actor = { combatant = 1, activation = 1 } },
        condition = "sleep",
        application = "rest",
        restCured = case.cured,
      },
    }
    local healed = event("healed", { target = 1, restored = 10, noBlink = true }, { [1] = 52, [3] = 57 })
    healed.cause = { kind = "move", key = "REST" }
    healed.presentation = {
      context = {},
      operation = {
        kind = "hp-restored",
        profile = "rest",
        subject = { combatant = 1, activation = 1 },
        source = { kind = "move", key = "REST", actor = { combatant = 1, activation = 1 } },
      },
    }
    Assert.isTrue(timeline:present(packet(1, { status, healed }, openingView())), "the Rest packet is accepted")
    for _ = 1, 200 do
      advance(timeline, TICK)
      if timeline:settled() then
        break
      end
    end
    Assert.equal(#selected, 2, "Rest prints its sleep line and its recovery line")
    Assert.equal(selected[1].key, case.key, "Rest selects its source sleep wording")
    Assert.deepEqual(selected[1].substitutions, { "LEAD" }, "the sleep line names the user")
    Assert.equal(selected[2].key, "battle/narration/regained-health/own", "Rest prints the regained-health line")
    Assert.deepEqual(selected[2].substitutions, { "LEAD" }, "the recovery line names the user")
  end
end

function T.failed_sleep_moves_print_their_source_refusal_line()
  for _, case in ipairs({
    {
      reason = "already-asleep",
      target = 3,
      key = "battle/narration/already-asleep/wild",
      substitutions = { "FOE" },
    },
    {
      reason = "status-ability",
      target = 1,
      ability = "INSOMNIA",
      key = "battle/narration/status-stayed-awake/own",
      substitutions = { "LEAD", "INSOMNIA" },
    },
    {
      reason = "rest-full",
      target = 1,
      key = "battle/narration/rest-hp-full/own",
      substitutions = { "LEAD" },
    },
  }) do
    local selected = {}
    local timeline = BattleTimeline.new({
      textSpeed = "fastest",
      abilityName = function(ability)
        return ability
      end,
      messageText = function(_, key, substitutions)
        selected[#selected + 1] = { key = key, substitutions = substitutions }
        return key
      end,
    })
    timeline:reset(openingView())
    local failed = event("move-failed", {
      target = case.target,
      failedTarget = case.target,
      reason = case.reason,
      ability = case.ability,
    }, { [1] = 52, [3] = 57 })
    failed.cause = { kind = "move", key = "SPORE" }
    failed.actors = { { combatant = 1 } }
    Assert.isTrue(timeline:present(packet(1, { failed }, openingView())), "the failed-move packet is accepted")
    for _ = 1, 200 do
      advance(timeline, TICK)
      if timeline:settled() then
        break
      end
    end
    Assert.equal(#selected, 2, "the failed sleep move announces its name then its refusal line")
    Assert.equal(selected[1].key, "battle/move-use/SPORE/own", "the failed move announces its move name first")
    Assert.equal(selected[2].key, case.key, "the refusal selects its source record")
    Assert.deepEqual(selected[2].substitutions, case.substitutions, "the refusal names its source arguments")
  end
end

function T.yawn_success_prints_its_drowsy_line()
  local selected = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    messageText = function(_, key, substitutions)
      selected[#selected + 1] = { key = key, substitutions = substitutions }
      return key
    end,
  })
  timeline:reset(openingView())
  local used = event("move-used", { user = 1, targets = 1 }, { [1] = 52, [3] = 57 })
  used.cause = { kind = "move", key = "YAWN" }
  local drowsy = event("yawn", { target = 1 }, { [1] = 52, [3] = 57 })
  drowsy.cause = { kind = "move", key = "YAWN" }
  Assert.isTrue(timeline:present(packet(1, { used, drowsy }, openingView())), "the Yawn packet is accepted")
  for _ = 1, 200 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#selected, 2, "Yawn announces its use then prints the drowsy line")
  Assert.equal(selected[1].key, "battle/move-use/YAWN/own", "Yawn announces its move name")
  Assert.equal(selected[2].key, "battle/narration/yawn-drowsy/own/own", "Yawn prints its drowsy source line")
  Assert.deepEqual(selected[2].substitutions, { "LEAD", "LEAD" }, "the drowsy line names both battlers")
end

function T.deferred_yawn_sleep_prints_the_standard_sleep_line()
  local selected = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    messageText = function(_, key, substitutions)
      selected[#selected + 1] = { key = key, substitutions = substitutions }
      return key
    end,
  })
  timeline:reset(openingView())
  local slept = event("status", { target = 1, key = "sleep" }, { [1] = 52, [3] = 57 })
  slept.cause = { kind = "residual", key = "yawn" }
  slept.presentation = {
    context = {},
    operation = {
      kind = "status-applied",
      subject = { combatant = 1, activation = 1 },
      source = { kind = "system", key = "yawn" },
      condition = "sleep",
      application = "standard",
    },
  }
  Assert.isTrue(
    timeline:present(packet(1, { slept }, openingView())),
    "the deferred Yawn sleep packet is accepted"
  )
  for _ = 1, 200 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#selected, 1, "the deferred sleep prints the standard fall-asleep line once")
  Assert.equal(selected[1].key, "battle/narration/status/sleep/own", "the applied sleep selects its status line")
  Assert.deepEqual(selected[1].substitutions, { "LEAD" }, "the fall-asleep line names the victim")
end

function T.deferred_sleep_refusals_print_their_source_lines()
  for _, case in ipairs({
    {
      reason = "already-asleep",
      target = 1,
      key = "battle/narration/already-asleep/own",
      substitutions = { "LEAD" },
    },
    {
      reason = "status-ability",
      target = 1,
      ability = "INSOMNIA",
      key = "battle/narration/status-stayed-awake/own",
      substitutions = { "LEAD", "INSOMNIA" },
    },
    {
      reason = "sleep-uproar-self",
      target = 1,
      key = "battle/narration/cant-sleep-uproar/own",
      substitutions = { "LEAD" },
    },
    {
      reason = "sleep-uproar-other",
      target = 1,
      key = "battle/narration/uproar-kept-awake/own",
      substitutions = { "LEAD" },
    },
  }) do
    local selected = {}
    local timeline = BattleTimeline.new({
      textSpeed = "fastest",
      abilityName = function(ability)
        return ability
      end,
      messageText = function(_, key, substitutions)
        selected[#selected + 1] = { key = key, substitutions = substitutions }
        return key
      end,
    })
    timeline:reset(openingView())
    local refused = event("sleep-refusal", {
      combatant = case.target,
      reason = case.reason,
      ability = case.ability,
    }, { [1] = 52, [3] = 57 })
    refused.cause = { kind = "residual", key = "yawn" }
    Assert.isTrue(
      timeline:present(packet(1, { refused }, openingView())),
      "the deferred sleep refusal packet is accepted"
    )
    for _ = 1, 200 do
      advance(timeline, TICK)
      if timeline:settled() then
        break
      end
    end
    Assert.equal(#selected, 1, "the deferred refusal prints one source line")
    Assert.equal(selected[1].key, case.key, "the refusal selects its source record")
    Assert.deepEqual(selected[1].substitutions, case.substitutions, "the refusal names its source arguments")
  end
end

function T.uproar_wake_uses_its_source_narration()
  local selected = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    messageText = function(_, key, substitutions)
      selected[#selected + 1] = { key = key, substitutions = substitutions }
      return key
    end,
  })
  timeline:reset(openingView())
  local woke = event("status-gate", { combatant = 1, key = "sleep", outcome = "woke", uproar = true }, {
    [1] = 52,
    [3] = 57,
  })
  woke.actors = { { combatant = 1 } }
  woke.targets = { { combatant = 1 } }
  Assert.isTrue(timeline:present(packet(1, { woke }, openingView())), "the Uproar wake gate packet is accepted")
  advance(timeline, TICK)
  Assert.equal(#selected, 1, "the Uproar wake prints one source line")
  Assert.equal(
    selected[1].key,
    "battle/narration/status-gate/woke-uproar/own",
    "the Uproar wake selects its distinct source record"
  )
  Assert.deepEqual(selected[1].substitutions, { "LEAD" }, "the Uproar wake names the sleeper")
end

-- Disobedience prints its subscript lines: ignored orders, the nap, the
-- asleep refusal, the four DisobeyNothing variants, and the self-hit's
-- won't-obey line followed by the sideless confusion-hurt line.
function T.disobedience_prints_its_subscript_lines()
  local cases = {
    { payload = { outcome = "orders" }, keys = { "battle/narration/disobey/orders" } },
    { payload = { outcome = "nap" }, keys = { "battle/narration/disobey/nap" } },
    { payload = { outcome = "asleep" }, keys = { "battle/narration/disobey/asleep" } },
    { payload = { outcome = "nothing", variant = 0 }, keys = { "battle/narration/disobey/loafing" } },
    { payload = { outcome = "nothing", variant = 1 }, keys = { "battle/narration/disobey/wont-obey" } },
    { payload = { outcome = "nothing", variant = 2 }, keys = { "battle/narration/disobey/turned-away" } },
    { payload = { outcome = "nothing", variant = 3 }, keys = { "battle/narration/disobey/pretended" } },
    {
      payload = { outcome = "hit-self" },
      keys = { "battle/narration/disobey/wont-obey", "battle/narration/confusion-hurt" },
      hp = 40,
    },
  }
  for _, case in ipairs(cases) do
    local selected = {}
    local timeline = BattleTimeline.new({
      textSpeed = "fastest",
      sound = function(_) end,
      messageText = function(_, key, substitutions)
        selected[#selected + 1] = { key = key, substitutions = substitutions }
        return key
      end,
    })
    timeline:reset(openingView())
    case.payload.combatant = 1
    local after = openingView()
    after.own[1].hp = case.hp or 52
    local defiance = event("disobeyed", case.payload, { [1] = case.hp or 52, [3] = 57 })
    Assert.isTrue(timeline:present(packet(1, { defiance }, after)), "the defiance packet is accepted")
    for _ = 1, 400 do
      advance(timeline, TICK)
      if timeline:settled() then
        break
      end
    end
    Assert.equal(#selected, #case.keys, "the defiance prints its source lines")
    for index, key in ipairs(case.keys) do
      Assert.equal(selected[index].key, key, "the defiance selects its source record")
    end
    Assert.deepEqual(selected[1].substitutions, { "LEAD" }, "the defiance names the defier")
    Assert.equal(battler(timeline:battlers(), 1).hp, case.hp or 52, "the defier's bar lands on its checkpoint")
  end
end

function T.multi_hit_summary_uses_its_staged_source_record()
  local selected = nil
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    messageText = function(_, key, substitutions)
      selected = { key = key, substitutions = substitutions }
      return "staged multi-hit narration"
    end,
  })
  timeline:reset(openingView())
  local summary = event("multi-hit", { hits = 3 }, { [1] = 52, [3] = 57 })
  Assert.isTrue(timeline:present(packet(1, { summary }, openingView())), "the landed-hit summary is accepted")
  advance(timeline, TICK)
  Assert.equal(selected.key, "battle/narration/multi-hit", "the landed-hit summary selects its staged message")
  Assert.deepEqual(selected.substitutions, { "3" }, "the staged record receives the connected-hit count")
end

function T.no_blink_hp_updates_keep_the_picture_visible()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 56
  timeline:present(
    packet(1, { event("healed", { target = 3, restored = 1, noBlink = true }, { [1] = 52, [3] = 56 }) }, after)
  )
  for _ = 1, 30 do
    advance(timeline, TICK)
    Assert.isTrue(battler(timeline:battlers(), 3).visible, "no-blink source updates do not hide the picture")
    if timeline:settled() then
      break
    end
  end
end

function T.missed_action_announces_without_changing_either_health_bar()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local before = openingView()
  timeline:reset(before)
  local miss = event("missed", { target = 3 }, { [1] = 52, [3] = 57 })
  miss.actors = { { combatant = 1 } }
  Assert.isTrue(timeline:present(packet(1, { miss }, before)), "the missed-action packet is accepted")

  local function reveal(subject, text)
    for _ = 1, 200 do
      advance(subject, TICK)
      if subject:message():find(text, 1, true) ~= nil then
        return
      end
    end
    error("miss narration did not reveal: " .. text .. " (showing " .. tostring(subject:message()) .. ")")
  end

  reveal(timeline, "used Tackle!")
  local firstMessageId = timeline:messageId()
  advance(timeline, 29 * TICK)
  Assert.equal(
    timeline:messageId(),
    firstMessageId,
    "the miss result waits 30 source ticks after the attack announcement"
  )
  advance(timeline, TICK)
  reveal(timeline, "LEAD's attack missed!")
  local resultMessageId = timeline:messageId()
  advance(timeline, 29 * TICK)
  Assert.equal(timeline:messageId(), resultMessageId, "the miss packet stays active for its 30-tick result wait")
  advance(timeline, TICK)
  Assert.isTrue(timeline:settled(), "the missed-action narration drains after both source waits")
  Assert.equal(timeline:message(), "LEAD's attack missed!", "the missed action receives its source narration")
  Assert.equal(battler(timeline:battlers(), 1).hp, 52, "a miss does not change the player health")
  Assert.equal(battler(timeline:battlers(), 3).hp, 57, "a miss does not change the foe health")

  local accelerated = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  accelerated:reset(before)
  local acceleratedMiss = event("missed", { target = 3 }, { [1] = 52, [3] = 57 })
  acceleratedMiss.actors = { { combatant = 1 } }
  Assert.isTrue(accelerated:present(packet(1, { acceleratedMiss }, before)), "the acknowledged miss packet is accepted")
  reveal(accelerated, "used Tackle!")
  local attackMessageId = accelerated:messageId()
  Assert.isTrue(accelerated:ack(), "A/B input skips the attack announcement's source wait")
  for _ = 1, 3 do
    advance(accelerated, TICK)
    if accelerated:messageId() ~= attackMessageId then
      break
    end
  end
  Assert.isTrue(accelerated:messageId() ~= attackMessageId, "the miss result follows an early acknowledgment")
  reveal(accelerated, "LEAD's attack missed!")
  Assert.isTrue(accelerated:ack(), "A/B input skips the result's source wait")
  advance(accelerated, 3 * TICK)
  Assert.isTrue(accelerated:settled(), "both miss waits accept early acknowledgment")
end

-- A PP serving narrates the native party-menu result after its use line.
function T.pp_serving_narrates_the_restoration()
  local timeline = BattleTimeline.new({
    sound = function(_) end,
    itemName = function(item)
      return item == "ETHER" and "Ether" or nil
    end,
  })
  timeline:reset(openingView())
  local served = event("item", {
    item = "ETHER",
    inventory = "party",
    target = { kind = "combatant", combatant = 1 },
    restored = 0,
    restoredPp = 10,
  }, { [1] = 52, [3] = 57 })
  served.cause = { kind = "action", combatant = 1 }
  Assert.isTrue(timeline:present(packet(1, { served }, openingView())), "the serving packet is accepted")
  local seen = {}
  local lastId = nil
  for _ = 1, 600 do
    advance(timeline, TICK)
    local shown = timeline:message()
    if shown ~= nil and shown ~= "" then
      local id = timeline:messageId()
      if id ~= lastId then
        seen[#seen + 1] = shown
        lastId = id
      else
        seen[#seen] = shown
      end
    end
    timeline:ack()
  end
  Assert.deepEqual(seen, { "Used the Ether!", "PP was restored." }, "the restoration follows its use line")
end

-- The bag subscripts play the recovery sound once for a served item.
function T.bag_item_use_plays_its_recovery_sound_once()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    itemName = function(item)
      return item == "POTION" and "Potion" or nil
    end,
  })
  timeline:reset(openingView())
  local served = event("item", {
    item = "POTION",
    inventory = "party",
    target = { kind = "combatant", combatant = 1 },
    restored = 20,
  }, { [1] = 52, [3] = 57 })
  served.cause = { kind = "action", combatant = 1 }
  Assert.isTrue(timeline:present(packet(1, { served }, openingView())), "the item packet is accepted")
  advance(timeline, TICK)
  Assert.equal(sounds.countEffect("SEQ_SE_DP_KAIFUKU"), 1, "the recovery sound plays once as the item is used")
  for _ = 1, 600 do
    advance(timeline, TICK)
    timeline:ack()
  end
  Assert.equal(sounds.countEffect("SEQ_SE_DP_KAIFUKU"), 1, "later narration does not repeat the sound")
end

function T.displayed_battlers_preserve_false_source_caught_state()
  local view = openingView()
  view.foes[1].caught = false
  local timeline = BattleTimeline.new({})
  timeline:reset(view)
  Assert.equal(battler(timeline:battlers(), 3).caught, false, "an explicit false caught bit remains visible to the HUD")

  view.foes[1].caught = true
  timeline:reset(view)
  Assert.equal(battler(timeline:battlers(), 3).caught, true, "an explicit true caught bit remains visible to the HUD")
end

-- Faint hides its battler only after the health checkpoint, and later
-- checkpoints never resurrect it.
function T.faint_hides_after_its_checkpoint_and_stays_hidden()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  timeline:reset(openingView())
  local mid = openingView()
  mid.foes[1].hp = 0
  Assert.isTrue(
    timeline:present(packet(1, {
      event("struck", { target = 3, damage = 57, hitIndex = 1 }, { [1] = 52, [3] = 0 }),
      event("faint", { combatant = 3, activation = 2, position = 2 }, { [1] = 52, [3] = 0 }),
    }, mid)),
    "the knockout packet is accepted"
  )
  local faintAt = nil
  local zeroAt = nil
  for tick = 1, 600 do
    advance(timeline, TICK)
    if battler(timeline:battlers(), 3).hp == 0 and zeroAt == nil then
      zeroAt = tick
    end
    if timeline._active ~= nil and timeline._active.kind == "faint" and faintAt == nil then
      faintAt = tick
    end
  end
  Assert.notNil(zeroAt, "the knockout health lands")
  Assert.notNil(faintAt, "the faint cue hides its battler")
  Assert.isTrue(faintAt --[[@as integer]] >= zeroAt --[[@as integer]], "the faint never precedes its checkpoint")
  Assert.isFalse(battler(timeline:battlers(), 3).visible, "the hidden battler stays hidden")
end

-- A repeated delivery changes nothing: no new cues, no new sounds, no
-- state motion.
function T.duplicate_packets_are_rejected()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 43
  local first = packet(1, { event("struck", { target = 3, damage = 14, hitIndex = 1 }, { [1] = 52, [3] = 43 }) }, after)
  Assert.isTrue(timeline:present(first), "the first delivery is accepted")
  advance(timeline, 10)
  local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
  Assert.equal(sounds.countEffect(BattleAudio.SINK_SOUNDS.impact), 1, "a strike carries its impact voice exactly once")
  Assert.isFalse(timeline:present(first), "the same packet identity is rejected")
  local soundsBefore = #sounds.played
  advance(timeline, 10)
  Assert.equal(#sounds.played, soundsBefore, "a duplicate delivery queues no new sound")
  Assert.isTrue(timeline:settled(), "the single delivery drains")
  Assert.equal(battler(timeline:battlers(), 3).hp, 43, "one delivery applies its checkpoint once")
end

-- A cue needing an unavailable image holds without advancing: health
-- stays at its earlier checkpoint until the image arrives.
function T.held_images_hold_their_cue()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 43
  timeline:present(
    packet(1, { event("struck", { target = 3, damage = 14, hitIndex = 1 }, { [1] = 52, [3] = 43 }) }, after)
  )
  local foeKey = "mon:" .. MonCache.portraitSelector("EEVEE", 0, "male", false)
  local held = { [foeKey] = false }
  for _ = 1, 120 do
    timeline:update(TICK, function(key)
      return held[key] ~= false
    end)
  end
  Assert.equal(battler(timeline:battlers(), 3).hp, 57, "the held cue never leaks its later health")
  Assert.isFalse(timeline:settled(), "the held cue reports unready instead of skipping")
  held[foeKey] = true
  for _ = 1, 600 do
    timeline:update(TICK, function(key)
      return held[key] ~= false
    end)
  end
  Assert.isTrue(timeline:settled(), "releasing the image completes the held cue")
  Assert.equal(battler(timeline:battlers(), 3).hp, 43, "the exact checkpoint applies after release")
end

-- Experience animates one segment per crossed level and lands exact
-- final values, even across several levels.
function T.experience_animates_each_level_segment()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.own[1].experience = 9000
  after.own[1].level = 22
  timeline:present(packet(1, { event("exp", { combatant = 1, gained = 1000 }, { [1] = 52 }) }, after))
  local ticks = 0
  while not timeline:settled() and ticks < 2000 do
    advance(timeline, TICK)
    ticks = ticks + 1
  end
  Assert.isTrue(timeline:settled(), "multi-level experience drains")
  Assert.isTrue(ticks >= 48, "two crossed levels animate two segments, never one percentage")
  local lead = battler(timeline:battlers(), 1)
  Assert.equal(lead.exp, 9000, "the exact final experience applies")
  Assert.equal(lead.level, 22, "the exact final level applies")
end

-- Unknown required effects fail loudly instead of inventing user-facing
-- narration or recording a diagnostic: an unrepresentable kernel kind is a
-- bug, and the failure names it.
function T.unknown_effects_fail_loudly()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  timeline:reset(openingView())
  Assert.throws(function()
    timeline:present(packet(1, { event("mystery_surcharge", { target = 3 }, { [1] = 52, [3] = 57 }) }, openingView()))
  end, "an unrepresentable effect fails instead of recording a diagnostic")
  Assert.equal(timeline:message(), "", "the failed effect adds no product narration")
end

-- Mechanics bookkeeping verdicts carry no narration of their own: the
-- canonical status, status-gate, and move events beside them own every
-- visible line, so presenting a verdict must never fault the battle.
function T.timing_verdicts_present_silently()
  for _, case in ipairs({
    { kind = "redirected", payload = { key = "encore", combatant = 3, move = "TACKLE" } },
    { kind = "hazard", payload = { key = "spikes", combatant = 3, amount = 7 } },
    { kind = "absorb", payload = { key = "toxicspikes", combatant = 3 } },
    { kind = "damaged", payload = { target = 1, amount = 7 } },
    { kind = "pp-restored", payload = { target = 1, moves = 4 } },
  }) do
    local timeline = BattleTimeline.new({ textSpeed = "fastest" })
    timeline:reset(openingView())
    local verdict = event(case.kind, case.payload, { [1] = 52, [3] = 57 })
    Assert.isTrue(timeline:present(packet(1, { verdict }, openingView())), case.kind .. " verdict is accepted")
    for _ = 1, 80 do
      advance(timeline, TICK)
    end
    Assert.isTrue(timeline:settled(), case.kind .. " verdict settles without cues")
    Assert.equal(timeline:message(), "", case.kind .. " verdict adds no narration")
  end
end

-- Acknowledgement fast-forwards narration without leaking: completing a
-- page consumes its edge and muted sinks still drain every cue.
function T.acknowledgement_completes_pages_and_muted_drains()
  local muted = sink({ ["cry:EEVEE"] = true })
  local timeline = BattleTimeline.new({
    sound = function(name)
      muted.sound(name)
    end,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 43
  timeline:present(
    packet(1, { event("struck", { target = 3, damage = 14, hitIndex = 1 }, { [1] = 52, [3] = 43 }) }, after)
  )
  local firstId = timeline:messageId()
  Assert.isTrue(timeline:ack(), "an edge during narration is consumed by the page")
  advance(timeline, 10)
  Assert.isTrue(timeline:settled(), "muted playback never deadlocks a cue")
  Assert.equal(battler(timeline:battlers(), 3).hp, 43, "muted playback lands the same checkpoint")
  Assert.isTrue(timeline:messageId() ~= firstId or timeline:message() ~= nil, "narration keeps its identity")
end

-- First delivery keeps its event cues behind the opening: the encounter
-- narration plays first and the accepted strike narration and health
-- checkpoint follow exactly once with no replay of the packet identity.
function T.first_packet_events_play_after_the_opening_once()
  local BattleScreenState = require("game.hgss.tests.support.BattleScreenFixture")
  local Model = require("game.hgss.src.battle.BattlePresentationModel")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local manifest = require("tests.support.BattlePresentationManifestFixture").launchView(
    { "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" },
    { "ball:POKE_BALL" }
  )
  manifest.scenes = { { key = "general/plain/day" } }
  local measurement = {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" },
      "timeline-first-packet:dual"
    ),
    pixelRatio = 1,
    signature = "timeline-first-packet:dual",
  }
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y }
  end
  local windows = { calls = {} }
  function windows.drawWindow(box, frameKey, background)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  local audio = { plays = {} }
  function audio.play(name)
    audio.plays[#audio.plays + 1] = name
    return true
  end
  function audio.setEffectPan(_, _pan)
    return true
  end
  function audio.playPanned(name, _)
    return audio.play(name)
  end
  local assets = { hold = {}, images = {}, prepared = {}, released = {} }
  function assets.prepare(demand)
    assets.prepared[#assets.prepared + 1] = demand
    return true
  end
  function assets.drawable(key)
    if assets.images[key] == nil then
      assets.images[key] = {
        handle = key,
        getDimensions = function()
          return 80, 80
        end,
        getWidth = function()
          return 80
        end,
        getHeight = function()
          return 80
        end,
        setFilter = function() end,
      }
    end
    local stored = assets.images[key]
    if key:sub(1, 4) == "mon:" then
      return { lease = stored, quad = { handle = "quad:" .. key } }
    end
    return stored
  end
  function assets.release(key)
    assets.released[key] = (assets.released[key] or 0) + 1
  end
  local launchId = "launch-first-packet-local"
  local submits = {}
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = manifest,
    model = Model,
    submit = function(reply)
      submits[#submits + 1] = reply
      return true
    end,
    measureDisplay = function()
      return measurement
    end,
    assets = assets,
    text = text,
    windows = windows,
    audio = audio,
  })
  local port = screen:presentationPort()
  local function ownRecord()
    return {
      combatant = 1,
      participant = 1,
      side = 1,
      controller = "player",
      active = true,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "LEAD",
      ballKey = "POKE_BALL",
      level = 20,
      selector = "back",
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
    }
  end
  local function foeRecordEntry(hp)
    return {
      combatant = 3,
      participant = 3,
      side = 2,
      controller = "wild",
      active = true,
      hp = hp,
      maxHp = 57,
      species = "EEVEE",
      form = 0,
      name = "FOE",
      ballKey = "POKE_BALL",
      level = 20,
      selector = "front",
    }
  end
  local function beforeView()
    return {
      playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" },
      own = { ownRecord() },
      foes = { foeRecordEntry(57) },
    }
  end
  local function afterView()
    return {
      playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" },
      own = { ownRecord() },
      foes = { foeRecordEntry(43) },
    }
  end
  local struck = event("struck", { target = 3, damage = 14, hitIndex = 1 }, { [1] = 52, [3] = 43 })
  struck.actors = { { combatant = 1, activation = 1 } }
  local decisionActors = {
    {
      combatant = 1,
      activation = 1,
      kind = "action",
      choices = {
        {
          id = "move:0",
          role = "move",
          display = { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 },
          enabled = true,
          choice = {
            actor = { combatant = 1, activation = 1 },
            kind = "attack",
            payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
          },
        },
      },
    },
  }
  local decision = {
    requestId = 777001,
    epoch = 1,
    controller = "player",
    kind = "action",
    actors = decisionActors,
  }
  decision.options = {
    requestId = 777001,
    epoch = 1,
    controller = "player",
    kind = "action",
    actors = decisionActors,
  }
  port.present({
    launchId = launchId,
    packetId = 1,
    events = { struck },
    before = beforeView(),
    after = afterView(),
    request = decision,
    result = nil,
  })
  local seen = {}
  local foeHp = nil
  local commanded = false
  for _ = 1, 1200 do
    screen:updateFixed(TICK)
    local view = screen:view()
    seen[#seen + 1] = tostring(view.message or "")
    for _, battlerEntry in ipairs(view.battlers or {}) do
      if battlerEntry.side == 2 then
        foeHp = battlerEntry.hp
      end
    end
    local status = screen:status()
    if status.mode == "failed" then
      error("the first-packet route failed: " .. tostring(status.error), 0)
    end
    if status.mode == "command" and status.request ~= nil then
      commanded = true
      break
    end
  end
  Assert.isTrue(commanded, "the first packet still exposes its decision")
  local appearedAt = nil
  local usedAt = nil
  for index, message in ipairs(seen) do
    if appearedAt == nil and message:find("appeared", 1, true) ~= nil then
      appearedAt = index
    end
    if message:find("used", 1, true) ~= nil then
      usedAt = index
    end
  end
  Assert.notNil(appearedAt, "the opening narration plays")
  Assert.notNil(usedAt, "the accepted first-packet strike still narrates after the opening")
  Assert.isTrue(usedAt > appearedAt, "the strike follows the opening instead of vanishing inside it")
  Assert.equal(foeHp, 43, "the event checkpoint lands through its cue")
  port.present({
    launchId = launchId,
    packetId = 1,
    events = { struck },
    before = beforeView(),
    after = afterView(),
    request = decision,
    result = nil,
  })
  for _ = 1, 30 do
    screen:updateFixed(TICK)
  end
  Assert.equal(foeHp, 43, "a repeated packet identity never replays its events")
  manifest.messages.entries["battle/bide-release"] = {
    tokens = {
      { kind = "glyph", code = 1, text = "[" },
      { kind = "substitution", control = 0x0100, args = { 0 } },
      { kind = "glyph", code = 2, text = "]" },
      { kind = "line_break", control = 0xE000 },
      { kind = "style", control = 0xFF00, args = { 3 } },
      { kind = "glyph", code = 3, text = "é" },
      { kind = "pause", control = 0x0201, args = { 4 } },
      { kind = "prompt_break", control = 0x25BC },
      { kind = "eos" },
    },
  }
  port.present({
    launchId = launchId,
    packetId = 2,
    events = {
      {
        sequence = 2,
        kind = "move-used",
        actionId = 2,
        cause = { key = "BIDE", kind = "move" },
        payload = { user = 1, targets = 1, phase = "release" },
        actors = { { combatant = 1 } },
        targets = { { combatant = 1 } },
        move = { selected = "BIDE", executed = "BIDE", phase = "direct" },
        messageArgs = { userName = "LEAD" },
      },
    },
    before = afterView(),
    after = afterView(),
  })
  local sourceShown = false
  for _ = 1, 600 do
    screen:updateFixed(TICK)
    if screen:view().message == "[LEAD]\né" then
      sourceShown = true
      break
    end
  end
  Assert.isTrue(sourceShown, "the Bide release shows only printable glyphs and line breaks of the source message")
  local foe = nil
  for _, battler in ipairs(screen._timeline:battlers()) do
    if battler.combatant == 3 then
      foe = battler
    end
  end
  Assert.notNil(foe, "the visible foe remains available for the faint")
  screen._scene:applyPictureState(foe, { pictureVisible = false })
  port.present({
    launchId = launchId,
    packetId = 3,
    events = { { sequence = 3, kind = "faint", cause = { key = "TACKLE" }, payload = { combatant = 3 } } },
    before = afterView(),
    after = afterView(),
  })
  local sawFaintCrop = false
  for _ = 1, 600 do
    screen:updateFixed(TICK)
    local battlers = screen._timeline:battlers()
    for _, shown in ipairs(battlers) do
      if shown.combatant == 3 and shown.pictureVisible == true and (shown.pictureYOffset or 0) > 0 then
        for _, picture in ipairs(screen:_snapshot().battlers) do
          if picture.combatant == 3 then
            Assert.isTrue(picture.pictureVisible, "faint crop supersedes the previous animation picture state")
            sawFaintCrop = true
          end
        end
      end
    end
    if sawFaintCrop then
      break
    end
  end
  Assert.isTrue(sawFaintCrop, "the composed screen exposes the faint crop")
  screen:dispose()
end

-- The opening names and cries the live lead, never slot zero: with a
-- fainted first slot and the active lead in slot one, the send-out
-- carries the live lead's exact name, cry species, and canonical
-- back-portrait identity, and its cue waits on that exact incoming
-- portrait instead of a generic side key.
function T.active_lead_names_and_cries_the_live_slot_not_slot_zero()
  local MonCache = require("libs.assets.src.MonCache")
  local liveBack = MonCache.portraitSelector("TOTODILE", 0, "female", false, "back")
  local benchBack = MonCache.portraitSelector("EEVEE", 0, "male", false, "back")
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  local view = openingView()
  view.own = {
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
      name = "BENCH",
      level = 20,
      selector = "back",
      portraitSelector = benchBack,
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 8000,
    },
    {
      combatant = 2,
      participant = 1,
      side = 1,
      controller = "player",
      active = true,
      hp = 30,
      maxHp = 30,
      species = "TOTODILE",
      form = 0,
      name = "LIVE",
      ballKey = "POKE_BALL",
      level = 5,
      selector = "back",
      portraitSelector = liveBack,
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 100,
    },
  }
  timeline:reset(view)
  local lead = battler(timeline:battlers(), 2)
  Assert.equal(lead.portraitSelector, liveBack, "the displayed live lead keeps its exact canonical back portrait")
  timeline:intro(view, true)
  -- The send-out holds while its exact incoming portrait is missing:
  -- with that canonical key held back the opening never drains, and
  -- only the exact portrait releases it.
  local exactKey = "mon:" .. liveBack
  local held = { [exactKey] = false }
  for _ = 1, 600 do
    timeline:update(TICK, function(key)
      return held[key] ~= false
    end)
  end
  Assert.isFalse(timeline:settled(), "the send-out holds on its missing exact portrait")
  held[exactKey] = true
  for _ = 1, 600 do
    timeline:update(TICK, function(key)
      return held[key] ~= false
    end)
  end
  Assert.isTrue(timeline:settled(), "the exact incoming portrait releases the send-out")
  local seen = {}
  for _ = 1, 600 do
    advance(timeline, TICK)
    seen[#seen + 1] = tostring(timeline:message())
  end
  local hailedLive = false
  for _, message in ipairs(seen) do
    if message:find("LIVE", 1, true) ~= nil then
      hailedLive = true
    end
    Assert.isTrue(message:find("BENCH", 1, true) == nil, "no opening narration hails the fainted first slot")
  end
  Assert.isTrue(hailedLive, "the send-out hails the live lead by name")
  Assert.equal(sounds.countCry("TOTODILE", false), 1, "the opening cries the live lead species once")
  Assert.equal(sounds.countCry("EEVEE", false), 0, "the fainted first slot never lends its cry")
  Assert.equal(sounds.countCry("EEVEE", true), 1, "the opening cries the wild foe species once")
end

function T.wild_intro_slides_the_dark_foe_in_before_cry_and_fades_it_at_arrival()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)

  local foe = battler(timeline:battlers(), 3)
  Assert.isTrue(foe.visible, "the wild foe appears at the opening slide start")
  Assert.equal(foe.pictureXOffset, -272, "the wild foe starts offscreen at source x=-80")
  Assert.equal(foe.paletteFade.intensity, 8, "the foe starts darkened")
  for _ = 1, 28 do
    advance(timeline, TICK)
  end
  foe = battler(timeline:battlers(), 3)
  Assert.equal(foe.pictureXOffset, -272, "the foe waits 28 source ticks before sliding")
  advance(timeline, TICK)
  foe = battler(timeline:battlers(), 3)
  Assert.equal(foe.pictureXOffset, -264, "the foe moves eight pixels on the first slide tick")
  for _ = 1, 33 do
    advance(timeline, TICK)
  end
  foe = battler(timeline:battlers(), 3)
  Assert.equal(foe.pictureXOffset, 0, "the foe reaches the native battlefield position")
  Assert.equal(
    foe.paletteFade.intensity,
    8,
    "the fade begins at full darkening when the slide arrives: " .. tostring(foe.paletteFade.intensity)
  )
  -- PlayMonAnimAndCry voices the cry after the species cry delay
  -- (raw zero defaults to eight source ticks), never on the landing.
  Assert.equal(sounds.countCry("EEVEE", true), 0, "the cry waits for its species delay")
  for _ = 1, 7 do
    advance(timeline, TICK)
  end
  Assert.equal(sounds.countCry("EEVEE", true), 0, "the cry still waits one tick out")
  advance(timeline, TICK)
  Assert.equal(sounds.countCry("EEVEE", true), 1, "the foe cries after its delay")
  foe = battler(timeline:battlers(), 3)
  Assert.equal(foe.paletteFade.intensity, 0, "the source palette fade completes in eight ticks")
  Assert.isFalse(foe.hudVisible == true, "the foe HUD waits for the script's WaitTime 122 and its slide")
  for _ = 1, 62 do
    advance(timeline, TICK)
  end
  foe = battler(timeline:battlers(), 3)
  Assert.isTrue(foe.hudVisible, "the foe HUD slides in after the 122-tick hold")
end

function T.wild_intro_signals_picture_animation_at_slide_arrival()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)
  Assert.isNil(
    battler(timeline:battlers(), 3).pictureAnimSeq,
    "the wild foe carries no animation start before its slide arrives"
  )
  local arrivedAt = nil
  local seqAtArrival = nil
  for tick = 1, 200 do
    advance(timeline, TICK)
    local foe = battler(timeline:battlers(), 3)
    if foe.pictureXOffset == 0 and arrivedAt == nil then
      arrivedAt = tick
      seqAtArrival = foe.pictureAnimSeq
    end
  end
  Assert.notNil(arrivedAt, "the wild foe slide reaches its settled position")
  Assert.notNil(seqAtArrival, "the slide arrival restarts the Pokepic animation like PlayMonAnimAndCry")
  local foe = battler(timeline:battlers(), 3)
  Assert.equal(foe.pictureAnimSeq, seqAtArrival, "the arrival signal fires once instead of every source tick")
end

function T.intro_slides_both_terrain_bases_after_the_source_delay()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)

  local terrainSlides = assert(timeline:openingPresentation().terrainSlides)
  Assert.deepEqual(terrainSlides, {
    { role = "player", x = 336, y = 136, visible = true, phase = "intro-delay" },
    { role = "foe", x = -80, y = 88, visible = true, phase = "intro-delay" },
  }, "both terrain bases begin at their source positions")
  for _ = 1, 28 do
    advance(timeline, TICK)
  end
  terrainSlides = assert(timeline:openingPresentation().terrainSlides)
  Assert.equal(terrainSlides[1].x, 336, "player terrain waits 28 ticks")
  Assert.equal(terrainSlides[2].x, -80, "foe terrain waits 28 ticks")
  advance(timeline, TICK)
  terrainSlides = assert(timeline:openingPresentation().terrainSlides)
  Assert.equal(terrainSlides[1].x, 328, "player terrain moves left eight pixels")
  Assert.equal(terrainSlides[2].x, -72, "foe terrain moves right eight pixels")
  for _ = 1, 33 do
    advance(timeline, TICK)
  end
  terrainSlides = assert(timeline:openingPresentation().terrainSlides)
  Assert.equal(terrainSlides[1].x, 64, "player terrain reaches its settled position")
  Assert.equal(terrainSlides[2].x, 192, "foe terrain reaches its settled position")
  Assert.equal(terrainSlides[1].phase, "intro-settle", "player terrain reports its settled phase")
  Assert.equal(terrainSlides[2].phase, "intro-settle", "foe terrain reports its settled phase")
  for _ = 1, 7 do
    advance(timeline, TICK)
  end
  terrainSlides = assert(timeline:openingPresentation().terrainSlides)
  Assert.isTrue(terrainSlides[1].visible, "terrain stays visible through the foe's palette fade")
  Assert.isTrue(terrainSlides[2].visible, "foe terrain stays visible through the palette fade")
  advance(timeline, TICK)
  terrainSlides = assert(timeline:openingPresentation().terrainSlides)
  Assert.isTrue(terrainSlides[1].visible, "player terrain stays up past the foe fade until the handoff")
  Assert.isTrue(terrainSlides[2].visible, "foe terrain stays up past the foe fade until the handoff")
  for _ = 1, 3000 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the wild opening drains fully")
  terrainSlides = assert(timeline:openingPresentation().terrainSlides)
  Assert.isFalse(terrainSlides[1].visible, "player terrain hands off to the battle background")
  Assert.isFalse(terrainSlides[2].visible, "foe terrain hands off to the battle background")
end

function T.opening_presentation_starts_with_the_native_trainer_visibility()
  local wild = BattleTimeline.new({ sound = function(_) end })
  wild:reset(openingView())
  wild:intro(openingView(), true)
  Assert.deepEqual(wild:openingPresentation(), {
    playerTrainerVisible = false,
    foeTrainerVisible = false,
    terrainVisible = true,
    playerGaugeVisible = false,
    enemyGaugeVisible = false,
    trainerSlides = {},
    terrainSlides = {
      { role = "player", x = 336, y = 136, visible = true, phase = "intro-delay" },
      { role = "foe", x = -80, y = 88, visible = true, phase = "intro-delay" },
    },
  })
  local trainer = BattleTimeline.new({ sound = function(_) end })
  local trainerView = openingView()
  trainerView.foeTrainers = { { classKey = "YOUNGSTER", name = "WHITNEY" } }
  trainerView.participants = { { participant = 3, side = 2, controller = "trainer:3" } }
  trainer:reset(trainerView)
  trainer:intro(trainerView, false)
  Assert.deepEqual(trainer:openingPresentation(), {
    playerTrainerVisible = true,
    foeTrainerVisible = true,
    terrainVisible = true,
    playerGaugeVisible = false,
    enemyGaugeVisible = false,
    trainerSlides = {
      {
        role = "player",
        selector = "back:PKMN_TRAINER_ETHAN",
        sourceSequence = 2,
        x = 336,
        y = 112,
        frame = 0,
        visible = true,
        phase = "intro-delay",
      },
      {
        role = "foe",
        selector = "front:YOUNGSTER",
        participant = 3,
        sourceSequence = 2,
        x = -80,
        y = 50,
        frame = 0,
        visible = true,
        phase = "intro-delay",
      },
    },
    terrainSlides = {
      { role = "player", x = 336, y = 136, visible = true, phase = "intro-delay" },
      { role = "foe", x = -80, y = 88, visible = true, phase = "intro-delay" },
    },
  })
  -- Safari stages only the player backpic, settled in place for the
  -- whole launch: visible from the intro, still visible at the
  -- command handoff while the intro terrain retires.
  local safari = BattleTimeline.new({ textSpeed = "fastest", sound = function(_) end })
  local safariView = openingView()
  safariView.safariBalls = 30
  safari:reset(safariView)
  safari:intro(safariView, true)
  local safariOpening = assert(safari:openingPresentation())
  Assert.isTrue(safariOpening.playerTrainerVisible, "the safari opening stages the player backpic")
  Assert.isFalse(safariOpening.foeTrainerVisible, "safari stages no foe trainer")
  Assert.equal(#safariOpening.trainerSlides, 1, "safari stages exactly the player slide")
  Assert.deepEqual(safariOpening.trainerSlides[1], {
    role = "player",
    selector = "back:PKMN_TRAINER_ETHAN",
    sourceSequence = 2,
    x = 336,
    y = 112,
    frame = 0,
    visible = true,
    phase = "intro-delay",
  }, "the safari player slide starts at the native offscreen anchor")
  for _ = 1, 3000 do
    if safari:messageActive() then
      safari:ack()
    end
    advance(safari, TICK)
    if safari:settled() then
      break
    end
  end
  Assert.isTrue(safari:settled(), "the safari opening drains fully")
  local settled = assert(safari:openingPresentation())
  Assert.isTrue(settled.playerTrainerVisible, "the safari backpic stays visible through the command handoff")
  Assert.isTrue(settled.trainerSlides[1].visible, "the settled safari slide stays visible")
  Assert.equal(settled.trainerSlides[1].x, 64, "the safari backpic settles at the solo player anchor")
  Assert.isFalse(settled.terrainVisible, "the safari intro terrain retires at the handoff")
  Assert.isFalse(settled.terrainSlides[1].visible, "the player terrain hands off behind the settled backpic")
end

-- The Safari branch of subscript_0000 (_215) never sends the party
-- lead out: the foe slides in behind the encounter animation, the
-- line prints, the player's counter bar slides in, and the seven-tick
-- button wait hands off. No Go! line, ball, ally cry, or ally sprite
-- rides it; an ordinary wild opening still sends its lead out.
function T.safari_opening_never_sends_out_the_party_lead()
  local heard = {}
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    sound = function(cue)
      heard[#heard + 1] = cue
    end,
  })
  local view = openingView()
  view.playerName = "GOLD"
  view.safariBalls = 30
  timeline:reset(view)
  timeline:intro(view, true)
  local sawGoLine = false
  local sawBallActor = false
  for _ = 1, 3000 do
    if timeline:messageActive() then
      if timeline:message():find("LEAD", 1, true) ~= nil then
        sawGoLine = true
      end
      timeline:ack()
    end
    advance(timeline, TICK)
    local presentation = timeline:openingPresentation()
    local ball = presentation and presentation.ballThrow or nil
    if type(ball) == "table" and ball.visible == true then
      sawBallActor = true
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the safari opening settles")
  Assert.isFalse(sawGoLine, "no Go!/sent-out line naming the lead rides the safari opening")
  Assert.isFalse(sawBallActor, "no send-out ball actor ever flies in the safari opening")
  Assert.isFalse(battler(timeline:battlers(), 1).visible, "the party lead sprite stays off-stage")
  Assert.isTrue(battler(timeline:battlers(), 1).hudVisible, "the player counter bar slides in behind the line")
  Assert.isTrue(battler(timeline:battlers(), 3).visible, "the wild foe entered during the encounter")
  local settledBall = timeline:openingPresentation().ballThrow
  Assert.isTrue(
    type(settledBall) ~= "table" or settledBall.visible ~= true,
    "no projectile or phantom ball is live at the handoff"
  )
  for _, cue in ipairs(heard) do
    local symbol = type(cue) == "table" and cue.symbol or nil
    Assert.isTrue(symbol ~= "SEQ_SE_DP_NAGERU", "no throw voice rides the safari opening")
  end
end

function T.opening_trainer_slides_start_together_and_follow_the_source_ticks()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  local view = openingView()
  view.playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }
  view.foeTrainers = { { classKey = "YOUNGSTER", name = "WHITNEY" } }
  view.participants = { { participant = 3, side = 2, controller = "trainer:3" } }
  timeline:reset(view)
  timeline:intro(view, false)

  local slides = assert(timeline:openingPresentation().trainerSlides)
  Assert.equal(#slides, 2, "player back and foe front trainers begin concurrently")
  Assert.deepEqual(slides[1], {
    role = "player",
    selector = "back:PKMN_TRAINER_ETHAN",
    sourceSequence = 2,
    x = 336,
    y = 112,
    frame = 0,
    visible = true,
    phase = "intro-delay",
  }, "the player trainer uses the native offscreen start")
  Assert.deepEqual(slides[2], {
    role = "foe",
    selector = "front:YOUNGSTER",
    participant = 3,
    sourceSequence = 2,
    x = -80,
    y = 50,
    frame = 0,
    visible = true,
    phase = "intro-delay",
  }, "the foe trainer uses the native offscreen start")

  for _ = 1, 28 do
    advance(timeline, TICK)
  end
  slides = assert(timeline:openingPresentation().trainerSlides)
  Assert.equal(slides[1].x, 336, "the player stays through the 28-tick intro delay")
  Assert.equal(slides[2].x, -80, "the foe stays through the 28-tick intro delay")
  advance(timeline, TICK)
  slides = assert(timeline:openingPresentation().trainerSlides)
  Assert.equal(slides[1].x, 328, "the player moves eight pixels on the first slide tick")
  Assert.equal(slides[2].x, -72, "the foe moves eight pixels on the first slide tick")
  for _ = 1, 33 do
    advance(timeline, TICK)
  end
  slides = assert(timeline:openingPresentation().trainerSlides)
  Assert.equal(slides[1].x, 64, "the player settles at the source target")
  Assert.equal(slides[2].x, 192, "the foe settles at the source target")
  Assert.equal(slides[1].phase, "intro-settle", "the player trainer completes the slide")
  Assert.equal(slides[2].phase, "intro-settle", "the foe trainer completes the slide")
end

function T.opening_trainer_frames_advance_while_the_source_slide_runs()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  local view = openingView()
  view.playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }
  view.foeTrainers = { { classKey = "YOUNGSTER", name = "WHITNEY" } }
  timeline:reset(view)
  timeline:intro(view, false)

  local seenPlayerFrames = {}
  local seenFoeFrames = {}
  for _ = 1, 62 do
    advance(timeline, TICK)
    local slides = assert(timeline:openingPresentation().trainerSlides)
    seenPlayerFrames[slides[1].frame] = true
    seenFoeFrames[slides[2].frame] = true
  end
  Assert.isTrue(seenPlayerFrames[1] or seenPlayerFrames[2], "the player backpic advances from its first source frame")
  Assert.isTrue(seenFoeFrames[1] or seenFoeFrames[2], "the foe frontpic advances from its first source frame")
end

function T.zero_duration_trainer_frames_advance_without_duration_normalization()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, false)
  local track = timeline._trainerSlideTracks[1]
  track.frames[1].durationTicks = 0
  advance(timeline, TICK)
  Assert.equal(track.frame, 1, "a zero-duration source frame advances without being normalized to one tick")
end

function T.trainer_animation_tracks_preserve_reverse_modes_and_loop_boundaries()
  local function timelineWithMode(playMode, loopStartFrameIdx)
    local view = openingView()
    local fixture = BattleTimeline.new({ sound = function(_) end })
    fixture:reset(view)
    local trainerPictures = fixture._trainerPictures
    local animation = trainerPictures["front:YOUNGSTER"].animation.sequences[3]
    animation.playMode = playMode
    animation.loopStartFrameIdx = loopStartFrameIdx
    animation.frames[1].durationTicks = 1
    animation.frames[2].durationTicks = 1
    animation.frames[3] = {
      sourceFrame = 2,
      userAttr = 0,
      durationTicks = 1,
    }
    local timeline = BattleTimelineCore.new({
      encounterFadeColor = "white",
      sound = function(_) end,
      messageText = function()
        return ""
      end,
      trainerPictures = trainerPictures,
    })
    timeline:reset(view)
    timeline:intro(view, false)
    local track = timeline._trainerSlideTracks[2]
    return timeline, track
  end

  local reverseLoop, reverseLoopTrack = timelineWithMode("reverse_loop", 0)
  advance(reverseLoop, TICK)
  Assert.equal(
    reverseLoopTrack.frame,
    1,
    "reverse-loop source animation first advances toward its sequence end; got " .. tostring(reverseLoopTrack.frame)
  )
  advance(reverseLoop, TICK)
  Assert.equal(reverseLoopTrack.frame, 2, "reverse-loop source animation reaches its final source frame")
  advance(reverseLoop, TICK)
  Assert.equal(
    reverseLoopTrack.frame,
    2,
    "reverse-loop source animation turns at its end without skipping a source tick"
  )
  advance(reverseLoop, TICK)
  Assert.equal(reverseLoopTrack.frame, 1, "reverse-loop source animation returns toward its source loop frame")
  advance(reverseLoop, TICK)
  Assert.equal(reverseLoopTrack.frame, 0, "reverse-loop source animation reaches its source loop frame")
  advance(reverseLoop, TICK)
  Assert.equal(
    reverseLoopTrack.frame,
    0,
    "reverse-loop source animation turns at its loop frame without skipping a tick"
  )
  advance(reverseLoop, TICK)
  Assert.equal(reverseLoopTrack.frame, 1, "reverse-loop source animation repeats the source cycle")

  local reverse, reverseTrack = timelineWithMode("reverse", 1)
  Assert.equal(reverseTrack.frame, 1, "trainer sequence starts at its source loop frame")
  advance(reverse, TICK)
  Assert.equal(reverseTrack.frame, 2, "reverse source animation begins at its declared loop frame and advances")
  advance(reverse, TICK)
  Assert.equal(reverseTrack.frame, 2, "reverse source animation turns at its end without skipping a source tick")
  advance(reverse, TICK)
  Assert.equal(reverseTrack.frame, 1, "reverse source animation returns to its declared loop frame")
  advance(reverse, TICK)
  Assert.equal(reverseTrack.frame, 0, "reverse source animation stops at the frame before its loop boundary")
  Assert.isFalse(reverseTrack.animationActive, "non-loop reverse source animation stops at its loop boundary")
end

function T.trainer_user_attributes_drive_flash_and_encounter_completion()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, false)

  local sawSourceFlash = false
  for _ = 1, 100 do
    advance(timeline, TICK)
    local presentation = assert(timeline:openingPresentation())
    sawSourceFlash = sawSourceFlash or presentation.trainerFlashCoefficient == 16
    if timeline._trainerSlideTracks[1].encounterComplete and timeline._trainerSlideTracks[2].encounterComplete then
      break
    end
  end
  Assert.isTrue(sawSourceFlash, "frontpic user attr 1 starts the source brightness flash")
  Assert.isTrue(
    timeline._trainerSlideTracks[1].encounterComplete,
    "player-facing trainer task completes at slide arrival"
  )
  Assert.equal(
    timeline:openingPresentation().trainerSlides[1].sourceSequence,
    2,
    "the player backpic keeps its source entry sequence until the throw begins"
  )
  Assert.isFalse(
    timeline._trainerSlideTracks[1].encounterWaiting,
    "player-facing trainer tasks do not wait on backpic UAAT attributes"
  )
  Assert.isTrue(
    timeline._trainerSlideTracks[2].encounterComplete,
    "frontpic user attr 0xFFF completes its encounter task"
  )
end

function T.trainer_user_attributes_select_the_requested_source_sequence()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, false)

  local foeTrack = timeline._trainerSlideTracks[2]
  for _ = 1, 80 do
    advance(timeline, TICK)
    if foeTrack.encounterWaiting then
      break
    end
  end
  Assert.isTrue(foeTrack.encounterWaiting, "the foe task waits after selecting its source sequence")
  foeTrack.frames[1].userAttr = 0x101
  foeTrack.frames[1].durationTicks = 1
  advance(timeline, TICK)
  Assert.equal(
    timeline:openingPresentation().trainerSlides[2].sourceSequence,
    0,
    "UAAT animation 1 selects source sequence zero"
  )
  Assert.isTrue(foeTrack.encounterComplete, "a source animation switch completes the foe encounter task")
  Assert.equal(foeTrack.frame, 0, "the new animation begins on frame zero on the next source tick")
  Assert.equal(foeTrack.frameElapsed, 0, "the old sequence duration does not advance the new sequence")
end

function T.trainer_opening_tracks_every_multi_battle_trainer_once()
  local function foe(combatant, position)
    return {
      combatant = combatant,
      participant = combatant,
      side = 2,
      controller = "trainer",
      active = true,
      position = position,
      activation = combatant,
      hp = 45,
      maxHp = 45,
      species = "GEODUDE",
      form = 0,
      name = "FOE " .. tostring(position),
      selector = "front",
      experience = 8000,
    }
  end
  local function openingViewWithTrainers(trainers)
    local view = openingView()
    view.foes = { foe(3, 3), foe(4, 4) }
    view.foeTrainers = trainers
    return view
  end
  local ordinary = openingViewWithTrainers({ { classKey = "YOUNGSTER", name = "WHITNEY" } })
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(ordinary)
  timeline:intro(ordinary, false)
  local ordinarySlides = assert(timeline:openingPresentation().trainerSlides)
  local ordinaryFoes = 0
  for _, slide in ipairs(ordinarySlides) do
    if slide.role == "foe" then
      ordinaryFoes = ordinaryFoes + 1
      Assert.equal(slide.selector, "front:YOUNGSTER", "ordinary doubles keeps its single physical opponent")
    end
  end
  Assert.equal(ordinaryFoes, 1, "ordinary doubles does not duplicate the opponent trainer")

  local multi = openingViewWithTrainers({
    { classKey = "YOUNGSTER", name = "WHITNEY" },
    { classKey = "LASS", name = "VIOLET" },
  })
  timeline:reset(multi)
  timeline:intro(multi, false)
  local multiSlides = assert(timeline:openingPresentation().trainerSlides)
  local foeSelectors = {}
  for _, slide in ipairs(multiSlides) do
    if slide.role == "foe" then
      foeSelectors[#foeSelectors + 1] = slide.selector
    end
  end
  Assert.deepEqual(
    foeSelectors,
    { "front:YOUNGSTER", "front:LASS" },
    "a multi battle stages each source trainer exactly once in roster order"
  )
end

function T.opening_trainer_slides_preserve_participant_identity_for_repeated_classes()
  local view = openingView()
  view.foeTrainers = {
    { classKey = "YOUNGSTER", name = "WHITNEY" },
    { classKey = "YOUNGSTER", name = "VIOLET" },
  }
  view.participants = {
    { participant = 3, side = 2, controller = "trainer:3" },
    { participant = 4, side = 2, controller = "trainer:4" },
  }
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(view)
  timeline:intro(view, false)
  local foeSlides = {}
  for _, slide in ipairs(assert(timeline:openingPresentation().trainerSlides)) do
    if slide.role == "foe" then
      foeSlides[#foeSlides + 1] = { selector = slide.selector, participant = slide.participant }
    end
  end
  Assert.deepEqual(foeSlides, {
    { selector = "front:YOUNGSTER", participant = 3 },
    { selector = "front:YOUNGSTER", participant = 4 },
  }, "each repeated trainer selector keeps its own accepted source participant")
end

function T.multi_trainer_sendout_exits_only_its_source_participant()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local view = openingView()
  view.foeTrainers = {
    { classKey = "YOUNGSTER", name = "WHITNEY" },
    { classKey = "LASS", name = "VIOLET" },
  }
  view.participants = {
    { participant = 3, side = 2, controller = "trainer:3" },
    { participant = 4, side = 2, controller = "trainer:4" },
  }
  view.foes = {
    { combatant = 3, participant = 3, active = true, position = 3, side = 2, name = "FOE 1", ballKey = "POKE_BALL" },
    { combatant = 4, participant = 4, active = true, position = 4, side = 2, name = "FOE 2", ballKey = "POKE_BALL" },
  }
  timeline:reset(view)
  timeline:intro(view, false)

  local firstTrainerExitedAlone = false
  for _ = 1, 1200 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    local slides = assert(timeline:openingPresentation().trainerSlides)
    if slides[2].visible == false and slides[3].visible == true then
      firstTrainerExitedAlone = true
      break
    end
  end
  Assert.isTrue(firstTrainerExitedAlone, "the first foe sendout leaves its partner trainer present")
end

function T.trainer_exit_finishes_before_the_player_sendout_is_visible()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, false)

  local ownVisible = false
  local trainersVisibleAtSendout = nil
  for _ = 1, 3000 do
    advance(timeline, TICK)
    if timeline:messageActive() then
      timeline:ack()
    end
    local presentation = timeline:openingPresentation()
    local own = battler(timeline:battlers(), 1)
    if own.visible then
      ownVisible = true
      trainersVisibleAtSendout = presentation.playerTrainerVisible or presentation.foeTrainerVisible
      break
    end
  end
  Assert.isTrue(ownVisible, "the player send-out completes within the source opening")
  Assert.isFalse(trainersVisibleAtSendout, "trainer sprites have left before the player's mon is revealed")
end

-- subscript_0041_TrainerMessage: after the opening, the opposing trainer
-- slides back in from x=336 at y=50 five pixels per tick to x=224, its
-- message prints and holds 60 ticks (acknowledgement ends it early), and
-- it walks off to the right until hidden past x=296.
function T.trainer_interjection_slides_in_speaks_and_slides_out()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, false)
  for _ = 1, 3000 do
    if timeline:settled() then
      break
    end
    advance(timeline, TICK)
    if timeline:messageActive() then
      timeline:ack()
    end
  end
  Assert.isTrue(timeline:settled(), "the trainer opening drains")
  Assert.isFalse(timeline:openingPresentation().foeTrainerVisible, "the opposing trainer left during the opening")

  timeline:interjectTrainer("Not bad!")
  local function foeSlide()
    local presentation = timeline:openingPresentation()
    for _, slide in ipairs(assert(presentation.trainerSlides)) do
      if slide.role == "foe" then
        return slide, presentation
      end
    end
    error("the trainer opening keeps the opposing trainer slide")
  end
  -- The slide holds until every frame of the recreated sprite resolves.
  local pending = true
  local function trainerFramesPending(key)
    return not (pending and key:match("^trainer:front:") ~= nil)
  end
  for _ = 1, 3 do
    timeline:update(TICK, trainerFramesPending)
  end
  local slide, presentation = foeSlide()
  Assert.isFalse(slide.visible, "the trainer waits offscreen while its frames stage")
  pending = false
  advance(timeline, TICK)
  slide, presentation = foeSlide()
  Assert.isTrue(slide.visible, "the opposing trainer reappears")
  Assert.isTrue(presentation.foeTrainerVisible, "the opposing trainer picture is staged again")
  Assert.equal(slide.x, 331, "Task_TrainerSlideIn moves the new sprite on its first tick")
  Assert.equal(slide.y, 50, "the slide-in keeps the source trainer row")
  Assert.equal(slide.sourceSequence, 0, "the recreated sprite animates its first sequence")
  Assert.isTrue(slide.drawRequired, "the slid trainer must draw")
  for _ = 1, 21 do
    advance(timeline, TICK)
  end
  Assert.equal(foeSlide().x, 226, "the slide-in moves five pixels per tick")
  advance(timeline, TICK)
  slide = foeSlide()
  Assert.equal(slide.x, 224, "the 23rd tick clamps onto the source target")
  Assert.isFalse(timeline:messageActive(), "the message waits for the slide-in")
  advance(timeline, TICK)
  Assert.isFalse(timeline:messageActive(), "the END frame reports completion before the message prints")
  advance(timeline, TICK)
  Assert.isTrue(timeline:messageActive(), "the message starts once the completion report releases the Wait")
  for _ = 1, 20 do
    advance(timeline, TICK)
    if timeline:message() == "Not bad!" then
      break
    end
  end
  Assert.isTrue(timeline:messageActive(), "the trainer message prints once the trainer stands")
  Assert.equal(timeline:message(), "Not bad!", "the trainer message prints in full")
  for _ = 1, 3 do
    advance(timeline, TICK)
  end
  Assert.equal(foeSlide().x, 224, "the trainer stands while its message holds")
  timeline:ack()
  local hidden = false
  for _ = 1, 40 do
    advance(timeline, TICK)
    slide, presentation = foeSlide()
    if not slide.visible then
      hidden = true
      break
    end
    Assert.isTrue(slide.x >= 224, "the trainer walks off to the right")
  end
  Assert.isTrue(hidden, "acknowledgement ends the 60-tick hold and the trainer leaves the screen")
  Assert.isFalse(presentation.foeTrainerVisible, "the opposing trainer picture retires again")
  Assert.isFalse(timeline:settled(), "the slide-out reports completion on its END frame")
  advance(timeline, TICK)
  Assert.isTrue(timeline:settled(), "the interjection drains")
end

-- subscript_0005_BattleLose before a trainer's win speech: both
-- RecallPokemon commands run before one Wait, so each conscious enemy
-- opens its own ball and shrinks on the same ticks, then the two enemy
-- health boxes leave together under one HealthbarSlideOut command.
function T.enemy_recalls_and_health_boxes_run_together_for_the_win_speech()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local view = openingView()
  local second = {}
  for key, value in pairs(view.foes[1]) do
    second[key] = value
  end
  second.combatant = 4
  second.participant = 4
  view.foes[2] = second
  timeline:reset(view)
  local function shownFoes()
    local out = {}
    for _, shown in ipairs(timeline:battlers()) do
      if shown.combatant == 3 or shown.combatant == 4 then
        out[shown.combatant] = shown
      end
    end
    return out
  end
  timeline:recallEnemies()
  local bothBalls, together = false, true
  for _ = 1, 600 do
    advance(timeline, TICK)
    timeline:takeBallParticleStarts()
    local presentation = timeline:openingPresentation()
    local ballThree = recallBallOf(presentation, 3)
    local ballFour = recallBallOf(presentation, 4)
    bothBalls = bothBalls or (ballThree ~= nil and ballFour ~= nil)
    if (ballThree ~= nil) ~= (ballFour ~= nil) then
      together = false
    end
    local shown = shownFoes()
    if shown[3].visible ~= shown[4].visible or shown[3].hudOffsetX ~= shown[4].hudOffsetX then
      together = false
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the recalls and the box slide drain")
  Assert.isTrue(bothBalls, "each recalled enemy opens its own ball")
  Assert.isTrue(together, "both enemies recall and their boxes slide on the same ticks")
  local shown = shownFoes()
  Assert.isFalse(shown[3].visible or shown[4].visible, "both conscious enemies were recalled")
  Assert.isFalse(shown[3].hudVisible or shown[4].hudVisible, "both enemy boxes slid out")
end

-- Wild battles send the lead out with no trainer on screen: the ball
-- leaves the source hand spot (10, 100), holds at the apex, flashes its
-- palette white through the in-arc blend, and starts no burst stand-in.
function T.wild_player_send_out_throws_from_the_hand_spot_and_flashes()
  local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)
  local firstVisibleTick = nil
  local firstVisibleX = nil
  local firstVisibleY = nil
  local lastVisibleTick = nil
  local lastVisibleX = nil
  local lastVisibleY = nil
  local lastFlash = nil
  for tick = 1, 1000 do
    advance(timeline, TICK)
    if timeline:messageActive() then
      timeline:ack()
    end
    local opening = timeline:openingPresentation()
    local ball = opening and opening.ballThrow
    if type(ball) == "table" and ball.visible then
      firstVisibleTick = firstVisibleTick or tick
      firstVisibleX = firstVisibleX or ball.x
      firstVisibleY = firstVisibleY or ball.y
      lastVisibleTick = tick
      lastVisibleX = ball.x
      lastVisibleY = ball.y
      lastFlash = ball.paletteFlash
    elseif firstVisibleTick ~= nil then
      break
    end
  end
  Assert.notNil(firstVisibleTick, "the wild lead opens with its staged ball sprite")
  Assert.equal(firstVisibleX, 10, "the wild lead ball starts at the source hand spot")
  Assert.equal(firstVisibleY, 100, "the wild lead ball starts at the source hand spot")
  Assert.equal(
    lastVisibleTick - firstVisibleTick + 1,
    BattleTimelineCore.THROW_ARC_TICKS
      + BattleTimelineCore.BALL_ARC_APEX_TICKS
      + BattleTimelineCore.BALL_FLASHING_OPEN_TICKS
      - 1,
    "the wild lead arcs, holds at the apex, and finishes its in-arc blend with no trainer windup"
  )
  Assert.equal(lastVisibleX, 64, "the arc lands on the player's mon spot")
  Assert.equal(lastVisibleY, 144, "the arc lands 32 pixels below the mon anchor: BallThrow_InitThrowTarget kind 6")
  Assert.equal(lastFlash, BattleTimelineCore.BALL_FLASH_FULL, "the ball hides white where its blend finishes")
  local ball = timeline:openingPresentation().ballThrow
  Assert.isFalse(ball.visible, "the staged ball hides after its blend")
  local bursts = {}
  for _, start in ipairs(timeline:takeBallParticleStarts()) do
    if type(start) == "table" and start.effect == "burst" then
      bursts[#bursts + 1] = start
    end
  end
  Assert.equal(#bursts, 0, "the wild lead's flashing ball starts no burst stand-in")
end

-- Retail text delay is counted by printer-task update. NitroMain runs
-- that task twice per source tick, so retail delays 8, 4, and 1 map to
-- the existing paced values 7, 3, and 0 across those two substeps.
function T.named_speeds_reveal_bounded_glyphs_at_their_cadence()
  local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")
  local text = "ABCDEFGHIJKLMNOPQRST"
  local function glyphCount(shown)
    local total = 0
    for _ in Utf8Glyphs.iter(shown) do
      total = total + 1
    end
    return total
  end
  local function shownAfter(speed, ticks)
    local played = BattleTimeline.new({ sound = function(_) end, textSpeed = speed })
    played:announce(text, false)
    for _ = 1, ticks do
      advance(played, TICK)
    end
    return glyphCount(played:message())
  end
  local function shownAfterDefault(ticks)
    local played = BattleTimeline.new({ sound = function(_) end })
    played:announce(text, false)
    for _ = 1, ticks do
      advance(played, TICK)
    end
    return glyphCount(played:message())
  end
  Assert.equal(shownAfter("slow", 1), 1, "the slowest pace shows one glyph on its first tick")
  Assert.equal(shownAfter("slow", 4), 1, "the slowest pace holds through four source ticks")
  Assert.equal(shownAfter("slow", 5), 2, "retail's eight-update delay advances on the fifth source tick")
  Assert.equal(shownAfter("slow", 9), 2, "the second slow interval retains its printer phase")
  Assert.equal(shownAfter("slow", 10), 3, "the slow sequence samples every nine updates")
  Assert.equal(shownAfter("mid", 1), 1, "the middle pace shows one glyph on its first tick")
  Assert.equal(shownAfter("mid", 2), 1, "the middle pace holds through its blank source tick")
  Assert.equal(shownAfter("mid", 3), 2, "the first five-update interval ends on tick three")
  Assert.equal(shownAfter("mid", 5), 2, "the middle pace preserves its internal update phase")
  Assert.equal(shownAfter("mid", 6), 3, "the next retail interval ends on tick six")
  Assert.equal(shownAfter("mid", 9), 4, "middle speed samples five-update intervals")
  Assert.equal(shownAfter("fast", 1), 1, "the quick pace shows one glyph on its first tick")
  Assert.equal(shownAfter("fast", 2), 2, "the quick pace prints every tick")
  Assert.equal(shownAfter("fast", 3), 3, "the quick pace never jumps to a full page")
  Assert.equal(shownAfter("fastest", 1), 2, "the quickest pace shows two glyphs on its first tick")
  Assert.equal(shownAfter("fastest", 2), 4, "the quickest pace prints two glyphs every tick")
  Assert.equal(shownAfter("fastest", 3), 6, "the quickest pace never jumps to a full page")
  Assert.isTrue(shownAfter("fastest", 1) < 20, "no pace reveals a twenty-glyph page on its first tick")
  local accented = BattleTimeline.new({ sound = function(_) end, textSpeed = "fastest" })
  accented:announce("\195\137CLAIR\195\137CLAIR\195\137CLAIR", false)
  advance(accented, TICK)
  Assert.equal(glyphCount(accented:message()), 2, "the quickest pace counts glyphs, not bytes")
  Assert.equal(accented:message(), "\195\137C", "a multibyte name never tears mid-codepoint")
  Assert.equal(shownAfterDefault(5), shownAfter("mid", 5), "omitting the pace keeps the middle cadence")
  local ok, _ = pcall(BattleTimeline.new, { textSpeed = "warp" })
  Assert.isFalse(ok, "an unknown pace fails instead of guessing")
end

---@param combatant integer native combatant identity under test driving
---@param position integer opaque runtime slot identity under test driving
---@param activation integer entry token under test driving
---@param own boolean true for the near side under test driving
---@param species string
---@param name string
---@param level integer
---@param hp integer current health under test driving
---@param maxHp integer
---@return table model battler record carrying its native slot
local function doubleRecord(combatant, position, activation, own, species, name, level, hp, maxHp)
  return {
    combatant = combatant,
    participant = combatant,
    side = own and 1 or 2,
    controller = own and "player" or "wild",
    active = true,
    position = position,
    activation = activation,
    hp = hp,
    maxHp = maxHp,
    species = species,
    form = 0,
    name = name,
    ballKey = "POKE_BALL",
    level = level,
    selector = own and "back" or "front",
    portraitSelector = MonCache.portraitSelector(species, 0, "male", false, own and "back" or nil),
    moves = own and { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } } or nil,
    experience = 8000,
  }
end

---@return table detached opening dynamic view with two live leads and two live foes
local function doubleOpeningView()
  return {
    round = 1,
    status = "running",
    own = {
      doubleRecord(1, 1, 11, true, "STARLY", "LEFTY", 8, 40, 40),
      doubleRecord(2, 2, 12, true, "SHINX", "RIGHTY", 9, 35, 38),
    },
    foes = {
      doubleRecord(3, 3, 13, false, "BIDOOF", "FOE-A", 4, 45, 45),
      doubleRecord(4, 4, 14, false, "PICHU", "FOE-B", 5, 30, 33),
    },
    participants = {},
    environment = {},
  }
end

---@param combatant integer native combatant identity under test driving
---@param position integer opaque runtime slot identity under test driving
---@param side integer
---@param hp integer
---@param maxHp integer
---@return table checkpoint fragment for one combatant
local function doubleCheckpoint(combatant, position, side, hp, maxHp)
  return {
    activation = combatant,
    controller = side == 1 and "player" or "wild",
    experience = 100,
    form = 0,
    hp = hp,
    maxHp = maxHp,
    participant = combatant,
    position = position,
    side = side,
    species = "BIDOOF",
  }
end

---@param id integer packet identity under test driving
---@param events table ordered sanitized events under test driving
---@param after table detached after view under test driving
---@return table delivery-shaped packet over the doubled opening
local function doublePacket(id, events, after)
  return {
    launchId = "timeline-double-probe",
    packetId = id,
    events = events,
    before = doubleOpeningView(),
    after = after,
    request = nil,
    result = nil,
  }
end

---@param kind string sanitized event kind under test driving
---@param payload table event addressing under test driving
---@param health table<integer, table> per-combatant slot and health facts under test driving
---@return table one sanitized event
local function doubleEvent(kind, payload, health)
  local combatants = {}
  local hp = {}
  for combatant, facts in pairs(health) do
    combatants[combatant] = doubleCheckpoint(combatant, facts.position, facts.side, facts.hp, facts.maxHp)
    hp[combatant] = facts.hp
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

-- Paired slots keep their native positions from reset through
-- reconciliation: every live slot stays addressable by its source
-- position and entry token, health-only updates never move a slot, and
-- benched reserves never surface.
function T.paired_slots_keep_native_positions_through_reset_and_reconcile()
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(doubleOpeningView())
  Assert.equal(#timeline:battlers(), 4, "both partners on both sides display")
  for _, slot in ipairs({ { 1, 1, 11 }, { 2, 2, 12 }, { 3, 3, 13 }, { 4, 4, 14 } }) do
    local entry = battler(timeline:battlers(), slot[1])
    Assert.equal(entry.position, slot[2], "combatant " .. slot[1] .. " keeps its native slot")
    Assert.equal(entry.activation, slot[3], "combatant " .. slot[1] .. " keeps its entry token")
    Assert.isTrue(entry.visible, "combatant " .. slot[1] .. " opens visible")
  end
  local selectors = {}
  for _, entry in ipairs(timeline:battlers()) do
    selectors[entry.portraitSelector] = true
  end
  local distinct = 0
  for _ in pairs(selectors) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, 4, "four distinct species own four distinct portraits")
  local wounded = doubleOpeningView()
  wounded.foes[2].hp = 17
  for _, group in ipairs({ wounded.own, wounded.foes }) do
    for _, record in ipairs(group) do
      timeline:reconcileBattler(record, true)
    end
  end
  local hurt = battler(timeline:battlers(), 4)
  Assert.equal(hurt.hp, 17, "the wounded foe reconciles its exact health")
  Assert.equal(hurt.position, 4, "a health update never moves the wounded slot")
  Assert.equal(hurt.activation, 14, "a health update never re-tokens the wounded slot")
  local partner = battler(timeline:battlers(), 3)
  Assert.equal(partner.hp, 45, "the partner foe keeps its health")
  Assert.equal(partner.position, 3, "the partner foe keeps its slot")
  local benched = doubleOpeningView()
  local reserve = doubleRecord(5, 3, 15, false, "BIDOOF", "BENCH", 4, 40, 40)
  reserve.active = false
  reserve.position = nil
  reserve.activation = nil
  benched.foes[#benched.foes + 1] = reserve
  local probe = BattleTimeline.new({ sound = function(_) end })
  probe:reset(benched)
  Assert.equal(#probe:battlers(), 4, "an inactive reserve never takes a display slot")
  for _, entry in ipairs(probe:battlers()) do
    Assert.isTrue(entry.combatant ~= 5, "the reserve identity never surfaces")
  end
end

-- A knockout with a queued replacement keeps every identity on its
-- native slot: only the struck record recoils, only it hides at its
-- faint cue, the partner never moves, and the reserve walks out at the
-- vacated slot with its own portrait while the retired record stays
-- hidden. Both foes share one species yet stay two combatants.
-- The send-out reveal covers the baked motion task and delays its cry:
-- the animation restarts at affine completion like PlayMonAnimAndCry,
-- the cry voices one species delay after that restart, and the reveal
-- spans the whole task instead of the poof alone. Scene Off keeps the
-- delayed cry but never restarts the picture task and spans the poof.
local function knockoutReserveSetup(battleScene, motionFacts, packetId)
  local sounds = sink()
  local timelineOpts = {
    sound = function(cue)
      sounds.sound(cue)
    end,
    -- The staged fade color stands in for the production ball inventory:
    -- without it every reveal degrades to the unfaded vanish.
    ballFadeColor = function(_)
      return 0
    end,
    motionFacts = motionFacts,
  }
  if battleScene == false then
    timelineOpts.battleScene = false
  end
  local timeline = BattleTimeline.new(timelineOpts)
  local opening = doubleOpeningView()
  opening.foeTrainers = { { classKey = "YOUNGSTER", name = "TRAINER" } }
  opening.foes[2] = doubleRecord(4, 4, 14, false, "BIDOOF", "FOE-B", 5, 30, 33)
  timeline:reset(opening)
  local after = doubleOpeningView()
  after.foeTrainers = { { classKey = "YOUNGSTER", name = "TRAINER" } }
  after.foes[1] = doubleRecord(3, 3, 13, false, "BIDOOF", "FOE-A", 4, 45, 45)
  after.foes[2] = doubleRecord(5, 4, 15, false, "PICHU", "FOE-C", 5, 33, 33)
  local health = {
    [1] = { position = 1, side = 1, hp = 40, maxHp = 40 },
    [2] = { position = 2, side = 1, hp = 35, maxHp = 38 },
    [3] = { position = 3, side = 2, hp = 45, maxHp = 45 },
    [4] = { position = 4, side = 2, hp = 0, maxHp = 33 },
    [5] = { position = 4, side = 2, hp = 33, maxHp = 33 },
  }
  local strike = doubleEvent("struck", { target = 4, damage = 30, hitIndex = 1 }, health)
  strike.actors = { { combatant = 1, activation = 11 } }
  strike.targets = { { combatant = 4, activation = 14 } }
  Assert.isTrue(
    timeline:present(doublePacket(packetId, {
      strike,
      doubleEvent("faint", { combatant = 4, activation = 14, position = 4 }, health),
      doubleEvent("switch", { from = 4, incoming = 5 }, health),
    }, after)),
    "the knockout packet is accepted"
  )
  return timeline, sounds
end

-- Drives one reserve send-out to rest, reporting its reveal start, its
-- animation restart, its delayed cry, and its observed reveal cue span.
local function drainReserveSendOut(timeline, sounds)
  local observed = { animated = false }
  for tick = 1, 3000 do
    advance(timeline, TICK)
    local shown = nil
    for _, entry in ipairs(timeline:battlers()) do
      if entry.combatant == 5 then
        shown = entry
      end
    end
    if shown ~= nil and observed.revealStart == nil then
      observed.revealStart = tick
    end
    if shown ~= nil and shown.pictureAnimSeq ~= nil then
      observed.animated = true
      if observed.animTick == nil then
        observed.animTick = tick
      end
    end
    if sounds.countCry("PICHU", true) == 1 and observed.cryTick == nil then
      observed.cryTick = tick
    end
    local active = timeline._active
    if type(active) == "table" and active.kind == "reveal" and active.combatant == 5 then
      if observed.first == nil then
        observed.first = tick
      end
      observed.last = tick
    end
    if timeline:settled() then
      observed.settledTick = tick
      break
    end
  end
  return observed
end

function T.send_out_reveal_covers_the_baked_motion_span_with_a_delayed_cry()
  local motionFacts = function(species, foe)
    if species == "PICHU" and foe then
      return { totalTicks = 40, cryDelay = 5 }
    end
    return nil
  end
  local core = BattleTimelineCore
  local affineCompletion = core.BALL_SCALE_TICKS + 1

  local timeline, sounds = knockoutReserveSetup(true, motionFacts, 1)
  local on = drainReserveSendOut(timeline, sounds)
  Assert.notNil(on.revealStart, "the reserve reveal starts")
  Assert.notNil(on.animTick, "the animation restarts on the reveal")
  Assert.notNil(on.cryTick, "the reserve cries")
  Assert.notNil(on.settledTick, "the switch drains fully")
  Assert.equal(
    on.animTick - on.revealStart,
    -- The presence observation trails the cue start by one tick while
    -- the restart fires at cue-relative affine completion, so the
    -- observed gap matches the ball scale span exactly.
    core.BALL_SCALE_TICKS,
    "the animation restarts at affine completion"
  )
  Assert.equal(on.cryTick - on.animTick, 5, "the cry voices one species delay after the restart")
  Assert.equal(sounds.countCry("PICHU", true), 1, "the delayed cry voices exactly once")
  -- The completing tick retires the cue before the post-tick
  -- observation, so the observed span runs one short of the duration.
  Assert.equal(
    on.last - on.first + 2,
    affineCompletion + 40,
    "the reveal covers the baked span instead of the poof alone"
  )

  local offTimeline, offSounds = knockoutReserveSetup(false, motionFacts, 2)
  local off = drainReserveSendOut(offTimeline, offSounds)
  Assert.notNil(off.revealStart, "the scene-off reveal starts")
  Assert.notNil(off.cryTick, "the reserve cries with the scene off")
  Assert.isFalse(off.animated, "scene off never restarts the picture task")
  Assert.equal(
    off.cryTick - off.revealStart,
    on.cryTick - on.revealStart,
    "the cry keeps its species delay with the scene off"
  )
  Assert.notNil(off.first, "the scene-off reveal runs")
  Assert.equal(
    off.last - off.first + 2,
    core.BALL_SCALE_TICKS + core.BALL_FADE_TICKS,
    "the reveal spans the poof alone with the scene off"
  )

  local bareTimeline, bareSounds = knockoutReserveSetup(true, nil, 3)
  local bare = drainReserveSendOut(bareTimeline, bareSounds)
  Assert.isTrue(
    (on.last - on.first) > (bare.last - bare.first),
    "staged motion stretches the reveal past the poof alone"
  )
end

function T.knockout_reveal_keeps_vacated_slot_and_leaves_partner_alone()
  local opening = doubleOpeningView()
  opening.foeTrainers = { { classKey = "YOUNGSTER", name = "TRAINER" } }
  opening.foes[2] = doubleRecord(4, 4, 14, false, "BIDOOF", "FOE-B", 5, 30, 33)
  local timeline = BattleTimeline.new({ sound = function(_) end })
  timeline:reset(opening)
  Assert.equal(battler(timeline:battlers(), 3).species, "BIDOOF", "the first foe opens with the shared species")
  Assert.equal(battler(timeline:battlers(), 4).species, "BIDOOF", "the second foe opens with the shared species")
  local after = doubleOpeningView()
  after.foeTrainers = { { classKey = "YOUNGSTER", name = "TRAINER" } }
  after.foes[1] = doubleRecord(3, 3, 13, false, "BIDOOF", "FOE-A", 4, 45, 45)
  after.foes[2] = doubleRecord(5, 4, 15, false, "PICHU", "FOE-C", 5, 33, 33)
  local health = {
    [1] = { position = 1, side = 1, hp = 40, maxHp = 40 },
    [2] = { position = 2, side = 1, hp = 35, maxHp = 38 },
    [3] = { position = 3, side = 2, hp = 45, maxHp = 45 },
    [4] = { position = 4, side = 2, hp = 0, maxHp = 33 },
    [5] = { position = 4, side = 2, hp = 33, maxHp = 33 },
  }
  local strike = doubleEvent("struck", { target = 4, damage = 30, hitIndex = 1 }, health)
  strike.actors = { { combatant = 1, activation = 11 } }
  strike.targets = { { combatant = 4, activation = 14 } }
  Assert.isTrue(
    timeline:present(doublePacket(1, {
      strike,
      doubleEvent("faint", { combatant = 4, activation = 14, position = 4 }, health),
      doubleEvent("switch", { from = 4, incoming = 5 }, health),
    }, after)),
    "the knockout packet is accepted"
  )
  local targetFlickered = false
  local partnerFlickered = false
  local faintAt = nil
  local revealedAt = nil
  local ticks = 0
  while not timeline:settled() and ticks < 3000 do
    advance(timeline, TICK)
    ticks = ticks + 1
    targetFlickered = targetFlickered or battler(timeline:battlers(), 4).visible == false
    partnerFlickered = partnerFlickered or battler(timeline:battlers(), 3).visible == false
    if battler(timeline:battlers(), 4).visible == false and faintAt == nil then
      faintAt = ticks
    end
    for _, entry in ipairs(timeline:battlers()) do
      if entry.combatant == 5 and entry.visible == true and revealedAt == nil then
        revealedAt = ticks
      end
    end
  end
  Assert.isTrue(targetFlickered, "the struck record flickers through its HP cue")
  Assert.isFalse(partnerFlickered, "the surviving partner never flickers")
  Assert.notNil(faintAt, "the faint cue hides its record")
  Assert.notNil(revealedAt, "the reveal cue walks the reserve out")
  Assert.isTrue(timeline:settled(), "every queued cue drains")
  local final = {}
  for _, entry in ipairs(timeline:battlers()) do
    Assert.isNil(final[entry.combatant], "no retired record draws twice")
    final[entry.combatant] = entry
  end
  Assert.isFalse(final[4].visible, "the retired record stays hidden")
  Assert.isTrue(final[5].visible, "the reserve ends visible")
  Assert.equal(final[5].position, 4, "the reserve takes the vacated native slot")
  Assert.equal(final[5].activation, 15, "the reserve carries its own entry token")
  Assert.equal(
    final[5].portraitSelector,
    MonCache.portraitSelector("PICHU", 0, "male", false),
    "the reserve draws its own portrait, never the retired one"
  )
  Assert.equal(final[3].hp, 45, "the surviving partner keeps its health")
  Assert.equal(final[3].position, 3, "the surviving partner keeps its slot")
  Assert.isTrue(final[3].visible, "the surviving partner stays visible")
  Assert.isTrue(revealedAt --[[@as integer]] >= faintAt --[[@as integer]], "the reveal never precedes the faint")
end

-- Shared source time reads the same on every host schedule: one accepted
-- source tick follows the HGSS cadence however the host slices its frames.
-- Narration pacing, waits, completion boundaries, drained sounds, and the
-- displayed transcript must agree in source ticks while host frame counts
-- are free to differ.
function T.shared_source_time_agrees_across_host_partitions()
  local text = "ABCDEFGHIJKLMNOPQRST"
  local function announced()
    local played = BattleTimeline.new({ sound = function(_) end })
    played:announce(text, false)
    return played
  end
  -- The middle text option has a four-update retail delay; two printer
  -- updates per source tick reveal at ticks 1, 3, 6, 8, 11, and so on.
  local paced = announced()
  for _ = 1, 5 do
    advance(paced, TICK)
  end
  Assert.equal(paced:message(), "AB", "five source ticks reveal two glyphs at the middle pace")
  -- A page with no script wait behind it carries no hold of its own:
  -- the middle pace reveals the twentieth glyph on tick 47 and the
  -- cue releases once printing ends instead of holding an invented beat.
  local bounded = announced()
  for _ = 1, 47 do
    advance(bounded, TICK)
  end
  Assert.isFalse(bounded:settled(), "the revealing page is still active after 47 source ticks")
  advance(bounded, TICK)
  Assert.isTrue(bounded:settled(), "the paced page settles on its 48th source tick")
  Assert.equal(bounded:message(), text, "the settled page shows its full wording")
  -- Partition equivalence over six accepted seconds: 30 Hz, 60 Hz,
  -- 144 Hz, and an irregular schedule with zero-step calls all land the
  -- same strike transcript.
  local function struckOver(schedule)
    local sounds = sink()
    local played = BattleTimeline.new({
      sound = function(name)
        sounds.sound(name)
      end,
    })
    played:reset(openingView())
    local after = openingView()
    after.foes[1].hp = 43
    played:present(
      packet(1, { event("struck", { target = 3, damage = 14, hitIndex = 1 }, { [1] = 52, [3] = 43 }) }, after)
    )
    for _, dt in ipairs(schedule) do
      advance(played, dt)
    end
    return played, sounds
  end
  local at30, at60, at144, irregular = {}, {}, {}, {}
  for _ = 1, 180 do
    at30[#at30 + 1] = 1 / 30
  end
  for _ = 1, 360 do
    at60[#at60 + 1] = 1 / 60
  end
  for _ = 1, 864 do
    at144[#at144 + 1] = 1 / 144
  end
  for _ = 1, 60 do
    irregular[#irregular + 1] = 0.05
    irregular[#irregular + 1] = 0
    irregular[#irregular + 1] = 0.03
    irregular[#irregular + 1] = 0.02
  end
  local first, firstSounds = struckOver(at30)
  local second, secondSounds = struckOver(at60)
  local third, thirdSounds = struckOver(at144)
  local fourth, fourthSounds = struckOver(irregular)
  for index, other in ipairs({ second, third, fourth }) do
    Assert.isTrue(other:settled(), "partition " .. tostring(index) .. " settles the strike")
    Assert.equal(other:message(), first:message(), "partition " .. tostring(index) .. " reveals the same text")
    Assert.equal(
      battler(other:battlers(), 3).hp,
      battler(first:battlers(), 3).hp,
      "partition " .. tostring(index) .. " lands the same checkpoint"
    )
  end
  Assert.isTrue(first:settled(), "the strike settles")
  Assert.equal(battler(first:battlers(), 3).hp, 43, "the strike checkpoint lands")
  Assert.deepEqual(secondSounds.played, firstSounds.played, "60 Hz drains the same sounds")
  Assert.deepEqual(thirdSounds.played, firstSounds.played, "144 Hz drains the same sounds")
  Assert.deepEqual(fourthSounds.played, firstSounds.played, "irregular frames drain the same sounds")
  -- The opening cry drains exactly once on every schedule as well.
  local function openedOver(schedule)
    local sounds = sink()
    local played = BattleTimeline.new({
      sound = function(name)
        sounds.sound(name)
      end,
    })
    played:intro(openingView(), true)
    -- The lead cries after its send-out line, past the six-second slice.
    for _ = 1, 3 do
      for _, dt in ipairs(schedule) do
        advance(played, dt)
      end
    end
    return played, sounds
  end
  local _, cry30 = openedOver(at30)
  local _, cry60 = openedOver(at60)
  local _, cryIrregular = openedOver(irregular)
  Assert.equal(cry30.countCry("EEVEE", false), 1, "the opening cries its lead once")
  Assert.deepEqual(cry60.played, cry30.played, "60 Hz keeps the same audio ticks")
  Assert.deepEqual(cryIrregular.played, cry30.played, "irregular frames keep the same audio ticks")
end

function T.text_speed_reveals_the_source_counter_cadence_at_each_option()
  local expectedAtFiveTicks = {
    slow = "AB",
    mid = "AB",
    fast = "ABCDE",
    fastest = "ABCDEFGHIJ",
  }
  for speed, expected in pairs(expectedAtFiveTicks) do
    local timeline = BattleTimeline.new({ sound = function(_) end, textSpeed = speed })
    timeline:announce("ABCDEFGHIJKLMN", false)
    for _ = 1, 5 do
      advance(timeline, TICK)
    end
    Assert.equal(timeline:message(), expected, speed .. " matches the twice-per-source-tick printer counter")
  end
end

-- Source waits and zero-duration cues terminate on native control flow:
-- a pure wait lasts exactly its ticks with no extra host-frame delay and
-- no infinite loop, and a cue held on a missing image consumes no source
-- time until its image arrives.
function T.waits_terminate_on_their_own_ticks_without_holding_time()
  local function fled()
    local played = BattleTimeline.new({ sound = function(_) end })
    played:reset(openingView())
    played:present(packet(1, { event("flee", { escaped = true }, { [1] = 52, [3] = 57 }) }, openingView()))
    return played
  end
  local bounded = fled()
  advance(bounded, TICK)
  Assert.isTrue(bounded:settled(), "successful escape has no invented wait before the terminal line")
  local immediate = fled()
  advance(immediate, 6 * TICK)
  Assert.isTrue(immediate:settled(), "a large frame drains the zero-duration escape effect")
  local long = fled()
  advance(long, 3600)
  Assert.isTrue(long:settled(), "a huge frame still terminates instead of looping")
  -- A strike held on its missing portrait freezes: many updates, even
  -- large ones, change neither the revealed text nor the displayed
  -- health, and releasing the image resumes to the exact checkpoint.
  local sounds = sink()
  local held = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
  })
  held:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 43
  held:present(packet(1, { event("struck", { target = 3, damage = 14, hitIndex = 1 }, { [1] = 52, [3] = 43 }) }, after))
  local foeKey = "mon:" .. MonCache.portraitSelector("EEVEE", 0, "male", false)
  local ready = { [foeKey] = false }
  local function available(key)
    return ready[key] ~= false
  end
  for _ = 1, 60 do
    held:update(TICK, available)
  end
  held:update(5, available)
  local frozenText = held:message()
  local frozenHp = battler(held:battlers(), 3).hp
  for _ = 1, 20 do
    held:update(TICK, available)
  end
  Assert.equal(held:message(), frozenText, "waiting changes readiness, never the revealed text")
  Assert.equal(battler(held:battlers(), 3).hp, frozenHp, "waiting consumes no health ticks")
  Assert.equal(frozenHp, 57, "the held checkpoint never leaks early")
  Assert.isFalse(held:settled(), "the held cue reports unready instead of skipping")
  ready[foeKey] = true
  local remaining = 0
  while not held:settled() and remaining < 2000 do
    held:update(TICK, available)
    remaining = remaining + 1
  end
  Assert.isTrue(held:settled(), "releasing the image resumes to completion")
  Assert.equal(battler(held:battlers(), 3).hp, 43, "the exact checkpoint applies after release")
end

-- The source menu reveal advances on accepted battle time. Read its
-- visible window boundary through the screen's real draw/input boundary,
-- and make host partitioning irrelevant to both the frame trace and the
-- input gate.
function T.native_menu_reveal_frames_and_input_gate_follow_source_ticks()
  local BattleScreenState = require("game.hgss.tests.support.BattleScreenFixture")
  local Model = require("game.hgss.src.battle.BattlePresentationModel")
  local FakeGraphics = require("tests.support.FakeGraphics")
  local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")

  local expectedEdges = { 184, 174, 164, 154, 145 }
  local expectedOutsideWidths = { 0, 63, 127, 191, 254 }
  -- Task_BattleMenuSlideIn rides the BG planes on the task xSet
  -- ((25500 - x) / 100: 510, 446, 382, 318, 0), not on the W0 window
  -- edge (battle_input.c VBlankTask_BattleMenuSlideIn).
  local expectedScroll = { 510, 446, 382, 318, 0 }
  local function run(partition, doublePartner)
    local measurement = {
      width = 256,
      height = 384,
      topology = ScreenTopology.dualDisplay(
        { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
        { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" },
        "battle-menu-slide:dual"
      ),
      pixelRatio = 1,
      signature = "battle-menu-slide:dual",
    }
    local text = { draws = {} }
    function text.measure(content)
      return { width = 8 * #tostring(content), height = 16 }
    end
    function text.drawText(content, x, y)
      text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y }
    end
    local windows = { calls = {} }
    function windows.drawWindow(box, frameKey, background)
      windows.calls[#windows.calls + 1] = { box = box, frame = frameKey, background = background }
    end
    local audio = { plays = {} }
    function audio.play(name)
      audio.plays[#audio.plays + 1] = name
      return true
    end
    local assets = { images = {}, released = {} }
    function assets.prepare(_)
      return true
    end
    function assets.drawable(key)
      if assets.images[key] == nil then
        assets.images[key] = {
          handle = key,
          width = 1648,
          height = 80,
          getWidth = function(self)
            return self.width
          end,
          getHeight = function(self)
            return self.height
          end,
          getDimensions = function(self)
            return self.width, self.height
          end,
          setFilter = function() end,
        }
      end
      return assets.images[key]
    end
    function assets.release(key)
      assets.released[key] = (assets.released[key] or 0) + 1
    end

    local graphicsBase = FakeGraphics.new({})
    local graphics = setmetatable({}, { __index = graphicsBase })
    local draws = {}
    local currentScissor = nil
    local scissorStack = {}
    function graphics.push(...)
      scissorStack[#scissorStack + 1] = currentScissor ~= nil
          and {
            currentScissor[1],
            currentScissor[2],
            currentScissor[3],
            currentScissor[4],
          }
        or nil
      graphicsBase.push(...)
    end
    function graphics.pop(...)
      graphicsBase.pop(...)
      currentScissor = table.remove(scissorStack)
    end
    function graphics.getScissor()
      if currentScissor == nil then
        return nil
      end
      return currentScissor[1], currentScissor[2], currentScissor[3], currentScissor[4]
    end
    function graphics.setScissor(x, y, width, height)
      if x == nil then
        currentScissor = nil
      else
        currentScissor = { x, y, width, height }
      end
      graphicsBase.setScissor(x, y, width, height)
    end
    function graphics.intersectScissor(x, y, width, height)
      if currentScissor == nil then
        currentScissor = { x, y, width, height }
      else
        local old = currentScissor
        local right = math.min(old[1] + old[3], x + width)
        local bottom = math.min(old[2] + old[4], y + height)
        currentScissor = {
          math.max(old[1], x),
          math.max(old[2], y),
          math.max(0, right - math.max(old[1], x)),
          math.max(0, bottom - math.max(old[2], y)),
        }
      end
      graphicsBase.intersectScissor(x, y, width, height)
    end
    function graphics.draw(image, quad, x, y, rotation, scaleX, scaleY)
      local handle = type(image) == "table" and image.handle or nil
      draws[#draws + 1] = {
        handle = handle,
        x = type(quad) == "number" and quad or x,
        y = type(quad) == "number" and x or y,
        scissor = currentScissor,
      }
      graphicsBase.draw(image, quad, x, y, rotation, scaleX, scaleY)
    end

    local submits = {}
    local launchId = "battle-menu-slide-" .. partition
    local screen = BattleScreenState.new({
      splRandomState = { state = 0 },
      launchId = launchId,
      manifest = ManifestFixture.launchView({ "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" }, { "ball:POKE_BALL" }),
      model = Model,
      submit = function(reply)
        submits[#submits + 1] = reply
        return true
      end,
      measureDisplay = function()
        return measurement
      end,
      assets = assets,
      text = text,
      windows = windows,
      audio = audio,
    })
    local opening = openingView()
    local actorCombatant = doublePartner and 2 or 1
    if doublePartner then
      opening.own[1].position = 0
      opening.own[2] = {
        combatant = 2,
        participant = 2,
        side = 1,
        controller = "player",
        active = true,
        position = 1,
        hp = 48,
        maxHp = 48,
        species = "EEVEE",
        form = 0,
        name = "PARTNER",
        level = 20,
        selector = "back",
        portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false, "back"),
        moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
        experience = 8000,
      }
    end
    local actor = {
      combatant = actorCombatant,
      activation = 1,
      kind = "action",
      choices = {
        {
          id = "move:0",
          role = "move",
          display = { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 },
          enabled = true,
          choice = {
            actor = { combatant = actorCombatant, activation = 1 },
            kind = "attack",
            payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
          },
        },
      },
    }
    local request = {
      requestId = 93001,
      epoch = 1,
      controller = "player",
      kind = "action",
      actors = { actor },
    }
    request.options = {
      requestId = request.requestId,
      epoch = request.epoch,
      controller = request.controller,
      kind = request.kind,
      actors = { actor },
    }
    screen:presentationPort().present({
      launchId = launchId,
      packetId = 1,
      events = {},
      before = opening,
      after = opening,
      request = request,
    })

    local function advanceHost(dt)
      screen:updateFixed(dt)
    end
    local hostStep = 1 / 30
    local hostIndex = 1
    local irregular = { 1 / 120, 3 / 120, 0.05, 0.02, 0.03 }
    for _ = 1, 3000 do
      if partition == "60" then
        hostStep = 1 / 60
      elseif partition == "144" then
        hostStep = 1 / 144
      elseif partition == "irregular" then
        hostStep = irregular[hostIndex]
        hostIndex = hostIndex % #irregular + 1
      end
      advanceHost(hostStep)
      if screen:status().mode == "command" then
        break
      end
    end
    local openingStatus = screen:status()
    Assert.equal(
      openingStatus.mode,
      "command",
      "the opening reaches the first command prompt: " .. tostring(openingStatus.error)
    )

    local trace = {}
    local function drawMenuFrame()
      draws = {}
      local viewEdge = screen:view().menuRevealEdge
      Assert.equal(viewEdge, expectedEdges[#trace + 1], "the detached view publishes each native reveal edge")
      local menuWindows = assert(screen:view().menuWindows, "menu slide publishes immutable native window geometry")
      Assert.equal(
        menuWindows.edge,
        expectedEdges[#trace + 1],
        "W1 follows the source vertical boundary at step " .. tostring(#trace) .. ": " .. tostring(menuWindows.edge)
      )
      local index = #trace + 1
      Assert.equal(
        menuWindows.outsideTop.x,
        doublePartner and ({ 256, 192, 128, 64, 1 })[index] or 1,
        "W0 outside region follows the source battler side"
      )
      Assert.equal(
        menuWindows.outsideTop.width,
        doublePartner and ({ 0, 64, 128, 192, 255 })[index] or expectedOutsideWidths[index]
      )
      Assert.equal(
        menuWindows.scroll[0].x,
        doublePartner and ({ -255, -191, -127, -63, 255 })[index] or expectedScroll[index]
      )
      Assert.equal(menuWindows.scroll[1].x, menuWindows.scroll[0].x)
      if index == 1 then
        Assert.deepEqual(
          menuWindows.outsideBottom,
          { x = 0, y = 184, width = 256, height = 8 },
          "only the bottom strip shows at frame zero"
        )
        Assert.equal(menuWindows.scroll[0].bottomY, -40, "the lower BG starts one slide unit up")
        Assert.equal(menuWindows.scroll[1].bottomY, -40, "both menu planes share the lower scroll")
      end
      screen:draw({ graphics = graphics })
      trace[#trace + 1] = viewEdge
    end
    drawMenuFrame()
    local gateChecks = 0
    local gateIntact = true
    for frame = 1, 4 do
      screen:input({ { type = "pointer_down", pointerId = "slide-bag", x = 40, y = 360 } })
      screen:input({ { type = "pointer_up", pointerId = "slide-bag", x = 40, y = 360 } })
      screen:input({ { type = "confirm" } })
      local status = screen:status()
      gateIntact = gateIntact and status.mode == "command" and status.request ~= nil and #submits == 0
      gateChecks = gateChecks + 1

      local left = TICK
      while left > 1e-12 do
        local dt = partition == "60" and math.min(left, 1 / 60)
          or partition == "144" and math.min(left, 1 / 144)
          or partition == "irregular" and math.min(left, irregular[hostIndex])
          or left
        if partition == "irregular" then
          hostIndex = hostIndex % #irregular + 1
        end
        screen:updateFixed(dt)
        left = left - dt
      end
      drawMenuFrame()
    end
    screen:input({ { type = "confirm" } })
    screen:updateFixed(TICK)
    screen:input({ { type = "confirm" } })
    local openedAfterGate = screen:status().mode == "moves" and #submits == 0
    local windowsClosedAfterEntry = screen:view().menuWindows == nil and screen:view().menuRevealEdge == nil
    screen:dispose()
    return trace, gateChecks, gateIntact, openedAfterGate, windowsClosedAfterEntry
  end

  local reference, checks, gateIntact, openedAfterGate, windowsClosedAfterEntry = run("30")
  local partitionTraces = {}
  local partitionGates = {}
  local partitionOpens = {}
  partitionTraces[1] = reference
  partitionGates[1] = gateIntact
  partitionOpens[1] = openedAfterGate
  for index, partition in ipairs({ "60", "144", "irregular" }) do
    local trace, partitionChecks, gate, opened, windowsClosed = run(partition)
    Assert.equal(partitionChecks, checks, partition .. " Hz keeps the same number of gated frames")
    partitionTraces[index + 1] = trace
    partitionGates[index + 1] = gate
    partitionOpens[index + 1] = opened
    Assert.isTrue(windowsClosed, partition .. " Hz closes source windows after entry")
  end
  local partnerTrace = run("30", true)
  Assert.deepEqual(partnerTrace, expectedEdges, "the second player-side slot uses the opposite source W0/scroll edge")
  local failures = {}
  local function expect(condition, message)
    if not condition then
      failures[#failures + 1] = message
    end
  end
  local function describe(entries)
    local fields = {}
    for _, edge in ipairs(entries) do
      fields[#fields + 1] = tostring(edge)
    end
    return table.concat(fields, ",")
  end
  expect(
    describe(reference) == describe(expectedEdges),
    "drawn reveal edges should be " .. describe(expectedEdges) .. " but were " .. describe(reference)
  )
  expect(checks == 4, "all four intermediate reveal frames should suppress input")
  expect(gateIntact, "touch and confirm should stay suppressed through all slide frames")
  expect(openedAfterGate, "the next confirmation should work after the native gate opens")
  expect(windowsClosedAfterEntry, "native entry windows clear when the command switches to its child menu")
  for index, partition in ipairs({ "60", "144", "irregular" }) do
    expect(
      describe(partitionTraces[index + 1]) == describe(reference),
      partition .. " Hz should match the shared source slide trace"
    )
    expect(partitionGates[index + 1] == gateIntact, partition .. " Hz should keep the same input gate boundaries")
    expect(partitionOpens[index + 1] == openedAfterGate, partition .. " Hz should open at the same source boundary")
  end
  Assert.isTrue(#failures == 0, table.concat(failures, "; "))
end

-- The source-selected bank entry enters the same paced timeline as other
-- narration, while the detached C04 event remains unchanged.
function T.source_capture_text_uses_the_battle_printer_timeline()
  local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")
  local packet = {
    launchId = "capture-message-source",
    packetId = 1,
    before = {},
    after = {},
    events = {
      {
        sequence = 4,
        kind = "broke_free",
        payload = { shakes = 2 },
      },
    },
  }
  local timeline = BattleTimeline.new({ textSpeed = "mid" })
  local malformedAccepted = pcall(function()
    timeline:present(packet)
  end)
  Assert.isFalse(malformedAccepted, "a capture outcome without selected source text is rejected")
  local sourceMessages = { [4] = "Aargh!\nAlmost had it!" }
  Assert.isTrue(timeline:present(packet, sourceMessages), "the valid retry of the same packet is accepted")
  sourceMessages[4] = "Changed after delivery"
  Assert.isNil(packet.events[1].sourceText, "source selection never mutates the delivery packet")
  local nextPacket = {
    launchId = "capture-message-next-launch",
    packetId = 2,
    before = {},
    after = {},
    events = { { sequence = 4, kind = "broke_free", payload = { shakes = 1 } } },
  }
  local reusedSource = pcall(function()
    timeline:present(nextPacket)
  end)
  Assert.isFalse(reusedSource, "a prior packet's source map does not apply to a later launch")
  Assert.isTrue(
    timeline:present(nextPacket, { [4] = "One shake" }),
    "a later packet uses only its own selected source text"
  )
  for _ = 1, 120 do
    timeline:update(TICK, function()
      return true
    end)
    if timeline:message() ~= "" then
      break
    end
  end
  Assert.isTrue(timeline:message():sub(1, 1) == "A", "the source template feeds the paced battle printer")
end

-- Live native-effect cue coverage: the cue player routes an effect-keyed
-- source event through a task-aware recording collaborator backed by the
-- real player/factory/scene path, never a synthesized completion. The
-- selected program starts before its health checkpoint with no duplicate
-- generic voices, progresses identically under every host partition, starts
-- once per action across hits/spread/redelivery, and never settles silently
-- without its collaborator.
-- Native mechanism: the single HGSS source tick drives cue admission, the
-- player occurrence, and the scene exactly once; narration, hit, and HP
-- cues wait behind native completion.
-- Headless: hand-built struck events carrying the accepted semantic effect
-- key, action, and hit identity drive the real cue player; the recording
-- collaborator runs the exact program through the real factory.

---@return table<string, unknown> resourceless native program completing in a few source ticks
local function nativeProbeProgram()
  return {
    entry = "main",
    instructions = {
      { op = "play-sound", sound = "SEQ_SE_DP_W020" },
      { op = "wait-for-sound", values = { 90 }, cursorRule = "advance-when-sound-finishes" },
      { op = "wait-for-battler-effects", cursorRule = "advance-when-effects-finish" },
      { op = "reset-battle-presentation" },
    },
    subprograms = {},
    taskKinds = {},
  }
end

---@param program table<string, unknown> exact program the collaborator admits
---@return table task-aware recording native-effect collaborator over the real player path
local function taskAwareEffects(program)
  local Player = require("libs.hgss.src.presentation.BattleAnimationPlayer")
  local Factory = require("libs.hgss.src.presentation.BattleEffectTasks")
  local BattleScene = require("libs.hgss.src.presentation.BattleScene")
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  local audio = { played = {} }
  function audio.play(name)
    audio.played[#audio.played + 1] = name
  end
  function audio.stop(_name)
    return true
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return true
  end
  local resources = { acquired = {}, released = {} }
  function resources.resolve(key)
    resources.acquired[#resources.acquired + 1] = key
    return { key = key, lease = key }
  end
  function resources.release(lease)
    resources.released[#resources.released + 1] = lease
    return true
  end
  local player = assert(Player.new({
    scene = scene,
    audio = audio,
    resources = resources,
    tasks = Factory,
    services = { onNativeFrame = function() end },
  }))
  local rec = { starts = {}, player = player, audio = audio, resources = resources, scene = scene }
  function rec.start(cue)
    Assert.isTrue(type(cue) == "table", "native cues carry their cue record with launch and effect identity")
    rec.starts[#rec.starts + 1] = cue
    local occurrence = { sequence = cue.eventSequence, effectKey = cue.effectKey }
    if type(cue.event) == "table" then
      for field, value in
        pairs(cue.event --[[@as table<string, unknown>]])
      do
        if occurrence[field] == nil then
          occurrence[field] = value
        end
      end
    end
    if occurrence.actionId == nil then
      occurrence.actionId = cue.actionId
    end
    if occurrence.hitOrdinal == nil and cue.hitOrdinal ~= nil then
      occurrence.hitOrdinal = cue.hitOrdinal
    end
    return player:start({
      launchId = cue.launchId or "timeline-probe",
      packetId = cue.packetId or 1,
      event = occurrence,
      visualSeed = cue.visualSeed or 1,
      topology = {
        attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
        targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
      },
    }, program)
  end
  function rec.status(handle)
    -- The double models the locked one-tick-advances-all contract:
    -- every status poll advances the wrapped occurrence exactly once,
    -- mirroring the screen's single-tick loop (cue, player, scene).
    -- No catch-up loops: one poll steps one quantum.
    player:stepSourceTick({ tick = 1 })
    return player:status(handle)
  end
  function rec.cancel(handle, reason)
    return player:cancel(handle, reason)
  end
  return rec
end

---@param sequence integer event sequence under test driving
---@param actionId integer native action identity under test driving
---@param hitIndex integer hit ordinal under test driving
---@param effectKey string accepted semantic effect key under test driving
---@param foeHp integer foe health after the checkpoint under test driving
---@return table one struck event carrying its accepted native playback identity
local function effectStrike(sequence, actionId, hitIndex, effectKey, foeHp)
  local combatants = {
    [1] = checkpoint(1, 52, 52),
    [3] = checkpoint(3, foeHp, 57),
  }
  -- Reached strikes carry their producer execution moment with
  -- their source-call hit ordinal; the selector reads the moment,
  -- never the legacy move fields.
  return {
    sequence = sequence,
    kind = "struck",
    cause = { key = "TACKLE" },
    audience = "public",
    actors = { { combatant = 1, activation = 1 } },
    targets = { { combatant = 3, activation = 3 } },
    move = { executed = "TACKLE", hitOrdinal = hitIndex },
    actionId = actionId,
    hitIndex = hitIndex,
    effectKey = effectKey,
    payload = { target = 3, damage = 57 - foeHp, hitIndex = hitIndex },
    after = { hp = { [1] = 52, [3] = foeHp }, combatants = combatants },
    presentation = {
      context = {},
      execution = {
        selectedMove = "TACKLE",
        executedMove = "TACKLE",
        moment = "use",
        branch = "default",
        attacker = { combatant = 1, activation = 1 },
        defender = { combatant = 3, activation = 3 },
        targets = { { combatant = 3, activation = 3 } },
        damage = foeHp - 57,
        power = 35,
        friendship = 70,
        hitOrdinal = hitIndex,
        hitCount = hitIndex,
        hitCycle = hitIndex,
      },
    },
  }
end

-- The selected native program starts through the real player before its
-- health checkpoint: the start carries the accepted semantic key, the
-- checkpoint waits for real completion, the running program owns a visible
-- scene change, and the generic impact/effectiveness voices stay silent
-- while the native program owns audio timing.
function T.native_effect_starts_its_selected_program_before_health_without_duplicate_voices()
  local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
  local sounds = sink()
  local fx = taskAwareEffects(nativeProbeProgram())
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = fx,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 43
  Assert.isTrue(
    timeline:present(packet(1, { effectStrike(11, 21, 1, "TACKLE", 43) }, after)),
    "the effect-keyed strike is accepted"
  )
  Assert.isFalse(timeline:settled(), "the native cue leaves work pending")
  local announced = false
  for _ = 1, 600 do
    if #fx.starts > 0 then
      break
    end
    advance(timeline, TICK)
    if timeline:message():find("used Tackle", 1, true) ~= nil then
      announced = true
    end
  end
  Assert.isTrue(announced, "the attack announcement reads before the visual starts")
  Assert.equal(#fx.starts, 1, "the selected native program starts through the real player")
  Assert.equal(fx.starts[1].effectKey, "TACKLE", "the start carries the accepted semantic effect key")
  Assert.equal(fx.starts[1].actionId, 21, "the start carries the accepted action identity")
  Assert.equal(battler(timeline:battlers(), 3).hp, 57, "health waits for native completion instead of leaking early")
  Assert.isFalse(timeline:settled(), "the running program holds the cue open")
  Assert.equal(#fx.scene:effectViews(), 0, "state-only visual work publishes no drawable picture while running")
  Assert.equal(sounds.countEffect(BattleAudio.SINK_SOUNDS.impact), 0, "the impact voice waits for the running program")
  for _ = 1, 600 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the native cue settles after real completion")
  Assert.equal(battler(timeline:battlers(), 3).hp, 43, "the exact checkpoint applies after native completion")
  Assert.isTrue(#fx.audio.played > 0, "the completed program played its source-timed voice instead of staying silent")
  Assert.equal(
    sounds.countEffect(BattleAudio.SINK_SOUNDS.impact),
    1,
    "the hit voices its impact after the program, as subscript_0002_UpdateHp does"
  )
end

-- One accepted source tick reads the same on every host schedule while a
-- native program runs: 30 Hz and 60 Hz host slicing start the program once
-- each, land the same checkpoint, drain the same voices, and expose the
-- same per-tick scene frames.
function T.native_effect_progress_agrees_across_host_partitions()
  ---@param schedule number[] host frame durations under test driving
  ---@return table played cue player behind the schedule
  ---@return table drained voices behind the schedule
  ---@return table recording collaborator behind the schedule
  ---@return integer[] scene frame counts at each host step
  local function runOver(schedule)
    local sounds = sink()
    local fx = taskAwareEffects(nativeProbeProgram())
    local played = BattleTimeline.new({
      sound = function(cue)
        sounds.sound(cue)
      end,
      effects = fx,
    })
    played:reset(openingView())
    local after = openingView()
    after.foes[1].hp = 43
    played:present(packet(1, { effectStrike(11, 21, 1, "TACKLE", 43) }, after))
    local views = {}
    for _, dt in ipairs(schedule) do
      played:update(dt, function(_)
        return true
      end)
      views[#views + 1] = #fx.scene:effectViews()
    end
    return played, sounds, fx, views
  end
  -- Four accepted seconds per schedule: the strike cue chain alone
  -- needs 94 source ticks (paced narration, hit recoil, health
  -- interpolation), so 90 ticks can never settle with or without a
  -- native program. The budgets below cover the full chain with
  -- margin while keeping the 30 Hz to 60 Hz two-to-one ratio.
  local at30, at60 = {}, {}
  for _ = 1, 120 do
    at30[#at30 + 1] = 1 / 30
  end
  for _ = 1, 240 do
    at60[#at60 + 1] = 1 / 60
  end
  local first, firstSounds, firstFx, firstViews = runOver(at30)
  local second, secondSounds, secondFx, secondViews = runOver(at60)
  Assert.equal(#firstFx.starts, 1, "the 30 Hz schedule starts the native program once")
  Assert.equal(#secondFx.starts, 1, "the 60 Hz schedule starts the native program once")
  Assert.isTrue(first:settled(), "the 30 Hz schedule settles the native cue")
  Assert.isTrue(second:settled(), "the 60 Hz schedule settles the native cue")
  Assert.equal(battler(second:battlers(), 3).hp, battler(first:battlers(), 3).hp, "partitions land the same checkpoint")
  Assert.deepEqual(secondSounds.played, firstSounds.played, "partitions drain the same voices")
  local firstBoundaries, secondBoundaries = {}, {}
  for _, count in ipairs(firstViews) do
    firstBoundaries[#firstBoundaries + 1] = count
  end
  for index = 2, #secondViews, 2 do
    secondBoundaries[#secondBoundaries + 1] = secondViews[index]
  end
  Assert.deepEqual(secondBoundaries, firstBoundaries, "partitions expose the same scene frame per source tick")
end

-- One action plays its full move animation once: a two-hit turn with one
-- action identity starts a single occurrence, redelivery starts nothing
-- new, and only a distinct action identity starts its own occurrence.
function T.native_effect_starts_once_per_hit_and_never_on_redelivery()
  local sounds = sink()
  local fx = taskAwareEffects(nativeProbeProgram())
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = fx,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 30
  local first = packet(1, {
    effectStrike(11, 21, 1, "TACKLE", 43),
    effectStrike(12, 21, 2, "TACKLE", 30),
  }, after)
  Assert.isTrue(timeline:present(first), "the two-hit turn is accepted")
  for _ = 1, 900 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the two-hit turn drains")
  Assert.equal(#fx.starts, 2, "each connected hit starts its own ledgered occurrence")
  Assert.isFalse(timeline:present(first), "redelivery of the same packet queues nothing new")
  Assert.equal(#fx.starts, 2, "redelivery starts nothing new")
  local later = openingView()
  later.foes[1].hp = 10
  Assert.isTrue(
    timeline:present(packet(2, { effectStrike(13, 22, 1, "TACKLE", 10) }, later)),
    "the next action is accepted"
  )
  for _ = 1, 900 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the next action drains")
  Assert.equal(#fx.starts, 3, "a distinct action identity starts its own occurrence")
end

-- A real source cue with no animation collaborator fails loudly on its
-- first tick: without its player the cue must crash with provenance, never
-- hold forever or settle as a silent generic success.
function T.effect_keyed_source_cue_without_a_collaborator_fails_loudly()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = false,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 43
  timeline:present(packet(1, { effectStrike(11, 21, 1, "TACKLE", 43) }, after))
  Assert.throws(function()
    for _ = 1, 600 do
      advance(timeline, TICK)
      -- Narration acks so the admitted cue reaches its collaborator
      -- check: the failure belongs to the missing player, never to
      -- a held announcement.
      if timeline:messageId() ~= 0 then
        timeline:ack()
      end
    end
  end, "a real source cue with no animation collaborator fails instead of holding silently")
end

---@param sequence integer event sequence under test driving
---@param kind string kernel event kind under test driving
---@param phase string occurrence move phase under test driving
---@param foeHp integer foe health after the checkpoint under test driving
---@return table one effect-keyed two-turn event carrying its native phase identity
local function phaseEvent(sequence, kind, phase, foeHp)
  local combatants = {
    [1] = checkpoint(1, 52, 52),
    [3] = checkpoint(3, foeHp, 57),
  }
  -- Charge phases arrive as producer execution moments: the start
  -- uses the charging turn's call, the release the striking turn's
  -- native defender, and the source variant follows the moment.
  local moment = phase == "charge" and "charge-start" or "charge-release"
  return {
    sequence = sequence,
    kind = kind,
    cause = { key = "FLY" },
    audience = "public",
    actors = { { combatant = 1, activation = 1 } },
    targets = { { combatant = 3, activation = 3 } },
    move = { selected = "FLY", executed = "FLY", phase = phase },
    actionId = 77,
    effectKey = "FLY",
    payload = { target = 3 },
    after = { hp = { [1] = 52, [3] = foeHp }, combatants = combatants },
    presentation = {
      context = {},
      execution = {
        selectedMove = "FLY",
        executedMove = "FLY",
        moment = moment,
        branch = "default",
        attacker = { combatant = 1, activation = 1 },
        defender = { combatant = 3, activation = 3 },
        targets = { { combatant = 3, activation = 3 } },
        damage = 0,
        power = 90,
        friendship = 70,
      },
    },
  }
end

-- A two-turn action admits one native-effect cue per phase occurrence:
-- the charged (charge) and struck (strike) halves of the same action are
-- distinct occurrences, so each executes exactly once through the real
-- player instead of the strike half collapsing onto the charge cue.
function T.two_turn_phases_of_one_action_each_execute_their_own_cue()
  local sounds = sink()
  local fx = taskAwareEffects(nativeProbeProgram())
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = fx,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 50
  local first = packet(1, {
    phaseEvent(11, "charged", "charge", 57),
    phaseEvent(12, "struck", "direct", 50),
  }, after)
  Assert.isTrue(timeline:present(first), "the two-phase action is accepted")
  for _ = 1, 900 do
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "both phase halves drain")
  Assert.equal(#fx.starts, 2, "the charged and struck halves each start their own occurrence")
  Assert.equal(fx.starts[1].event.kind, "charged", "the charge half leads")
  Assert.equal(fx.starts[2].event.kind, "struck", "the strike half follows")
  Assert.isFalse(timeline:present(first), "redelivery of the same packet queues nothing new")
  Assert.equal(#fx.starts, 2, "redelivery starts no further occurrence")
end

---@param sequence integer event sequence under test driving
---@param kind string kernel event kind under test driving
---@param payload table producer payload under test driving
---@param execution table producer execution moment under test driving
---@return table one preparation or interception event carrying its native moment identity
local function momentEvent(sequence, kind, payload, execution)
  local combatant = payload.combatant or payload.user
  return {
    sequence = sequence,
    kind = kind,
    cause = { kind = "move", key = payload.key or (kind == "focus-preparation" and "FOCUS_PUNCH" or "SNATCH"), combatant = combatant },
    audience = "public",
    actors = { { combatant = combatant, activation = combatant } },
    targets = { { combatant = combatant, activation = combatant } },
    payload = payload,
    after = {
      hp = { [1] = 52, [3] = 57 },
      combatants = { [1] = checkpoint(1, 52, 52), [3] = checkpoint(3, 57, 57) },
    },
    presentation = { context = {}, execution = execution },
  }
end

-- The Focus Punch preparation plays its animation before printing
-- its line (subscript 0232). The Snatch interception first announces
-- the original attacker and move, then plays its animation and line
-- (subscript 0146), and the snatched move's own used announcement
-- follows the interception line.
function T.focus_preparation_and_snatch_interception_narrate_behind_their_roots()
  local focusRole = { combatant = 1, activation = 1 }
  local focusTimeline = BattleTimeline.new({ textSpeed = "fastest" })
  local focus = momentEvent(11, "focus-preparation", { user = 1, target = 1 }, {
    selectedMove = "FOCUS_PUNCH",
    executedMove = "FOCUS_PUNCH",
    moment = "focus-preparation",
    branch = "default",
    attacker = focusRole,
    defender = focusRole,
    targets = { focusRole },
  })
  Assert.isTrue(
    focusTimeline:present(packet(1, { focus }, openingView())),
    "the focus preparation is accepted"
  )
  local focusRoot, focusMessage = nil, nil
  for index, cue in ipairs(focusTimeline._queue) do
    if cue.kind == "native-effect" and cue.effectKey == "FOCUS_PUNCH" then
      focusRoot = index
    end
    if cue.kind == "message" and type(cue.text) == "string" and cue.text:find("is tightening", 1, true) ~= nil then
      focusMessage = index
      Assert.isTrue(cue.text:find("LEAD is tightening", 1, true) ~= nil, "the preparation names its battler")
      Assert.equal(cue.holdTicks, 30, "the preparation line holds for thirty ticks")
      Assert.isTrue(cue.ackSkipsHold, "acknowledgement skips the preparation hold")
    end
  end
  Assert.notNil(focusRoot, "the preparation drains its animation root")
  Assert.notNil(focusMessage, "the preparation prints its line")
  Assert.isTrue(focusRoot < focusMessage, "the preparation animation plays before its line")

  local snatchRole = { combatant = 1, activation = 1 }
  local snatchTimeline = BattleTimeline.new({ textSpeed = "fastest" })
  local interception = momentEvent(
    21,
    "snatch-interception",
    { user = 1, target = 1, originalAttacker = 3, originalMove = "DISABLE" },
    {
      selectedMove = "SNATCH",
      executedMove = "SNATCH",
      moment = "snatch-interception",
      branch = "default",
      attacker = snatchRole,
      defender = snatchRole,
      targets = { snatchRole },
      damage = 0,
      power = 0,
      friendship = 70,
    }
  )
  local snatchedUse = event("move-used", { user = 1, targets = 1 }, { [1] = 52, [3] = 57 })
  snatchedUse.sequence = 22
  Assert.isTrue(
    snatchTimeline:present(packet(1, { interception, snatchedUse }, openingView())),
    "the snatch interception is accepted"
  )
  local originalLine, snatchRoot, snatchedLine, usedLine = nil, nil, nil, nil
  for index, cue in ipairs(snatchTimeline._queue) do
    if cue.kind == "native-effect" and cue.effectKey == "SNATCH" then
      snatchRoot = index
    end
    if cue.kind == "message" and type(cue.text) == "string" then
      if cue.text:find("used Disable", 1, true) ~= nil then
        originalLine = index
        Assert.isTrue(
          cue.text:find("FOE used Disable", 1, true) ~= nil,
          "the opening announcement names the original attacker and its move"
        )
        Assert.equal(cue.holdTicks, 15, "the opening announcement holds for fifteen ticks")
        Assert.isTrue(cue.ackSkipsHold, "acknowledgement skips the opening announcement hold")
      elseif cue.text:find("snatched", 1, true) ~= nil then
        snatchedLine = index
        Assert.isTrue(
          cue.text:find("LEAD snatched FOE", 1, true) ~= nil,
          "the interception names the snatcher, then the original attacker"
        )
        Assert.equal(cue.holdTicks, 30, "the interception line holds for thirty ticks")
        Assert.isTrue(cue.ackSkipsHold, "acknowledgement skips the interception hold")
      elseif cue.text:find("used", 1, true) ~= nil then
        usedLine = index
      end
    end
  end
  Assert.notNil(originalLine, "the original attacker announces its move")
  Assert.notNil(snatchRoot, "the interception drains its animation root")
  Assert.notNil(snatchedLine, "the interception prints its line")
  Assert.notNil(usedLine, "the snatched move announces its execution")
  Assert.isTrue(originalLine < snatchRoot, "the original announcement precedes the interception animation")
  Assert.isTrue(snatchRoot < snatchedLine, "the interception animation plays before its line")
  Assert.isTrue(snatchedLine < usedLine, "the interception line precedes the snatched move announcement")
end

-- Plays a timeline to rest, recording each narration page (by its final
-- wording) and each drained sound in the order the player saw and heard them.
---@param timeline BattleTimeline
---@param sounds table recording sink behind the timeline
---@param budget integer? maximum source ticks
---@return string[] ordered transcript entries
local function transcript(timeline, sounds, budget)
  local entries, slot, heard = {}, {}, 0
  for _ = 1, budget or 3000 do
    advance(timeline, TICK)
    if timeline:levelUpStats() ~= nil or timeline:messageActive() then
      timeline:ack()
    end
    for index = heard + 1, #sounds.played do
      -- Typed cues only: the legacy string cry role mirrors its typed cue.
      local cue = sounds.played[index]
      if type(cue) == "table" and cue.kind == "cry" then
        entries[#entries + 1] = "cry:" .. cue.species .. (cue.foe and ":foe" or ":own")
      elseif type(cue) == "table" then
        entries[#entries + 1] = tostring(cue.kind) .. ":" .. tostring(cue.symbol)
      end
    end
    heard = #sounds.played
    local id = timeline:messageId()
    if id ~= 0 then
      if slot[id] == nil then
        entries[#entries + 1] = ""
        slot[id] = #entries
      end
      entries[slot[id]] = timeline:message()
    end
    if timeline:settled() then
      break
    end
  end
  return entries
end

function T.experience_uses_boosted_message_and_source_sounds()
  local sounds = sink()
  local messageCalls = {}
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    messageText = function(_, key, substitutions)
      messageCalls[#messageCalls + 1] = { key = key, substitutions = substitutions }
      return key .. ":" .. table.concat(substitutions, ":")
    end,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 0
  after.own[1].experience = 11000
  after.own[1].level = 22
  local payload = {
    combatant = 1,
    gained = 3000,
    boosted = true,
    experienceBefore = 8000,
    experienceAfter = 11000,
    crossedLevels = { 21, 22 },
    levelUps = {
      {
        level = 21,
        experienceBefore = 8000,
        experienceAfter = 9261,
        statsBefore = {
          level = 20,
          hp = 45,
          attack = 30,
          defense = 25,
          specialAttack = 30,
          specialDefense = 25,
          speed = 20,
        },
        statsAfter = {
          level = 21,
          hp = 48,
          attack = 32,
          defense = 26,
          specialAttack = 31,
          specialDefense = 27,
          speed = 22,
        },
      },
      {
        level = 22,
        experienceBefore = 9261,
        experienceAfter = 10648,
        statsBefore = {
          level = 21,
          hp = 48,
          attack = 32,
          defense = 26,
          specialAttack = 31,
          specialDefense = 27,
          speed = 22,
        },
        statsAfter = {
          level = 22,
          hp = 51,
          attack = 34,
          defense = 28,
          specialAttack = 33,
          specialDefense = 28,
          speed = 24,
        },
      },
    },
    expSegments = {
      { level = 20, startExp = 8000, targetExp = 9261, fromPixels = 0, toPixels = 96 },
      { level = 21, startExp = 9261, targetExp = 10648, fromPixels = 0, toPixels = 96 },
      { level = 22, startExp = 10648, targetExp = 11000, fromPixels = 0, toPixels = 24 },
    },
  }
  local delivery = packet(1, { event("exp", payload, { [1] = 52 }) }, after)
  delivery.result = { word = "win" }
  timeline:present(delivery)
  transcript(timeline, sounds, 6000)
  Assert.equal(
    messageCalls[1].key,
    "battle/narration/experience/boosted",
    "traded experience selects the boosted source message"
  )
  Assert.deepEqual(messageCalls[1].substitutions, { "LEAD", "3000" }, "the source message receives nickname and award")
  Assert.equal(sounds.played[1].kind, "music", "wild victory music starts before the first experience line")
  Assert.equal(sounds.played[1].symbol, "SEQ_GS_WIN2", "wild experience begins the retail win track")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXP"), 3, "each of the three experience segments has its fill sound")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXPMAX"), 2, "each crossed level flashes at full")
end

function T.level_up_exposes_two_six_stat_pages_that_wait_for_input()
  local timeline = BattleTimeline.new({
    messageText = function(_, key, substitutions)
      return key .. ":" .. table.concat(substitutions, ":")
    end,
  })
  timeline:reset(openingView())
  local after = openingView()
  after.own[1].experience = 9261
  after.own[1].level = 21
  local statsBefore = { hp = 45, attack = 30, defense = 25, specialAttack = 30, specialDefense = 25, speed = 20 }
  local statsAfter = { hp = 48, attack = 32, defense = 26, specialAttack = 31, specialDefense = 27, speed = 22 }
  timeline:present(packet(1, {
    event("exp", {
      combatant = 1,
      gained = 1261,
      experienceBefore = 8000,
      experienceAfter = 9261,
      expSegments = { { level = 20, startExp = 8000, targetExp = 9261, fromPixels = 0, toPixels = 96 } },
      levelUps = { { level = 21, statsBefore = statsBefore, statsAfter = statsAfter } },
    }, { [1] = 52 }),
  }, after))
  local pages = {}
  for _ = 1, 500 do
    advance(timeline, TICK)
    local stats = timeline:levelUpStats()
    if stats ~= nil then
      pages[#pages + 1] = stats
      Assert.equal(#stats.rows, 6, "each level-up page carries all six source stats")
      Assert.isTrue(timeline:busy(), "a stat page keeps later progression cues queued")
      Assert.isTrue(timeline:ack(), "the active stat page consumes its input edge")
    elseif timeline:messageActive() then
      timeline:ack()
    end
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#pages, 2, "one level-up has delta and total pages")
  Assert.equal(pages[1].page, "delta", "the first stats page shows the gains")
  Assert.equal(
    pages[1].rows[1].label,
    "battle/level-up/stat-name:battle/stat/hp:",
    "the stat label resolves through its semantic source record"
  )
  Assert.equal(
    pages[1].rows[1].value,
    "battle/level-up/stat-delta:3",
    "the gain page lets the source record supply its plus sign"
  )
  Assert.equal(pages[2].page, "total", "the second stats page shows new totals")
  Assert.equal(pages[2].rows[1].value, "battle/level-up/stat-total:48", "the total page uses the source stat selector")
  Assert.isTrue(timeline:settled(), "acknowledging the total page releases progression")
end

---@param record table view record under duplication
---@return table shallow copy of the record
local function copy(record)
  local out = {}
  for key, value in pairs(record) do
    out[key] = value
  end
  return out
end

---@param combatant integer recipient under the award
---@param levelUp boolean true when the single segment crosses into level 21
---@return table experience payload with producer-shaped segments
local function experiencePayload(combatant, levelUp)
  local stats = { hp = 45, attack = 30, defense = 25, specialAttack = 30, specialDefense = 25, speed = 20 }
  local grown = { hp = 48, attack = 32, defense = 26, specialAttack = 31, specialDefense = 27, speed = 22 }
  if not levelUp then
    return {
      combatant = combatant,
      gained = 90,
      experienceBefore = 8000,
      experienceAfter = 8090,
      expSegments = { { level = 20, startExp = 8000, targetExp = 8090, fromPixels = 0, toPixels = 7 } },
      levelUps = {},
    }
  end
  return {
    combatant = combatant,
    gained = 1300,
    experienceBefore = 8000,
    experienceAfter = 9300,
    expSegments = {
      { level = 20, startExp = 8000, targetExp = 9261, fromPixels = 0, toPixels = 96 },
      { level = 21, startExp = 9261, targetExp = 9300, fromPixels = 0, toPixels = 2 },
    },
    levelUps = { { level = 21, statsBefore = stats, statsAfter = grown } },
  }
end

---@param timeline table cue player under test driving
---@param sounds table recording sound sink
---@param combatant integer recipient under observation
---@return table[] per-tick samples of the recipient box and the narration
local function sampleExperience(timeline, sounds, combatant)
  local samples = {}
  for tick = 1, 3000 do
    advance(timeline, TICK)
    local shown = battler(timeline:battlers(), combatant)
    samples[#samples + 1] = {
      tick = tick,
      exp = shown.exp,
      level = shown.level,
      flash = shown.hudFlash,
      full = shown.expGaugeFull,
      message = timeline:message(),
      expmax = sounds.countEffect("SEQ_SE_DP_EXPMAX"),
      fills = sounds.countEffect("SEQ_SE_DP_EXP"),
    }
    if timeline:levelUpStats() ~= nil or timeline:messageActive() then
      timeline:ack()
    end
    if timeline:settled() then
      break
    end
  end
  return samples
end

-- battle_command.c STATE_GET_EXP_CHECK_LEVEL_UP emits the level-up
-- animation and BattleController_EmitExpBarFullFlash together once the
-- gauge is full; the RefreshHealthbar that prints the new level waits for
-- both, and it never redraws the gauge (~0x20), so the bar stays full
-- until the next STATE_GET_EXP_GAUGE refills it from zero.
function T.level_up_flashes_the_full_bar_before_the_new_level_prints()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  timeline:reset(openingView())
  local after = openingView()
  after.own[1].experience = 9300
  after.own[1].level = 21
  timeline:present(packet(1, { event("exp", experiencePayload(1, true), { [1] = 52, [3] = 57 }) }, after))
  local samples = sampleExperience(timeline, sounds, 1)
  local flashes, flashStart, flashEnd, levelTick, lineTick = {}, nil, nil, nil, nil
  for _, sample in ipairs(samples) do
    if sample.flash ~= nil then
      flashes[#flashes + 1] = sample.flash
      flashStart = flashStart or sample.tick
      flashEnd = sample.tick
      Assert.equal(sample.exp, 9261, "the flash runs over the full bar")
      Assert.equal(sample.level, 20, "the old level shows while the bar flashes")
    end
    if levelTick == nil and sample.level == 21 then
      levelTick = sample.tick
      Assert.isTrue(sample.full == true, "the refresh keeps the gauge drawn full")
    end
    if lineTick == nil and sample.message:find("grew to") ~= nil then
      lineTick = sample.tick
    end
  end
  Assert.deepEqual(flashes, { 2, 4, 6, 8, 10, 8, 6, 4, 2 }, "the box blends toward the flash color by twos")
  Assert.equal(samples[flashStart].expmax, 1, "SEQ_SE_DP_EXPMAX starts with the flash")
  Assert.equal(samples[flashStart - 1].expmax, 0, "the full sound waits for the full bar")
  Assert.notNil(levelTick, "the new level prints")
  Assert.isTrue(levelTick > flashEnd, "the new level prints after the flash completes")
  Assert.isTrue(lineTick >= levelTick, "the level line follows the refresh")
  local refill = nil
  for _, sample in ipairs(samples) do
    if sample.tick > lineTick and sample.exp > 9261 then
      refill = sample
      break
    end
  end
  Assert.notNil(refill, "the remainder refills after the level-up")
  Assert.isTrue(refill.full ~= true, "the refill draws from zero instead of the held full bar")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXPMAX"), 1, "one crossed level flashes once")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXP"), 2, "both gauge segments play their fill sound")
end

-- Task_GetExp learns a level's moves (STATE_GET_EXP_CHECK_LEARN_MOVE)
-- before STATE_GET_EXP_GAUGE resumes: the producer splits the award per
-- segment, so the learned line lands between the level-up pages and the
-- next fill, and the continued segment never repeats the gained line.
function T.level_moves_are_learned_before_the_next_gauge_segment()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  timeline:reset(openingView())
  local after = openingView()
  after.own[1].experience = 9300
  after.own[1].level = 21
  local award = experiencePayload(1, true)
  local opening = copy(award)
  opening.expSegments = { award.expSegments[1] }
  local resumed = copy(award)
  resumed.continued = true
  resumed.expSegments = { award.expSegments[2] }
  resumed.levelUps = {}
  local learned = event("learn", { combatant = 1, move = "TACKLE" }, { [1] = 52, [3] = 57 })
  learned.sequence = 2
  local closing = event("exp", resumed, { [1] = 52, [3] = 57 })
  closing.sequence = 3
  timeline:present(packet(1, { event("exp", opening, { [1] = 52, [3] = 57 }), learned, closing }, after))
  Assert.deepEqual(transcript(timeline, sounds, 6000), {
    "LEAD gained 1300 Exp. Points!",
    "effect:SEQ_SE_DP_EXP",
    "stop-effect:nil",
    "effect:SEQ_SE_DP_EXPMAX",
    "LEAD grew to Lv. 21!",
    "fanfare:SEQ_ME_LVUP",
    "LEAD learned Tackle!",
    "fanfare:SEQ_ME_LVUP",
    "effect:SEQ_SE_DP_EXP",
    "stop-effect:nil",
  }, "the level's move is learned before the remaining experience fills")
end

-- Task_GetExp animates the gauge, flashes it and plays the level-up
-- animation only when the recipient is the active battler: a benched
-- (Exp. Share) recipient prints its lines without any gauge or sound.
function T.benched_recipient_prints_without_gauge_or_flash()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  local function withBench(view)
    local bench = copy(view.own[1])
    bench.combatant = 2
    bench.participant = 2
    bench.active = false
    bench.name = "BENCH"
    view.own[2] = bench
    return view
  end
  timeline:reset(withBench(openingView()))
  local after = withBench(openingView())
  after.own[2].experience = 9300
  after.own[2].level = 21
  timeline:present(packet(1, { event("exp", experiencePayload(2, true), { [1] = 52, [3] = 57 }) }, after))
  local samples = sampleExperience(timeline, sounds, 1)
  local leveled = false
  for _, sample in ipairs(samples) do
    Assert.isNil(sample.flash, "a benched recipient never flashes the active health box")
    leveled = leveled or sample.message:find("grew to") ~= nil
  end
  Assert.isTrue(leveled, "the benched recipient still prints its level-up")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXP"), 0, "a benched recipient plays no gauge sound")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXPMAX"), 0, "a benched recipient plays no full-bar sound")
end

-- OpponentData_ExpBarUpdate animates only BATTLER_TYPE_SOLO_PLAYER: a
-- doubles box has no gauge, so the fill is silent, while the full flash
-- and level-up animation still play on the active recipient.
function T.doubles_recipient_flashes_without_a_gauge_fill()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  local function withPartner(view)
    local partner = copy(view.own[1])
    partner.combatant = 2
    partner.participant = 2
    partner.name = "PARTNER"
    view.own[2] = partner
    return view
  end
  timeline:reset(withPartner(openingView()))
  local after = withPartner(openingView())
  after.own[1].experience = 9300
  after.own[1].level = 21
  timeline:present(packet(1, { event("exp", experiencePayload(1, true), { [1] = 52, [2] = 52, [3] = 57 }) }, after))
  local samples = sampleExperience(timeline, sounds, 1)
  local flashed = false
  for _, sample in ipairs(samples) do
    flashed = flashed or sample.flash ~= nil
  end
  Assert.isTrue(flashed, "the doubles box still flashes at the level-up")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXP"), 0, "a doubles box plays no gauge fill sound")
  Assert.equal(sounds.countEffect("SEQ_SE_DP_EXPMAX"), 1, "the doubles flash plays its full-bar sound")
end

-- Announcement-ahead grouping keys action-less events (faint, exp) by
-- their global sequence in their own namespace: on the opening turn
-- the faint's small sequence numerically equals a later action's
-- per-turn ordinal, and sharing one key space would merge the faint
-- into that earlier action's block, playing the knockout before the
-- hit that caused it and delaying its experience behind later hits.
function T.opening_turn_faint_and_experience_follow_the_knockout_hit()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  local function doubles(view)
    local partner = copy(view.own[1])
    partner.combatant = 2
    partner.participant = 2
    partner.name = "PARTNER"
    view.own[2] = partner
    local second = copy(view.foes[1])
    second.combatant = 4
    second.participant = 4
    view.foes[2] = second
    return view
  end
  timeline:reset(doubles(openingView()))
  local after = doubles(openingView())
  after.foes[1].hp = 0
  after.own[1].experience = 8090
  local function sequenced(record, sequence, actionId)
    record.sequence = sequence
    record.actionId = actionId
    return record
  end
  local events = {
    sequenced(event("struck", { user = 4, target = 2, damage = 5 }, { [1] = 52, [2] = 47, [3] = 57, [4] = 57 }), 1, 2),
    sequenced(event("struck", { user = 3, target = 1, damage = 5 }, { [1] = 47, [2] = 47, [3] = 57, [4] = 57 }), 2, 4),
    sequenced(event("struck", { user = 1, target = 3, damage = 57 }, { [1] = 47, [2] = 47, [3] = 0, [4] = 57 }), 3, 1),
    sequenced(event("faint", { combatant = 3 }, { [1] = 47, [2] = 47, [4] = 57 }), 4, nil),
    sequenced(event("exp", experiencePayload(1, false), { [1] = 47, [2] = 47, [4] = 57 }), 5, nil),
  }
  timeline:present(packet(1, events, after))
  local entries = transcript(timeline, sounds, 3000)
  local function messageIndex(fragment)
    for index, entry in ipairs(entries) do
      if entry:find(fragment, 1, true) ~= nil then
        return index
      end
    end
    return nil
  end
  local hit = assert(messageIndex("LEAD used Tackle!"), "the knockout hit is announced")
  local faint = assert(messageIndex("fainted!"), "the knockout is announced")
  local gained = assert(messageIndex("gained 90 Exp. Points!"), "the experience is announced")
  Assert.isTrue(hit < faint, "the knockout hit plays before the faint it caused")
  Assert.isTrue(faint < gained, "the experience follows the faint it rewards")
end

-- STATE_GET_EXP_START declares a wild victory from the live foe health
-- at that recipient's turn: an earlier knockout's reward in the same
-- turn keeps the battle music while the partner foe still stands.
function T.wild_double_victory_music_waits_for_the_last_foe_reward()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  local function withSecondFoe(view)
    local second = copy(view.foes[1])
    second.combatant = 4
    second.participant = 4
    view.foes[2] = second
    return view
  end
  timeline:reset(withSecondFoe(openingView()))
  local after = withSecondFoe(openingView())
  after.foes[1].hp = 0
  after.foes[2].hp = 0
  after.own[1].experience = 8180
  local first = event("exp", experiencePayload(1, false), { [1] = 52, [3] = 0, [4] = 40 })
  local secondPayload = experiencePayload(1, false)
  secondPayload.experienceBefore = 8090
  secondPayload.experienceAfter = 8180
  secondPayload.expSegments = { { level = 20, startExp = 8090, targetExp = 8180, fromPixels = 7, toPixels = 14 } }
  local second = event("exp", secondPayload, { [1] = 52, [3] = 0, [4] = 0 })
  second.sequence = 2
  local delivery = packet(1, { first, second }, after)
  delivery.result = { word = "win" }
  timeline:present(delivery)
  local fillsBeforeMusic = nil
  for _ = 1, 3000 do
    advance(timeline, TICK)
    if timeline:messageActive() then
      timeline:ack()
    end
    if fillsBeforeMusic == nil then
      for _, cue in ipairs(sounds.played) do
        if type(cue) == "table" and cue.kind == "music" then
          fillsBeforeMusic = sounds.countEffect("SEQ_SE_DP_EXP")
        end
      end
    end
    if timeline:settled() then
      break
    end
  end
  Assert.equal(fillsBeforeMusic, 1, "the win track starts with the last foe's reward, after the first fill")
  local music = 0
  for _, cue in ipairs(sounds.played) do
    if type(cue) == "table" and cue.kind == "music" then
      music = music + 1
      Assert.equal(cue.symbol, "SEQ_GS_WIN2", "the wild win track plays")
    end
  end
  Assert.equal(music, 1, "the win track starts exactly once")
end

-- Trainer battles never play the wild win track: when both leads faint
-- together the next battle packet awards experience while the fainted
-- foe has left the active display and replacements are still pending,
-- so the encounter kind must come from the participant, not from the
-- empty foe list.
function T.trainer_experience_during_replacement_wait_starts_no_victory_music()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  local function trainerView()
    local view = openingView()
    view.foes[1].controller = "trainer:3"
    view.foeTrainers = { { participant = 3, classKey = "YOUNGSTER", name = "WHITNEY" } }
    view.participants = {
      { participant = 1, side = 1, controller = "player" },
      { participant = 3, side = 2, controller = "trainer:3" },
    }
    return view
  end
  local before = trainerView()
  timeline:reset(before)
  timeline:intro(before, false)
  local after = trainerView()
  after.foes = {}
  after.own[1].active = false
  after.own[1].hp = 0
  local reserve = copy(after.own[1])
  reserve.combatant = 2
  reserve.participant = 1
  reserve.name = "RESERVE"
  reserve.active = false
  reserve.hp = 52
  after.own[2] = reserve
  local award = experiencePayload(2, false)
  timeline:present(packet(1, { event("exp", award, { [1] = 0, [2] = 52, [3] = 0 }) }, after))
  transcript(timeline, sounds, 6000)
  Assert.isTrue(timeline:settled(), "the experience award drains")
  for _, cue in ipairs(sounds.played) do
    Assert.isTrue(
      type(cue) ~= "table" or cue.kind ~= "music",
      "a continuing trainer battle plays no victory music: " .. tostring(type(cue) == "table" and cue.symbol)
    )
  end
end

-- STATE_GET_EXP_START plays the wild win track before it checks the
-- level: a living level-100 recipient still starts the victory music.
function T.level_capped_recipient_still_starts_wild_victory_music()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    textSpeed = "fastest",
  })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 0
  local capped = event("exp", {
    combatant = 1,
    gained = 0,
    experienceBefore = 8000,
    experienceAfter = 8000,
    expSegments = {},
    levelUps = {},
  }, { [1] = 52, [3] = 0 })
  timeline:present(packet(1, { capped }, after))
  transcript(timeline, sounds, 200)
  Assert.equal(sounds.played[1].kind, "music", "the capped recipient starts the win track")
  Assert.equal(sounds.played[1].symbol, "SEQ_GS_WIN2", "the wild win track plays")
end

function T.experience_bar_advances_one_pixel_per_source_tick()
  local timeline = BattleTimeline.new({ textSpeed = "fastest" })
  timeline:reset(openingView())
  local after = openingView()
  after.own[1].experience = 8090
  timeline:present(packet(1, {
    event("exp", {
      combatant = 1,
      gained = 90,
      experienceBefore = 8000,
      experienceAfter = 8090,
      expSegments = { { level = 20, startExp = 8000, targetExp = 8090, fromPixels = 0, toPixels = 96 } },
      levelUps = {},
    }, { [1] = 52 }),
  }, after))
  for _ = 1, 500 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    if timeline._active ~= nil and timeline._active.kind == "exp" then
      break
    end
  end
  Assert.isTrue(
    timeline._active ~= nil and timeline._active.kind == "exp",
    "the source experience line leads into its bar"
  )
  for _ = 1, 94 do
    advance(timeline, TICK)
  end
  Assert.isTrue(battler(timeline:battlers(), 1).exp < 8090, "the bar is still moving before its 96th source tick")
  advance(timeline, TICK)
  Assert.equal(battler(timeline:battlers(), 1).exp, 8090, "the 96-pixel bar completes after 96 source ticks")
end

function T.level_up_stats_render_in_the_battle_detail_pane()
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local graphics = require("tests.support.FakeGraphics").new({})
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 8 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y }
  end
  local windows = { calls = {} }
  function windows.drawWindow(box)
    windows.calls[#windows.calls + 1] = box
  end
  local resources = {
    graphics = graphics,
    text = text,
    windows = windows,
    assets = {
      drawable = function()
        return nil
      end,
      -- The stat pane draws no pictures: the stub drains the typed
      -- frame like production and returns its opaque layer.
      renderPictures = function(_, drawGraphics, frame)
        local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
        CompositionFrameDrain.drain(drawGraphics, frame)
        return { handle = "level-up-pass" }
      end,
    },
    sceneImageKey = "unused",
    frameKey = "frame",
  }
  local palette = {}
  for index = 1, 16 do
    palette[index] = { r = 255, g = 255, b = 255 }
  end
  local view = {
    battlers = {},
    effectInstances = {},
    textPalettes = { narration = { colors = palette } },
    levelUpStats = {
      level = 21,
      page = "delta",
      rows = { { label = "HP", value = "+3" } },
    },
  }
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.deepEqual(
    windows.calls[1],
    { x = 136, y = 56, width = 112, height = 96 },
    "the stat panel uses its source detail window footprint"
  )
  Assert.equal(text.draws[1].content, "HP", "the stat page prints the source stat name")
  Assert.equal(text.draws[2].content, "+3", "the stat page prints its signed increase")
  Assert.equal(text.draws[1].x, 136, "stat names use the retail left column")
  Assert.equal(text.draws[2].x, 216, "stat values use the retail right column")
end

function T.narration_prints_each_source_line_on_its_own_row()
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 8 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y }
  end
  local palette = {}
  for index = 1, 16 do
    palette[index] = { r = 255, g = 255, b = 255 }
  end
  local resources = {
    graphics = require("tests.support.FakeGraphics").new({}),
    text = text,
    windows = {
      drawWindow = function() end,
    },
    assets = {
      drawable = function()
        return nil
      end,
      -- The narration pane draws no pictures: the stub drains the
      -- typed frame like production and returns its opaque layer.
      renderPictures = function(_, drawGraphics, frame)
        local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
        CompositionFrameDrain.drain(drawGraphics, frame)
        return { handle = "narration-pass" }
      end,
    },
    sceneImageKey = "unused",
    frameKey = "frame",
  }
  local view = {
    battlers = {},
    effectInstances = {},
    textPalettes = { narration = { colors = palette } },
    message = "Foe is hit\nwith recoil!",
  }
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  local rows = {}
  for _, draw in ipairs(text.draws) do
    Assert.isTrue(draw.content:find("[\n\r\f]") == nil, "no control character reaches the font")
    rows[#rows + 1] = draw.content
  end
  Assert.deepEqual(rows, { "Foe is hit", "with recoil!" }, "each source line is drawn separately")
  Assert.equal(text.draws[2].y - text.draws[1].y, 16, "source lines step one font row")
end

-- subscript_0000_StartEncounter: the wild foe cries before msg_0197_00965,
-- and the lead cries on its send-out after "Go!".
function T.wild_opening_follows_the_source_encounter_order()
  local sounds = sink()
  local timeline = BattleTimeline.new({ sound = sounds.sound })
  -- Production resets the launch view before the intro: the encounter
  -- task slides a real foe in, so the side-channel cry has an owner.
  -- An intro without its reset stages no battlers and no encounter cry.
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)
  Assert.deepEqual(transcript(timeline, sounds), {
    "effect:SEQ_SE_DP_PASA2",
    "effect:SEQ_SE_DP_PASA3",
    "cry:EEVEE:foe",
    "A wild FOE appeared!",
    "Go! LEAD!",
    "effect:SEQ_SE_DP_BOWA2",
    "cry:EEVEE:own",
  }, "the wild opening keeps the retail order and wording")
end

-- Nickname-tagged lines address an enemy battler through the source
-- variants: "The wild" in wild battles and "The foe's" against trainers.
function T.enemy_battlers_are_addressed_through_source_name_variants()
  for _, case in ipairs({
    { controller = "wild", used = "The wild FOE used Tackle!", fainted = "The wild FOE fainted!" },
    { controller = "trainer", used = "The foe’s FOE used Tackle!", fainted = "The foe’s FOE fainted!" },
  }) do
    local sounds = sink()
    local timeline = BattleTimeline.new({
      sound = sounds.sound,
      moveName = function(_)
        return "Tackle"
      end,
    })
    local view = openingView()
    view.foes[1].controller = case.controller
    timeline:reset(view)
    local after = openingView()
    after.foes[1].controller = case.controller
    after.own[1].hp = 40
    local strike = event("struck", { target = 1, damage = 12, hitIndex = 1 }, { [1] = 40, [3] = 57 })
    strike.actors = { { combatant = 3 } }
    strike.targets = { { combatant = 1 } }
    local faint = event("faint", { combatant = 3 }, { [1] = 40, [3] = 0 })
    faint.sequence = 2
    local delivery = packet(1, { strike, faint }, after)
    delivery.before.foes[1].controller = case.controller
    Assert.isTrue(timeline:present(delivery), case.controller .. " delivery is accepted")
    local seen = transcript(timeline, sounds)
    Assert.isTrue(seen[1] == case.used, case.controller .. " move line: " .. tostring(seen[1]))
    local fainted = false
    for _, entry in ipairs(seen) do
      fainted = fainted or entry == case.fainted
    end
    Assert.isTrue(fainted, case.controller .. " faint line reads " .. case.fainted)
  end
end

-- subscript_0002_UpdateHp then subscript_0016/0021: one impact voice chosen
-- by effectiveness and panned at the struck side, the bar, then the
-- critical and effectiveness lines.
function T.strike_voices_its_effectiveness_then_narrates_critical_and_effectiveness()
  local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
  local sounds = sink()
  local timeline = BattleTimeline.new({ sound = sounds.sound })
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 20
  local strike = event(
    "struck",
    { target = 3, damage = 37, hitIndex = 1, critical = true, effectiveness = "super" },
    { [1] = 52, [3] = 20 }
  )
  strike.actors = { { combatant = 1 } }
  Assert.isTrue(timeline:present(packet(1, { strike }, after)), "the strike is accepted")
  local seen = transcript(timeline, sounds)
  Assert.deepEqual(seen, {
    "LEAD used Tackle!",
    "effect:" .. BattleAudio.SINK_SOUNDS.impactSuper,
    "A critical hit!",
    "It’s super effective!",
  }, "the strike keeps its retail order")
  local impact = sounds.played[1]
  Assert.equal(impact.pan, BattleAudio.SIDE_PAN.foe, "the impact pans toward the struck foe")
end

-- BattleHpBar_CalculatePixelsChangeFrame moves one HP per source tick from
-- 48 max HP up, with no duration cap.
function T.health_drain_moves_one_point_per_source_tick()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local after = openingView()
  after.foes[1].hp = 7
  timeline:present(
    packet(1, { event("struck", { target = 3, damage = 50, hitIndex = 1 }, { [1] = 52, [3] = 7 }) }, after)
  )
  local first, last = nil, nil
  for tick = 1, 600 do
    advance(timeline, TICK)
    local hp = battler(timeline:battlers(), 3).hp
    if first == nil and hp < 57 then
      first = tick
    end
    if hp == 7 then
      last = tick
      break
    end
  end
  Assert.notNil(first, "the bar starts moving")
  Assert.equal(last - first + 1, 50, "a fifty-point drain takes fifty source ticks")
end

-- BattleControllerOpponent_GetReturnMessage / GetSendOutMessage: single
-- player switches scale their lines by the foe health.
function T.player_switch_lines_follow_the_foe_health()
  local timeline = BattleTimeline.new({})
  local view = openingView()
  view.own[2] = {
    combatant = 2,
    participant = 1,
    side = 1,
    controller = "player",
    active = false,
    hp = 30,
    maxHp = 30,
    species = "EEVEE",
    form = 0,
    name = "BENCH",
    ballKey = "POKE_BALL",
    level = 20,
    experience = 8000,
  }
  timeline:intro(view, true)
  transcript(timeline, sink())
  local after = openingView()
  after.own[2] = view.own[2]
  after.foes[1].hp = 20
  local swap = event("switch", { from = 1, to = 2, position = 1 }, { [1] = 52, [3] = 20 })
  swap.cause = { kind = "switch" }
  local delivery = packet(1, { swap }, after)
  delivery.before.own[2] = view.own[2]
  Assert.isTrue(timeline:present(delivery), "the switch is accepted")
  local seen = transcript(timeline, sink())
  -- 37 of 57 HP lost: 64 percent recalls with "OK!"; 20/57 = 350 permille
  -- sends out with "Go for it".
  Assert.equal(seen[1], "LEAD, OK! Come back!", "the recall scales by the foe health lost")
  Assert.equal(seen[2], "Go for it, BENCH!", "the send-out scales by the foe health left")
end

-- Task_RecallPokemon and Task_PokemonSendOut each voice SEQ_SE_DP_BOWA2
-- panned at the switching side; the arrival cry follows its send-out voice.
function T.switch_voices_recall_and_send_out_with_the_side_pan()
  local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
  local sounds = sink()
  local timeline = BattleTimeline.new({ sound = sounds.sound })
  local view = openingView()
  view.own[2] = {
    combatant = 2,
    participant = 1,
    side = 1,
    controller = "player",
    active = false,
    hp = 30,
    maxHp = 30,
    species = "EEVEE",
    form = 0,
    name = "BENCH",
    ballKey = "POKE_BALL",
    level = 20,
    experience = 8000,
  }
  timeline:reset(view)
  local after = openingView()
  after.own[2] = view.own[2]
  local swap = event("switch", { from = 1, to = 2, position = 1 }, { [1] = 52, [3] = 57 })
  swap.cause = { kind = "switch" }
  local delivery = packet(1, { swap }, after)
  delivery.before.own[2] = view.own[2]
  Assert.isTrue(timeline:present(delivery), "the switch is accepted")
  local seen = transcript(timeline, sounds)
  local voices = {}
  for _, entry in ipairs(seen) do
    if entry:find("^effect:") or entry:find("^cry:") then
      voices[#voices + 1] = entry
    end
  end
  Assert.deepEqual(voices, {
    "effect:" .. BattleAudio.SINK_SOUNDS.ballOpen,
    "effect:" .. BattleAudio.SINK_SOUNDS.partyGaugeShow,
    "effect:" .. BattleAudio.SINK_SOUNDS.ballOpen,
    "cry:EEVEE:own",
  }, "recall, the party gauge, and send-out voice their sounds in source order before the cry")
  Assert.equal(sounds.played[1].pan, BattleAudio.SIDE_PAN.player, "the recall pans to the player side")
  Assert.equal(sounds.played[3].pan, BattleAudio.SIDE_PAN.player, "the send-out pans to the player side")
end

-- Task_RecallPokemon mode-5 opens the ball in place with the shared
-- generic burst while the mon shrinks: the recall wires the mode-5
-- selector through its production route, keeping the generic resources
-- for their verified consumer instead of an unused capture-era set.
function T.recall_wires_mode5_generic_burst_through_its_production_route()
  local timeline = BattleTimeline.new({ sound = sink().sound })
  -- Staged opening cells make the forced 0/2/1/0 progression
  -- observable: without the mode-5 track the actor would hold one
  -- static closed cell through the shrink.
  timeline._ballOpening = function(ballKey)
    return {
      frames = {
        { drawableKey = "cell:" .. ballKey .. ":open:0", durationTicks = 2 },
        { drawableKey = "cell:" .. ballKey .. ":open:1", durationTicks = 2 },
        { drawableKey = "cell:" .. ballKey .. ":open:2", durationTicks = 2 },
      },
    }
  end
  local view = openingView()
  view.own[2] = {
    combatant = 2,
    participant = 1,
    side = 1,
    controller = "player",
    active = false,
    hp = 30,
    maxHp = 30,
    species = "EEVEE",
    form = 0,
    name = "BENCH",
    ballKey = "POKE_BALL",
    level = 20,
    experience = 8000,
  }
  timeline:reset(view)
  local after = openingView()
  after.own[2] = view.own[2]
  local swap = event("switch", { from = 1, to = 2, position = 1 }, { [1] = 52, [3] = 57 })
  swap.cause = { kind = "switch" }
  local delivery = packet(1, { swap }, after)
  delivery.before.own[2] = view.own[2]
  Assert.isTrue(timeline:present(delivery), "the switch is accepted")
  -- The recall ball-particles cue starts once its narration page
  -- releases: drain until the mode-5 start appears, like the production
  -- screen steps its particle owner alongside the timeline.
  local generics = {}
  for _ = 1, 600 do
    timeline:update(TICK, function(_)
      return true
    end)
    for _, start in ipairs(timeline:takeBallParticleStarts()) do
      if type(start) == "table" and start.effect == "generic-burst" then
        generics[#generics + 1] = start
      end
    end
    if #generics >= 1 then
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.equal(#generics, 1, "the recall starts one mode-5 generic burst")
  Assert.equal(generics[1].ballKey, "POKE_BALL", "the generic burst rides the recalled ball")
  Assert.isTrue(
    type(generics[1].x) == "number" and type(generics[1].y) == "number",
    "the generic burst carries its in-place spot"
  )
  -- The mode-5 ball actor stages with the burst and stays up through
  -- the shrink: it retires in ball-recall-end after the idle join,
  -- before the HUD slides and the incoming send-out. The forced cells
  -- run 0 before the burst edge, 2 across the burst start, then 1 and
  -- 0, proving the actor is not a static placeholder.
  local seenCells = {}
  do
    local presentation = timeline:openingPresentation()
    local actor = type(presentation) == "table" and recallBallOf(presentation, 1) or nil
    Assert.isTrue(type(actor) == "table" and actor.visible == true, "the recall stages its in-place ball actor")
    Assert.equal(actor.selector, "ball:POKE_BALL", "the recall actor rides the recalled ball")
    seenCells[#seenCells + 1] = actor.drawableKey
  end
  -- A long generic burst must hold the join: the recall cannot retire
  -- its actor or admit the send-out while the effect is still live.
  timeline:setParticleIdleProbe(function()
    return false
  end)
  for _ = 1, 30 do
    timeline:update(TICK, function(_)
      return true
    end)
    local presentation = timeline:openingPresentation()
    local actor = type(presentation) == "table" and recallBallOf(presentation, 1) or nil
    if type(actor) == "table" and actor.visible == true then
      seenCells[#seenCells + 1] = actor.drawableKey
    end
    Assert.isTrue(not timeline:settled(), "a live burst holds the recall join")
  end
  timeline:setParticleIdleProbe(nil)
  local sawFrame2, sawFrame1 = false, false
  for _, cell in ipairs(seenCells) do
    if cell == "cell:POKE_BALL:open:2" then
      sawFrame2 = true
    end
    if cell == "cell:POKE_BALL:open:1" then
      sawFrame1 = true
    end
  end
  Assert.isTrue(sawFrame2, "the recall forces frame 2 across the burst edge")
  Assert.isTrue(sawFrame1, "the recall advances to frame 1 after its six-frame hold")
  for _ = 1, 600 do
    timeline:update(TICK, function(_)
      return true
    end)
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the recall drains through its burst join before the send-out")
  do
    local presentation = timeline:openingPresentation()
    local actor = type(presentation) == "table" and recallBallOf(presentation, 1) or nil
    Assert.isTrue(actor == nil or actor.visible ~= true, "the recall actor retires before the incoming scene")
  end
end

-- Follower recalls run Task_RecallFollowMon with no ball: even a
-- departed carrying a ball identity stages no generic burst.
function T.recall_skips_mode5_generic_burst_for_followers()
  local timeline = BattleTimeline.new({ sound = sink().sound })
  local view = openingView()
  view.own[1].slot = 0
  view.followMonSlot = 0
  view.own[2] = {
    combatant = 2,
    participant = 1,
    side = 1,
    controller = "player",
    active = false,
    slot = 1,
    hp = 30,
    maxHp = 30,
    species = "EEVEE",
    form = 0,
    name = "BENCH",
    ballKey = "POKE_BALL",
    level = 20,
    experience = 8000,
  }
  timeline:reset(view)
  local after = openingView()
  after.own[1].slot = 0
  after.followMonSlot = 0
  after.own[2] = view.own[2]
  local swap = event("switch", { from = 1, to = 2, position = 1 }, { [1] = 52, [3] = 57 })
  swap.cause = { kind = "switch" }
  local delivery = packet(1, { swap }, after)
  delivery.before.own[2] = view.own[2]
  delivery.before.own[1].slot = 0
  delivery.before.followMonSlot = 0
  Assert.isTrue(timeline:present(delivery), "the follower switch is accepted")
  local generics = 0
  for _ = 1, 600 do
    timeline:update(TICK, function(_)
      return true
    end)
    for _, start in ipairs(timeline:takeBallParticleStarts()) do
      if type(start) == "table" and start.effect == "generic-burst" then
        generics = generics + 1
      end
    end
    if timeline:settled() then
      break
    end
  end
  Assert.equal(generics, 0, "the follower recall stages no mode-5 burst")
end

-- subscript_0011_ThrowBall names the throwing trainer, the target enters
-- the ball before any shake, shakes print nothing, and a break-out sends
-- the target back out before its line.
-- BallThrow_OpenInPlace forces frame 0 through tick 4, frame 2 across
-- the create/start steps and both six-frame holds (ticks 5-17), frame 1
-- for ticks 18-23, and frame 0 from tick 24 before completion.
function T.recall_forces_native_frame_holds_across_create_and_second_hold()
  local timeline = BattleTimeline.new({ sound = sink().sound })
  timeline._ballOpening = function(ballKey)
    return {
      frames = {
        { drawableKey = "cell:" .. ballKey .. ":open:0", durationTicks = 2 },
        { drawableKey = "cell:" .. ballKey .. ":open:1", durationTicks = 2 },
        { drawableKey = "cell:" .. ballKey .. ":open:2", durationTicks = 2 },
      },
    }
  end
  local view = openingView()
  view.own[2] = {
    combatant = 2,
    participant = 1,
    side = 1,
    controller = "player",
    active = false,
    hp = 30,
    maxHp = 30,
    species = "EEVEE",
    form = 0,
    name = "BENCH",
    ballKey = "POKE_BALL",
    level = 20,
    experience = 8000,
  }
  timeline:reset(view)
  local after = openingView()
  after.own[2] = view.own[2]
  local swap = event("switch", { from = 1, to = 2, position = 1 }, { [1] = 52, [3] = 57 })
  swap.cause = { kind = "switch" }
  local delivery = packet(1, { swap }, after)
  delivery.before.own[2] = view.own[2]
  Assert.isTrue(timeline:present(delivery), "the switch is accepted")
  -- Drain narration/release cues until the mode-5 recall occurrence stages.
  for _ = 1, 600 do
    timeline:update(TICK, function(_)
      return true
    end)
    timeline:takeBallParticleStarts()
    if timeline._recallOpens[1] ~= nil then
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.notNil(timeline._recallOpens[1], "the recall stages its in-place occurrence")
  local cellsByTick = {}
  local burstTicks = {}
  for _ = 1, 60 do
    timeline:update(TICK, function(_)
      return true
    end)
    for _, start in ipairs(timeline:takeBallParticleStarts()) do
      if type(start) == "table" and start.effect == "generic-burst" then
        local recall = timeline._recallOpens[1]
        burstTicks[#burstTicks + 1] = recall ~= nil and recall.tick or -1
      end
    end
    local recall = timeline._recallOpens[1]
    if recall == nil then
      break
    end
    local presentation = timeline:openingPresentation()
    local actor = type(presentation) == "table" and recallBallOf(presentation, 1) or nil
    if type(actor) == "table" and actor.visible == true then
      cellsByTick[recall.tick] = actor.drawableKey
    end
    if timeline:settled() then
      break
    end
  end
  Assert.equal(cellsByTick[3], "cell:POKE_BALL:open:0", "ticks 1-3 hold frame 0")
  Assert.equal(cellsByTick[4], "cell:POKE_BALL:open:2", "tick 4 forces frame 2")
  Assert.equal(cellsByTick[5], "cell:POKE_BALL:open:2", "tick 5 holds frame 2 across the native create edge")
  Assert.equal(#burstTicks, 1, "the recall requests one generic burst")
  Assert.equal(burstTicks[1], 6, "the burst starts on tick 6, two ticks after the frame-2 edge")
  Assert.equal(cellsByTick[11], "cell:POKE_BALL:open:2", "frame 2 spans the second six-frame hold")
  Assert.equal(cellsByTick[17], "cell:POKE_BALL:open:2", "frame 2 holds through tick 17")
  Assert.equal(cellsByTick[18], "cell:POKE_BALL:open:1", "tick 18 forces frame 1")
  Assert.equal(cellsByTick[23], "cell:POKE_BALL:open:1", "frame 1 holds through tick 23")
  Assert.equal(cellsByTick[24], "cell:POKE_BALL:open:0", "tick 24 returns to frame 0")
end

function T.capture_throw_names_the_player_and_hides_the_target_in_the_ball()
  local timeline = BattleTimeline.new({
    itemName = function(_)
      return "Poké Ball"
    end,
  })
  local view = openingView()
  view.playerName = "GOLD"
  timeline:reset(view)
  local after = openingView()
  after.playerName = "GOLD"
  local throw = event("throw", { ball = "POKE_BALL" }, { [1] = 52, [3] = 57 })
  throw.actors = { { combatant = 1 } }
  throw.targets = { { combatant = 3 } }
  local shake = event("shake", { index = 1 }, { [1] = 52, [3] = 57 })
  shake.sequence = 2
  local delivery = packet(1, { throw, shake }, after)
  delivery.before.playerName = "GOLD"
  Assert.isTrue(timeline:present(delivery), "the throw is accepted")
  local seen = transcript(timeline, sink())
  Assert.deepEqual(seen, { "GOLD used one Poké Ball!" }, "the throw prints its source line and shakes print nothing")
  Assert.isFalse(battler(timeline:battlers(), 3).visible, "the target waits inside the ball")
end

-- The presented safari counter opens at the detached stock, holds
-- through earlier cues and at packet admission (the newest view is
-- already spent), and drops exactly once when the throw cue drains
-- ahead of the throw line. Bait-side watch packets never move it,
-- duplicate deliveries never spend twice, the full-storage refusal
-- spends at the same boundary, and the last ball settles at zero.
function T.safari_counter_moves_at_the_throw_boundary_not_at_admission()
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    itemName = function(_)
      return "Safari Ball"
    end,
  })
  local opening = openingView()
  opening.playerName = "GOLD"
  opening.safariBalls = 30
  timeline:reset(opening)
  Assert.equal(timeline:safariBalls(), 30, "the opening presents the full stock")
  local after = openingView()
  after.playerName = "GOLD"
  after.safariBalls = 29
  local watch = event("safari_watch", { combatant = 3 }, { [1] = 52, [3] = 57 })
  watch.sequence = 1
  local throw = event("throw", { ball = "SAFARI_BALL" }, { [1] = 52, [3] = 57 })
  throw.sequence = 2
  throw.actors = { { combatant = 1 } }
  throw.targets = { { combatant = 3 } }
  local delivery = packet(1, { watch, throw }, after)
  delivery.before = opening
  Assert.isTrue(timeline:present(delivery), "the throw packet is accepted")
  Assert.equal(timeline:safariBalls(), 30, "packet admission never moves the presented counter")
  local watchSeen, throwSeen, dropMessage = false, false, nil
  for _ = 1, 900 do
    advance(timeline, TICK)
    local message = timeline:message()
    if message:find("watching", 1, true) ~= nil then
      watchSeen = true
    end
    if timeline:safariBalls() == 29 and dropMessage == nil then
      Assert.isTrue(watchSeen, "the counter holds until the earlier cue has presented")
      dropMessage = message
    end
    if message:find("Safari Ball", 1, true) ~= nil then
      throwSeen = true
      break
    end
  end
  Assert.isTrue(watchSeen, "the preceding watch cue presents first")
  Assert.isTrue(throwSeen, "the throw line presents after the counter boundary")
  Assert.notNil(dropMessage, "the counter drops during the packet")
  Assert.isTrue(
    tostring(dropMessage):find("Safari Ball", 1, true) == nil,
    "the counter drops before the throw line prints"
  )
  Assert.isFalse(timeline:present(delivery), "the same packet delivery is rejected")
  local redelivery = packet(2, { watch, throw }, after)
  redelivery.before = opening
  Assert.isFalse(timeline:present(redelivery), "the same events under a new packet are rejected")
  for _ = 1, 30 do
    advance(timeline, TICK)
  end
  Assert.equal(timeline:safariBalls(), 29, "duplicate deliveries never spend a second ball")
  -- A watch-only packet carries no spend.
  local calm = openingView()
  calm.playerName = "GOLD"
  calm.safariBalls = 29
  local calmWatch = event("safari_watch", { combatant = 3 }, { [1] = 52, [3] = 57 })
  calmWatch.sequence = 3
  local calmDelivery = packet(3, { calmWatch }, calm)
  calmDelivery.before = calm
  Assert.isTrue(timeline:present(calmDelivery), "the watch packet is accepted")
  for _ = 1, 300 do
    advance(timeline, TICK)
  end
  Assert.equal(timeline:safariBalls(), 29, "watching never spends a ball")

  -- The full-storage refusal spends its ball before the refusal line,
  -- and the final ball settles presented at zero.
  local lastTimeline = BattleTimeline.new({
    textSpeed = "fastest",
    itemName = function(_)
      return "Safari Ball"
    end,
  })
  local lastOpening = openingView()
  lastOpening.playerName = "GOLD"
  lastOpening.safariBalls = 1
  lastTimeline:reset(lastOpening)
  local lastAfter = openingView()
  lastAfter.playerName = "GOLD"
  lastAfter.safariBalls = 0
  local refusal = event("throw", { ball = "SAFARI_BALL", noRoom = true }, { [1] = 52, [3] = 57 })
  refusal.sequence = 1
  refusal.actors = { { combatant = 1 } }
  refusal.targets = { { combatant = 3 } }
  local refusalDelivery = packet(1, { refusal }, lastAfter)
  refusalDelivery.before = lastOpening
  Assert.isTrue(lastTimeline:present(refusalDelivery), "the refusal packet is accepted")
  Assert.equal(lastTimeline:safariBalls(), 1, "admission holds the last ball presented")
  local lastDropMessage = nil
  for _ = 1, 900 do
    advance(lastTimeline, TICK)
    if lastTimeline:safariBalls() == 0 then
      lastDropMessage = lastTimeline:message()
      break
    end
  end
  Assert.equal(lastTimeline:safariBalls(), 0, "the refused throw spends the last ball")
  Assert.isTrue(
    tostring(lastDropMessage):find("Safari Ball", 1, true) == nil,
    "the last ball drops before the refusal line prints"
  )
  local sawNoRoom = false
  for _ = 1, 300 do
    advance(lastTimeline, TICK)
    local message = lastTimeline:message()
    if message:find("no room left in the PC", 1, true) ~= nil then
      sawNoRoom = true
    end
    if lastTimeline:messageActive() then
      lastTimeline:ack()
    end
  end
  Assert.isTrue(sawNoRoom, "the full-storage throw prints the native no-room line")
  Assert.equal(lastTimeline:safariBalls(), 0, "zero stays presented after the spend settles")
end

-- Recording native-effect collaborator whose occurrences stay active
-- for a fixed number of status polls, so cue ordering against the
-- reaction narration is observable tick by tick.
---@param delayPolls integer polls each started occurrence stays active
---@return table recording collaborator with its ordered starts
local function recordingEffects(delayPolls)
  local rec = { starts = {} }
  function rec.start(cue)
    rec.starts[#rec.starts + 1] = cue
    return { polls = 0 }
  end
  function rec.status(handle)
    handle.polls = handle.polls + 1
    if handle.polls <= delayPolls then
      return "active"
    end
    return "complete"
  end
  function rec.cancel(handle)
    handle.polls = 9999
    return true
  end
  function rec.retire(_)
    return true
  end
  return rec
end

---@param timeline table cue player under test driving
---@param kind string safari throw event kind under test driving
---@param temp integer consumed residue behind the throw
---@param sequence integer event sequence under test driving
---@param packetId integer packet identity under test driving
---@return table the accepted delivery packet
local function safariThrowDelivery(timeline, kind, temp, sequence, packetId)
  local thrown = event(kind, { combatant = 1, safariTemp = temp }, { [1] = 52, [3] = 57 })
  thrown.sequence = sequence
  local after = openingView()
  after.playerName = "GOLD"
  after.safariBalls = 30
  local delivery = packet(packetId, { thrown }, after)
  delivery.before.playerName = "GOLD"
  delivery.before.safariBalls = 30
  Assert.isTrue(timeline:present(delivery), "the safari throw packet is accepted")
  return delivery
end

-- Drains one full wild opening so the safari throw runs behind a
-- settled mid-battle presentation.
---@param timeline table cue player under test driving
local function drainSafariOpening(timeline)
  for _ = 1, 3000 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    if timeline:settled() then
      return
    end
  end
  error("the opening never settles", 0)
end

-- Bait rides its full source sequence: the throw line, the trainer
-- windup and projectile flight, the landed sprite with its impact
-- voice, the foe's happy then eating roots, and only then the
-- residue reaction line. The zero-residue branch repeats the same
-- visual order behind its busy-eating line, a redelivery starts no
-- second throw or root, and the presented ball stock never moves.
function T.safari_bait_throws_its_projectile_and_pictures_both_reactions_before_the_reaction_line()
  local sounds = sink()
  local fx = recordingEffects(3)
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = fx,
  })
  local opening = openingView()
  opening.playerName = "GOLD"
  opening.safariBalls = 30
  timeline:reset(opening)
  timeline:intro(opening, true)
  drainSafariOpening(timeline)
  fx.starts = {}
  timeline:takeBallParticleStarts()

  local function runThrow(temp, sequence, packetId, reactionText)
    local delivery = safariThrowDelivery(timeline, "safari_throw_bait", temp, sequence, packetId)
    local heardFrom = #sounds.played
    local startsFrom = #fx.starts
    local flightTick, landedTick, reactionTick, throwLine = nil, nil, nil, nil
    local startTicks = {}
    local particleStarts = 0
    for tick = 1, 3000 do
      advance(timeline, TICK)
      if timeline:messageActive() then
        timeline:ack()
      end
      particleStarts = particleStarts + #timeline:takeBallParticleStarts()
      local presentation = timeline:openingPresentation()
      local ball = presentation and presentation.ballThrow or nil
      if type(ball) == "table" and ball.visible == true and type(ball.drawableKey) == "string" then
        if flightTick == nil and ball.drawableKey:find("safari-projectile:bait:flight:", 1, true) ~= nil then
          flightTick = tick
        end
        if landedTick == nil and ball.drawableKey:find("safari-projectile:bait:landed:", 1, true) ~= nil then
          landedTick = tick
        end
      end
      while #fx.starts > startsFrom + #startTicks do
        startTicks[#startTicks + 1] = tick
      end
      local message = timeline:message()
      if message:find("threw some Bait", 1, true) ~= nil then
        throwLine = message
      end
      if reactionTick == nil and message:find(reactionText, 1, true) ~= nil then
        reactionTick = tick
      end
      if timeline:settled() then
        break
      end
    end
    Assert.equal(
      throwLine,
      "GOLD threw some Bait at the FOE!",
      "the throw line takes the trainer name then the foe nickname, never a possessive ally name"
    )
    Assert.isTrue(timeline:settled(), "the bait sequence drains to rest")
    Assert.notNil(flightTick, "the bait projectile flies through its flight cells")
    Assert.notNil(landedTick, "the bait projectile lands on its landed cells")
    Assert.equal(#fx.starts - startsFrom, 2, "bait pictures exactly its two reaction roots")
    local happy = fx.starts[startsFrom + 1]
    local eating = fx.starts[startsFrom + 2]
    Assert.equal(happy.effectKey, "BATTLE_ANIMATION_HAPPY", "the first bait root is the foe happy root")
    Assert.equal(eating.effectKey, "BATTLE_ANIMATION_EATING", "the second bait root is the foe eating root")
    for _, started in ipairs({ happy, eating }) do
      local topology = started.request.playback.topology
      Assert.equal(topology.attacker.combatant, 3, "each bait root pictures the foe as its subject")
      Assert.equal(topology.defender.combatant, 3, "each bait root faces the same foe")
    end
    Assert.isTrue(flightTick < landedTick, "the bait projectile lands after its flight")
    Assert.isTrue(landedTick < startTicks[1], "the happy root waits for the landed projectile")
    Assert.isTrue(startTicks[1] < startTicks[2], "the eating root follows the happy root")
    Assert.notNil(reactionTick, "the residue reaction line prints")
    Assert.isTrue(startTicks[2] < reactionTick, "the reaction line waits for both roots to complete")
    local throwVoices, landingVoices = 0, nil
    for index = heardFrom + 1, #sounds.played do
      local cue = sounds.played[index]
      if type(cue) == "table" and cue.symbol == "SEQ_SE_DP_NAGERU" then
        throwVoices = throwVoices + 1
      end
      if type(cue) == "table" and cue.symbol == "SEQ_SE_DP_W202B" then
        landingVoices = cue
      end
    end
    Assert.equal(throwVoices, 1, "the bait throw voices its release sound once")
    Assert.isNil(landingVoices, "bait never voices the mud impact sound")
    Assert.equal(particleStarts, 0, "the bait projectile bursts no capture particles")
    local presentation = timeline:openingPresentation()
    local ball = presentation and presentation.ballThrow or nil
    Assert.isTrue(type(ball) ~= "table" or ball.visible ~= true, "the bait projectile retires after landing")
    Assert.equal(timeline:safariBalls(), 30, "throwing bait spends no ball")
    return delivery
  end

  local delivery = runThrow(1, 1, 1, "is eating!")
  runThrow(0, 2, 2, "is busy eating!")
  Assert.isFalse(timeline:present(delivery), "the same bait delivery is rejected")
  local startsBefore = #fx.starts
  for _ = 1, 300 do
    advance(timeline, TICK)
  end
  Assert.equal(#fx.starts, startsBefore, "a redelivered bait starts no second throw or root")
  Assert.equal(timeline:safariBalls(), 30, "the presented stock stays full through bait and redelivery")
end

-- Mud rides the same skeleton with its own projectile: the flight
-- and landed cells are the mud sprite, one angry root pictures the
-- foe, the bait-only impact voice never sounds, and the reaction
-- line (or its beside-itself branch) follows the root.
function T.safari_mud_throws_its_projectile_and_pictures_angry_before_the_reaction_line()
  local sounds = sink()
  local fx = recordingEffects(3)
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = fx,
  })
  local opening = openingView()
  opening.playerName = "GOLD"
  opening.safariBalls = 30
  timeline:reset(opening)
  timeline:intro(opening, true)
  drainSafariOpening(timeline)
  fx.starts = {}
  timeline:takeBallParticleStarts()

  local function runThrow(temp, sequence, packetId, reactionText)
    safariThrowDelivery(timeline, "safari_throw_rock", temp, sequence, packetId)
    local heardFrom = #sounds.played
    local startsFrom = #fx.starts
    local flightTick, landedTick, reactionTick = nil, nil, nil
    local startTicks = {}
    local particleStarts = 0
    for tick = 1, 3000 do
      advance(timeline, TICK)
      if timeline:messageActive() then
        timeline:ack()
      end
      particleStarts = particleStarts + #timeline:takeBallParticleStarts()
      local presentation = timeline:openingPresentation()
      local ball = presentation and presentation.ballThrow or nil
      if type(ball) == "table" and ball.visible == true and type(ball.drawableKey) == "string" then
        if flightTick == nil and ball.drawableKey:find("safari-projectile:mud:flight:", 1, true) ~= nil then
          flightTick = tick
        end
        if landedTick == nil and ball.drawableKey:find("safari-projectile:mud:landed:", 1, true) ~= nil then
          landedTick = tick
        end
      end
      while #fx.starts > startsFrom + #startTicks do
        startTicks[#startTicks + 1] = tick
      end
      if reactionTick == nil and timeline:message():find(reactionText, 1, true) ~= nil then
        reactionTick = tick
      end
      if timeline:settled() then
        break
      end
    end
    Assert.isTrue(timeline:settled(), "the mud sequence drains to rest")
    Assert.notNil(flightTick, "the mud projectile flies through its flight cells")
    Assert.notNil(landedTick, "the mud projectile lands on its landed cells")
    Assert.equal(#fx.starts - startsFrom, 1, "mud pictures exactly its one reaction root")
    local angry = fx.starts[startsFrom + 1]
    Assert.equal(angry.effectKey, "BATTLE_ANIMATION_ANGRY", "the mud root is the foe angry root")
    local topology = angry.request.playback.topology
    Assert.equal(topology.attacker.combatant, 3, "the mud root pictures the foe as its subject")
    Assert.equal(topology.defender.combatant, 3, "the mud root faces the same foe")
    Assert.isTrue(landedTick < startTicks[1], "the angry root waits for the landed projectile")
    Assert.notNil(reactionTick, "the residue reaction line prints")
    Assert.isTrue(startTicks[1] < reactionTick, "the reaction line waits for the angry root to complete")
    local throwVoices, landingVoices = 0, 0
    for index = heardFrom + 1, #sounds.played do
      local cue = sounds.played[index]
      if type(cue) == "table" and cue.symbol == "SEQ_SE_DP_NAGERU" then
        throwVoices = throwVoices + 1
      end
      if type(cue) == "table" and cue.symbol == "SEQ_SE_DP_W202B" then
        landingVoices = landingVoices + 1
        Assert.equal(cue.pan, 117, "the mud impact voices at the source pan")
      end
    end
    Assert.equal(throwVoices, 1, "the mud throw voices its release sound once")
    Assert.equal(landingVoices, 1, "mud voices its impact sound on landing")
    Assert.equal(particleStarts, 0, "the mud projectile bursts no capture particles")
    Assert.equal(timeline:safariBalls(), 30, "throwing mud spends no ball")
  end

  runThrow(1, 1, 1, "is angry!")
  runThrow(0, 2, 2, "beside itself")
end

-- The projectile clips play under the native NitroSystem animation
-- controller on the ball task's cadence (one sprite tick after each
-- mode step, never the trainer track's twice rate): binding starts at
-- the loop-start cell travelling forward for every mode, reverse
-- modes reflect at the far edge, loop modes reset to the loop start,
-- and non-loop modes clamp. Expected sequences below are traced tick
-- by tick from that controller with durations {1, 2, 1} and loop
-- start 1 for flight cells f0/f1/f2 (creation tick and frozen windup
-- show f1; the release tick's post-step tick advances to f2):
--   reverse_loop flight, release through impact:
--     f2 f2 f1 f1 f1 f1 f2 f2 f1 f1 f1 f1 f2 f2
--     (reflect at the far edge dwells on f2; reaching below the loop
--     start resets to f1 without ever showing f0)
--   forward_loop flight, release through impact:
--     f2 f1 f1 f2 f1 f1 f2 f1 f1 f2 f1 f1 f2 f1
-- The landed clips rebind and tick on the transition tick on the
-- same controller: the forward {2, 1} inherits the reverse_loop
-- flight's backward direction at the bind, starts at l1, and its
-- post-bind tick shows l0, where the non-loop sequence clamps
-- inactive, so all seventeen ticks show l0; reverse {2, 1, 3} from
-- loop start 1 shows l2 six times, l1 once, then l0 clamped
-- inactive. Both visual draws ride the launch stream
-- in native order: creation direction (bound 2) at admission, then
-- the arc step-zero spin (bound 20) on the release tick.
function T.safari_projectile_clips_play_their_source_modes_and_draw_in_creation_order()
  local function frames(key, durations)
    local out = {}
    for index, duration in ipairs(durations) do
      out[index] = { drawableKey = "safari-projectile:bait:" .. key .. ":" .. (index - 1), durationTicks = duration }
    end
    return out
  end
  local bounds = {}
  local providerCalls = 0
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    sound = function(_) end,
    effects = recordingEffects(3),
    safariProjectile = function(_)
      providerCalls = providerCalls + 1
      if providerCalls == 1 then
        return {
          flight = { playMode = "reverse_loop", loopStartFrameIdx = 1, frames = frames("flight", { 1, 2, 1 }) },
          landed = { playMode = "forward", loopStartFrameIdx = 0, frames = frames("landed", { 2, 1 }) },
        }
      end
      return {
        flight = { playMode = "forward_loop", loopStartFrameIdx = 1, frames = frames("flight", { 1, 2, 1 }) },
        landed = { playMode = "reverse", loopStartFrameIdx = 1, frames = frames("landed", { 2, 1, 3 }) },
      }
    end,
    visualRandom = function(bound)
      bounds[#bounds + 1] = bound
      return bound == 20 and 7 or 0
    end,
  })
  local opening = openingView()
  opening.playerName = "GOLD"
  opening.safariBalls = 30
  timeline:reset(opening)
  timeline:intro(opening, true)
  drainSafariOpening(timeline)

  local function runThrow(sequence, packetId, expectedFlight, expectedLanded)
    safariThrowDelivery(timeline, "safari_throw_bait", 1, sequence, packetId)
    local drawsBefore = #bounds
    local flightKeys, landedKeys, windupKeys = {}, {}, {}
    local creationPosition, handPosition = nil, nil
    local firstRotation, boundsAtFirstVisible, boundsAtRelease = nil, nil, nil
    local spinning = false
    for _ = 1, 3000 do
      advance(timeline, TICK)
      if timeline:messageActive() then
        timeline:ack()
      end
      local presentation = timeline:openingPresentation()
      local ball = presentation and presentation.ballThrow or nil
      if type(ball) == "table" and ball.visible == true and type(ball.drawableKey) == "string" then
        local isFlight = ball.drawableKey:find("flight", 1, true) ~= nil
        if isFlight and ball.rotation ~= 0 then
          if firstRotation == nil then
            firstRotation = ball.rotation
            boundsAtRelease = #bounds - drawsBefore
          end
          spinning = true
        end
        if spinning then
          if isFlight then
            flightKeys[#flightKeys + 1] = ball.drawableKey
          else
            landedKeys[#landedKeys + 1] = ball.drawableKey
          end
        elseif isFlight then
          if boundsAtFirstVisible == nil then
            boundsAtFirstVisible = #bounds - drawsBefore
            creationPosition = { ball.x, ball.y }
          elseif handPosition == nil then
            handPosition = { ball.x, ball.y }
          end
          windupKeys[#windupKeys + 1] = ball.drawableKey
        end
      end
      if timeline:settled() then
        break
      end
    end
    Assert.isTrue(timeline:settled(), "the mode probe throw drains")
    Assert.equal(boundsAtFirstVisible, 1, "the creation direction draw lands at admission, before the windup")
    Assert.equal(boundsAtRelease, 2, "the step-zero spin draw lands on the release tick")
    Assert.equal(firstRotation, 8192, "the initial spin publishes on the release tick")
    Assert.deepEqual(
      creationPosition,
      { 64, 112 },
      "the creation tick presents the created sprite at its start position"
    )
    Assert.deepEqual(handPosition, { 64, 240 }, "the next tick follows the trainer hand offset")
    Assert.isTrue(#windupKeys > 0, "the created projectile shows through the windup")
    for _, key in ipairs(windupKeys) do
      Assert.equal(key, "safari-projectile:bait:flight:1", "the windup holds the bound loop-start cell")
    end
    Assert.deepEqual(flightKeys, expectedFlight, "every spinning tick shows the traced flight cell")
    Assert.deepEqual(landedKeys, expectedLanded, "every landed tick shows the traced landed cell")
  end

  local function cells(key, indices)
    local out = {}
    for index, cell in ipairs(indices) do
      out[index] = "safari-projectile:bait:" .. key .. ":" .. cell
    end
    return out
  end
  local landedForward = cells("landed", { 0 })
  for _ = 1, 16 do
    landedForward[#landedForward + 1] = "safari-projectile:bait:landed:1"
  end
  runThrow(
    1,
    1,
    cells("flight", { 2, 2, 1, 1, 1, 1, 2, 2, 1, 1, 1, 1, 2, 2, 1, 1, 1, 1 }),
    landedForward
  )
  local landedReverse = cells("landed", { 2, 2, 2, 2, 2, 2, 1 })
  for _ = 1, 10 do
    landedReverse[#landedReverse + 1] = "safari-projectile:bait:landed:0"
  end
  runThrow(
    2,
    2,
    cells("flight", { 2, 1, 1, 2, 1, 1, 2, 1, 1, 2, 1, 1, 2, 1, 1, 2, 1, 1 }),
    landedReverse
  )
  Assert.deepEqual(bounds, { 2, 20, 2, 20 }, "each throw draws creation then spin from the launch stream")
end

-- Pending projectile art holds the throw at its source boundary: the
-- throw line may print, but no source tick reaches the windup, no
-- throw voice sounds, no actor publishes, and no reaction root starts
-- while the staged frames are unavailable. Once the probe admits the
-- art the same throw runs its full sequence exactly once.
function T.safari_throw_waits_for_pending_projectile_art_without_ticks_or_sound()
  local sounds = sink()
  local fx = recordingEffects(3)
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = fx,
  })
  local opening = openingView()
  opening.playerName = "GOLD"
  opening.safariBalls = 30
  timeline:reset(opening)
  timeline:intro(opening, true)
  drainSafariOpening(timeline)
  fx.starts = {}
  safariThrowDelivery(timeline, "safari_throw_bait", 1, 1, 1)
  local heardFrom = #sounds.played
  local function pendingProbe(key)
    return key:find("safari%-projectile", 1, false) == nil
  end
  for _ = 1, 200 do
    if timeline:messageActive() then
      timeline:ack()
    end
    timeline:update(TICK, pendingProbe)
  end
  for index = heardFrom + 1, #sounds.played do
    Assert.isTrue(
      sounds.played[index].symbol ~= "SEQ_SE_DP_NAGERU",
      "no throw voice sounds while the projectile art is pending"
    )
  end
  Assert.equal(#fx.starts, 0, "no reaction root starts while the projectile art is pending")
  local presentation = timeline:openingPresentation()
  local ball = presentation and presentation.ballThrow or nil
  Assert.isTrue(type(ball) ~= "table" or ball.visible ~= true, "no projectile actor publishes while art is pending")
  Assert.isFalse(timeline:settled(), "the pending throw keeps the launch unsettled")
  Assert.equal(timeline:safariBalls(), 30, "pending art spends no ball")

  for _ = 1, 3000 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the throw drains once its art admits")
  local throwVoices = 0
  for index = heardFrom + 1, #sounds.played do
    if sounds.played[index].symbol == "SEQ_SE_DP_NAGERU" then
      throwVoices = throwVoices + 1
    end
  end
  Assert.equal(throwVoices, 1, "the admitted throw voices its release exactly once")
  Assert.equal(#fx.starts, 2, "the admitted throw pictures both reaction roots")
  Assert.equal(timeline:safariBalls(), 30, "the drained throw spends no ball")
end

-- Art that never stages fails the throw admission with its semantic
-- projectile identity instead of silently narrating past the throw.
function T.safari_throw_without_staged_projectile_art_fails_its_admission()
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    safariProjectile = function(_)
      return nil
    end,
  })
  local opening = openingView()
  opening.playerName = "GOLD"
  opening.safariBalls = 30
  timeline:reset(opening)
  timeline:intro(opening, true)
  drainSafariOpening(timeline)
  local ok, failure = pcall(function()
    safariThrowDelivery(timeline, "safari_throw_bait", 1, 1, 1)
  end)
  Assert.isFalse(ok, "a throw without staged projectile art never admits")
  Assert.isTrue(
    tostring(failure):find("safari projectile bait art is staged", 1, true) ~= nil,
    "the failed admission names the missing bait projectile art: " .. tostring(failure)
  )
end

-- Disposing the launch mid-throw retires the projectile actor with
-- the opening presentation: no further sound, root, or actor tick
-- escapes the aborted throw.
function T.safari_throw_abort_on_dispose_retires_the_projectile_and_silences_the_launch()
  local sounds = sink()
  local fx = recordingEffects(3)
  local timeline = BattleTimeline.new({
    textSpeed = "fastest",
    sound = function(cue)
      sounds.sound(cue)
    end,
    effects = fx,
  })
  local opening = openingView()
  opening.playerName = "GOLD"
  opening.safariBalls = 30
  timeline:reset(opening)
  timeline:intro(opening, true)
  drainSafariOpening(timeline)
  fx.starts = {}
  safariThrowDelivery(timeline, "safari_throw_bait", 1, 1, 1)
  local sawFlight = false
  for _ = 1, 3000 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    local presentation = timeline:openingPresentation()
    local ball = presentation and presentation.ballThrow or nil
    if type(ball) == "table" and ball.visible == true and ball.drawableKey:find(":flight:", 1, true) ~= nil then
      sawFlight = true
      break
    end
  end
  Assert.isTrue(sawFlight, "the bait projectile is airborne before the abort")
  timeline:dispose()
  Assert.isNil(timeline:openingPresentation(), "disposing the launch retires the presented projectile actor")
  local heardAtDispose = #sounds.played
  local startsAtDispose = #fx.starts
  for _ = 1, 300 do
    timeline:update(TICK, function(_)
      return true
    end)
  end
  Assert.equal(#sounds.played, heardAtDispose, "no voice escapes the aborted throw")
  Assert.equal(#fx.starts, startsAtDispose, "no reaction root starts after the abort")
end

-- BtlCmd_ThrowPokeball in a trainer battle: the ball deflects, the target
-- never enters it, and msg_0197_00859 and 00860 follow the throw line.
function T.blocked_throw_prints_the_trainer_block_lines_and_keeps_the_target()
  local timeline = BattleTimeline.new({
    itemName = function(_)
      return "Poké Ball"
    end,
  })
  local view = openingView()
  view.playerName = "GOLD"
  timeline:reset(view)
  local after = openingView()
  after.playerName = "GOLD"
  local throw = event("throw", { ball = "POKE_BALL", blocked = true }, { [1] = 52, [3] = 57 })
  throw.actors = { { combatant = 1 } }
  throw.targets = { { combatant = 3 } }
  local delivery = packet(1, { throw }, after)
  delivery.before.playerName = "GOLD"
  Assert.isTrue(timeline:present(delivery), "the blocked throw is accepted")
  Assert.deepEqual(transcript(timeline, sink()), {
    "GOLD used one Poké Ball!",
    "The Trainer blocked the Ball!",
    "Don't be a thief!",
  }, "the deflected throw prints its three source lines")
  Assert.isTrue(battler(timeline:battlers(), 3).visible, "the trainer's Pokemon never enters the ball")
end

-- subscript_0012_UpdateStatStage wording with msg_0443 stat names.
function T.stage_changes_use_source_wording()
  local timeline = BattleTimeline.new({})
  timeline:reset(openingView())
  local rise = event("stage", { target = 1, stat = "specialAttack", before = 0, after = 2 }, { [1] = 52, [3] = 57 })
  local fall = event("stage", { target = 3, stat = "defense", before = 0, after = -1 }, { [1] = 52, [3] = 57 })
  fall.sequence = 2
  local capped = event("stage", { target = 1, stat = "speed", before = 6, after = 6 }, { [1] = 52, [3] = 57 })
  capped.sequence = 3
  Assert.isTrue(timeline:present(packet(1, { rise, fall, capped }, openingView())), "the stages are accepted")
  Assert.deepEqual(transcript(timeline, sink()), {
    "LEAD’s Sp. Atk sharply rose!",
    "The wild FOE’s Defense fell!",
    "LEAD’s Speed won’t go higher!",
  }, "stage lines follow the source table")
end

-- Retail mid-battle switches onto the follower (Task_FollowMonSendOut)
-- ride no ball, seal, or ball sound: the mon appears with its cry only.
function T.follower_switch_in_rides_no_ball_and_slides_home()
  local timeline = BattleTimeline.new({})
  local before = openingView()
  before.followMonSlot = 1
  before.own[1].slot = 0
  timeline:reset(before)
  local after = openingView()
  after.followMonSlot = 1
  after.own = {
    {
      combatant = 2,
      participant = 2,
      side = 1,
      controller = "player",
      active = true,
      position = 1,
      activation = 2,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "FOLLOWER",
      level = 20,
      ballKey = "POKE_BALL",
      slot = 1,
      selector = "back",
      portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false, "back"),
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 8000,
    },
  }
  local switch = event("switch", { from = 1, incoming = 2 }, { [1] = 52, [3] = 57 })
  Assert.isTrue(timeline:present(packet(1, { switch }, after)), "the follower switch is accepted")
  Assert.isTrue(
    type(BattleAudio.SINK_SOUNDS.followerSlide) == "string",
    "the follower slide has its staged switch sound"
  )
  local seenReveal = false
  local ballSounds, seals, slideSounds = 0, 0, 0
  for _, cue in ipairs(timeline._queue) do
    if cue.kind == "sound" and type(cue.cue) == "table" then
      if cue.cue.symbol == BattleAudio.SINK_SOUNDS.ballOpen then
        ballSounds = ballSounds + 1
      end
      if cue.cue.symbol == BattleAudio.SINK_SOUNDS.followerSlide then
        slideSounds = slideSounds + 1
        Assert.equal(cue.cue.pan, BattleAudio.SIDE_PAN.player, "the slide switch sound voices on the player side")
      end
    end
    if cue.kind == "ball-particles" and cue.effect == "seal" then
      seals = seals + 1
    end
    if cue.kind == "reveal" and cue.combatant == 2 then
      seenReveal = true
      Assert.equal(
        cue.duration,
        BattleTimelineCore.FOLLOW_SLIDE_TICKS,
        "the follower slides home over the source 20 ticks with no ball-color poof"
      )
    end
  end
  Assert.isTrue(seenReveal, "the follower switch-in reveals its battler")
  Assert.equal(ballSounds, 1, "only the departed mon's recall voices the ball: none for the follower")
  Assert.equal(slideSounds, 1, "the anim-41 slide voices its switch sound once")
  Assert.equal(seals, 0, "no seal sparkle starts for the follower switch-in")
  -- Task_FollowMonSlideIn/SendOut places the follower full-size at once
  -- and slides it from the source offscreen edge with move anim 41 before
  -- its cry (battle_controller_opponent.c, battle_anim_funcs.c
  -- BattleAnimFunc_MoveBattlerOffscreen with toHome 1 over 20 ticks):
  -- hiding it for a vanish-length pop, or hopping it vertically,
  -- contradicts the source, which slides it horizontally with no fade.
  local reveal = nil
  for _, cue in ipairs(timeline._queue) do
    if cue.kind == "reveal" and cue.combatant == 2 then
      reveal = cue
    end
  end
  Assert.notNil(reveal, "the follower switch-in reveals its battler")
  Assert.equal(reveal.slideOffset, -144, "the solo follower starts 144 px left of its spot (offscreen -80 to home 64)")
  local seenVisibleEarly = false
  local seenTravel = false
  local revealTicks = 0
  local revealDone = false
  for _ = 1, 1000 do
    advance(timeline, TICK)
    if timeline._active == reveal then
      revealTicks = revealTicks + 1
      local shown = battler(timeline:battlers(), 2)
      if revealTicks <= 2 and shown.visible == true then
        seenVisibleEarly = true
      end
      if type(shown.pictureXOffset) == "number" and shown.pictureXOffset < 0 then
        seenTravel = true
      end
    elseif revealTicks > 0 and timeline._active ~= reveal then
      revealDone = true
      break
    end
  end
  Assert.isTrue(revealDone, "the follower reveal completes")
  Assert.isTrue(seenVisibleEarly, "the follower shows at once instead of hiding for a pop")
  Assert.isTrue(seenTravel, "the follower travels horizontally toward its spot")
  local shown = battler(timeline:battlers(), 2)
  Assert.isTrue(shown.visible == true, "the follower stays out after its slide")
  Assert.isNil(shown.pictureXOffset, "the slide settles exactly on its row")
  Assert.isTrue(reveal.animStarted == true, "the follower still starts its animation with its reveal")
  -- The cry voices after the default species delay through the
  -- side-channel countdown, even past the short slide reveal.
  for _ = 1, 8 do
    advance(timeline, TICK)
  end
  local cried = false
  for _, cue in ipairs(timeline:drainSounds()) do
    if type(cue) == "table" and cue.kind == "cry" and cue.species == "EEVEE" and not cue.foe then
      cried = true
    end
  end
  Assert.isTrue(cried, "the follower still cries after its delay")
end

-- Drains one full wild opening so later packets run behind a settled
-- mid-battle presentation: the trainer has left and every box has slid in.
---@param timeline table cue player under test driving
local function drainOpening(timeline)
  for _ = 1, 3000 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    if timeline:settled() then
      return
    end
  end
  error("the opening never settles", 0)
end

-- The staged opening animation of a ball: the source's three cells (two
-- closed-ball frames and the 32x32 opened-halves cell).
---@return table<string, { drawableKey: string, durationTicks: integer }[]> synthetic opening records by ball key
local function ballOpenings()
  local frames = {}
  for index, duration in ipairs({ 10, 10, 50 }) do
    frames[index] = {
      drawableKey = "battle-ball-open:POKE_BALL:" .. tostring(index - 1),
      durationTicks = duration,
    }
  end
  return { POKE_BALL = { frames = frames } }
end

-- The staged ball throw animation: eight cells with the source's authored
-- durations (2,2,6,2,2,2,6,2).
local THROW_DURATIONS = { 2, 2, 6, 2, 2, 2, 6, 2 }

---@return table<string, { frames: { drawableKey: string, durationTicks: integer }[] }> throw cycles by ball key
local function ballThrowCycles()
  local frames = {}
  for index, duration in ipairs(THROW_DURATIONS) do
    frames[index] = {
      drawableKey = "battle-ball:POKE_BALL:" .. tostring(index - 1),
      durationTicks = duration,
    }
  end
  return { POKE_BALL = { frames = frames } }
end

-- The contiguous cell runs of one observed flight: a cell that stays on
-- screen over several ticks is one run, in source order.
---@param keys table<integer, string?> shown cell per flight tick
---@param ticks integer last observed flight tick
---@return { key: string, ticks: integer }[]
local function cellRuns(keys, ticks)
  local runs = {}
  for tick = 1, ticks do
    local key = assert(keys[tick], "the flashing ball stays on screen through its open tail")
    local run = runs[#runs]
    if run ~= nil and run.key == key then
      run.ticks = run.ticks + 1
    else
      runs[#runs + 1] = { key = key, ticks = 1 }
    end
  end
  return runs
end

-- A player reserve's own ball (kind 6/8/7) holds at the arc apex and
-- blends its palette white from four frames before it lands. RunThrowArc
-- reports the ball opened as the blend finishes, so the open phase is the
-- blend tail and no opening cell plays.
function T.mid_battle_send_out_flashes_the_ball_white_through_the_arc()
  local openings = ballOpenings()
  local cycles = ballThrowCycles()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    ballFadeColor = function(_)
      return 0
    end,
    ballOpening = function(ballKey)
      return openings[ballKey]
    end,
    ballThrow = function(ballKey)
      return cycles[ballKey]
    end,
  })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)
  drainOpening(timeline)
  timeline:takeBallParticleStarts()
  local after = openingView()
  after.own = {
    {
      combatant = 2,
      participant = 2,
      side = 1,
      controller = "player",
      active = true,
      position = 1,
      activation = 2,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "BACKUP",
      level = 20,
      ballKey = "POKE_BALL",
      slot = 1,
      selector = "back",
      portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false, "back"),
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 8000,
    },
  }
  local switch = event("switch", { from = 1, incoming = 2 }, { [1] = 52, [3] = 57 })
  Assert.isTrue(timeline:present(packet(1, { switch }, after)), "the mid-battle switch is accepted")
  -- The mode-5 recall stages its own ball first: drain it through its
  -- retirement before observing the send-out throw.
  do
    local sawRecall = false
    for _ = 1, 600 do
      if timeline:messageActive() then
        timeline:ack()
      end
      advance(timeline, TICK)
      timeline:takeBallParticleStarts()
      local ball = recallBallOf(timeline:openingPresentation(), 1)
      if type(ball) == "table" and ball.visible == true then
        sawRecall = true
      end
      if sawRecall and (type(ball) ~= "table" or ball.visible ~= true) then
        break
      end
    end
  end
  -- The send-out script prints its line and slides the party gauge before
  -- the throw, so advance to the first visible ball and then observe it
  -- frame by frame.
  local throwStart = nil
  local startX = nil
  for tick = 1, 600 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    local ball = timeline:openingPresentation().ballThrow
    if type(ball) == "table" and ball.visible == true then
      throwStart = tick
      startX = ball.x
      break
    end
  end
  Assert.notNil(throwStart, "the send-out throw starts after its script line")
  local arcTicks = BattleTimelineCore.THROW_ARC_TICKS + BattleTimelineCore.BALL_ARC_APEX_TICKS
  local openTicks = BattleTimelineCore.BALL_FLASHING_OPEN_TICKS
  -- The cue runs its first arc tick on the tick the ball appears, so the
  -- landing falls one loop tick before the nominal arc length.
  local landingTick = arcTicks - 1
  local openEndTick = landingTick + openTicks
  local xByTick, keysByTick, flashByTick, soundsByTick, startsByTick = {}, {}, {}, {}, {}
  local heard = #sounds.played
  for tick = 1, openEndTick do
    advance(timeline, TICK)
    local ball = timeline:openingPresentation().ballThrow
    if type(ball) == "table" and ball.visible == true then
      xByTick[tick] = ball.x
      keysByTick[tick] = ball.drawableKey
      flashByTick[tick] = ball.paletteFlash
    end
    soundsByTick[tick] = #sounds.played - heard
    heard = #sounds.played
    startsByTick[tick] = #timeline:takeBallParticleStarts()
  end
  Assert.equal(startX, 10, "the trainerless ball starts at the source hand spot")
  -- RunThrowArc skips its motion updates for four frames past the arc's
  -- midpoint, so the ball hangs at its apex instead of moving every tick.
  local heldTicks = 0
  for tick = 2, landingTick do
    if xByTick[tick] == xByTick[tick - 1] then
      heldTicks = heldTicks + 1
    end
  end
  Assert.equal(heldTicks, 4, "the player send-out arc holds four frames at its apex")
  -- The fixed-point arc truncates one pixel above the open spot, then the
  -- open tick snaps to the source target.
  Assert.equal(xByTick[landingTick], 63, "the last arc step lands one pixel above the open spot")
  Assert.equal(xByTick[landingTick + 1], 64, "the first open tick rests on the mon spot plus 32 pixels")
  -- A flashing kind never plays the opening sequence: the throw cycle
  -- keeps advancing through the whole flight and open tail, each cell for
  -- its own source duration.
  local runs = cellRuns(keysByTick, openEndTick - 1)
  Assert.isTrue(#runs >= 3, "the flight ticks the throw cycle through several cells")
  for index, run in ipairs(runs) do
    local cell = (index - 1) % #THROW_DURATIONS + 1
    Assert.equal(run.key, "battle-ball:POKE_BALL:" .. tostring(cell - 1), "the throw walks its cells in source order")
    local authored = THROW_DURATIONS[cell]
    if index == 1 or index == #runs then
      -- The observation window opens after the release showed its first
      -- cell and ends where the blend finishes, so both ends clip.
      Assert.isTrue(run.ticks <= authored, "a clipped cycle cell never overruns its source duration")
    else
      Assert.equal(run.ticks, authored, "cell " .. tostring(cell - 1) .. " keeps its source duration")
    end
  end
  Assert.isNil(keysByTick[openEndTick], "the ball hides where its blend ends")
  -- RunThrowArc starts the blend four frames before landing and ramps the
  -- source coefficient every tick until the cell is source white.
  local flashStart = landingTick - BattleTimelineCore.BALL_FLASH_LEAD_TICKS
  Assert.isNil(flashByTick[flashStart - 1], "no blend precedes the source flash start")
  Assert.equal(flashByTick[flashStart], 0, "the blend starts on the source flash tick")
  Assert.equal(flashByTick[landingTick], 8, "the ball is half white where the arc lands")
  Assert.equal(flashByTick[openEndTick - 1], BattleTimelineCore.BALL_FLASH_FULL, "the blend finishes white")
  for tick = flashStart + 1, openEndTick - 1 do
    Assert.isTrue(flashByTick[tick] > flashByTick[tick - 1], "the blend ramps until it is white")
  end
  -- The seal and the open sound start where the blend finishes; the
  -- flashing kinds start no burst stand-in.
  Assert.equal(soundsByTick[openEndTick], 1, "the ball open sound voices where the blend finishes")
  Assert.equal(startsByTick[openEndTick - 1] or 0, 0, "no seal precedes the open")
  Assert.equal(startsByTick[openEndTick], 1, "the seal starts with the open sound")
  Assert.equal(#timeline:takeBallParticleStarts(), 0, "the flashing ball starts no burst stand-in")
end

-- A foe reserve's own ball (kind 1/3/5) holds still in place for twelve
-- frames, then plays the source opening sequence: the closed cell shows
-- until RunThrowArc's sixth open step forces the 32x32 opened-halves cell
-- and starts the palette blend. No burst stand-in plays.
function T.mid_battle_foe_send_out_shows_the_source_open_cell_and_flash()
  local openings = ballOpenings()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(cue)
      sounds.sound(cue)
    end,
    ballFadeColor = function(_)
      return 0
    end,
    ballOpening = function(ballKey)
      return openings[ballKey]
    end,
  })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)
  drainOpening(timeline)
  timeline:takeBallParticleStarts()
  local after = openingView()
  after.foes = {
    {
      combatant = 5,
      participant = 5,
      side = 2,
      controller = "wild",
      active = true,
      hp = 57,
      maxHp = 57,
      species = "EEVEE",
      form = 0,
      name = "FOE2",
      level = 20,
      ballKey = "POKE_BALL",
      selector = "front",
      portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false),
    },
  }
  local switch = event("switch", { from = 3, incoming = 5 }, { [1] = 52, [5] = 57 })
  switch.sequence = 2
  Assert.isTrue(timeline:present(packet(2, { switch }, after)), "the mid-battle foe switch is accepted")
  -- The mode-5 recall stages its own ball first: drain it through its
  -- retirement before observing the send-out throw.
  do
    local sawRecall = false
    for _ = 1, 600 do
      if timeline:messageActive() then
        timeline:ack()
      end
      advance(timeline, TICK)
      timeline:takeBallParticleStarts()
      local ball = recallBallOf(timeline:openingPresentation(), 3)
      if type(ball) == "table" and ball.visible == true then
        sawRecall = true
      end
      if sawRecall and (type(ball) ~= "table" or ball.visible ~= true) then
        break
      end
    end
  end
  local throwStart = nil
  for tick = 1, 600 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    local ball = timeline:openingPresentation().ballThrow
    if type(ball) == "table" and ball.visible == true then
      throwStart = tick
      break
    end
  end
  Assert.notNil(throwStart, "the foe send-out opens after its script line")
  local arcTicks = BattleTimelineCore.BALL_IN_PLACE_ARC_TICKS
  local openTicks = BattleTimelineCore.THROW_OPEN_TICKS
  local eventTick = BattleTimelineCore.BALL_OPEN_SETUP_TICKS + BattleTimelineCore.BALL_OPEN_FLASH_TICKS
  -- The cue runs its first in-place tick on the tick the ball appears.
  local landingTick = arcTicks - 1
  local openEndTick = landingTick + openTicks
  local eventLoopTick = landingTick + eventTick
  local keysByTick, flashByTick, soundsByTick, startsByTick = {}, {}, {}, {}
  local heard = #sounds.played
  for tick = 1, openEndTick do
    advance(timeline, TICK)
    local ball = timeline:openingPresentation().ballThrow
    if type(ball) == "table" and ball.visible == true then
      keysByTick[tick] = ball.drawableKey
      flashByTick[tick] = ball.paletteFlash
    end
    soundsByTick[tick] = #sounds.played - heard
    heard = #sounds.played
    startsByTick[tick] = #timeline:takeBallParticleStarts()
  end
  -- The foe ball holds its source spot for RunThrowArc's twelve in-place
  -- frames, then the opening sequence runs.
  for tick = 1, landingTick do
    Assert.equal(keysByTick[tick], "battle-ball:POKE_BALL:0", "the in-place frames hold the closed throw cell")
  end
  Assert.equal(keysByTick[landingTick + 1], "battle-ball:POKE_BALL:0", "the first open setup tick keeps the throw cell")
  Assert.equal(keysByTick[landingTick + 2], "battle-ball-open:POKE_BALL:0", "SetAnim shows the opening cell")
  Assert.equal(
    keysByTick[eventLoopTick - 1],
    "battle-ball-open:POKE_BALL:0",
    "the opening cell holds until the forced step"
  )
  Assert.equal(
    keysByTick[eventLoopTick],
    "battle-ball-open:POKE_BALL:2",
    "the sixth open step forces the opened-halves cell"
  )
  Assert.equal(
    keysByTick[openEndTick - 1],
    "battle-ball-open:POKE_BALL:2",
    "the opened cell stays until the ball task ends"
  )
  Assert.isNil(keysByTick[openEndTick], "the ball hides where its task ends")
  -- The blend starts on the same forced step and ramps to source white,
  -- where it holds for the rest of the open.
  Assert.isNil(flashByTick[eventLoopTick - 1], "no blend precedes the source open")
  Assert.equal(flashByTick[eventLoopTick], 0, "the foe blend starts on its source open tick")
  Assert.isTrue(flashByTick[eventLoopTick + 1] > 0, "the foe blend ramps off its source open tick")
  for tick = eventLoopTick + 1, openEndTick - 1 do
    Assert.isTrue(flashByTick[tick] >= flashByTick[tick - 1], "the foe blend never recedes")
  end
  Assert.equal(flashByTick[openEndTick - 1], BattleTimelineCore.BALL_FLASH_FULL, "the blend stays white")
  -- The open sound and the seal start where the cell is forced.
  Assert.equal(soundsByTick[eventLoopTick], 1, "the ball open sound voices where the ball opens")
  Assert.equal(startsByTick[eventLoopTick - 1] or 0, 0, "no seal precedes the open")
  Assert.equal(startsByTick[eventLoopTick], 1, "the seal starts with the open sound")
  Assert.equal(#timeline:takeBallParticleStarts(), 0, "the foe open starts no burst stand-in")
end

-- Retail mid-battle send-outs fly their own ball with no trainer on
-- screen (Task_PokemonSendOut builds its BallThrow from the hand spot):
-- the player ball arcs from (10, 100) to the mon spot plus 32 pixels,
-- while the foe ball opens in place at its source spot (kinds 1/3/5).
function T.mid_battle_send_outs_fly_their_own_balls()
  -- The staged fade color stands in for the production ball inventory:
  -- without it every reveal degrades to the unfaded vanish.
  local timeline = BattleTimeline.new({
    ballFadeColor = function(_)
      return 0
    end,
  })
  local view = openingView()
  timeline:reset(view)
  timeline:intro(view, true)
  drainOpening(timeline)
  timeline:takeBallParticleStarts()
  local queued = #timeline._queue
  local after = openingView()
  after.own = {
    {
      combatant = 2,
      participant = 2,
      side = 1,
      controller = "player",
      active = true,
      position = 1,
      activation = 2,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "BACKUP",
      level = 20,
      ballKey = "POKE_BALL",
      slot = 1,
      selector = "back",
      portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false, "back"),
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 8000,
    },
  }
  local switch = event("switch", { from = 1, incoming = 2 }, { [1] = 52, [3] = 57 })
  Assert.isTrue(timeline:present(packet(1, { switch }, after)), "the mid-battle switch is accepted")
  local throws, reveals, waits = {}, {}, {}
  for index = queued + 1, #timeline._queue do
    local cue = timeline._queue[index]
    if cue.kind == "ball-throw" then
      throws[#throws + 1] = cue
    elseif cue.kind == "reveal" then
      reveals[#reveals + 1] = cue
    elseif cue.kind == "wait" then
      waits[#waits + 1] = cue
    end
  end
  Assert.equal(#throws, 1, "the mid-battle send-out throws its own ball with no trainer")
  Assert.isTrue(throws[1].trainerless == true, "no trainer tracks the mid-battle ball")
  Assert.isNil(throws[1].trainerSelector, "no backpic anchors the mid-battle ball")
  Assert.equal(throws[1].targetX, 64, "the mid-battle arc lands on the mon spot")
  Assert.equal(throws[1].targetY, 144, "the mid-battle arc lands 32 pixels below the mon anchor")
  Assert.equal(
    throws[1].nominalTicks,
    BattleTimelineCore.THROW_ARC_TICKS
      + BattleTimelineCore.BALL_ARC_APEX_TICKS
      + BattleTimelineCore.BALL_FLASHING_OPEN_TICKS,
    "the mid-battle arc runs the source arc, its apex hold, and the in-arc blend tail with no windup"
  )
  Assert.equal(#reveals, 1, "the mid-battle send-out reveals its battler")
  Assert.equal(reveals[1].duration, 25, "the mid-battle poof keeps its ball-color fade")
  -- The switch also holds the party gauge open and closed; the settle
  -- wait is the last hold before the box slides in.
  Assert.isTrue(#waits >= 1, "the mid-battle send-out settles")
  Assert.equal(waits[#waits].duration, 18, "the settle keeps WaitTime 72 minus the arc and the poof")
  drainOpening(timeline)
  local bursts = {}
  for _, start in ipairs(timeline:takeBallParticleStarts()) do
    if type(start) == "table" and start.effect == "burst" then
      bursts[#bursts + 1] = start
    end
  end
  Assert.equal(#bursts, 0, "the flashing mid-battle ball starts no burst stand-in")
  -- The foe send-out opens its own ball in place on the same mid-battle
  -- timeline: no trainer tracks it and it never arcs.
  local queued = #timeline._queue
  local after = openingView()
  after.own = {
    {
      combatant = 2,
      participant = 2,
      side = 1,
      controller = "player",
      active = true,
      position = 1,
      activation = 2,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "BACKUP",
      level = 20,
      ballKey = "POKE_BALL",
      slot = 1,
      selector = "back",
      portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false, "back"),
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
      experience = 8000,
    },
  }
  after.foes = {
    {
      combatant = 5,
      participant = 5,
      side = 2,
      controller = "wild",
      active = true,
      position = 3,
      activation = 5,
      hp = 57,
      maxHp = 57,
      species = "EEVEE",
      form = 0,
      name = "FOE2",
      level = 20,
      ballKey = "POKE_BALL",
      selector = "front",
      portraitSelector = MonCache.portraitSelector("EEVEE", 0, "male", false),
    },
  }
  local switch = event("switch", { from = 3, incoming = 5 }, { [1] = 52, [5] = 57 })
  switch.sequence = 2
  Assert.isTrue(timeline:present(packet(2, { switch }, after)), "the mid-battle foe switch is accepted")
  local throws, waits = {}, {}
  for index = queued + 1, #timeline._queue do
    local cue = timeline._queue[index]
    if cue.kind == "ball-throw" then
      throws[#throws + 1] = cue
    elseif cue.kind == "wait" then
      waits[#waits + 1] = cue
    end
  end
  Assert.equal(#throws, 1, "the foe send-out opens its own ball with no trainer")
  Assert.isTrue(throws[1].trainerless == true, "no trainer tracks the foe ball")
  Assert.isTrue(throws[1].openOnly == true, "the foe ball opens in place without an arc")
  Assert.equal(throws[1].targetX, 192, "the foe ball opens at its source spot")
  Assert.equal(throws[1].targetY, 86, "the foe ball opens at its source spot")
  Assert.equal(
    throws[1].nominalTicks,
    BattleTimelineCore.BALL_IN_PLACE_ARC_TICKS + BattleTimelineCore.THROW_OPEN_TICKS,
    "the foe open runs RunThrowArc's twelve in-place frames before its open"
  )
  -- The switch also holds the party gauge open and closed; the settle
  -- wait is the last hold before the box slides in.
  Assert.isTrue(#waits >= 1, "the foe send-out settles")
  Assert.equal(waits[#waits].duration, 17, "the settle keeps WaitTime 72 minus the open and the poof")
  drainOpening(timeline)
  local bursts = {}
  for _, start in ipairs(timeline:takeBallParticleStarts()) do
    if type(start) == "table" and start.effect == "burst" then
      bursts[#bursts + 1] = start
    end
  end
  Assert.equal(#bursts, 0, "the foe open starts no burst stand-in")
end

-- BallThrow_CaptureStateDrop lowers the opened ball 32 pixels over 10
-- ticks: the shakes, the click, and a break-out all play at the resting
-- spot, not the arc landing. BREAK_OUT then re-sends the target with its
-- capture ball (Task_PokemonSendOut with breakOut): the resting ball
-- opens again, then the seal, the ball sound, and the cry follow exactly
-- like a send-out.
function T.capture_throw_rests_then_breaks_free_with_the_capture_ball()
  local timeline = BattleTimeline.new({
    itemName = function(_)
      return "Great Ball"
    end,
    ballFadeColor = function(_)
      return 0
    end,
  })
  local view = openingView()
  view.playerName = "GOLD"
  timeline:reset(view)
  timeline:intro(view, true)
  drainOpening(timeline)
  local queued = #timeline._queue
  local after = openingView()
  after.playerName = "GOLD"
  local throw = event("throw", { ball = "GREAT_BALL" }, { [1] = 52, [3] = 57 })
  throw.actors = { { combatant = 1 } }
  throw.targets = { { combatant = 3 } }
  throw.sequence = 1
  Assert.isTrue(timeline:present(packet(1, { throw }, after)), "the throw is accepted")
  local drops = {}
  for index = queued + 1, #timeline._queue do
    local cue = timeline._queue[index]
    if cue.kind == "ball-flight" and cue.targetY == 88 then
      drops[#drops + 1] = cue
    end
  end
  Assert.equal(#drops, 1, "the opened ball falls to its resting spot")
  Assert.equal(drops[1].startX, 192, "the fall starts where the arc landed")
  Assert.equal(drops[1].startY, 56, "the fall starts where the arc landed")
  Assert.equal(drops[1].targetX, 192, "the fall drops straight down")
  Assert.equal(drops[1].targetY, 88, "the fall drops 32 pixels")
  drainOpening(timeline)
  local ball = timeline:openingPresentation().ballThrow
  Assert.notNil(ball, "the capture ball stays on screen")
  Assert.isTrue(ball.visible, "the resting ball stays visible through the shakes")
  Assert.equal(ball.x, 192, "the ball rests where it fell")
  -- Fixed-point truncation lands one pixel above the nominal spot with
  -- no snap (BattleAnimUtil_UpdateLinearMotion), matching the source.
  Assert.equal(ball.y, 87, "the ball rests where it fell")
  -- BREAK_OUT hijacks the send-out with mode 1 (ThrowArcAndOpen): the
  -- old capture ball stays two frames while the attempted ball holds
  -- in place for 12 ticks, then opens with the forced frame-2 white
  -- blend; the seal, the ball sound, and the cry follow from the open.
  -- No generic burst plays on this path (mode 5 owns the recall burst).
  timeline:takeBallParticleStarts()
  local queued = #timeline._queue
  local broke = event("broke_free", { shakes = 1 }, { [1] = 52, [3] = 57 })
  broke.sequence = 2
  broke.targets = { { combatant = 3 } }
  Assert.isTrue(
    timeline:present(packet(2, { broke }, after), { [2] = "Aargh! Almost had it!" }),
    "the break-out is accepted with its selected wording"
  )
  local opens, reveals = {}, {}
  for index = queued + 1, #timeline._queue do
    local cue = timeline._queue[index]
    if cue.kind == "ball-breakout-open" then
      opens[#opens + 1] = cue
    elseif cue.kind == "reveal" then
      reveals[#reveals + 1] = cue
    end
  end
  Assert.equal(#opens, 1, "the break-out re-opens the resting ball")
  Assert.equal(opens[1].ballKey, "GREAT_BALL", "the re-open plays the attempted ball")
  Assert.equal(opens[1].oldBallKey, "GREAT_BALL", "the overlapped ball is the capture ball")
  Assert.equal(opens[1].x, 192, "the re-open plays at the foe's source spot")
  Assert.equal(opens[1].y, 86, "the re-open plays at the foe's source spot")
  Assert.equal(#reveals, 1, "the break-out reveals its battler")
  Assert.isTrue(reveals[1].fadeColor ~= nil, "the re-open poofs with the capture ball's color")
  Assert.notNil(reveals[1].sendOutCry, "the re-open cries with the reveal")
  drainOpening(timeline)
  Assert.isTrue(timeline:settled(), "the break-out drains")
  Assert.isTrue(battler(timeline:battlers(), 3).visible, "the target comes back out")
  local ball = timeline:openingPresentation().ballThrow
  Assert.isFalse(ball.visible, "the re-opened ball hides behind the poof")
  local bursts, generics, seals = {}, {}, {}
  for _, start in ipairs(timeline:takeBallParticleStarts()) do
    if type(start) == "table" and start.effect == "burst" then
      bursts[#bursts + 1] = start
    end
    if type(start) == "table" and start.effect == "generic-burst" then
      generics[#generics + 1] = start
    end
    if type(start) == "table" and start.effect == "seal" then
      seals[#seals + 1] = start
    end
  end
  Assert.equal(#bursts, 0, "the re-open starts no ball-specific opening burst")
  Assert.equal(#generics, 0, "ordinary breakout never plays the mode-5 generic burst")
  Assert.equal(#seals, 1, "the re-open starts the capture ball's seal from the open")
  Assert.equal(seals[1].ballKey, "GREAT_BALL", "the seal rides the capture ball, not the origin ball")
end

-- A foe that arrives and leaves inside one packet has no endpoint record.
-- Its send-out still owns the event-time portrait, cry, motion, and ball.
function T.transient_foe_send_out_uses_its_arrival_record_for_every_cue()
  local sounds = sink()
  local motionSpecies = {}
  local fadeBalls = {}
  local timeline = BattleTimeline.new({
    sound = sounds.sound,
    motionFacts = function(species, foe)
      motionSpecies[#motionSpecies + 1] = { species = species, foe = foe }
      return { totalTicks = 20, cryDelay = 4 }
    end,
    ballFadeColor = function(ballKey)
      fadeBalls[#fadeBalls + 1] = ballKey
      return 0x1234
    end,
  })
  local before = openingView()
  before.foeTrainers = { { participant = 3, classKey = "YOUNGSTER", name = "WHITNEY" } }
  before.participants = { { participant = 3, side = 2, controller = "trainer:3" } }
  before.foes[1].controller = "trainer:3"
  timeline:reset(before)
  timeline:intro(before, false)
  local after = openingView()
  after.foeTrainers = before.foeTrainers
  after.participants = before.participants
  after.foes = {}
  local swap = event("switch", { from = 3, to = 5, position = 2 }, { [1] = 52 })
  swap.sequence = 2
  swap.cause = { kind = "switch" }
  swap.eventTime = {
    own = {},
    foes = {
      {
        combatant = 5,
        participant = 3,
        side = 2,
        controller = "trainer:3",
        active = true,
        position = 2,
        activation = 5,
        hp = 57,
        maxHp = 57,
        condition = "poison",
        species = "CASTFORM",
        form = 2,
        name = "TRANSIENT",
        level = 20,
        selector = "front",
        portraitSelector = MonCache.portraitSelector("CASTFORM", 2, "male", false),
        ballKey = "GREAT_BALL",
      },
    },
  }
  Assert.isTrue(timeline:present(packet(2, { swap }, after)), "the transient foe switch is accepted")
  local reveal = nil
  for _, cue in ipairs(timeline._queue) do
    if cue.kind == "reveal" and cue.combatant == 5 then
      reveal = cue
    end
  end
  Assert.notNil(reveal, "the transient arrival stages a reveal")
  local throws = 0
  for _, cue in ipairs(timeline._queue) do
    if cue.kind == "ball-throw" and cue.combatant == 5 then
      throws = throws + 1
      Assert.equal(cue.selector, "ball:GREAT_BALL", "the throw uses the transient arrival's ball")
      Assert.equal(cue.requiresImage, "battle-ball:GREAT_BALL:0", "the throw demands its exact ball leaf")
    elseif cue.kind == "trainer-exit" and cue.combatant == 5 then
      throws = throws + 1
      Assert.equal(cue.selector, "ball:GREAT_BALL", "the trainer exit uses the transient arrival's ball")
    end
  end
  Assert.equal(throws, 1, "the installed opening presents exactly one transient foe throw")
  Assert.equal(
    reveal.requiresImage,
    "mon:" .. swap.eventTime.foes[1].portraitSelector,
    "the reveal demands its arrival portrait"
  )
  Assert.notNil(reveal.sendOutCry, "the transient arrival carries a cry without an endpoint record")
  Assert.equal(reveal.sendOutCry.species, "CASTFORM", "the cry uses the arrival species")
  Assert.equal(reveal.sendOutCry.form, 2, "the cry uses the arrival form")
  Assert.isTrue(reveal.sendOutCry.foe, "the transient cry uses the foe voice")
  local transientMotion = false
  for _, motion in ipairs(motionSpecies) do
    if motion.species == "CASTFORM" and motion.foe == true then
      transientMotion = true
    end
  end
  Assert.isTrue(transientMotion, "motion facts resolve from the transient arrival identity")
  Assert.isTrue(#fadeBalls >= 2, "the opening and switch resolve their poof balls")
  Assert.deepEqual(
    { fadeBalls[#fadeBalls - 1], fadeBalls[#fadeBalls] },
    { "POKE_BALL", "GREAT_BALL" },
    "the recall and arrival poofs use their respective event-time balls"
  )
  local sawArrival = false
  for _ = 1, 600 do
    if timeline:messageActive() then
      timeline:ack()
    end
    advance(timeline, TICK)
    local shown = timeline:_shown(5)
    if shown ~= nil and shown.visible then
      sawArrival = true
      Assert.equal(shown.condition, "poison", "the transient reveal keeps its major status")
      Assert.equal(shown.form, 2, "the transient reveal keeps its arrival form")
      Assert.equal(shown.ballKey, "GREAT_BALL", "the transient reveal keeps its ball")
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(sawArrival, "the transient foe is visibly revealed")
  Assert.equal(sounds.countCry("CASTFORM", true), 1, "the transient foe cries once")
end

-- A passed confusion check narrates and animates before the move it
-- gates, whatever action identities the kernel stamped: the gate shares
-- the move's group, and the split-identity shape (announcement, gate,
-- strike) reorders the gate ahead of the announcement.
function T.confused_gate_precedes_the_move_it_gates()
  local function gateEvent(sequence, actionId)
    return {
      sequence = sequence,
      kind = "status-gate",
      cause = { kind = "status-gate", combatant = 1 },
      audience = "public",
      actionId = actionId,
      actors = { { combatant = 1, activation = 1 } },
      targets = { { combatant = 1, activation = 1 } },
      payload = { combatant = 1, key = "confusion", outcome = "passed" },
      presentation = {
        operation = {
          kind = "status-gate",
          subject = { combatant = 1, activation = 1 },
          source = { kind = "system", key = "status-gate" },
          condition = "confusion",
          outcome = "passed",
        },
      },
      after = { hp = { [1] = 52, [3] = 57 }, combatants = { [1] = checkpoint(1, 52), [3] = checkpoint(3, 57) } },
    }
  end
  local function usedEvent(sequence, actionId)
    return {
      sequence = sequence,
      kind = "move-used",
      cause = { kind = "move", key = "TACKLE" },
      audience = "public",
      actionId = actionId,
      actors = { { combatant = 1, activation = 1 } },
      targets = { { combatant = 3, activation = 3 } },
      move = { selected = "TACKLE", executed = "TACKLE", phase = "direct" },
      payload = { user = 1 },
      presentation = {
        execution = {
          selectedMove = "TACKLE",
          executedMove = "TACKLE",
          moment = "use",
          branch = "default",
          attacker = { combatant = 1, activation = 1 },
          defender = { combatant = 3, activation = 3 },
          targets = { { combatant = 3, activation = 3 } },
          damage = 0,
          power = 35,
          friendship = 70,
          hitOrdinal = 1,
          hitCount = 1,
          hitCycle = 1,
        },
      },
      after = { hp = { [1] = 52, [3] = 57 }, combatants = { [1] = checkpoint(1, 52), [3] = checkpoint(3, 57) } },
    }
  end
  local function struckEvent(sequence, actionId)
    return {
      sequence = sequence,
      kind = "struck",
      cause = { kind = "move", key = "TACKLE" },
      audience = "public",
      actionId = actionId,
      actors = { { combatant = 1, activation = 1 } },
      targets = { { combatant = 3, activation = 3 } },
      move = { selected = "TACKLE", executed = "TACKLE", phase = "direct" },
      payload = { target = 3, hitIndex = 1, damage = 10, calculated = 10 },
      presentation = {
        execution = {
          selectedMove = "TACKLE",
          executedMove = "TACKLE",
          moment = "use",
          branch = "default",
          attacker = { combatant = 1, activation = 1 },
          defender = { combatant = 3, activation = 3 },
          targets = { { combatant = 3, activation = 3 } },
          damage = -10,
          power = 35,
          friendship = 70,
          hitOrdinal = 1,
          hitCount = 1,
          hitCycle = 1,
        },
      },
      after = { hp = { [1] = 52, [3] = 47 }, combatants = { [1] = checkpoint(1, 52), [3] = checkpoint(3, 47) } },
    }
  end
  local shapes = {
    {
      name = "shared action identity",
      events = function()
        return { gateEvent(1, 7), usedEvent(2, 7), struckEvent(3, 7) }
      end,
    },
    {
      name = "split action identities",
      events = function()
        return { usedEvent(1, 2), gateEvent(2, nil), struckEvent(3, 1) }
      end,
    },
  }
  for _, shape in ipairs(shapes) do
    local messageKeys = {}
    local started = {}
    local timeline = BattleTimeline.new({
      textSpeed = "fastest",
      effects = {
        start = function(cue)
          started[#started + 1] = cue.effectKey
          return { phase = "complete" }
        end,
        status = function(handle)
          return handle.phase
        end,
        cancel = function(handle)
          handle.phase = "cancelled"
          return true
        end,
      },
      messageText = function(_, key, substitutions)
        messageKeys[#messageKeys + 1] = key
        return key
      end,
    })
    timeline:reset(openingView())
    Assert.isTrue(timeline:present(packet(1, shape.events(), openingView())), shape.name .. " packet accepted")
    for _ = 1, 3000 do
      advance(timeline, TICK)
      if timeline:messageActive() then
        timeline:ack()
      end
      if timeline:settled() then
        break
      end
    end
    Assert.isTrue(timeline:settled(), shape.name .. " packet drains")
    local gateAt, useAt = nil, nil
    for index, key in ipairs(messageKeys) do
      if key == "battle/narration/status-gate/confused/own" and gateAt == nil then
        gateAt = index
      end
      if key == "battle/move-use/TACKLE/own" and useAt == nil then
        useAt = index
      end
    end
    Assert.notNil(gateAt, shape.name .. " narrates the confused gate")
    Assert.notNil(useAt, shape.name .. " narrates the move")
    Assert.isTrue(
      gateAt < useAt,
      shape.name .. " gate line precedes the move announcement: " .. table.concat(messageKeys, ",")
    )
    local confusedAt, tackleAt = nil, nil
    for index, key in ipairs(started) do
      if key == "BATTLE_ANIMATION_CONFUSED" and confusedAt == nil then
        confusedAt = index
      end
      if key == "TACKLE" and tackleAt == nil then
        tackleAt = index
      end
    end
    Assert.notNil(confusedAt, shape.name .. " plays the confused animation: " .. table.concat(started, ","))
    Assert.notNil(tackleAt, shape.name .. " plays the move animation: " .. table.concat(started, ","))
    Assert.isTrue(confusedAt < tackleAt, shape.name .. " confused animation precedes the move animation")
  end
end

-- The recalculated max HP from a level-up lands on its own cue boundary,
-- never at packet admission: admitting the turn packet leaves the shown
-- ceiling untouched until the level-up cues drain.
function T.level_up_max_hp_lands_on_its_cue_not_at_admission()
  local timeline = BattleTimeline.new({ textSpeed = "fastest" })
  timeline:reset(openingView())
  local statsBefore =
    { hp = 45, maxHp = 52, attack = 30, defense = 25, specialAttack = 30, specialDefense = 25, speed = 20 }
  local statsAfter =
    { hp = 58, maxHp = 58, attack = 32, defense = 26, specialAttack = 31, specialDefense = 27, speed = 22 }
  local events = {
    event("exp", {
      combatant = 1,
      gained = 1261,
      experienceBefore = 8000,
      experienceAfter = 9261,
      expSegments = { { level = 20, startExp = 8000, targetExp = 9261, fromPixels = 0, toPixels = 96 } },
      levelUps = { { level = 21, statsBefore = statsBefore, statsAfter = statsAfter } },
    }, { [1] = 52 }),
    event("stats", { combatant = 1, maxHpBefore = 52, maxHpAfter = 58 }, { [1] = 52 }),
  }
  events[1].sequence = 1
  events[2].sequence = 2
  Assert.isTrue(timeline:present(packet(1, events, openingView())), "the award packet is accepted")
  Assert.equal(battler(timeline:battlers(), 1).maxHp, 52, "admission leaves the shown ceiling at its pre-level value")
  for _ = 1, 3000 do
    advance(timeline, TICK)
    if timeline:levelUpStats() ~= nil then
      timeline:ack()
    elseif timeline:messageActive() then
      timeline:ack()
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the award packet drains")
  Assert.equal(battler(timeline:battlers(), 1).maxHp, 58, "the drained ceiling is the recalculated maximum")
  Assert.equal(battler(timeline:battlers(), 1).level, 21, "the drained level is the new level")
end

return { tests = T }
