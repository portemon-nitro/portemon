-- Targeted background-transition placement at the task seam: a
-- picture-attribute shake moves only its named pictures, never the
-- viewport, when the compiled background flag stays clear; the viewport
-- sweep runs only while the background flag is set. Retail selector 36
-- lowers three independent displacement flags
-- (battle_anim_emitter.c AddOffsetFromScript family / selector-36 flag
-- word), so a Leer-style shake (pictureSets opposing-battler,
-- pictureAttributeOffset set, backgroundPositionEnabled clear) must
-- jitter the foe while the viewport scroll stays parked.
-- Headless: the real scene owns scroll and picture overlays; no battle
-- or ROM needed.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local KIND = "battle-background-blend-transition"

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

local function servicesFor(scene)
  local resources = {}
  function resources.resolve(key)
    return { key = key, lease = key }
  end
  function resources.release(_lease)
    return true
  end
  return { scene = scene, audio = {}, resources = resources }
end

local function occurrenceContext()
  return {
    launchId = "picture-sets-probe",
    packetId = 1,
    programKey = "picture-sets-probe",
    seed = 4242,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
      targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
    },
    sourceBattlers = {
      { combatant = 1, activation = 1, sideType = 0 },
      { combatant = 3, activation = 3, sideType = 1 },
    },
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
  }
end

local function shakeArgs(pictureSets, backgroundPositionEnabled)
  return {
    callback = "battle-background-position-transition",
    taskContext = "battle-display",
    parameters = {
      backgroundPositionEnabled = backgroundPositionEnabled,
      managedSpriteOffset = false,
      offsetX = 1,
      offsetY = 0,
      pictureAttributeOffset = true,
      pictureSets = pictureSets,
      steps = 2,
      ticksPerStep = 1,
    },
  }
end

function T.picture_shake_leaves_the_viewport_parked_without_the_background_flag()
  local scene = sceneWithPair()
  local task = assert(
    BattleEffectTasks.create(KIND, shakeArgs({ "opposing-battler" }, false), occurrenceContext(), servicesFor(scene))
  )
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState({ combatant = 3, activation = 3 }), "the shake init tick writes no displacement")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "the shake keeps running past its first source tick")
  local scroll = scene:scroll()
  Assert.equal(scroll.x, 0, "the picture-only shake never drifts the viewport horizontally")
  Assert.equal(scroll.y, 0, "the picture-only shake never drifts the viewport vertically")
  local foe = scene:pictureState({ combatant = 3, activation = 3 })
  Assert.notNil(foe, "the named foe picture stays readable while it shakes")
  local moved = (foe.pictureXOffset or 0) ~= 0 or (foe.pictureYOffset or 0) ~= 0
  Assert.isTrue(moved, "the opposing battler picture carries the shake displacement")
  local attacker = scene:pictureState({ combatant = 1, activation = 1 })
  local attackerMoved = attacker ~= nil and ((attacker.pictureXOffset or 0) ~= 0 or (attacker.pictureYOffset or 0) ~= 0)
  Assert.isFalse(attackerMoved, "the unaddressed attacker picture stays parked")
  for _ = 1, 16 do
    if task:status() == "complete" then
      break
    end
    task:stepSourceTick({ tick = 1 })
  end
  Assert.equal(task:status(), "complete", "the shake retires on its own phase boundary")
  scroll = scene:scroll()
  Assert.equal(scroll.x, 0, "the retired picture-only shake restores no viewport drift")
  Assert.equal(scroll.y, 0, "the retired picture-only shake restores no viewport drift vertically")
end

function T.background_flag_restores_the_viewport_sweep()
  local scene = sceneWithPair()
  local task = assert(
    BattleEffectTasks.create(KIND, shakeArgs({ "opposing-battler" }, true), occurrenceContext(), servicesFor(scene))
  )
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:scroll().x, 0, "the shake init tick leaves the viewport parked")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "the flagged shake keeps running past its first source tick")
  local scroll = scene:scroll()
  Assert.isTrue(scroll.x ~= 0 or scroll.y ~= 0, "the background-enabled shake sweeps the viewport")
  for _ = 1, 16 do
    if task:status() == "complete" then
      break
    end
    task:stepSourceTick({ tick = 1 })
  end
  Assert.equal(task:status(), "complete", "the flagged shake retires on its own phase boundary")
  scroll = scene:scroll()
  Assert.equal(scroll.x, 0, "the retired flagged shake restores the saved viewport horizontally")
  Assert.equal(scroll.y, 0, "the retired flagged shake restores the saved viewport vertically")
end

-- Doubles diagonal layout behind the set-resolution cases: the
-- attacker leads from player slot 1 and strikes the diagonal foe in
-- enemy slot 2, so attacker partner (player slot 2), across foe
-- (enemy slot 1), and defender partner coincide with nobody's
-- target-list shortcut.
local DIAGONAL = {
  attacker = { combatant = 1, activation = 1 },
  attackerPartner = { combatant = 2, activation = 2 },
  across = { combatant = 3, activation = 3 },
  defender = { combatant = 4, activation = 4 },
}

local function doublesScene()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 2, activation = 2, visible = true },
    { combatant = 3, activation = 3, visible = true },
    { combatant = 4, activation = 4, visible = true },
  })
  return scene
end

local function doublesContext()
  return {
    launchId = "picture-sets-probe",
    packetId = 1,
    programKey = "picture-sets-probe",
    seed = 4242,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 },
      defender = { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 },
      targets = { { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 } },
    },
    sourceBattlers = {
      { combatant = 1, activation = 1, sideType = 2 },
      { combatant = 2, activation = 2, sideType = 4 },
      { combatant = 3, activation = 3, sideType = 3 },
      { combatant = 4, activation = 4, sideType = 5 },
    },
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
  }
end

local function shaken(scene, activation)
  local state = scene:pictureState(activation)
  return state ~= nil and ((state.pictureXOffset or 0) ~= 0 or (state.pictureYOffset or 0) ~= 0)
end

local function shakeSets(pictureSets)
  local scene = doublesScene()
  local task =
    assert(BattleEffectTasks.create(KIND, shakeArgs(pictureSets, false), doublesContext(), servicesFor(scene)))
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  local moved = {}
  for name, activation in pairs(DIAGONAL) do
    moved[name] = shaken(scene, activation)
  end
  task:dispose()
  return moved
end

-- The paired sets name the partner on the same side, never the base
-- battler: native ROLE_ATTACKER_PARTNER / ROLE_DEFENDER_PARTNER
-- (gated to doubles) collect through GetPartnerBattler.
function T.paired_sets_shake_the_partner_not_the_base_battler()
  local attackerPair = shakeSets({ "active-battler-pair-when-enabled" })
  Assert.isTrue(attackerPair.attackerPartner, "the attacker-pair set shakes the attacker's partner")
  Assert.isFalse(attackerPair.attacker, "the attacker-pair set never shakes the attacker")
  Assert.isFalse(attackerPair.defender, "the attacker-pair set never shakes the defender")
  local defenderPair = shakeSets({ "opposing-battler-pair-when-enabled" })
  Assert.isTrue(defenderPair.across, "the defender-pair set shakes the defender's partner")
  Assert.isFalse(defenderPair.defender, "the defender-pair set never shakes the defender")
  Assert.isFalse(defenderPair.attacker, "the defender-pair set never shakes the attacker")
end

-- The all set collects attacker, its partner, the across foe, and
-- the across partner; the other set collects the same three without
-- the attacker (BattleAnimUtil_CollectPicsByFlags ROLE_ALL /
-- ROLE_ALL_BUT_ATTACKER).
function T.all_and_other_sets_collect_the_native_four()
  local all = shakeSets({ "all-battler-positions" })
  Assert.isTrue(all.attacker, "the all set shakes the attacker")
  Assert.isTrue(all.attackerPartner, "the all set shakes the attacker's partner")
  Assert.isTrue(all.across, "the all set shakes the across foe")
  Assert.isTrue(all.defender, "the all set shakes the across partner (the defender)")
  local other = shakeSets({ "other-battler-positions" })
  Assert.isFalse(other.attacker, "the other set spares the attacker")
  Assert.isTrue(other.attackerPartner, "the other set shakes the attacker's partner")
  Assert.isTrue(other.across, "the other set shakes the across foe")
  Assert.isTrue(other.defender, "the other set shakes the across partner (the defender)")
end

-- Native CollectPicsByFlags gates the partner roles to doubles
-- (IsDoubleBattle), so a partner-only set in a singles battle
-- legitimately collects zero pictures: the shake task still runs
-- its phase machine and retires, moving nobody. (Wild LEER/GROWL
-- spawn the opposing-battler shake and the defender-partner shake
-- as separate tasks; the second must not fail the battle.)
function T.pair_sets_in_singles_retire_without_moving_any_picture()
  for _, set in ipairs({ "opposing-battler-pair-when-enabled", "active-battler-pair-when-enabled" }) do
    local scene = sceneWithPair()
    local task =
      assert(BattleEffectTasks.create(KIND, shakeArgs({ set }, false), occurrenceContext(), servicesFor(scene)))
    for _ = 1, 16 do
      if task:status() == "complete" then
        break
      end
      task:stepSourceTick({ tick = 1 })
    end
    Assert.equal(task:status(), "complete", "the singles partner shake retires on its phase boundary")
    local attacker = scene:pictureState({ combatant = 1, activation = 1 })
    Assert.isNil(attacker, "the singles partner shake never patches the attacker picture")
    local foe = scene:pictureState({ combatant = 3, activation = 3 })
    Assert.isNil(foe, "the singles partner shake never patches the foe picture")
  end
end

-- The doubles gate excuses only the partner roles: an unconditional
-- set that resolves no battler stays malformed instead of retiring
-- as an empty shake.
function T.unconditional_set_without_any_battler_still_fails_closed()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology = {}
  context.sourceBattlers = nil
  local err = Assert.throws(function()
    BattleEffectTasks.create(KIND, shakeArgs({ "other-battler-positions" }, false), context, servicesFor(scene))
  end, "an unconditional set with no battler picture fails closed")
  Assert.isTrue(
    string.find(tostring(err), "pictures at least one occurrence battler", 1, true) ~= nil,
    "the failure names the missing battler picture"
  )
end

return { tests = T }
