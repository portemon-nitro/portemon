-- The inscription screen's waiting protocol: preparation advances
-- alone, a fresh confirm pressed while preparation is still pending
-- latches and dismisses on the first waiting tick (it is never
-- swallowed), and the opening tick's own edge can never dismiss.

local Assert = require("tests.support.Assert")
local ScreenState = require("game.hgss.src.alph.AlphInscriptionScreenState")

local T = {
  metadata = {
    tags = { "alph", "inscription" },
  },
  tests = {},
}

local function fakeLease(pendingTicks)
  local lease = { calls = 0, releases = 0 }
  function lease.prepare(self)
    self.calls = self.calls + 1
    if self.calls <= pendingTicks then
      return { kind = "pending" }
    end
    return { kind = "ready", assets = {} }
  end
  function lease.release(self)
    self.releases = self.releases + 1
  end
  return lease
end

local function openScreen(pendingTicks)
  local sounds = 0
  local screen = ScreenState.new({
    clueId = 1,
    lease = fakeLease(pendingTicks),
    playSelect = function()
      sounds = sounds + 1
    end,
  })
  return screen, function()
    return sounds
  end
end

function T.tests.a_confirm_during_preparation_latches_to_the_first_waiting_tick()
  local screen, sounds = openScreen(2)
  screen:updateFixed({})
  Assert.isTrue(screen:status().preparing, "preparation is still pending")
  -- A fresh press while the assets are still preparing.
  screen:updateFixed({ { type = "confirm" } })
  Assert.isTrue(screen:status().preparing, "the latched press does not dismiss before the clue shows")
  Assert.equal(sounds(), 0, "no cue voices before the clue shows")
  screen:updateFixed({})
  Assert.isTrue(screen:status().showing, "the ready clue shows after preparation")
  Assert.equal(sounds(), 1, "showing the clue voices the select cue once")
  screen:updateFixed({})
  Assert.equal(sounds(), 2, "the latched press dismisses and voices the cue again")
  Assert.deepEqual(screen:takeResult(), { kind = "closed" }, "the latched press closes the inscription")
  screen:dispose()
end

function T.tests.the_opening_tick_edge_never_dismisses()
  local screen, sounds = openScreen(1)
  screen:updateFixed({ { type = "confirm" } })
  screen:updateFixed({})
  Assert.isTrue(screen:status().showing, "the clue is showing")
  screen:updateFixed({})
  Assert.isTrue(screen:status().showing, "the opening-tick edge was not latched")
  Assert.equal(sounds(), 1, "only the showing cue voiced")
  Assert.isNil(screen:takeResult(), "nothing published")
  screen:dispose()
end

return T
