-- Pairs the companion screen's admitted leaf plan with its host pane:
-- the resolver publishes the exact MenuSurface token the view carries
-- in the plan content, and pointer edges forward pane-local over that
-- token, never hit-tested here. Paint delegates to the screen's own
-- render closure over the published view. The device is presented bare
-- in every host except the field's box picker, which takes the
-- application frame.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")

local PokewalkerInterface = {}

local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }

local function renderPlan(resources, renderView, plan)
  local renderPlanClosure = assert(renderView.renderPlan, "the companion view carries its render closure") --[[@as fun(resources: table<string, unknown>, view: table<string, unknown>, plan: table<string, unknown>)]]
  renderPlanClosure(resources, renderView, plan)
end

local function mapInput(event, view, plan)
  local eventType = event.type
  if eventType == "pointer_down" and event.outside == true then
    -- The field dismisses its child outright; the standalone route has
    -- nothing beside the device to return to, so the press is B.
    return { type = view.live == true and "cancel_outside" or "cancel" }
  end
  if eventType == "pointer_down" or eventType == "pointer_move" or eventType == "pointer_up" then
    return {
      type = eventType,
      pointerId = event.pointerId,
      x = event.x,
      y = event.y,
      menuPlan = plan.content.menuPlan,
    }
  end
  if eventType == "pointer_scroll" then
    return nil
  end
  return event
end

---@param view table<string, unknown>
---@return table<string, unknown> the host plan carrying the leaf token
local function planFor(view)
  local width = assert(view.width, "the companion plan needs its logical width") --[[@as integer]]
  local height = assert(view.height, "the companion plan needs its logical height") --[[@as integer]]
  local context = assert(view.layoutContext, "the companion plan needs its layout context")
  local native = { id = "walker", width = width, height = height }
  -- Only the field's box picker takes the application frame; the device
  -- itself and the standalone route present bare.
  local framed = view.live == true and view.phase == "box"
  local geometry
  if framed then
    geometry = ApplicationLayout.coverOrFrame(context, native, { maxOverdraw = ZERO_CROP })
  else
    geometry = ApplicationLayout.fullscreen(context, native, { maxOverdraw = ZERO_CROP })
  end
  if geometry.placements["walker"] == nil then
    -- A host too small for an integer device keeps the whole device
    -- visible at a fractional fit rather than publishing nothing.
    geometry = ApplicationLayout.emergencyBody(context, native)
  end
  local pane = geometry.placements["walker"]
  return {
    panes = pane ~= nil and { { id = "walker", placement = pane, interactive = true } } or {},
    frames = framed and geometry.frames or {},
    content = {
      menuPlan = assert(view.menuPlan, "the companion plan carries its admitted leaf plan"),
      width = width,
      height = height,
    },
    inputKey = "pokewalker",
    render = renderPlan,
    mapInput = mapInput,
  }
end

---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): table<string, unknown>>
function PokewalkerInterface.defaults()
  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function resolve(context, view)
    view.layoutContext = context
    return planFor(view)
  end
  return {
    dualDisplay = resolve,
    nativeLike = resolve,
    wide = resolve,
    tall = resolve,
  }
end

return PokewalkerInterface
