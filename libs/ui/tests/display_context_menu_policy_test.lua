-- Committed density policy behind every application measurement: one
-- effective menu mode travels with the fresh host facts, defaults to the
-- integer lane for existing library consumers, and enters the structural
-- signature so a policy-only commit invalidates the published plan and
-- retires a held pointer before it can land on the new geometry. The
-- provider sees the validated actual topology, never transient input or
-- platform state owned elsewhere.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local DisplayContext = require("libs.ui.src.DisplayContext")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = { tests = {} }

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

local function singleTouchSurface()
  return {
    surfaces = {
      {
        id = "main",
        rect = { x = 0, y = 0, width = 360, height = 800 },
        role = "world",
        touch = true,
      },
    },
  }
end

local function openContext(mode)
  return DisplayContext.new({
    graphics = graphics(360, 800, 2),
    topologyProvider = function()
      return singleTouchSurface()
    end,
    menuScaleModeProvider = function()
      return mode
    end,
  })
end

function T.tests.measurement_publishes_an_explicit_menu_mode_defaulting_to_integer()
  local plain = DisplayContext.new({
    graphics = graphics(360, 800, 2),
    topologyProvider = function()
      return singleTouchSurface()
    end,
  })
  Assert.equal(
    plain:measure().menuScaleMode,
    "integer",
    "a measurement without a policy provider stays on the integer lane"
  )
  local fitted = openContext("fit")
  Assert.equal(fitted:measure().menuScaleMode, "fit", "the injected policy decision travels with the measurement")
end

function T.tests.mode_enters_the_structural_signature_and_stays_stable_otherwise()
  local fitted = openContext("fit")
  local first = fitted:measure()
  local second = fitted:measure()
  Assert.equal(first.signature, second.signature, "repeated measures share one signature")
  Assert.equal(first.menuScaleMode, second.menuScaleMode, "the mode is stable across repeated measures")
  local integer = openContext("integer")
  local other = integer:measure()
  Assert.isTrue(
    other.signature ~= first.signature,
    "a mode-only policy change alters the signature so plans re-resolve"
  )
end

function T.tests.provider_sees_the_validated_actual_topology()
  local seen = nil
  local context = DisplayContext.new({
    graphics = graphics(360, 800, 2),
    topologyProvider = function()
      return singleTouchSurface()
    end,
    menuScaleModeProvider = function(topology)
      seen = topology
      return "fit"
    end,
  })
  local measurement = context:measure()
  Assert.equal(measurement.menuScaleMode, "fit", "the provider decision is published")
  Assert.isTrue(type(seen) == "table", "the provider observes the actual topology")
  local surfaces = assert(seen.surfaces, "the provider observes the actual surfaces")
  Assert.equal(#surfaces, 1, "the provider observes the single phone surface")
  Assert.equal(surfaces[1].touch, true, "the provider observes the touch capability")
  Assert.equal(surfaces[1].role, "world", "the provider observes the surface role")
  Assert.throws(function()
    DisplayContext.new({
      graphics = graphics(360, 800, 2),
      topologyProvider = function()
        return singleTouchSurface()
      end,
      menuScaleModeProvider = function()
        return "magnified"
      end,
    }):measure()
  end, "an invalid provider decision fails at measurement")
end

local function stubPlan()
  local placement = {
    frame = { x = 0, y = 0, width = 360, height = 800 },
    origin = { x = 0, y = 0 },
    scale = 360 / 256,
    logicalWidth = 256,
    logicalHeight = 192,
    clipRect = { x = 0, y = 0, width = 360, height = 800 },
  }
  return {
    panes = { { id = "content", placement = placement, interactive = true } },
    frames = {},
    content = {},
    inputKey = "density-probe",
    render = function(_, _, _) end,
    mapInput = function(event, _, _)
      if event.type == "pointer_down" then
        return { type = "probe-activate", x = event.x, y = event.y }
      end
      if event.type == "pointer_up" then
        return { type = "probe-release", x = event.x, y = event.y }
      end
      return nil
    end,
  }
end

function T.tests.mode_only_change_retires_a_held_press_before_it_can_land()
  local plan = stubPlan()
  local function resolver(_, _)
    return plan
  end
  local session = ApplicationPresentation.new({
    dualDisplay = resolver,
    nativeLike = resolver,
    wide = resolver,
    tall = resolver,
  })
  local view = {}
  session:resolve(openContext("integer"):measure(), view)
  local down = session:mapInput({ { type = "pointer_down", pointerId = "touch:0", x = 10, y = 10 } }, view)
  Assert.equal(#down, 1, "the down arms inside the interactive pane")
  Assert.equal(down[1].type, "probe-activate", "the down reaches the leaf mapper")
  session:resolve(openContext("fit"):measure(), view)
  local up = session:mapInput({ { type = "pointer_up", pointerId = "touch:0", x = 10, y = 10 } }, view)
  Assert.isTrue(#up >= 1, "the reflow answers the stale release")
  Assert.equal(up[1].type, "pointer_cancel", "a mode-only reflow cancels the held press first")
  Assert.equal(up[1].pointerId, "touch:0", "the cancellation names the held pointer")
  local activations = 0
  for _, event in ipairs(up) do
    if event.type == "probe-release" then
      activations = activations + 1
    end
  end
  Assert.equal(activations, 0, "no stale release activates on the new geometry")
  session:dispose()
end

return T
