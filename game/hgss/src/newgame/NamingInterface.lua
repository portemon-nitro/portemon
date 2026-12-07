-- Parent-owned placement for the reusable Naming Screen child. One
-- canonical 256x192 crop-0 pane on the auxiliary surface for genuine pairs,
-- fullscreen for native-like, and a static centered pane for wide/tall.
-- Naming never carries outer decoration. The child layout always derives
-- from the full canonical logical region, never the visible clip; the child
-- itself carries no placement or scale. Input maps canonical pointer hits
-- to the existing controller entrypoints; activation stays on downs,
-- cancellation stays mute. Resolvers require the complete context the
-- owning session supplies.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local NamingScreenLayout = require("libs.hgss.src.ui.NamingScreenLayout")
local NativeDisplay = require("libs.ui.src.NativeDisplay")

---@class NamingInterface
local NamingInterface = {}

local NATIVE = { id = "content", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local CANONICAL_VIEWPORT = { x = 0, y = 0, width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local INPUT_KEY = "naming"
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> the naming semantic snapshot
---@param plan ApplicationPlan
local function renderNaming(resources, view, plan)
  local pane = plan.panes[1]
  if pane == nil then
    return
  end
  local graphics = assert(resources.graphics, "naming render needs its borrowed graphics")
  local renderer = assert(resources.namingRenderer, "naming render needs its borrowed renderer")
  local content = assert(plan.content, "the naming plan needs its canonical content")
  local layout = assert(content.layout, "the naming plan needs its canonical child layout")
  LogicalSurface.draw(graphics, pane.placement, function()
    renderer.draw(renderer, view, layout)
  end)
end

---@param event table<string, unknown> session-inverted logical input
---@param _ table<string, unknown>
---@param plan ApplicationPlan
---@return table<string, unknown>? the app event, or nil when naming ignores it
local function mapNamingInput(event, _, plan)
  local eventType = event.type
  if eventType ~= "pointer_down" then
    return nil
  end
  if event.outside == true then
    return nil
  end
  local x, y = event.x, event.y
  if type(x) ~= "number" or type(y) ~= "number" then
    return nil
  end
  local content = assert(plan.content, "the naming plan needs its canonical content")
  local layout = assert(content.layout, "the naming plan needs its canonical child layout")
  for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok" }) do
    if NamingScreenLayout.contains(layout.controls[id], x, y) then
      return { type = "name_control", id = id }
    end
  end
  for row = 1, 6 do
    for column = 1, 13 do
      if NamingScreenLayout.contains(layout.cells[row][column], x, y) then
        return { type = "name_cell", row = row, column = column }
      end
    end
  end
  return nil
end

local function noopRender(_, _, _) end

---@return nil
local function noopMap(_, _, _)
  return nil
end

---@return ApplicationPlan a valid inactive plan: no panes, no targets, cancellation still deliverable
local function inactivePlan()
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = "naming-inactive",
    render = noopRender,
    mapInput = noopMap,
  }
end

-- Fullscreen naming owns the target region on paired and native-like hosts.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
local function fullscreen(context, view)
  local geometry = ApplicationLayout.fullscreen(context, NATIVE, { maxOverdraw = ZERO_CROP })
  local placement = geometry.placements[NATIVE.id]
  if placement == nil then
    return inactivePlan()
  end
  local _ = view
  return {
    panes = { { id = NATIVE.id, placement = placement, interactive = true } },
    frames = {},
    content = { layout = NamingScreenLayout.compute(CANONICAL_VIEWPORT) },
    inputKey = INPUT_KEY,
    render = renderNaming,
    mapInput = mapNamingInput,
  }
end

-- Wide and tall hosts center the canonical child without decoration.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
local function centered(context, view)
  local geometry = ApplicationLayout.centered(context, NATIVE, {})
  if geometry == nil then
    return context.nativeLikeInterface(context, view)
  end
  local placement = geometry.placements[NATIVE.id]
  if placement == nil then
    return inactivePlan()
  end
  local _ = view
  return {
    panes = { { id = NATIVE.id, placement = placement, interactive = true } },
    frames = {},
    content = { layout = NamingScreenLayout.compute(CANONICAL_VIEWPORT) },
    inputKey = INPUT_KEY,
    render = renderNaming,
    mapInput = mapNamingInput,
  }
end

-- Tall Oak hosts center the canonical child on the lower part of the screen,
-- below Oak and his middle dialogue instead of over them. The fit itself
-- stays centered (so scale selection and the below-1x fallback are
-- unchanged); only the placed frame slides down so its center lands at
-- three-quarters of the usable height, on the physical grid.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
function NamingInterface.lowerCentered(context, view)
  local geometry = ApplicationLayout.centered(context, NATIVE, {})
  if geometry == nil then
    return context.nativeLikeInterface(context, view)
  end
  local placement = geometry.placements[NATIVE.id]
  if placement == nil then
    return inactivePlan()
  end
  local primary = assert(context.primary, "lower-centered naming requires its primary surface")
  local usable = assert(primary.usableBounds, "lower-centered naming requires drawable space")
  local ratio = assert(context.measurement.pixelRatio, "lower-centered naming requires the context pixel ratio")
  local frame = assert(placement.frame, "the naming pane placement needs its frame")
  local droppedY = (usable.y + usable.height * 0.75) - (frame.y + frame.height / 2)
  local anchoredY = math.floor((frame.y + droppedY) * ratio + 0.5) / ratio
  local shift = anchoredY - frame.y
  if shift ~= 0 then
    frame = {
      x = frame.x,
      y = anchoredY,
      width = frame.width,
      height = frame.height,
    }
    placement = {
      frame = frame,
      origin = { x = placement.origin.x, y = placement.origin.y + shift },
      scale = placement.scale,
      logicalWidth = placement.logicalWidth,
      logicalHeight = placement.logicalHeight,
      clipRect = { x = frame.x, y = frame.y, width = frame.width, height = frame.height },
      pixelScale = placement.pixelScale,
      pixelRatio = placement.pixelRatio,
      visibleLogicalRect = placement.visibleLogicalRect,
      crop = placement.crop,
    }
  end
  local _ = view
  return {
    panes = { { id = NATIVE.id, placement = placement, interactive = true } },
    frames = {},
    content = { layout = NamingScreenLayout.compute(CANONICAL_VIEWPORT) },
    inputKey = INPUT_KEY,
    render = renderNaming,
    mapInput = mapNamingInput,
  }
end

-- The default resolver set shares these stable functions; overrides replace
-- entries centrally at session composition.
---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>
function NamingInterface.defaults()
  return {
    dualDisplay = fullscreen,
    nativeLike = fullscreen,
    wide = centered,
    tall = centered,
  }
end

return NamingInterface
