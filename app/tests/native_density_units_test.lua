-- Lower-layer density contracts behind the acceptance scenarios: native
-- roots resolve identical host geometry at any framebuffer density and
-- origin, cover transforms invert exactly once, compact regions keep
-- compact actions, pointer devices share one visible action, and the
-- attached pad and overlay layouts ignore density.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local LauncherLayout = require("app.src.launcher.LauncherLayout")
local MainMenuInterface = require("app.src.mainmenu.MainMenuInterface")
local SaveEditorInterface = require("app.src.saveeditor.SaveEditorInterface")

local T = {}

local function fonts()
  local body = { height = 12, widthPerCharacter = 6 }
  function body:getHeight()
    return self.height
  end
  function body:getWidth(text)
    return #tostring(text) * self.widthPerCharacter
  end
  function body:getWrap(text, _)
    return #tostring(text) * self.widthPerCharacter, { tostring(text) }
  end
  local prompt = { height = 10, widthPerCharacter = 5 }
  function prompt:getHeight()
    return self.height
  end
  function prompt:getWidth(text)
    return #tostring(text) * self.widthPerCharacter
  end
  function prompt:getWrap(text, _)
    return #tostring(text) * self.widthPerCharacter, { tostring(text) }
  end
  return { body = body, prompt = prompt }
end

function T.native_roots_hold_host_size_across_ratios_and_safe_origins()
  local sizes = {
    { width = 360, height = 800 },
    { width = 800, height = 600 },
    { width = 464, height = 232 },
  }
  local origins = { { x = 0, y = 0 }, { x = 12, y = 18 } }
  for _, size in ipairs(sizes) do
    for _, origin in ipairs(origins) do
      local bounds = { x = origin.x, y = origin.y, width = size.width, height = size.height }
      local expectedScale = math.min(3, size.width / 256, size.height / 192)
      local first = nil
      for _, ratio in ipairs({ 1, 1.25, 2, 3 }) do
        local surface = LauncherLayout.surface(bounds, ratio)
        Assert.equal(surface.placement.pixelMode, "fit")
        Assert.near(surface.placement.scale, expectedScale, 1e-9, "host magnification ignores framebuffer density")
        Assert.near(
          surface.placement.pixelScale,
          expectedScale * ratio,
          1e-9,
          "physical magnification applies the framebuffer ratio exactly once"
        )
        Assert.near(
          surface.logicalViewport.width,
          size.width / expectedScale,
          1e-9,
          "the logical viewport spans the usable host width"
        )
        Assert.near(
          surface.logicalViewport.height,
          size.height / expectedScale,
          1e-9,
          "the logical viewport spans the usable host height"
        )
        Assert.near(surface.placement.frame.x, origin.x, 1e-9, "the frame starts at the safe origin")
        Assert.near(surface.placement.frame.y, origin.y, 1e-9, "the frame starts at the safe origin")
        if first == nil then
          first = surface
        else
          Assert.near(
            surface.placement.scale,
            first.placement.scale,
            1e-9,
            "equal hosts share one magnification across densities"
          )
        end
        -- The published cover inverts exactly: interior logical points
        -- round-trip through host units with no second transform. (The
        -- far edge is half-open by contract, so corners stop epsilon
        -- inside it.)
        local inset = 0.5
        for _, point in ipairs({
          { 0, 0 },
          { surface.logicalViewport.width / 2, surface.logicalViewport.height / 3 },
          {
            surface.logicalViewport.width - inset,
            surface.logicalViewport.height - inset,
          },
        }) do
          local hostX, hostY = LayoutGeometry.logicalToHost(surface.placement, point[1], point[2])
          local backX, backY = LayoutGeometry.hostToLogical(surface.placement, hostX, hostY)
          Assert.notNil(backX, "the cover frame contains its own interior")
          Assert.near(backX, point[1], 1e-7, "logical host logical round-trips")
          Assert.near(backY, point[2], 1e-7, "logical host logical round-trips")
        end
        local rect = { x = 10, y = 20, width = 40, height = 30 }
        local hostRect = LayoutGeometry.logicalRectToHost(surface.placement, rect)
        Assert.near(hostRect.width, 40 * expectedScale, 1e-7, "host extents scale once")
        Assert.near(hostRect.height, 30 * expectedScale, 1e-7, "host extents scale once")
        local cornerX, cornerY = LayoutGeometry.hostToLogical(surface.placement, hostRect.x, hostRect.y)
        Assert.near(cornerX, 10, 1e-7, "rect origins invert exactly")
        Assert.near(cornerY, 20, 1e-7, "rect origins invert exactly")
      end
    end
  end
end

local function menuView()
  return {
    globalActions = { { id = "new-game", kind = "new_game" } },
    saves = {},
    focus = { region = "global", actionId = "new-game" },
  }
end

local function menuContext(bounds, ratio, mode)
  return {
    measurement = { pixelRatio = ratio, menuScaleMode = mode },
    primary = { usableBounds = bounds },
    secondary = nil,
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

function T.native_interfaces_ignore_the_committed_menu_mode()
  local bounds = { x = 0, y = 0, width = 360, height = 800 }
  local menuInteger = MainMenuInterface.resolve(menuContext(bounds, 2, "integer"), menuView())
  local menuFit = MainMenuInterface.resolve(menuContext(bounds, 2, "fit"), menuView())
  local integerPlacement = assert(menuInteger.panes[1].placement)
  local fitPlacement = assert(menuFit.panes[1].placement)
  Assert.near(fitPlacement.scale, integerPlacement.scale, 1e-9, "the startup menu ignores the menu policy")
  Assert.near(
    menuFit.content.width,
    menuInteger.content.width,
    1e-9,
    "the startup menu viewport ignores the menu policy"
  )
  Assert.near(
    menuFit.content.height,
    menuInteger.content.height,
    1e-9,
    "the startup menu viewport ignores the menu policy"
  )

  local editorContext = function(mode)
    return {
      configuration = "tall",
      measurement = { pixelRatio = 3, menuScaleMode = mode },
      primary = { surface = { id = "primary", touch = true }, usableBounds = bounds },
      secondary = nil,
    }
  end
  local editorInteger = SaveEditorInterface.resolve(editorContext("integer"), editorView())
  local editorFit = SaveEditorInterface.resolve(editorContext("fit"), editorView())
  Assert.near(
    editorFit.panes[1].placement.scale,
    editorInteger.panes[1].placement.scale,
    1e-9,
    "the save editor ignores the menu policy"
  )
  Assert.equal(editorFit.content.width, editorInteger.content.width, "the editor keeps one layout class")
end

function T.short_regions_keep_compact_actions_disjoint()
  local faces = fonts()
  local roomy = LauncherLayout.loading(300, 192, {
    receipt = "SoulSilver.nds",
    gameLabel = "SoulSilver",
    canCancel = true,
    fonts = faces,
  })
  local roomyCancel = assert(roomy.cancelRect, "the roomy loader keeps its escape action")
  Assert.equal(roomyCancel.height, 36, "a full-height region keeps the finger-sized action")
  local strained = LauncherLayout.loading(300, 191, {
    receipt = "SoulSilver.nds",
    gameLabel = "SoulSilver",
    canCancel = true,
    fonts = faces,
  })
  local strainedCancel = assert(strained.cancelRect, "a strained region stays escapable")
  Assert.equal(strainedCancel.height, 32, "a strained region keeps the compact action")
  for _, plan in ipairs({ roomy, strained }) do
    local cancel = assert(plan.cancelRect)
    local status = assert(plan.statusRect)
    Assert.isTrue(cancel.x >= 0 and cancel.y >= 0, "the escape action starts inside the viewport")
    Assert.isTrue(
      cancel.x + cancel.width <= plan.viewport.width and cancel.y + cancel.height <= plan.viewport.height,
      "the escape action ends inside the viewport"
    )
    Assert.isTrue(status.y + status.height <= cancel.y, "the status block ends above the footer action without overlap")
  end
end

function T.touch_and_mouse_share_the_visible_cancel_action()
  local width, height, ratio = 360, 800, 3
  local bounds = { x = 0, y = 0, width = width, height = height }
  local surface = LauncherLayout.surface(bounds, ratio)
  local plan = LauncherLayout.loading(surface.logicalViewport.width, surface.logicalViewport.height, {
    receipt = "SoulSilver.nds",
    gameLabel = "SoulSilver",
    canCancel = true,
    fonts = fonts(),
  })
  local cancel = assert(plan.cancelRect, "the running import keeps an escape action")
  local hostX, hostY =
    LayoutGeometry.logicalToHost(surface.placement, cancel.x + cancel.width / 2, cancel.y + cancel.height / 2)
  local Loading = require("app.src.launcher.LauncherLoadingPresentation")
  local stubRenderer = function()
    return {
      fonts = fonts(),
      drawLoading = function(_, view)
        return view.attemptId
      end,
    }
  end
  local cancelled = {}
  local function loading()
    return Loading.new({
      renderer = stubRenderer(),
      label = "SoulSilver",
      gameLabel = "SoulSilver",
      width = width,
      height = height,
      safeRect = bounds,
      pixelRatio = ratio,
      receipt = "SoulSilver.nds",
      attemptId = "shared-target",
      canCancel = true,
      onCancel = function()
        cancelled[#cancelled + 1] = true
      end,
    })
  end
  local mouse = loading()
  mouse:mousepressed(hostX, hostY, 1, false)
  mouse:mousereleased(hostX, hostY, 1, false)
  Assert.equal(#cancelled, 1, "the mouse press reaches the visible escape action")
  mouse:dispose()
  local touch = loading()
  touch:touchpressed(7, hostX, hostY)
  touch:touchreleased(7, hostX, hostY)
  Assert.equal(#cancelled, 2, "a true touch reaches the same visible escape action")
  touch:dispose()
end

function T.pad_and_overlay_layouts_ignore_density()
  local TouchGamepad = require("app.src.input.TouchGamepad")
  local width, height = 360, 800
  local safe = { x = 0, y = 0, width = width, height = height }
  local firstRects, firstRegions, firstPitches = nil, nil, nil
  for _, ratio in ipairs({ 1, 2, 3 }) do
    local pad = TouchGamepad.new({ drawButton = function() end })
    Assert.isTrue(pad:setGeometry(width, height, safe, ratio), "the pad admits the phone host")
    -- The host control rectangles and reservations are the density
    -- contract; only the raster pitch follows the framebuffer ratio. The
    -- plan field carries no other public accessor, so the owner test reads
    -- the published snapshot directly.
    local plan = assert(pad.plan, "the pad publishes its resolved plan")
    local rects = {}
    local pitches = {}
    for index, control in ipairs(plan.controls) do
      rects[index] = {
        x = control.rect.x,
        y = control.rect.y,
        width = control.rect.width,
        height = control.rect.height,
      }
      pitches[index] = control.placement.placement.pixelScale
    end
    local regions = {}
    for index, region in ipairs(plan.regions) do
      regions[index] = { x = region.x, y = region.y, width = region.width, height = region.height }
    end
    if firstRects == nil then
      firstRects, firstRegions, firstPitches = rects, regions, pitches
    else
      Assert.deepEqual(rects, firstRects, "pad host rects ignore the framebuffer ratio")
      Assert.deepEqual(regions, firstRegions, "pad reservations ignore the framebuffer ratio")
      local snapped = #pitches ~= #firstPitches
      for index, pitch in ipairs(pitches) do
        snapped = snapped or pitch ~= firstPitches[index]
      end
      Assert.isTrue(snapped, "raster pitches still track the framebuffer ratio")
    end
  end

  local PerformanceOverlay = require("app.src.PerformanceOverlay")
  local function drawRects(ratio)
    local overlay = PerformanceOverlay.new()
    overlay:setMode("simple")
    local now = 1000
    for _ = 1, 120 do
      now = now + 1 / 60
      overlay:sampleFrame(now)
    end
    local rects = {}
    local graphics = love.graphics
    local original = graphics.rectangle
    graphics.rectangle = function(mode, x, y, w, h, rx, ry)
      rects[#rects + 1] = { mode, x, y, w, h, rx, ry }
      return original(mode, x, y, w, h, rx, ry)
    end
    local ok, err = pcall(overlay.draw, overlay, graphics, safe, ratio)
    graphics.rectangle = original
    if overlay.release ~= nil then
      overlay:release()
    end
    if not ok then
      error(err, 0)
    end
    return rects
  end
  Assert.deepEqual(drawRects(3), drawRects(1), "overlay host geometry ignores the framebuffer ratio")
  Assert.isTrue(#drawRects(1) > 0, "the overlay paints its host strip")
end

return { tests = T }
