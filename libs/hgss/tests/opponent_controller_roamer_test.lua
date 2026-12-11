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

-- Safari foe selection rolls the stage-scaled chance
-- (Task_SafariSelectCommand): draw modulo 0xFF compared with <=
-- against floor(numerator * marshRate / denominator) per stage.
function T.safari_foe_flee_chance_follows_the_native_table()
  local flees = HgssOpponentControllers.safariFoeFlees
  -- Stage 6 is 10/10: marshRate 100 gives chance 100.
  Assert.isTrue(flees(6, 100, 100), "a roll at the chance flees")
  Assert.isFalse(flees(6, 100, 101), "a roll past the chance watches")
  -- Stage 0 is 10/40: marshRate 255 gives chance floor(63.75) = 63.
  Assert.isTrue(flees(0, 255, 63), "stage zero scales by integer division")
  Assert.isFalse(flees(0, 255, 64), "stage zero watches past its scaled chance")
  -- Stage 12 saturates: chance 1020 covers every modulo-0xFF roll.
  Assert.isTrue(flees(12, 255, 254), "the top stage always flees at full rate")
  -- The roll wraps at 0xFF before comparing: draw 255 reads as 0.
  Assert.isTrue(flees(6, 0, 255), "a wrapped zero roll meets a zero chance")
  Assert.isFalse(flees(6, 0, 256), "a wrapped one roll misses a zero chance")
end

-- The safari reply seals flee/watch confirmations, never strikes, and
-- draws once per owned actor from the supplied stream.
function T.safari_foe_seals_flee_or_watch_never_a_strike()
  local draws = { 0, 200 }
  local stream = {
    nextU16 = function()
      return table.remove(draws, 1)
    end,
  }
  local req = request()
  req.actors = { { combatant = 2, activation = 0 }, { combatant = 3, activation = 0 } }
  local reply = HgssOpponentControllers.safariFoe(req, view(), stream, { runAttempts = 6, fleeRate = 100 })
  Assert.equal(reply.choices[1].kind, "confirm", "the safari foe answers through confirmations")
  Assert.equal(reply.choices[1].payload.action, "safari_flee", "a winning roll seals the flee")
  Assert.equal(reply.choices[2].payload.action, "watch", "a losing roll seals watching")
end

function T.ordinary_wild_foe_still_strikes()
  local reply = HgssOpponentControllers.wild(request(), view(), stream())
  Assert.equal(reply.choices[1].kind, "attack", "ordinary wild foes keep their strike policy")
end

return { tests = T }
