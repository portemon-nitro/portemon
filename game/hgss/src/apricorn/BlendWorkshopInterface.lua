-- Resolves the original blend workshop's single interactive logical pane
-- through the shared application layout, with the one published plan
-- driving both paint and pointer inversion.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local BlendWorkshopMenuSurface = require("libs.hgss.src.ui.BlendWorkshopMenuSurface")

local BlendWorkshopInterface = {}

BlendWorkshopInterface.PANE_NATIVE = { id = "main", width = 256, height = 192 }
BlendWorkshopInterface.INPUT_KEY = "blend-workshop"
BlendWorkshopInterface.INACTIVE_INPUT_KEY = "blend-workshop-inactive"

local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }
local PANE_BOUNDS = { x = 0, y = 0, width = 256, height = 192 }

local function mapInput(event, status)
  if type(status) == "table" and status.open == false then
    return nil
  end
  if event.outside == true or event.paneId ~= BlendWorkshopInterface.PANE_NATIVE.id then
    return nil
  end
  if type(event.x) ~= "number" or type(event.y) ~= "number" then
    return nil
  end
  if event.type == "pointer_down" or event.type == "pointer_move" or event.type == "pointer_up" then
    return event
  end
  return nil
end

local function render(resources, status, plan)
  local graphics = assert(resources.graphics, "workshop drawing borrows the host graphics namespace")
  local panes = assert(plan.panes, "workshop plan carries its panes")
  if #panes == 0 then
    return
  end
  assert(#panes == 1, "the workshop presents one logical pane")
  local pane = assert(panes[1], "workshop plan carries its pane")
  LogicalSurface.draw(graphics, assert(pane.placement, "workshop pane carries its placement"), function()
    BlendWorkshopMenuSurface.render(resources, status, plan)
  end)
end

local function inactivePlan(inputKey)
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = inputKey,
    render = render,
    mapInput = mapInput,
  }
end

---@param commands table<string, MenuSurface.CommandSpec>
---@return table<string, fun(context: ApplicationLayout.Context, status: table<string, unknown>): ApplicationPlan>
function BlendWorkshopInterface.defaults(commands)
  assert(type(commands) == "table", "workshop interface needs its one command binding")
  local function resolveGeometry(context, configuration)
    if configuration == "wide" or configuration == "tall" then
      return ApplicationLayout.framed(context, BlendWorkshopInterface.PANE_NATIVE, {
        maxOverdraw = ZERO_CROP,
        protectedRect = PANE_BOUNDS,
      })
    end
    return ApplicationLayout.coverOrFrame(context, BlendWorkshopInterface.PANE_NATIVE, {
      maxOverdraw = ZERO_CROP,
      protectedRect = PANE_BOUNDS,
    })
  end
  local function resolve(context, status)
    assert(type(status) == "table", "workshop application plan requires its status")
    if status.open == false then
      return inactivePlan(BlendWorkshopInterface.INACTIVE_INPUT_KEY)
    end
    local view = assert(status.view, "workshop application plan requires its semantic view")
    local geometry = resolveGeometry(context, assert(context.configuration, "workshop layout needs its configuration"))
      or { placements = {}, frames = {} }
    local placement = geometry.placements ~= nil and geometry.placements[BlendWorkshopInterface.PANE_NATIVE.id] or nil
    if placement == nil then
      geometry = ApplicationLayout.emergencyBody(context, BlendWorkshopInterface.PANE_NATIVE)
      placement = geometry.placements ~= nil and geometry.placements[BlendWorkshopInterface.PANE_NATIVE.id] or nil
    end
    local panes = {}
    if placement ~= nil then
      panes[1] = { id = BlendWorkshopInterface.PANE_NATIVE.id, placement = placement, interactive = true }
    end
    local menuSurface, focusId = BlendWorkshopMenuSurface.resolve(view, commands)
    return {
      panes = panes,
      frames = geometry.frames or {},
      content = { menuSurface = menuSurface, focusId = focusId },
      inputKey = BlendWorkshopInterface.INPUT_KEY,
      render = render,
      mapInput = mapInput,
    }
  end
  return {
    dualDisplay = resolve,
    nativeLike = resolve,
    wide = resolve,
    tall = resolve,
  }
end

return BlendWorkshopInterface
