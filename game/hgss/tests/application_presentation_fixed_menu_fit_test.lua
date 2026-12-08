-- Fixed retail menus on narrow and tiny hosts through the shared
-- placement owner: the canonical naming pane spends the full assigned
-- width when height allows, a host below any safe integer body keeps an
-- uncropped emergency body instead of going blank, and the lowered naming
-- pane stays clamped inside its usable region. Exact adjacent keys keep
-- mapping to themselves through the published placement, and a resize
-- between press and release retires the old capture. Headless: injected
-- host facts and the production layout, naming, and presentation owners.

local Assert = require("tests.support.Assert")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local DisplayContext = require("libs.ui.src.DisplayContext")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local NamingInterface = require("game.hgss.src.newgame.NamingInterface")
local NamingScreenLayout = require("libs.hgss.src.ui.NamingScreenLayout")

local T = {
  metadata = { tags = { "menu", "presentation" } },
  tests = {},
}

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

local function topologyFor(width, height, touch)
  return {
    surfaces = {
      {
        id = "main",
        rect = { x = 0, y = 0, width = width, height = height },
        role = "world",
        touch = touch,
      },
    },
  }
end

local function contextFor(width, height, ratio, touch, mode)
  local display = DisplayContext.new({
    graphics = graphics(width, height, ratio),
    topologyProvider = function()
      return topologyFor(width, height, touch)
    end,
    menuScaleModeProvider = function()
      return mode or "fit"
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

function T.tests.narrow_phone_spends_the_full_width_on_the_canonical_naming_pane()
  local context = contextFor(360, 800, 2, true)
  local resolvers = NamingInterface.defaults()
  local plan = resolvers.tall(context, {})
  local pane = assert(plan.panes[1], "the naming pane places on a tall phone")
  local placement = pane.placement
  Assert.near(placement.frame.width, 360, 1e-9, "the canonical pane spans the full assigned width")
  Assert.near(placement.scale, 360 / 256, 1e-9, "the narrow phone fits at the exact host ratio")
  Assert.near(placement.pixelScale, 2.8125, 1e-9, "the 720-physical-pixel width magnifies 2.8125x")
  local crop = placement.crop or { left = 0, right = 0, top = 0, bottom = 0 }
  Assert.deepEqual(crop, { left = 0, right = 0, top = 0, bottom = 0 }, "the maximized pane hides no authored pixel")
  Assert.deepEqual(
    placement.visibleLogicalRect,
    { x = 0, y = 0, width = 256, height = 192 },
    "the maximized pane keeps every source pixel visible"
  )
end

function T.tests.exact_adjacent_naming_keys_map_to_themselves_through_the_published_placement()
  local context = contextFor(360, 800, 2, true)
  local resolvers = NamingInterface.defaults()
  local plan = resolvers.tall(context, {})
  local pane = assert(plan.panes[1], "the naming pane places")
  local layout = assert(plan.content.layout, "the naming plan carries its canonical child layout")
  local first = layout.cells[2][1]
  local second = layout.cells[2][2]
  local firstCenter = { x = first.x + first.width / 2, y = first.y + first.height / 2 }
  local secondCenter = { x = second.x + second.width / 2, y = second.y + second.height / 2 }
  local firstHit = assert(
    plan.mapInput({ type = "pointer_down", pointerId = "mouse:1", x = firstCenter.x, y = firstCenter.y }, {}, plan),
    "the first key answers its exact center"
  )
  Assert.deepEqual(
    { type = firstHit.type, row = firstHit.row, column = firstHit.column },
    { type = "name_cell", row = 2, column = 1 },
    "the exact first key maps to itself"
  )
  local secondHit = assert(
    plan.mapInput({ type = "pointer_down", pointerId = "mouse:1", x = secondCenter.x, y = secondCenter.y }, {}, plan),
    "the neighboring key answers its exact center"
  )
  Assert.deepEqual(
    { type = secondHit.type, row = secondHit.row, column = secondHit.column },
    { type = "name_cell", row = 2, column = 2 },
    "the exact neighbor maps to itself, never to the first key"
  )
  local hostX, hostY = LayoutGeometry.logicalToHost(pane.placement, firstCenter.x, firstCenter.y)
  local backX, backY = LayoutGeometry.hostToLogical(pane.placement, hostX, hostY)
  Assert.notNil(backX, "a rendered key center inverts through the published placement")
  Assert.notNil(backY, "a rendered key center inverts through the published placement")
  Assert.near(backX, firstCenter.x, 1e-6, "render and pointer inversion share the exact placement")
  Assert.near(backY, firstCenter.y, 1e-6, "render and pointer inversion share the exact placement")
end

function T.tests.lowered_naming_pane_stays_clamped_inside_its_usable_region()
  local context = contextFor(360, 300, 1, true)
  local usable = assert(context.primary.usableBounds, "the short host keeps drawable space")
  local plan = NamingInterface.lowerCentered(context, {})
  local pane = assert(plan.panes[1], "the lowered naming pane places")
  Assert.isTrue(
    LayoutGeometry.contains(usable, pane.placement.frame),
    "the lowered pane never leaves its assigned region, even shifted toward the lower anchor"
  )
end

function T.tests.tiny_host_preserves_the_failure_signal_for_leaf_selection()
  local fitContext = contextFor(200, 150, 1, false, "fit")
  local fitPlacement = assert(
    ApplicationLayout.fullscreen(fitContext, { id = "content", width = 256, height = 192 }).placements["content"],
    "fit: the fractional lane still publishes its uncropped body"
  )
  Assert.isTrue(fitPlacement.scale < 1, "fit: the body fits below 1x")
  local integerContext = contextFor(200, 150, 1, false, "integer")
  Assert.isNil(
    ApplicationLayout.fullscreen(integerContext, { id = "content", width = 256, height = 192 }).placements["content"],
    "integer: a host below any safe integer body preserves the failure signal"
  )
  -- A chosen final body stays operable through the explicit emergency
  -- helper instead of an implicit shared fallback.
  local emergency = ApplicationLayout.emergencyBody(integerContext, { id = "content", width = 256, height = 192 })
  local placement = assert(emergency.placements["content"], "the explicit emergency body places")
  Assert.isTrue(placement.scale < 1, "the emergency body fits below 1x")
  Assert.deepEqual(
    placement.visibleLogicalRect or { x = 0, y = 0, width = 256, height = 192 },
    { x = 0, y = 0, width = 256, height = 192 },
    "the emergency body hides nothing instead of going blank"
  )
  -- An undersized pair reports its failure so the leaf can select its
  -- compact alternative; it never squeezes a fractional pair implicitly.
  local pair = ApplicationLayout.sideBySide(
    integerContext,
    { id = "upper", width = 256, height = 192 },
    { id = "lower", width = 256, height = 192 }
  )
  Assert.isNil(pair, "an unfittable integer pair selects the leaf fallback")
end

function T.tests.resize_between_press_and_release_retires_the_old_capture()
  local context = contextFor(360, 800, 2, true)
  local session = ApplicationPresentation.new(NamingInterface.defaults())
  local view = {}
  local plan = session:resolve(context.measurement, view)
  local pane = assert(plan.panes[1], "the naming pane places before the press")
  local hostX, hostY = LayoutGeometry.logicalToHost(pane.placement, 128, 96)
  local down = session:mapInput({ { type = "pointer_down", pointerId = "touch:0", x = hostX, y = hostY } }, view)
  Assert.equal(#down, 1, "the press arms inside the naming pane")
  local resized = contextFor(700, 800, 2, true)
  session:resolve(resized.measurement, view)
  local resizedHostX, resizedHostY =
    LayoutGeometry.logicalToHost(assert(session:plan().panes[1], "the resized plan places").placement, 128, 96)
  local up =
    session:mapInput({ { type = "pointer_up", pointerId = "touch:0", x = resizedHostX, y = resizedHostY } }, view)
  Assert.isTrue(#up >= 1, "the reflow answers the stale release")
  Assert.equal(up[1].type, "pointer_cancel", "a resize between down and up cancels the old capture first")
  for _, event in ipairs(up) do
    Assert.isFalse(
      event.type == "name_cell" or event.type == "name_control",
      "no stale release activates a naming target on the new geometry"
    )
  end
  session:dispose()
end

return T
