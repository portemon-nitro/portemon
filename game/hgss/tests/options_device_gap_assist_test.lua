-- Best-effort empty-gap assistance stays leaf-local and conservative:
-- an exact authored hit always wins, a unique nearby target answers a
-- real touch or mouse press inside a small unused gap, and ties, distant
-- points, and points outside the visible list stay misses. The
-- naming home row leaves a genuine unused gap between two controls, and
-- the options choice rows leave genuine unused gaps between their pills.
-- Headless: production leaf mappers over production layout geometry with
-- the real touch and mouse pointer identities from the host event
-- convention; no invented input APIs.

local Assert = require("tests.support.Assert")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local DisplayContext = require("libs.ui.src.DisplayContext")
local NamingInterface = require("game.hgss.src.newgame.NamingInterface")
local OptionsInterface = require("game.hgss.src.options.OptionsInterface")

local T = {
  metadata = { tags = { "options", "input" } },
  tests = {},
}

local TOUCH = "touch:0"
local MOUSE = "mouse:1"

local function graphics(width, height, ratio)
  return {
    getDimensions = function()
      return width, height
    end,
    getDPIScale = function()
      return ratio
    end,
  }
end

local function contextFor(width, height, ratio)
  local display = DisplayContext.new({
    graphics = graphics(width, height, ratio),
    topologyProvider = function()
      return {
        surfaces = {
          {
            id = "main",
            rect = { x = 0, y = 0, width = width, height = height },
            role = "world",
            touch = true,
          },
        },
      }
    end,
  })
  local measurement = display:measure()
  local configuration = ApplicationLayout.classify(measurement)
  local selection = ApplicationLayout.selectSurfaces(measurement)
  local resolvers = NamingInterface.defaults()
  return {
    measurement = measurement,
    configuration = configuration,
    primary = selection.primary,
    secondary = selection.secondary,
    nativeLikeInterface = resolvers.nativeLike,
  }
end

local function namingPlan()
  local resolvers = NamingInterface.defaults()
  return resolvers.tall(contextFor(360, 800, 1), {})
end

local function optionsPlan()
  return OptionsInterface.fullscreen(contextFor(640, 480, 1), {})
end

function T.tests.naming_touch_in_a_unique_gap_activates_the_nearer_control()
  local plan = namingPlan()
  local mapped = plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 193, y = 70 }, {}, plan)
  Assert.notNil(mapped, "a touch 3 host units from one control and 4 from its neighbor is not a miss")
  Assert.deepEqual(
    { type = mapped.type, id = mapped.id },
    { type = "name_control", id = "back" },
    "the unique nearer control answers the gap tap exactly once"
  )
end

function T.tests.naming_exact_hits_win_and_ties_and_distant_points_stay_misses()
  local plan = namingPlan()
  local exact = assert(
    plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 173, y = 71 }, {}, plan),
    "the exact control center answers a touch"
  )
  Assert.deepEqual(
    { type = exact.type, id = exact.id },
    { type = "name_control", id = "back" },
    "an exact hit wins over any nearby gap candidate"
  )
  Assert.isNil(
    plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 193.5, y = 70 }, {}, plan),
    "an equidistant tie between two controls stays a miss"
  )
  Assert.isNil(
    plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 150, y = 70 }, {}, plan),
    "a gap point beyond the small tolerance stays a miss"
  )
  local mouseMapped = plan.mapInput({ type = "pointer_down", pointerId = MOUSE, x = 193, y = 70 }, {}, plan)
  Assert.notNil(mouseMapped, "a mouse press on the same gap receives gap assistance")
  Assert.deepEqual(
    { type = mouseMapped.type, id = mouseMapped.id },
    { type = "name_control", id = "back" },
    "the unique nearer control answers the gap click exactly once"
  )
end

function T.tests.options_touch_in_a_unique_pill_gap_arms_the_nearer_stop()
  local plan = optionsPlan()
  local mapped = plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 154, y = 36 }, {}, plan)
  local hit = assert(mapped ~= nil and mapped.hit, "a touch 2 host units past a pill edge is not a miss")
  Assert.deepEqual(
    { target = hit.target, control = hit.control, index = hit.index },
    { target = "textSpeed", control = "value", index = 1 },
    "the unique nearer stop arms through the shared content geometry"
  )
end

function T.tests.options_exact_hits_win_and_ties_distant_points_and_scrolled_rows_stay_misses()
  local plan = optionsPlan()
  local exact = plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 130, y = 36 }, {}, plan)
  local exactHit = assert(exact ~= nil and exact.hit, "the exact pill answers a touch")
  Assert.deepEqual(
    { target = exactHit.target, control = exactHit.control, index = exactHit.index },
    { target = "textSpeed", control = "value", index = 1 },
    "an exact hit wins over any nearby gap candidate"
  )
  local tie = plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 156, y = 36 }, {}, plan)
  Assert.isTrue(tie == nil or tie.hit == nil, "an equidistant tie between two pills stays a miss")
  local far = plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 180, y = 84 }, {}, plan)
  Assert.isTrue(far == nil or far.hit == nil, "a gap point beyond the small tolerance stays a miss")
  local mouse = plan.mapInput({ type = "pointer_down", pointerId = MOUSE, x = 154, y = 36 }, {}, plan)
  local mouseHit = assert(mouse ~= nil and mouse.hit, "a mouse press 2 host units past a pill edge is not a miss")
  Assert.deepEqual(
    { target = mouseHit.target, control = mouseHit.control, index = mouseHit.index },
    { target = "textSpeed", control = "value", index = 1 },
    "the unique nearer stop answers the gap click through the shared content geometry"
  )
  local scrolled = plan.mapInput({ type = "pointer_down", pointerId = TOUCH, x = 100, y = 180 }, {}, plan)
  Assert.isTrue(scrolled == nil or scrolled.hit == nil, "a press on footer chrome outside its buttons never arms a row")
end

return T
