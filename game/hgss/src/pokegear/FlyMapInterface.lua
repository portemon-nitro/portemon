-- Resolves the script-owned Town map and Fly selector's native panes through
-- the shared application layout cases: the information pane above the map
-- on dual displays and stacked tall layouts, beside it on wide layouts,
-- and the single interactive map pane on native-like single screens. The
-- information pane never takes input; taps there are consumed as application
-- interior, while the map pane inverts host pointer input into the
-- selector's logical 256x192 space through the published placements.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local PokegearFlyMapRenderer = require("libs.hgss.src.presentation.PokegearFlyMapRenderer")

local FlyMapInterface = {}

local INFORMATION = { id = "information", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local MAP = { id = "map", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }

local function render(resources, view, plan)
  local graphics = assert(resources.graphics, "Fly map drawing borrows the host graphics")
  local selector = { view = assert(view.view, "the fly status carries its selector view") }
  local content = { content = assert(plan.content, "the fly plan carries its payload") }
  for _, pane in ipairs(plan.panes) do
    LogicalSurface.draw(graphics, pane.placement, function()
      if pane.id == INFORMATION.id then
        PokegearFlyMapRenderer.renderInformation(resources, selector, content)
      else
        PokegearFlyMapRenderer.render(resources, selector, content)
      end
    end)
  end
end

-- The selector owns its touch geometry in logical pane space; a press
-- outside every pane and frame is dismissed nowhere (the Close label and
-- the B edge own cancellation), so outside presses are consumed silently.
local function mapInput(event)
  if event.type == "pointer_down" and event.outside == true then
    return nil
  end
  return event
end

local function plan(geometry, panes, inputKey, content)
  if geometry == nil then
    return {
      panes = {},
      frames = {},
      content = content,
      inputKey = inputKey .. "-inactive",
      render = render,
      mapInput = mapInput,
    }
  end
  local resolved = {}
  for _, pane in ipairs(panes) do
    local placement = geometry.placements[pane]
    if placement ~= nil then
      resolved[#resolved + 1] = { id = pane, placement = placement, interactive = pane == MAP.id }
    end
  end
  return {
    panes = resolved,
    frames = geometry.frames or {},
    content = content,
    inputKey = inputKey,
    render = render,
    mapInput = mapInput,
  }
end

---@param view { mode: string, content: table<string, unknown> } the resolve view behind resolution
---@return table<string, unknown> the fly content behind the plan
local function planContent(view)
  return assert(view.content, "the fly resolve view carries its payload")
end

---@param view { mode: string, content: table<string, unknown> } the resolve view behind resolution
---@return string
local function inputKey(view)
  if view.mode == "townMap" then
    return "town-map"
  end
  return "fly-map"
end

---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>
function FlyMapInterface.defaults()
  local function nativeLike(context, view)
    local content = planContent(view)
    return plan(
      ApplicationLayout.coverOrFrame(context, MAP, { maxOverdraw = ZERO_CROP }),
      { MAP.id },
      inputKey(view),
      content
    )
  end
  local function dualDisplay(context, view)
    local content = planContent(view)
    local geometry = ApplicationLayout.nativeDual(context, INFORMATION, MAP, {
      upper = { maxOverdraw = ZERO_CROP },
      lower = { maxOverdraw = ZERO_CROP },
    })
    return plan(geometry, { INFORMATION.id, MAP.id }, inputKey(view), content)
  end
  local function wide(context, view)
    local content = planContent(view)
    local geometry = ApplicationLayout.sideBySide(context, INFORMATION, MAP)
    if geometry == nil then
      return context.nativeLikeInterface(context, view)
    end
    return plan(geometry, { INFORMATION.id, MAP.id }, inputKey(view), content)
  end
  local function tall(context, view)
    local content = planContent(view)
    local geometry = ApplicationLayout.stacked(context, INFORMATION, MAP)
    if geometry == nil then
      return context.nativeLikeInterface(context, view)
    end
    return plan(geometry, { INFORMATION.id, MAP.id }, inputKey(view), content)
  end
  return {
    dualDisplay = dualDisplay,
    nativeLike = nativeLike,
    wide = wide,
    tall = tall,
  }
end

return FlyMapInterface
