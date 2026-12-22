-- Resumable in-battle reward work. Native anchor:
-- retail ROM Task_GetExp (per-recipient experience and
-- effort, level-up stat recalculation with active-data reload, ordered
-- learn prompts that suspend the battle until each decision is consumed).
-- Experience and effort land once when the work opens; learning then
-- suspends the battle recipient by recipient. Free slots fill silently,
-- full sets wait on an explicit replace/decline reply, stale replies hold
-- the same continuation with no new effects, and restoring from a copied
-- frame completes identically without ever awarding twice. Recipients that
-- gain a level join the evolution-eligibility set for the post-battle
-- owner; nothing evolves mid-battle and no live party is touched.

local BattleErrors = require("libs.battle.src.errors")
local Effort = require("libs.battle.src.gen4.Effort")
local Experience = require("libs.mons.src.gen4.Experience")
local Friendship = require("libs.mons.src.gen4.Friendship")
local LevelProgression = require("libs.mons.src.gen4.LevelProgression")
local MonStats = require("libs.mons.src.gen4.MonStats")

---@class Progression
local Progression = {}

local EV_STAT_KEYS = { "hp", "attack", "defense", "speed", "specialAttack", "specialDefense" }

---@param value unknown
---@return unknown
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@param value unknown
---@return boolean
local function isPositiveInt(value)
  return type(value) == "number" and value % 1 == 0 and value >= 1
end

---@param value unknown
---@return boolean
local function isNonNegativeInt(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0
end

---@param mon table<string, unknown>
---@return integer
local function currentHealth(mon)
  if type(mon.hp) == "number" then
    assert(mon.hp % 1 == 0 and mon.hp >= 0, "battle-owned health stays a non-negative integer")
    return mon.hp
  end
  local condition = mon.condition
  assert(type(condition) == "table", "reward work reads current health from the battle copy or its condition")
  assert(
    type(condition.currentHp) == "number" and condition.currentHp % 1 == 0 and condition.currentHp >= 0,
    "condition health stays a non-negative integer"
  )
  return condition.currentHp
end

---@param mon table<string, unknown>
---@param catalog table<string, unknown>
---@return integer
local function currentLevel(mon, catalog)
  local species = catalog:species(mon.species)
  return Experience.level(catalog:growthCurve(species.growthCurve), mon.experience)
end

---@param curve integer[] cumulative growth curve
---@param level integer displayed level owning the EXP bar segment
---@param experience integer total experience inside that level
---@return integer filled pixels in the native 96-pixel bar
local function experienceBarPixels(curve, level, experience)
  local lower = Experience.expFor(curve, level)
  local upper = Experience.expFor(curve, level + 1)
  return math.floor((experience - lower) * 96 / (upper - lower))
end

---@param mon table<string, unknown>
---@param move string
---@return boolean
local function knowsMove(mon, move)
  for _, entry in ipairs(mon.moves) do
    if type(entry) == "table" and entry.move == move then
      return true
    end
  end
  return false
end

---@param evAward table<string, unknown>
---@return table<string, integer>
local function normalizeEvAward(evAward)
  assert(type(evAward) == "table", "reward entries carry an effort award record")
  local normalized = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 }
  for key, value in pairs(evAward) do
    local known = false
    for _, stat in ipairs(EV_STAT_KEYS) do
      if key == stat then
        known = true
        break
      end
    end
    assert(known, "effort awards name only the six native stats")
    assert(isNonNegativeInt(value), "effort awards stay non-negative integers")
    normalized[key] = value
  end
  return normalized
end

---@param input table<string, unknown>
local function checkStartInput(input)
  assert(type(input) == "table", "reward work opens from an input record")
  assert(type(input.defeated) == "table", "reward work names the defeated entry")
  assert(isPositiveInt(input.defeated.combatant), "reward work names the defeated combatant")
  assert(isPositiveInt(input.defeated.activation), "reward work pins the defeated entry token")
  assert(type(input.entries) == "table", "reward work reads the recipient entry array")
  assert(input.catalog ~= nil, "reward work needs a catalog for levels, stats, and base power points")
  for index, entry in ipairs(input.entries) do
    assert(type(entry) == "table", "reward entries are records")
    assert(isPositiveInt(entry.combatant), "reward entry " .. index .. " names its combatant")
    assert(type(entry.mon) == "table", "reward entry " .. index .. " carries its battle-owned mon")
    assert(isNonNegativeInt(entry.expAward), "reward entry " .. index .. " carries a non-negative experience award")
    assert(type(entry.boosted) == "boolean", "reward entry " .. index .. " classifies traded experience")
    normalizeEvAward(entry.evAward)
  end
end

---@param mon table<string, unknown>
---@return table<string, { move: string, pp: integer, ppUps: integer }>
local function slotViews(mon)
  assert(type(mon.moves) == "table", "learning prompts read the move set")
  local views = {}
  for _, entry in ipairs(mon.moves) do
    assert(type(entry) == "table", "move slots are records")
    views[#views + 1] = { move = entry.move, pp = entry.pp, ppUps = entry.ppUps }
  end
  return views
end

-- Applies one retail faint companion (AdjustFriendshipOnBattleFaint)
-- to a settled knockout: the small penalty and mood drop, or the large
-- pair when the highest opposing level exceeds the fainted mon by
-- thirty levels or more. Levels derive through the reward catalog
-- growth curves; location-gated bonuses resolve at the launch map
-- section. Mons without numeric friendship or mood facts, and knockouts
-- with no opposing level, keep their history.
---@param playerMon table<string, unknown> fainted battle-owned mon under settlement
---@param foeMons table<integer, table<string, unknown>> opposing battle-owned mons under settlement
---@param location integer|nil native map section the battle resolves against
---@param catalog table<string, unknown> reward catalog carrying species growth curves
function Progression.applyFaintPenalty(playerMon, foeMons, location, catalog)
  assert(type(playerMon) == "table", "faint penalties read the fainted mon")
  assert(type(foeMons) == "table", "faint penalties read the opposing mons")
  assert(type(catalog) == "table", "faint penalties read the reward catalog")
  if type(playerMon.friendship) ~= "number" or type(playerMon.mood) ~= "number" then
    return
  end
  local function levelOf(mon)
    local species = catalog:species(assert(mon.species, "faint penalties read mon species"))
    local curve = catalog:growthCurve(assert(species.growthCurve, "faint penalties read the growth curve"))
    return Experience.level(curve, assert(mon.experience, "faint penalties read stored experience"))
  end
  local foeLevel = nil ---@type integer?
  for _, foe in ipairs(foeMons) do
    if type(foe) == "table" and type(foe.species) == "string" and type(foe.experience) == "number" then
      local level = levelOf(foe)
      if foeLevel == nil or level > foeLevel then
        foeLevel = level
      end
    end
  end
  if foeLevel == nil then
    return
  end
  local event = Friendship.faintEvent(levelOf(playerMon), foeLevel)
  local origin = playerMon.origin
  local egg = playerMon.egg
  local isEgg = playerMon.isEgg == true
  playerMon.friendship = Friendship.applyEvent({
    friendship = playerMon.friendship --[[@as integer]],
    ball = type(origin) == "table" and origin.ball or nil,
    eggLocation = type(egg) == "table" and egg.location or nil,
    heldBoost = playerMon.heldItem == Friendship.SOOTHE_BELL,
    isEgg = isEgg,
  }, event, location --[[@as integer|nil]])
  -- The source faint mood rides ApplyMonMoodModifier, which skips eggs
  -- like the friendship write above.
  if not isEgg then
    playerMon.mood =
      Friendship.applyMood(playerMon.mood --[[@as integer]], Friendship.MOOD_BY_EVENT[event] --[[@as integer]])
  end
end

-- Opens reward work for one knockout: experience and effort land exactly
-- once per eligible entry, levels resolve with ordered learning chances,
-- and living health tracks the recalculated maximum the way the source
-- stat recalculation does. The frame carries every cursor needed to
-- finish; the flow carries the detached battle-owned mons.
---@param input table<string, unknown>
---@return { flow: table<string, unknown>, frame: table<string, unknown> }
function Progression.start(input)
  checkStartInput(input)
  local catalog = input.catalog
  local mons = {}
  local recipients = {}
  local evolutionEligible = {}
  for index, entry in ipairs(input.entries) do
    local mon = copyValue(entry.mon)
    assert(type(mon) == "table", "reward entries detach their mon")
    local health = currentHealth(mon)
    local level = currentLevel(mon, catalog)
    local eligible = mon.isEgg ~= true and health > 0 and level < 100
    local applied = 0
    local crossed = {}
    local levelUps = {}
    local expSegments = {}
    local opportunities = {}
    local experienceBefore = mon.experience
    local maxHpBefore = MonStats.derive(mon, catalog).maxHp
    local maxHpAfter = maxHpBefore
    if eligible then
      mon.evs = Effort.apply(mon.evs, normalizeEvAward(entry.evAward), {
        fainted = false,
        isEgg = false,
        level = level,
      })
      local result = LevelProgression.award(mon, entry.expAward, catalog)
      mon = result.mon
      applied = entry.expAward
      crossed = result.crossedLevels
      opportunities = result.learningOpportunities
      maxHpAfter = result.maxHpAfter
      mon.hp = MonStats.adjustHpForMaxChange(maxHpBefore, maxHpAfter, health)
      -- Retail level-up companions (battle_command.c Task_GetExp): every
      -- crossed level resolves the GROW_LEVEL band in order with the
      -- shared bonuses at the launch map section, then the level mood, so
      -- later crossings re-tier on the running total. The launch section
      -- rides the reward input; without one the increment is skipped.
      local origin = mon.origin --[[@as table<string, unknown>?]]
      local egg = mon.egg --[[@as table<string, unknown>?]]
      local growMood = Friendship.MOOD_BY_EVENT[Friendship.EVENT.GROW_LEVEL]
      for _ in ipairs(crossed) do
        mon.friendship = Friendship.applyEvent({
          friendship = mon.friendship,
          ball = type(origin) == "table" and origin.ball or nil,
          eggLocation = type(egg) == "table" and egg.location or nil,
          heldBoost = mon.heldItem == Friendship.SOOTHE_BELL,
          isEgg = mon.isEgg == true,
        }, Friendship.EVENT.GROW_LEVEL, input.location --[[@as integer|nil]])
        mon.mood = Friendship.applyMood(mon.mood, growMood)
      end
      local species = catalog:species(mon.species)
      local curve = catalog:growthCurve(species.growthCurve)
      for _, crossedLevel in ipairs(crossed) do
        local beforeLevel = copyValue(mon)
        beforeLevel.experience = Experience.expFor(curve, crossedLevel - 1)
        local afterLevel = copyValue(mon)
        afterLevel.experience = Experience.expFor(curve, crossedLevel)
        levelUps[#levelUps + 1] = {
          level = crossedLevel,
          statsBefore = MonStats.derive(beforeLevel, catalog),
          statsAfter = MonStats.derive(afterLevel, catalog),
        }
      end
      local cursor = experienceBefore
      local cursorLevel = Experience.level(curve, cursor)
      for _, crossedLevel in ipairs(crossed) do
        local boundary = Experience.expFor(curve, crossedLevel)
        expSegments[#expSegments + 1] = {
          level = cursorLevel,
          startExp = cursor,
          targetExp = boundary,
          fromPixels = experienceBarPixels(curve, cursorLevel, cursor),
          toPixels = 96,
        }
        cursor = boundary
        cursorLevel = crossedLevel
      end
      -- STATE_GET_EXP_CHECK_LEARN_MOVE always returns to the gauge after
      -- a level-up, so an award landing exactly on a boundary still
      -- closes with an empty redraw segment.
      if cursor < mon.experience then
        expSegments[#expSegments + 1] = {
          level = cursorLevel,
          startExp = cursor,
          targetExp = mon.experience,
          fromPixels = experienceBarPixels(curve, cursorLevel, cursor),
          toPixels = experienceBarPixels(curve, cursorLevel, mon.experience),
        }
      elseif #crossed > 0 then
        expSegments[#expSegments + 1] =
          { level = cursorLevel, startExp = cursor, targetExp = cursor, fromPixels = 0, toPixels = 0 }
      end
      if #crossed > 0 then
        evolutionEligible[#evolutionEligible + 1] = entry.combatant
      end
    end
    mons[#mons + 1] = mon
    recipients[#recipients + 1] = {
      combatant = entry.combatant,
      monIndex = index,
      opportunities = opportunities,
      cursor = 1,
      touched = false,
      segmentCursor = 1,
      boosted = entry.boosted,
      expAward = applied,
      experienceBefore = experienceBefore,
      experienceAfter = mon.experience,
      crossedLevels = crossed,
      expSegments = expSegments,
      levelUps = levelUps,
      maxHpBefore = maxHpBefore,
      maxHpAfter = maxHpAfter,
    }
  end
  local defeated = { combatant = input.defeated.combatant, activation = input.defeated.activation }
  local flow = { mons = mons, catalog = catalog, evolutionEligible = evolutionEligible }
  local frame =
    { kind = "progression", defeated = defeated, recipients = recipients, recipientIndex = 1, pending = nil }
  return { flow = flow, frame = frame }
end

-- Retail learn-prompt stages (battle_command.c Task_GetExp): the full
-- set first asks whether to forget another move, the Yes answer opens
-- the move selection, and either the selection cancel or a No answer
-- asks whether to give up on the new move. Giving up declines and moves
-- on; refusing the give-up reprints the wants-to-learn line for the
-- same move. Free slots still fill silently without any prompt.
local STAGE_ASK_FORGET = "ask_forget"
local STAGE_SELECT = "select"
local STAGE_ASK_GIVE_UP = "ask_give_up"

---@param stage unknown learning stage under validation
---@return boolean valid true for the three retail prompt stages
local function isStage(stage)
  return stage == STAGE_ASK_FORGET or stage == STAGE_SELECT or stage == STAGE_ASK_GIVE_UP
end

---@param opportunity unknown
---@param what string
local function checkOpportunity(opportunity, what)
  assert(type(opportunity) == "table", what .. " carries learning chances")
  assert(isPositiveInt(opportunity.level), what .. " learning chances name their level")
  assert(type(opportunity.move) == "string" and opportunity.move ~= "", what .. " learning chances name a move")
end

--- Validates a reward frame without mutating it.
---@param frame table<string, unknown>
---@return table<string, unknown>
function Progression.validateFrame(frame)
  assert(type(frame) == "table", "reward frames are records")
  assert(frame.kind == "progression", "reward frames carry the progression identity")
  assert(type(frame.defeated) == "table", "reward frames name the defeated entry")
  assert(isPositiveInt(frame.defeated.combatant), "reward frames name the defeated combatant")
  assert(isPositiveInt(frame.defeated.activation), "reward frames pin the defeated entry token")
  assert(type(frame.recipients) == "table", "reward frames carry the recipient array")
  for index, recipient in ipairs(frame.recipients) do
    local what = "reward recipient " .. index
    assert(type(recipient) == "table", what .. " is a record")
    assert(isPositiveInt(recipient.combatant), what .. " names its combatant")
    assert(isPositiveInt(recipient.monIndex), what .. " names its battle-owned mon")
    assert(type(recipient.opportunities) == "table", what .. " carries learning chances")
    for _, opportunity in ipairs(recipient.opportunities) do
      checkOpportunity(opportunity, what)
    end
    assert(
      isPositiveInt(recipient.cursor) and recipient.cursor <= #recipient.opportunities + 1,
      what .. " names the learning cursor within its chances"
    )
    assert(type(recipient.touched) == "boolean", what .. " records whether its facts were reported")
    assert(
      isPositiveInt(recipient.segmentCursor) and recipient.segmentCursor <= #recipient.expSegments + 1,
      what .. " names the gauge cursor within its segments"
    )
    assert(type(recipient.boosted) == "boolean", what .. " records its traded-experience message")
    assert(isNonNegativeInt(recipient.expAward), what .. " records its landed experience")
    assert(isNonNegativeInt(recipient.experienceBefore), what .. " records its starting experience")
    assert(isNonNegativeInt(recipient.experienceAfter), what .. " records its ending experience")
    assert(type(recipient.crossedLevels) == "table", what .. " carries crossed levels")
    assert(type(recipient.expSegments) == "table", what .. " carries native EXP-bar segments")
    assert(type(recipient.levelUps) == "table", what .. " carries per-level stat snapshots")
    assert(#recipient.crossedLevels == #recipient.levelUps, what .. " aligns levels with stat snapshots")
    for levelIndex, level in ipairs(recipient.crossedLevels) do
      local levelUp = recipient.levelUps[levelIndex]
      assert(type(level) == "number" and level % 1 == 0 and level >= 2, what .. " names crossed levels")
      assert(type(levelUp) == "table" and levelUp.level == level, what .. " aligns each level snapshot")
      assert(type(levelUp.statsBefore) == "table", what .. " records previous-level stats")
      assert(type(levelUp.statsAfter) == "table", what .. " records new-level stats")
    end
    for segmentIndex, segment in ipairs(recipient.expSegments) do
      assert(type(segment) == "table", what .. " segment " .. segmentIndex .. " is a record")
      assert(isPositiveInt(segment.level), what .. " segments name the current level")
      assert(isNonNegativeInt(segment.startExp), what .. " segments name starting experience")
      assert(isNonNegativeInt(segment.targetExp), what .. " segments name target experience")
      assert(isNonNegativeInt(segment.fromPixels), what .. " segments name their starting bar pixel")
      assert(isNonNegativeInt(segment.toPixels), what .. " segments name their target bar pixel")
      assert(segment.fromPixels <= 96 and segment.toPixels <= 96, what .. " segments fit the native bar")
      assert(segment.fromPixels <= segment.toPixels, what .. " segments advance without reversing")
    end
    assert(isPositiveInt(recipient.maxHpBefore), what .. " records its previous maximum")
    assert(isPositiveInt(recipient.maxHpAfter), what .. " records its recalculated maximum")
  end
  assert(
    isPositiveInt(frame.recipientIndex) and frame.recipientIndex <= #frame.recipients + 1,
    "reward frames name the recipient cursor within their recipients"
  )
  if frame.pending ~= nil then
    assert(type(frame.pending) == "table", "reward prompts are records")
    assert(isPositiveInt(frame.pending.combatant), "reward prompts name their recipient")
    assert(type(frame.pending.move) == "string" and frame.pending.move ~= "", "reward prompts name a move")
    if frame.pending.stage ~= nil then
      assert(isStage(frame.pending.stage), "reward prompts name their retail stage")
    end
  end
  return frame
end

---@param flow table<string, unknown>
local function checkFlow(flow)
  assert(type(flow) == "table", "reward steps read the flow")
  assert(type(flow.mons) == "table", "reward steps read the battle-owned mons")
  assert(flow.catalog ~= nil, "reward steps need the flow catalog for base power points")
end

---@param recipient table<string, unknown>
---@return table<string, unknown>
local function copyRecipient(recipient)
  return {
    combatant = recipient.combatant,
    monIndex = recipient.monIndex,
    opportunities = recipient.opportunities,
    cursor = recipient.cursor,
    touched = recipient.touched,
    segmentCursor = recipient.segmentCursor,
    boosted = recipient.boosted,
    expAward = recipient.expAward,
    experienceBefore = recipient.experienceBefore,
    experienceAfter = recipient.experienceAfter,
    crossedLevels = copyValue(recipient.crossedLevels),
    expSegments = copyValue(recipient.expSegments),
    levelUps = copyValue(recipient.levelUps),
    maxHpBefore = recipient.maxHpBefore,
    maxHpAfter = recipient.maxHpAfter,
  }
end

---@param mon table<string, unknown>
---@param combatant integer
---@param move string
---@param stage string retail prompt stage behind the request
---@return table<string, unknown>
local function learningRequest(mon, combatant, move, stage)
  assert(isStage(stage), "learning prompts name their retail stage")
  local request = {
    kind = "learn_move",
    stage = stage,
    combatant = combatant,
    incomingMove = move,
  }
  if stage == STAGE_SELECT then
    request.currentMoves = slotViews(mon)
  end
  return request
end

--- Validates a matched learning reply against its prompt stage,
--- returning the decided action and, for replacements, the validated
--- zero-based slot. Anything else is a typed input error with no state
--- touched.
---@param reply table<string, unknown>
---@param stage string retail prompt stage behind the pending prompt
---@return string, integer?
local function checkReply(reply, stage)
  assert(isStage(stage), "learning replies answer a retail stage")
  local decision = reply.decision
  if stage == STAGE_SELECT then
    if decision ~= "replace" and decision ~= "cancel" then
      error(BattleErrors.input("move selections replace a slot or cancel", { decision = decision }))
    end
    assert(type(decision) == "string", "move selections replace a slot or cancel")
    if decision == "cancel" then
      return decision, nil
    end
    local slot = reply.slot
    if type(slot) ~= "number" or slot % 1 ~= 0 then
      error(BattleErrors.input("replacements name a zero-based move slot", { slot = slot }))
    end
    assert(type(slot) == "number", "replacement slots validate before use")
    return decision, slot
  end
  if decision ~= "yes" and decision ~= "no" then
    error(BattleErrors.input("yes-no prompts answer yes or no", { decision = decision, stage = stage }))
  end
  assert(type(decision) == "string", "yes-no prompts answer yes or no")
  return decision, nil
end

--- Advances reward work: reports each recipient facts once, fills free
--- slots silently, and otherwise walks one full-set opportunity through
--- the retail prompt stages (ask to forget, select, ask to give up)
--- until its decisions are consumed. A consumed decision lands exactly
--- once; a missing or mismatched reply holds the same continuation with
--- no new effects.
---@param flow table<string, unknown>
---@param frame table<string, unknown>
---@param reply table<string, unknown>?
---@return table<string, unknown>
function Progression.step(flow, frame, reply)
  checkFlow(flow)
  Progression.validateFrame(frame)
  local catalog = flow.catalog
  local recipients = {}
  for _, recipient in ipairs(frame.recipients) do
    recipients[#recipients + 1] = copyRecipient(recipient)
  end
  local defeated = { combatant = frame.defeated.combatant, activation = frame.defeated.activation }
  local events = {}
  local index = frame.recipientIndex
  local pending = nil
  if frame.pending ~= nil then
    pending = {
      combatant = frame.pending.combatant,
      move = frame.pending.move,
      stage = frame.pending.stage or STAGE_SELECT,
    }
    assert(isStage(pending.stage), "reward prompts resume their retail stage")
  end

  local function monFor(recipient)
    local mon = flow.mons[recipient.monIndex]
    assert(type(mon) == "table", "reward recipients name a battle-owned mon")
    return mon
  end

  -- One experience event per gauge segment (Task_GetExp
  -- STATE_GET_EXP_GAUGE through STATE_GET_EXP_LEVEL_UP_CLEAR): the
  -- segment ending on a level boundary carries that level's stat pages,
  -- and the first one opens with the gained line.
  local function reportSegment(recipient)
    local segmentIndex = recipient.segmentCursor
    local levelUp = recipient.levelUps[segmentIndex]
    events[#events + 1] = {
      kind = "exp",
      combatant = recipient.combatant,
      gained = recipient.expAward,
      boosted = recipient.boosted,
      continued = recipient.touched,
      experienceBefore = recipient.experienceBefore,
      experienceAfter = recipient.experienceAfter,
      expSegments = { copyValue(recipient.expSegments[segmentIndex]) },
      levelUps = { copyValue(levelUp) },
    }
    if recipient.segmentCursor <= #recipient.expSegments then
      recipient.segmentCursor = recipient.segmentCursor + 1
    end
    if not recipient.touched then
      recipient.touched = true
      events[#events + 1] = {
        kind = "stats",
        combatant = recipient.combatant,
        maxHpBefore = recipient.maxHpBefore,
        maxHpAfter = recipient.maxHpAfter,
      }
    end
  end

  -- STATE_GET_EXP_CHECK_LEARN_MOVE learns only the levels the gauge has
  -- already crossed.
  local function learnable(recipient)
    if recipient.cursor > #recipient.opportunities then
      return false
    end
    local reached = recipient.crossedLevels[math.min(recipient.segmentCursor - 1, #recipient.crossedLevels)]
    return reached ~= nil and recipient.opportunities[recipient.cursor].level <= reached
  end

  if pending ~= nil then
    local recipient = recipients[index]
    assert(recipient ~= nil, "an outstanding prompt names a live recipient")
    assert(recipient.combatant == pending.combatant, "an outstanding prompt names its recipient")
    if type(reply) == "table" and reply.combatant == pending.combatant then
      local decision, slot = checkReply(reply, pending.stage)
      local mon = monFor(recipient)
      if pending.stage == STAGE_ASK_FORGET then
        if decision == "yes" then
          events[#events + 1] = { kind = "which_move", combatant = recipient.combatant }
          pending.stage = STAGE_SELECT
        else
          events[#events + 1] = { kind = "well_then" }
          pending.stage = STAGE_ASK_GIVE_UP
        end
      elseif pending.stage == STAGE_SELECT then
        if decision == "replace" then
          assert(slot ~= nil, "replacements validated their slot")
          if slot >= #mon.moves then
            error(BattleErrors.input("replacements name a held zero-based move slot", { slot = slot }))
          end
          local forgotten = mon.moves[slot + 1]
          assert(type(forgotten) == "table" and type(forgotten.move) == "string", "replacements name a held move slot")
          flow.mons[recipient.monIndex] = LevelProgression.replace(mon, slot, pending.move, catalog)
          events[#events + 1] = { kind = "poof" }
          events[#events + 1] = { kind = "forgot", combatant = recipient.combatant, move = forgotten.move }
          events[#events + 1] = { kind = "and_dots" }
          events[#events + 1] = { kind = "learn", combatant = recipient.combatant, move = pending.move }
          recipient.cursor = recipient.cursor + 1
          pending = nil
        else
          events[#events + 1] = { kind = "well_then" }
          pending.stage = STAGE_ASK_GIVE_UP
        end
      elseif decision == "yes" then
        LevelProgression.decline(mon, pending.move)
        events[#events + 1] = { kind = "declined", combatant = recipient.combatant, move = pending.move }
        recipient.cursor = recipient.cursor + 1
        pending = nil
      else
        events[#events + 1] = { kind = "wants_to_learn", combatant = recipient.combatant, move = pending.move }
        pending.stage = STAGE_ASK_FORGET
      end
    end
  end

  local request = nil
  if pending == nil then
    while index <= #recipients do
      local recipient = recipients[index]
      local mon = monFor(recipient)
      while
        recipient.cursor <= #recipient.opportunities and knowsMove(mon, recipient.opportunities[recipient.cursor].move)
      do
        recipient.cursor = recipient.cursor + 1
      end
      if not recipient.touched then
        reportSegment(recipient)
      elseif not learnable(recipient) then
        if recipient.segmentCursor <= #recipient.expSegments then
          reportSegment(recipient)
        else
          index = index + 1
        end
      elseif #mon.moves < 4 then
        local opportunity = recipient.opportunities[recipient.cursor]
        local filled = LevelProgression.learn(mon, opportunity.move, catalog)
        assert(filled.applied, "a free slot accepts the learned move")
        flow.mons[recipient.monIndex] = filled.mon
        events[#events + 1] = { kind = "learn", combatant = recipient.combatant, move = opportunity.move }
        recipient.cursor = recipient.cursor + 1
      else
        local opportunity = recipient.opportunities[recipient.cursor]
        pending = { combatant = recipient.combatant, move = opportunity.move, stage = STAGE_ASK_FORGET }
        events[#events + 1] = { kind = "wants_to_learn", combatant = recipient.combatant, move = opportunity.move }
        events[#events + 1] = { kind = "cant_learn_more", combatant = recipient.combatant }
        request = learningRequest(mon, recipient.combatant, opportunity.move, STAGE_ASK_FORGET)
        break
      end
    end
  else
    local recipient = recipients[index]
    request = learningRequest(monFor(recipient), recipient.combatant, pending.move, pending.stage)
  end

  local done = request == nil
  local settled = {
    kind = "progression",
    defeated = defeated,
    recipients = recipients,
    recipientIndex = index,
    pending = pending,
  }
  return { done = done, events = events, frame = settled, flow = flow, request = request }
end

return Progression
