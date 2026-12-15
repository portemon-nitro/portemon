-- The inscription screen's waiting protocol: preparation advances
-- alone, and only a fresh confirm pressed while the clue shows
-- dismisses it. Retail shows the message and checks for the press
-- on separate task invocations (script_field_effects.c:796-811,
-- :850-852), so a press during preparation or on the show tick is
-- never honored; the opening tick's own edge can never dismiss.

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

function T.tests.a_confirm_during_preparation_is_ignored_until_a_fresh_press()
  local screen, sounds = openScreen(2)
  screen:updateFixed({})
  Assert.isTrue(screen:status().preparing, "preparation is still pending")
  -- A fresh press while the assets are still preparing is never
  -- checked by retail: the show state and the wait state are
  -- separate task invocations and newKeys clears between them.
  screen:updateFixed({ { type = "confirm" } })
  Assert.isTrue(screen:status().preparing, "the press during preparation dismisses nothing")
  Assert.equal(sounds(), 0, "no cue voices before the clue shows")
  screen:updateFixed({})
  Assert.isTrue(screen:status().showing, "the ready clue shows after preparation")
  Assert.equal(sounds(), 1, "showing the clue voices the select cue once")
  screen:updateFixed({})
  Assert.isTrue(screen:status().showing, "the preparation press was not latched")
  Assert.equal(sounds(), 1, "no dismissal cue voices")
  Assert.isNil(screen:takeResult(), "nothing published")
  -- Only a fresh press while showing dismisses.
  screen:updateFixed({ { type = "confirm" } })
  Assert.equal(sounds(), 2, "the fresh press dismisses and voices the cue again")
  Assert.deepEqual(screen:takeResult(), { kind = "closed" }, "the fresh press closes the inscription")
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
