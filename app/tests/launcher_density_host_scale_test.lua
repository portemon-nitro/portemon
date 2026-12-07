-- Density-independent native surfaces: the launcher, the startup menu and
-- the save editor resolve the same host geometry at equal host dimensions no
-- matter which framebuffer density the host reports.

local Assert = require("tests.support.Assert")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local LauncherLayout = require("app.src.launcher.LauncherLayout")
local MainMenuInterface = require("app.src.mainmenu.MainMenuInterface")
local SaveEditorInterface = require("app.src.saveeditor.SaveEditorInterface")

local T = {}

local function menuView()
  return {
    globalActions = { { id = "new-game", kind = "new_game" } },
    saves = {},
    focus = { region = "global", actionId = "new-game" },
  }
end

local function editorView()
  return {
    status = "opening",
    message = "Preparing save editor",
    section = "Player",
    scope = { id = "section:Player", epoch = 0 },
    textMetrics = {
      lineHeight = 12,
      measure = function(text)
        return #text * 6
      end,
    },
  }
end

local function menuContext(bounds, ratio)
  return {
    measurement = { pixelRatio = ratio },
    primary = { usableBounds = bounds },
    secondary = nil,
  }
end

local function editorContext(bounds, ratio)
  return {
    configuration = "tall",
    measurement = { pixelRatio = ratio },
    primary = { surface = { id = "primary", touch = true }, usableBounds = bounds },
    secondary = nil,
  }
end

function T.native_surfaces_hold_host_size_across_densities()
  local portrait = { x = 0, y = 0, width = 360, height = 800 }
  local portraitScale = portrait.width / 256
  local firstHost, editorWidths = nil, {}
  for _, ratio in ipairs({ 1, 2, 3 }) do
    local surface = LauncherLayout.surface(portrait, ratio)
    Assert.near(
      surface.placement.scale,
      portraitScale,
      1e-9,
      "portrait launcher magnification ignores framebuffer density"
    )
    Assert.near(
      surface.logicalViewport.width,
      256,
      1e-9,
      "portrait launcher viewport matches the readable reference width"
    )
    local hostX, hostY = LayoutGeometry.logicalToHost(surface.placement, 128, 300)
    if firstHost == nil then
      firstHost = { x = hostX, y = hostY }
    else
      Assert.near(hostX, firstHost.x, 1e-9, "the same logical target paints at the same host point")
      Assert.near(hostY, firstHost.y, 1e-9, "the same logical target paints at the same host point")
    end

    local menu = MainMenuInterface.resolve(menuContext(portrait, ratio), menuView())
    local menuPlacement = assert(menu.panes[1].placement, "the startup menu publishes its placement")
    Assert.near(menuPlacement.scale, portraitScale, 1e-9, "startup menu magnification ignores framebuffer density")

    local editor = SaveEditorInterface.resolve(editorContext(portrait, ratio), editorView())
    editorWidths[#editorWidths + 1] = editor.content.width
  end
  for index = 2, #editorWidths do
    Assert.equal(
      editorWidths[index],
      editorWidths[1],
      "the save editor keeps one layout class at equal host dimensions"
    )
  end

  local desktop = { x = 0, y = 0, width = 800, height = 600 }
  for _, ratio in ipairs({ 1, 2 }) do
    local surface = LauncherLayout.surface(desktop, ratio)
    Assert.near(surface.placement.scale, 3, 1e-9, "desktop launcher uses the full readable magnification")
  end
end

return { tests = T }
