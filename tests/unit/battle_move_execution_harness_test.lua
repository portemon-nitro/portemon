-- Synthetic regressions for the census coverage oracle in
-- tests/support/BattleMoveExecutionHarness.lua: credit joins an
-- occurrence to the exact producer execution moment (event, action,
-- actor combatant + activation), so another actor's later completion
-- of the same move, a charge preparation, or a missing called-move
-- occurrence can never satisfy an expectation. No ROM or arena boots
-- here; observations are plain tables in the harness's own shape.

local Assert = require("tests.support.Assert")
local Harness = require("tests.support.BattleMoveExecutionHarness")

local T = {}

local function execution(overrides)
  local value = {
    sequence = 10,
    actionId = 7,
    selected = "TACKLE",
    executed = "TACKLE",
    moment = "use",
    attackerCombatant = 1,
    attackerActivation = 1,
  }
  for key, item in pairs(overrides or {}) do
    value[key] = item
  end
  return value
end

local function occurrence(overrides)
  local value = {
    key = "TACKLE",
    phase = "complete",
    eventSequence = 10,
    actionId = 7,
    attackerCombatant = 1,
    attackerActivation = 1,
  }
  for key, item in pairs(overrides or {}) do
    value[key] = item
  end
  return value
end

local function observation(executions, occurrences)
  return {
    scenario = { party = { {} } },
    executions = executions,
    occurrences = occurrences,
  }
end

-- The central false-pass shape: the player's own occurrence is
-- absent and a foe's later same-move completion exists. The player
-- expectation must fail while the foe execution credits foe-side.
function T.foe_completion_never_credits_the_player_expectation()
  local obs = observation({
    execution(),
    execution({ sequence = 20, actionId = 8, attackerCombatant = 2, attackerActivation = 1 }),
  }, {
    occurrence({ eventSequence = 20, actionId = 8, attackerCombatant = 2 }),
  })
  Assert.isTrue(not Harness.moveCredited(obs, "TACKLE", 1), "the foe completion does not credit the player")
  Assert.isTrue(Harness.moveCredited(obs, "TACKLE", "foe"), "the foe completion credits the foe side")
end

-- The legitimate join: same event, action, combatant and activation.
function T.same_action_completion_credits_its_execution()
  local obs = observation({ execution() }, { occurrence() })
  Assert.isTrue(Harness.moveCredited(obs, "TACKLE", 1), "the matched completion credits the player")
  local wrongActivation = observation({ execution() }, { occurrence({ attackerActivation = 2 }) })
  Assert.isTrue(
    not Harness.moveCredited(wrongActivation, "TACKLE", 1),
    "a completion from another activation never credits"
  )
  local wrongAction = observation({ execution() }, { occurrence({ actionId = 9 }) })
  Assert.isTrue(not Harness.moveCredited(wrongAction, "TACKLE", 1), "a completion from another action never credits")
end

-- Gestureless callers credit through their own action's called
-- execution: Mirror Move's moment names the called move as executed,
-- and only that moment's own completed occurrence satisfies it.
function T.called_move_credits_only_through_its_own_action()
  local mirror = execution({ selected = "MIRROR_MOVE", executed = "EMBER" })
  local absent = observation({ mirror }, {})
  Assert.isTrue(
    not Harness.moveCredited(absent, "MIRROR_MOVE", 1),
    "an executed Mirror Move without its called occurrence never credits"
  )
  local present = observation({ mirror }, { occurrence({ key = "EMBER" }) })
  Assert.isTrue(
    Harness.moveCredited(present, "MIRROR_MOVE", 1),
    "the called occurrence under the caller's own moment credits the caller"
  )
end

-- A completed charge preparation must not satisfy a two-turn move:
-- only the release moment's completed occurrence credits it.
function T.charge_preparation_alone_never_credits()
  local charge = execution({ selected = "FLY", executed = "FLY", moment = "charge-start" })
  local chargedOnly = observation({ charge }, { occurrence({ key = "FLY" }) })
  Assert.isTrue(not Harness.moveCredited(chargedOnly, "FLY", 1), "the charge occurrence alone never credits Fly")
  local released = observation({
    charge,
    execution({ sequence = 11, selected = "FLY", executed = "FLY", moment = "charge-release" }),
  }, {
    occurrence({ key = "FLY" }),
    occurrence({ key = "FLY", eventSequence = 11 }),
  })
  Assert.isTrue(Harness.moveCredited(released, "FLY", 1), "the release completion credits Fly")
end

-- Scenario-local seeds are a pure function of the scenario name and
-- participant stream: the same name in any run order derives the
-- same participant seeds, and different names/streams diverge.
function T.scenario_seeds_are_reproducible_and_distinct()
  local base = Harness.scenarioSeed("player:TACKLE,EMBER")
  Assert.equal(base, Harness.scenarioSeed("player:TACKLE,EMBER"), "the same scenario derives the same seed")
  Assert.isTrue(base ~= Harness.scenarioSeed("player:GROWL"), "different scenarios derive different seeds")
  Assert.equal(
    Harness.participantSeed(base, 1),
    Harness.participantSeed(base, 1),
    "the same participant stream reproduces its seed"
  )
  Assert.isTrue(
    Harness.participantSeed(base, 1) ~= Harness.participantSeed(base, 2),
    "participant streams within a scenario diverge"
  )
  Assert.isTrue(
    Harness.participantSeed(base, 1) ~= Harness.participantSeed(base, 1001),
    "player and foe streams within a scenario diverge"
  )
end

-- The particle omission check asks the producer's clip-quad boundary:
-- a directional billboard travelling parallel to the camera axis has
-- legitimately no geometry and must not read as an omission, while
-- the same particle crossing the axis carries geometry.
function T.degenerate_directional_billboard_carries_no_geometry()
  local camera = {
    x = 0,
    y = 0,
    z = 16384,
    targetX = 0,
    targetY = 0,
    targetZ = 0,
    upX = 0,
    upY = 4096,
    upZ = 0,
    distance = 16384,
    angleX = 0,
    angleY = 0,
    angleZ = 0,
    halfFov = 8192,
    aspect = 5461,
    near = 4096,
    far = 3686400,
    perspective = 1,
  }
  local function simulation(vx, vy, vz)
    return {
      camera = camera,
      emitters = {
        {
          record = {
            aspect = 1,
            sclAnmDirect = 0,
            drawType = 1,
            dbbScale = 0,
            texRepeat = { s = 0, t = 0 },
            polygonPlane = "xy",
          },
          resource = { position = { x = 0, y = 0, z = 0 } },
          particles = {
            {
              x = 0,
              y = 0,
              z = 0,
              ex = 0,
              ey = 0,
              ez = 0,
              vx = vx,
              vy = vy,
              vz = vz,
              baseAlpha = 31,
              animAlpha = 31,
              baseScale = 4096,
              animScale = 4096,
              rtt = 0,
              texNo = 0,
            },
          },
          children = {},
        },
      },
    }
  end
  Assert.isTrue(
    not Harness.hasDrawableParticle(simulation(0, 0, 4096)),
    "velocity parallel to the camera axis produces no quad legitimately"
  )
  Assert.isTrue(
    Harness.hasDrawableParticle(simulation(4096, 0, 0)),
    "velocity crossing the camera axis produces a quad"
  )
end

return { tests = T }
