-- Host placement of the menu-opened evolution scene with matching render
-- and input callbacks. Retail runs the scene on both DS screens (the
-- main screen carries the transformation animation and message, the sub
-- screen carries the always-visible backdrop plus the learn-menu rows
-- and the Summary picker), but the sub screen never carries standalone
-- interaction outside those prompts. On desktop hosts the paired
-- dual-screen layout leaves a permanently black lower pane, so this
-- interface presents the scene like the start menu: one canonical
-- 256x192 body pane, fullscreen in dual/native configurations and
-- centered in a static frame for wide/tall. The pane shows the main
-- animation normally and switches to the sub content while the learn
-- menu or the Summary move picker owns the scene. Touches in the
-- single pane reach the scene in lower-screen local coordinates only
-- while the sub content owns it; every other pointer edge is dropped.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
local LogicalSurface = require("libs.ui.src.LogicalSurface")

---@class EvolutionSceneInterface
local EvolutionSceneInterface = {}

local NATIVE = { id = "content", width = 256, height = 192 }
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }

---@param view table<string, unknown> evolution scene status
---@return boolean sub true while the sub screen carries the scene's interaction
local function subActive(view)
  local presentation = (view.evolution --[[@as table<string, unknown>]]).presentation --[[@as table<string, unknown>?]]
  return presentation ~= nil and (presentation.learnMenu ~= nil or presentation.phase == "summary")
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> evolution scene status
---@param plan ApplicationPlan
local function render(resources, view, plan)
  local graphics = assert(resources.graphics, "the evolution render borrows its host graphics")
  local evolution = assert(view.evolution, "the evolution status carries its scene view") --[[@as table<string, unknown>]]
  local drawResources = {
    graphics = graphics,
    assets = view.assets,
    windows = resources.windows,
    text = resources.text,
    summaryRenderer = resources.summaryRenderer,
  }
  local pane = assert(plan.panes[1], "the evolution plan carries its single content pane")
  local screen = subActive(view) and "sub" or "main"
  LogicalSurface.draw(graphics, pane.placement, function()
    if evolution.presentation == nil then
      graphics.setColor(0, 0, 0, 1)
      graphics.rectangle("fill", 0, 0, 256, 192)
    else
      BattleRenderer.drawEvolutionScreen(drawResources, evolution, screen --[[@as "main"|"sub"]], view.textPalette)
    end
  end)
end

---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> evolution scene status
---@return table<string, unknown>? lower-screen touch, nil for anything else
local function mapInput(event, view, _)
  if event.type == "pointer_down" and event.outside ~= true and subActive(view) then
    return { type = "pointer_down", pointerId = event.pointerId, x = event.x, y = event.y }
  end
  return nil
end

local function renderEmpty(_, _, _) end

---@return nil
local function mapInputEmpty(_, _, _)
  return nil
end

---@param panes table[] resolved panes
---@param frames table[] resolved outer frames
---@return ApplicationPlan
local function evolutionPlan(panes, frames)
  return {
    panes = panes,
    frames = frames,
    content = { body = { x = 0, y = 0, width = NATIVE.width, height = NATIVE.height } },
    inputKey = "evolution",
    render = render,
    mapInput = mapInput,
  }
end

---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
local function fullscreen(context, view)
  local geometry = ApplicationLayout.coverOrFrame(context, NATIVE, { maxOverdraw = ZERO_CROP })
  local placement = geometry.placements[NATIVE.id]
  if placement == nil then
    return {
      panes = {},
      frames = geometry.frames or {},
      content = {},
      inputKey = "evolution",
      render = renderEmpty,
      mapInput = mapInputEmpty,
    }
  end
  local _ = view
  return evolutionPlan({ { id = NATIVE.id, placement = placement, interactive = true } }, geometry.frames or {})
end

---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
local function framed(context, view)
  local geometry = ApplicationLayout.framed(context, NATIVE)
  if geometry == nil then
    return context.nativeLikeInterface(context, view)
  end
  local placement = geometry.placements[NATIVE.id]
  if placement == nil then
    return {
      panes = {},
      frames = {},
      content = {},
      inputKey = "evolution",
      render = renderEmpty,
      mapInput = mapInputEmpty,
    }
  end
  local _ = view
  return evolutionPlan({ { id = NATIVE.id, placement = placement, interactive = true } }, geometry.frames or {})
end

---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>
function EvolutionSceneInterface.defaults()
  return {
    dualDisplay = fullscreen,
    nativeLike = fullscreen,
    wide = framed,
    tall = framed,
  }
end

return EvolutionSceneInterface
