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

-- Unused-gap assistance stays leaf-local and conservative: an exact authored
-- hit always wins; only a real touch or mouse press landing in a small unused
-- gap between authored controls may activate the unique nearer control. The gap
-- distance measures to the control rectangle edge in host units through the
-- published pane scale; at most 4 host units reach, and a near tie (under 1
-- host unit apart) stays a miss so dense keys never steal from each other.
local GAP_REACH_HOST = 4
local GAP_TIE_HOST = 1

---@param event table<string, unknown>
---@return boolean true for a real touch or mouse press
local function isAssistedPress(event)
  local id = event.pointerId
  return type(id) == "string" and (id:sub(1, 6) == "touch:" or id:sub(1, 6) == "mouse:")
end

---@param plan ApplicationPlan the resolved plan carrying the published pane
---@param event table<string, unknown> the session-inverted logical input
---@return number the published pane host scale, 1 without one
local function namingPaneScale(plan, event)
  if type(plan) == "table" and type(plan.panes) == "table" then
    if event.paneId ~= nil then
      for _, pane in ipairs(plan.panes) do
        if pane.id == event.paneId and type(pane.placement) == "table" then
          return pane.placement.scale or 1
        end
      end
    end
    for _, pane in ipairs(plan.panes) do
      if pane.interactive and type(pane.placement) == "table" and type(pane.placement.scale) == "number" then
        return pane.placement.scale
      end
    end
  end
  return 1
end

---@param rect table<string, number> authored control rectangle in logical pixels
---@param x number probe x in the same space
---@param y number probe y in the same space
---@return number edge distance in logical pixels
local function gapDistance(rect, x, y)
  local dx = 0
  if x < rect.x then
    dx = rect.x - x
  elseif x > rect.x + rect.width then
    dx = x - (rect.x + rect.width)
  end
  local dy = 0
  if y < rect.y then
    dy = rect.y - y
  elseif y > rect.y + rect.height then
    dy = y - (rect.y + rect.height)
  end
  return math.sqrt(dx * dx + dy * dy)
end

---@param layout table<string, unknown> canonical naming child layout
---@param x number logical probe x
---@param y number logical probe y
---@param scale number published pane host scale
---@return table<string, unknown>? the assisted control activation
local function assistNamingControl(layout, x, y, scale)
  if type(scale) ~= "number" or scale <= 0 then
    return nil
  end
  local reach = GAP_REACH_HOST / scale
  local tie = GAP_TIE_HOST / scale
  local best = nil ---@type table<string, unknown>?
  local bestDistance = math.huge
  local secondDistance = nil ---@type number?
  local function consider(distance, result)
    if distance > reach then
      return
    end
    if best == nil or distance < bestDistance then
      secondDistance = bestDistance
      best = result
      bestDistance = distance
    elseif secondDistance == nil or distance < secondDistance then
      secondDistance = distance
    end
  end
  for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok" }) do
    consider(gapDistance(layout.controls[id], x, y), { type = "name_control", id = id })
  end
  for row = 2, 6 do
    for column = 1, 13 do
      local cell = layout.cells[row][column]
      if cell.width > 0 and cell.height > 0 then
        consider(gapDistance(cell, x, y), { type = "name_cell", row = row, column = column })
      end
    end
  end
  if best == nil then
    return nil
  end
  if secondDistance ~= nil and (secondDistance - bestDistance) < tie then
    return nil
  end
  return best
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
  if isAssistedPress(event) then
    return assistNamingControl(layout, x, y, namingPaneScale(plan, event))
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
  local frame = assert(placement.frame, "the naming pane placement needs its frame")
  local droppedY = (usable.y + usable.height * 0.75) - (frame.y + frame.height / 2)
  local anchoredY
  if placement.pixelMode == "fit" then
    -- Explicit fractional placements keep exact origins: no integer snap.
    anchoredY = frame.y + droppedY
  else
    local ratio = assert(context.measurement.pixelRatio, "lower-centered naming requires the context pixel ratio")
    anchoredY = math.floor((frame.y + droppedY) * ratio + 0.5) / ratio
  end
  -- The lowered pane never leaves its assigned region, even shifted toward
  -- the lower anchor.
  local lowest = usable.y + usable.height - frame.height
  if lowest < usable.y then
    anchoredY = usable.y + (usable.height - frame.height) / 2
  else
    anchoredY = math.max(usable.y, math.min(anchoredY, lowest))
  end
  local shift = anchoredY - frame.y
  if shift ~= 0 then
    local origin = placement.origin or frame
    frame = {
      x = frame.x,
      y = anchoredY,
      width = frame.width,
      height = frame.height,
    }
    placement = {
      frame = frame,
      origin = { x = origin.x, y = origin.y + shift },
      scale = placement.scale,
      logicalWidth = placement.logicalWidth,
      logicalHeight = placement.logicalHeight,
      clipRect = { x = frame.x, y = frame.y, width = frame.width, height = frame.height },
      pixelMode = placement.pixelMode,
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
