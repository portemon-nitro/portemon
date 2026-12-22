-- Owner tests for the source-timed battler-sprite stepwise drop
-- (BattleAnimFunc_DropSpriteStepwise, battle_anim_move_effects.c): the
-- callback's setup writes, the per-tick native drop schedule with its random
-- draws, the OBJ window it opens, and the exactly-once retirement writes.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local KIND = "battle-sprite-stepwise-drop"
local DEFENDER = { combatant = 3, activation = 3 }
local OWNER_KEY = "sprite-drop-probe:1:7"

local function scriptedRandom(values)
  local draws = {}
  local function random(bound)
    draws[#draws + 1] = bound
    local value = values[#draws]
    assert(value ~= nil, "the probe scripts every native random draw")
    return value
  end
  return random, draws
end

local function occurrenceContext(random, attackerSideType)
  return {
    launchId = "sprite-drop-probe",
    packetId = 1,
    occurrenceId = 7,
    programKey = "sprite-drop-probe",
    random = random,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = attackerSideType or 0 },
      defender = { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 },
      targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
    },
  }
end

-- A scene holding the script-created defender copy in sprite slot 0, the
-- CreateBattlerSprite state every caller script stages before the callback.
local function stagedScene()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, DEFENDER, false)
  return scene
end

local function parameters(overrides)
  local record = {
    spriteContextSlot = 0,
    durationTicks = 60,
    spritePriority = "middle",
    baseDrawPriorityEnabled = true,
    baseDrawPriority = 0,
    drawPriorityBattler = "defender",
    drawPriorityPattern = "standard",
    hideWhenNotDoubleBattle = false,
    stepwiseDrop = true,
    dropWindow = "enemy-side",
  }
  for field, value in pairs(overrides or {}) do
    record[field] = value
  end
  return record
end

local function spawn(scene, params, context)
  return assert(BattleEffectTasks.create(KIND, {
    callback = KIND,
    taskContext = "battle-display",
    parameters = params,
  }, context, { scene = scene, audio = {}, resources = {} }))
end

local function copyView(scene)
  local views = scene:effectViews()
  Assert.equal(#views, 1, "the staged copy stays the only effect record")
  return views[1]
end

local function offsetY(scene)
  return copyView(scene).picture.spriteOffsetY or 0
end

local function windows(scene)
  return scene:animationFrame().main.compositor.windows
end

function T.stepwise_drop_follows_the_native_schedule_window_and_retirement()
  local scene = stagedScene()
  -- fallStart = 2 + 35; the stepwise windows draw at states 5/6, 10/11,
  -- 15/16 and 22/23 whatever the drop count, and drop only on a nonzero draw.
  local random, draws = scriptedRandom({ 2, 0, 1, 1, 0, 0, 0, 1, 0 })
  local task = spawn(scene, parameters(), occurrenceContext(random))
  Assert.equal(scene:animationSprite(0).priority, 1, "kind 1 resolves BG priority 1 on the copy")

  -- Ordered (tick, expected cumulative drop) pairs after each tick.
  local expected = {
    [1] = 0,
    [6] = 0,
    [7] = 4,
    [11] = 8,
    [17] = 8,
    [18] = 12,
    [22] = 12,
    [23] = 20,
    [38] = 20,
    [39] = 24,
    [54] = 84,
  }
  for tick = 1, 54 do
    task:stepSourceTick({ tick = 1 })
    if tick == 1 then
      local written = windows(scene)
      Assert.deepEqual(written.win0, {
        x = 128,
        y = 86,
        width = 128,
        height = 106,
        mask = { world3d = true, window = true, transition = true, battlefield = true, objects = false },
      }, "window mode 1 hides OBJ over the lower right of the screen")
      Assert.deepEqual(written.outside, {
        mask = { world3d = true, window = true, transition = true, battlefield = true, objects = true },
      }, "outside the window every plane and OBJ stays visible")
    end
    if expected[tick] ~= nil then
      Assert.equal(offsetY(scene), expected[tick], "native cumulative drop after tick " .. tick)
    end
    Assert.isTrue(copyView(scene).draw, "the copy draws through the drop while tick " .. tick .. " runs")
  end
  Assert.deepEqual(draws, { 5, 2, 2, 2, 2, 2, 2, 2, 2 }, "the native draws, in order, with their bounds")

  task:stepSourceTick({ tick = 1 })
  Assert.isFalse(scene:animationSprite(0).draw, "twenty drops hide the copy on the next fall tick")
  Assert.equal(offsetY(scene), 84, "the hidden copy keeps its last position")

  for _ = 56, 59 do
    task:stepSourceTick({ tick = 1 })
  end
  Assert.equal(task:status(), "running", "the task runs until state reaches its duration")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "tick sixty retires a sixty-tick drop")
  Assert.isNil(windows(scene), "retirement drops the OBJ window")
  Assert.isFalse(copyView(scene).draw, "retirement stops drawing the manager and hides the copy")
  Assert.equal(#draws, 9, "the fall draws nothing after the stepwise windows")
end

function T.non_stepwise_run_draws_the_copy_for_its_duration_then_hides_it()
  local scene = stagedScene()
  local random, draws = scriptedRandom({})
  local task = spawn(
    scene,
    parameters({ durationTicks = 30, stepwiseDrop = false, spritePriority = "back" }),
    occurrenceContext(random)
  )
  Assert.equal(scene:animationSprite(0).priority, 3, "the battle BG kind resolves BG priority 3")
  Assert.isFalse(copyView(scene).draw, "nothing draws the manager before the task runs")
  for tick = 1, 29 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(copyView(scene).draw, "the task draws the manager on tick " .. tick)
  end
  Assert.isNil(windows(scene), "a non-stepwise run opens no window")
  Assert.equal(offsetY(scene), 0, "a non-stepwise run never moves the copy")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "state thirty retires the run")
  Assert.isFalse(scene:animationSprite(0).draw, "retirement clears the copy's draw flag")
  Assert.equal(#draws, 0, "a non-stepwise run draws no randomness")

  local cancelled = spawn(scene, parameters({ durationTicks = 30 }), occurrenceContext((scriptedRandom({ 0 }))))
  cancelled:stepSourceTick({ tick = 1 })
  Assert.notNil(windows(scene), "the stepwise run opened its window")
  cancelled:cancel("superseded")
  Assert.isNil(windows(scene), "cancellation restores the window it opened")
  scene:setAnimationSpriteDrawFlag(0, true)
  Assert.isFalse(copyView(scene).draw, "cancellation closes the manager draw")
end

function T.behind_placement_in_singles_hides_the_copy_without_a_task_run()
  local scene = stagedScene()
  local random, draws = scriptedRandom({})
  local task = spawn(scene, parameters({ hideWhenNotDoubleBattle = true }), occurrenceContext(random))
  Assert.isFalse(scene:animationSprite(0).draw, "the callback hides the copy at once")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "no native task runs behind the hide")
  Assert.isNil(windows(scene), "the hide opens no window")
  Assert.equal(#draws, 0, "the hide draws no randomness")

  local doubles = stagedScene()
  local doublesTask = spawn(
    doubles,
    parameters({ hideWhenNotDoubleBattle = true, stepwiseDrop = false }),
    occurrenceContext((scriptedRandom({})), 2)
  )
  doublesTask:stepSourceTick({ tick = 1 })
  Assert.equal(doublesTask:status(), "running", "doubles keep the task behind the same placement")
  Assert.isTrue(copyView(doubles).draw, "doubles draw the copy")
end

-- The callback writes the base sprite-list draw priority, then the doubles
-- placement pattern over the attacker or defender battler type; 0xFF
-- (disabled) keeps the copy's draw priority.
function T.draw_priority_orders_the_copy_against_its_placement_battler()
  local function drawPriorityFor(overrides, attackerSideType, defenderSideType)
    local scene = stagedScene()
    local context = occurrenceContext((scriptedRandom({})), attackerSideType)
    context.topology.defender.sideType = defenderSideType
    local task = spawn(scene, parameters(overrides), context)
    task:cancel("probe")
    return scene:animationSprite(0).drawPriority
  end
  local plain = { stepwiseDrop = false, baseDrawPriority = 50 }
  local function with(fields)
    local record = {}
    for field, value in pairs(plain) do
      record[field] = value
    end
    for field, value in pairs(fields) do
      record[field] = value
    end
    return record
  end
  Assert.equal(drawPriorityFor(with({}), 2, 3), 10, "the standard defender pattern puts enemy slot 1 at 10")
  Assert.equal(drawPriorityFor(with({}), 2, 5), 20, "the standard defender pattern puts enemy slot 2 at 20")
  Assert.equal(
    drawPriorityFor(with({ drawPriorityPattern = "reversed" }), 2, 3),
    20,
    "the reversed defender pattern swaps enemy slot 1 behind"
  )
  Assert.equal(
    drawPriorityFor(with({ drawPriorityBattler = "attacker" }), 2, 3),
    20,
    "the standard attacker pattern puts player slot 1 at 20"
  )
  Assert.equal(
    drawPriorityFor(with({ drawPriorityBattler = "attacker", drawPriorityPattern = "reversed" }), 4, 3),
    20,
    "the reversed attacker pattern puts player slot 2 at 20"
  )
  Assert.equal(drawPriorityFor(with({}), 0, 1), 50, "solo battler types keep the base draw priority")
  Assert.isNil(
    drawPriorityFor(
      with({ baseDrawPriorityEnabled = false, drawPriorityBattler = "none", drawPriorityPattern = "unchanged" }),
      2,
      3
    ),
    "a disabled draw priority leaves the copy untouched"
  )
end

return { tests = T }
