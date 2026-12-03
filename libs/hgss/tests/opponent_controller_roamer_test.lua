-- Roaming foe decision policy: a roaming wild foe chooses the source escape
-- action, never an ordinary strike. Ordinary wild foes keep striking.
-- The escape identity rides the launch, never an inferred species.

local Assert = require("tests.support.Assert")
local HgssOpponentControllers = require("libs.hgss.src.battle.HgssOpponentControllers")

local T = {}

local function request()
  return {
    requestId = 1,
    epoch = 0,
    controller = "wild",
    actors = { { combatant = 2, activation = 0 } },
  }
end

local function view()
  return {
    combatants = {
      { combatant = 2, mon = { moves = { {}, {}, {}, {} } } },
    },
    opponents = { { position = 1 } },
  }
end

local function stream()
  return {
    nextU16 = function()
      return 0
    end,
  }
end

function T.roaming_foe_chooses_escape()
  local reply = HgssOpponentControllers.roamer(request(), view(), stream())
  Assert.equal(reply.requestId, 1)
  Assert.equal(#reply.choices, 1)
  Assert.equal(reply.choices[1].kind, "run", "a roaming foe flees instead of striking")
end

function T.ordinary_wild_foe_still_strikes()
  local reply = HgssOpponentControllers.wild(request(), view(), stream())
  Assert.equal(reply.choices[1].kind, "attack", "ordinary wild foes keep their strike policy")
end

return { tests = T }
