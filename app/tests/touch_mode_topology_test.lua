-- The touch-mode topology contract over the existing virtual controller: the
-- tap mode reclaims every pad reservation so taps fall through to the field,
-- held sources release exactly once across invalidation, and stale tails
-- stay suppressed until their physical release.

local Assert = require("tests.support.Assert")
local Game = require("game.src.Game")

local T = {}
local TouchGamepad

local function controllerModule()
  local ok, moduleOrError = pcall(require, "app.src.input.TouchGamepad")
  Assert.isTrue(ok, "the app-private touch controller must be available: " .. tostring(moduleOrError))
  TouchGamepad = moduleOrError
  return TouchGamepad
end

local function recordingRenderer()
  local calls = {}
  return {
    calls = calls,
    drawButton = function(_, rect, label, _, visualState)
      calls[#calls + 1] = { rect = rect, label = label, visualState = visualState or {} }
    end,
  }
end

local function recordingChild(events)
  local child = {}
  function child:gamepadpressed(joystick, button)
    events[#events + 1] = { "gamepadpressed", joystick:getID(), button }
  end
  function child:gamepadreleased(joystick, button)
    events[#events + 1] = { "gamepadreleased", joystick:getID(), button }
  end
  function child:dispose()
  end
  return child
end

local function livePad(events, renderer)
  local game = Game.new({ onExit = function() end })
  game:setState(recordingChild(events))
  local pad = controllerModule().new(renderer or recordingRenderer())
  pad:setGeometry(360, 800, { x = 0, y = 0, width = 360, height = 800 }, 1)
  pad:setTarget(game)
  return pad, game
end

local function occupiedRegions(pad)
  local topology = assert(pad:topology(), "the controller publishes its topology")
  local regions = {}
  for _, surface in ipairs(topology.surfaces) do
    for _, region in ipairs(surface.occupiedRegions or {}) do
      regions[#regions + 1] = region
    end
  end
  return regions
end

function T.tap_mode_reclaims_every_pad_reservation_and_hit_target()
  local events = {}
  local pad = livePad(events)
  Assert.isTrue(#occupiedRegions(pad) > 0, "the pad reserves its regions while active")
  -- Detachment is the only current seam that drops the active game: the tap
  -- mode must publish this same reservation-free end state through the
  -- committed preference instead of depending on a resize.
  pad:setTarget(nil)
  Assert.equal(
    #occupiedRegions(pad),
    0,
    "without an active pad the topology reserves nothing"
  )
  Assert.isFalse(pad:touchpressed(1, 328, 720), "a tap-mode press on the old action pad starts no gesture")
  Assert.deepEqual(events, {}, "the declined press emits no gamepad edge")
end

function T.invalidation_releases_held_sources_once_and_suppresses_tails_until_release()
  local events = {}
  local pad, game = livePad(events)
  Assert.isTrue(pad:touchpressed(1, 56, 672))
  Assert.isTrue(pad:touchpressed(2, 280, 768))
  Assert.deepEqual(events, {
    { "gamepadpressed", -1, "dpup" },
    { "gamepadpressed", -1, "b" },
  })
  pad:setTarget(nil)
  local releases = {}
  for _, event in ipairs(events) do
    if event[1] == "gamepadreleased" then
      releases[#releases + 1] = event[3]
    end
  end
  table.sort(releases)
  Assert.deepEqual(releases, { "b", "dpup" }, "invalidation releases each held source exactly once")
  Assert.isFalse(game.terminal, "invalidation never disposes the borrowed game")
  -- Both tails stay consumed until their physical release, then the reused
  -- host IDs start fresh lifetimes that fall through to the field.
  Assert.isTrue(pad:touchmoved(1, 56, 672))
  Assert.isTrue(pad:touchreleased(1, 56, 672))
  Assert.isTrue(pad:touchmoved(2, 280, 768))
  Assert.isTrue(pad:touchreleased(2, 280, 768))
  Assert.equal(#events, 4, "stale tails emit no second edge")
  Assert.isFalse(pad:touchpressed(1, 56, 672), "a detached controller establishes no new gesture")
end

return { tests = T }
