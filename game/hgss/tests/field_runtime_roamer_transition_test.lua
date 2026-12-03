-- Roamer movement follows the committed warp form and shares the world RNG.

local Assert = require("tests.support.Assert")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")

local T = {}

function T.fly_and_teleport_randomize_roamers_but_dig_does_not()
  local rng = {}
  local transitions = {}
  local randomizations = 0
  local runtime = {
    scripts = { worldState = { rng = rng } },
    roamerState = {
      notePlayerLocation = function(_, form, destinationMapId, sourceMapId)
        transitions[#transitions + 1] = { form = form, destination = destinationMapId, source = sourceMapId }
      end,
      randomizeLocations = function(_, usedRng)
        Assert.equal(usedRng, rng, "warp randomization consumes the live world stream")
        randomizations = randomizations + 1
      end,
      updateOnConnectionEntry = function()
        error("these warp forms are not connection entries", 0)
      end,
    },
  }

  for _, form in ipairs({ "fly", "teleport", "ordinary" }) do
    FieldRuntime.publishRoamerTransition(runtime, form, 31, 60)
  end

  Assert.deepEqual(transitions, {
    { form = "fly", destination = 60, source = 31 },
    { form = "teleport", destination = 60, source = 31 },
    { form = "ordinary", destination = 60, source = 31 },
  }, "each committed warp records the actual departure and arrival maps")
  Assert.equal(randomizations, 2, "Fly and Teleport randomize roamers; Dig and ordinary warps do not")
end

return { tests = T }
