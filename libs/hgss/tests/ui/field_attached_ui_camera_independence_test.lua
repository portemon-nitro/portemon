-- Field-attached interface framing: camera zoom never resizes dialogue, choice,
-- or menu surfaces; the committed menu policy and density do.

local Assert = require("tests.support.Assert")
local DisplayContext = require("libs.ui.src.DisplayContext")
local DialoguePresentationLayout = require("libs.hgss.src.ui.DialoguePresentationLayout")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldPixelScale = require("libs.hgss.src.presentation.FieldPixelScale")
local FieldPresentation = require("data.manifests.field_presentation")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local FieldUiFixture = require("tests.support.FieldUiFixture")

local T = {}
local EPSILON = 1e-9

local function cameraProfile()
  return {
    projectionType = "perspective",
    distanceTiles = 10,
    angleXRaw = -8192,
    angleYRaw = 0,
    halfFovRadians = math.rad(15),
    fullVerticalFovRadians = math.rad(30),
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
end

local function stubHosts(runtime)
  runtime.menuHost = {
    resize = function() end,
    setScreenTopology = function() end,
  }
  runtime.yesNoHost = {
    resize = function() end,
    setScreenTopology = function() end,
  }
  runtime.martHost = {
    refreshPresentation = function() end,
  }
end

local function buildRuntime(width, height, ratio, topology, menuMode)
  local originalLoad = FieldRuntime._load
  FieldRuntime._load = function() end
  local runtime = nil
  local ok, err = pcall(function()
    runtime = FieldRuntime.new({ versionId = "heartgold", saveId = "save-00000001" }, {
      presentation = false,
      displayContext = DisplayContext.new({
        graphics = {
          getDimensions = function()
            return width, height
          end,
          getDPIScale = function()
            return ratio
          end,
        },
        topologyProvider = function()
          return topology
        end,
        menuScaleModeProvider = function()
          return menuMode
        end,
      }),
    })
  end)
  FieldRuntime._load = originalLoad
  Assert.isTrue(ok, "field runtime builds for measurement: " .. tostring(err))
  runtime.viewport = FieldViewport.new(width, height, { mode = "expanded" })
  runtime.fieldPixelScale = FieldPixelScale.new(FieldPresentation.fieldScale)
  runtime.camera = FieldCamera.new(cameraProfile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  stubHosts(runtime)
  runtime:resizePresentation(width, height, topology)
  return runtime
end

local function worldTopology(width, height, extra)
  local spec = {
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    touch = true,
    role = "world",
  }
  if extra ~= nil then
    for key, value in pairs(extra) do
      spec[key] = value
    end
  end
  return ScreenTopology.oneDisplay(spec)
end

local function snapshotMenu(runtime)
  local context = runtime:menuPresentationContext()
  return {
    bounds = {
      x = context.bounds.x,
      y = context.bounds.y,
      width = context.bounds.width,
      height = context.bounds.height,
    },
    preferredScale = context.preferredScale,
    pixelRatio = context.pixelRatio,
    mode = context.menuScaleMode or context.mode,
    placement = context.placement,
  }
end

function T.camera_zoom_leaves_attached_interface_geometry_untouched()
  local width, height, ratio = 1280, 720, 1
  local runtime = buildRuntime(width, height, ratio, worldTopology(width, height), "integer")
  local ok, err = pcall(function()
    local before = snapshotMenu(runtime)
    Assert.notNil(before.pixelRatio, "the menu context carries the measured framebuffer ratio")
    Assert.notNil(before.mode, "the menu context carries the committed menu policy")
    Assert.equal(before.pixelRatio, ratio, "the menu context ratio matches the display")

    runtime.fieldPixelScale:zoomIn()
    runtime:applyFieldPixelScaleChange()
    local zoomed = snapshotMenu(runtime)
    Assert.deepEqual(zoomed.bounds, before.bounds, "camera zoom never moves the menu anchor")
    Assert.equal(zoomed.preferredScale, before.preferredScale, "camera zoom never resizes the menu")
    Assert.equal(zoomed.pixelRatio, before.pixelRatio, "camera zoom never changes the density")
    Assert.equal(zoomed.mode, before.mode, "camera zoom never changes the menu policy")
    if zoomed.placement ~= nil or before.placement ~= nil then
      Assert.deepEqual(zoomed.placement, before.placement, "camera zoom never moves the resolved placement")
    end

    runtime.fieldPixelScale:reset()
    runtime:applyFieldPixelScaleChange()
    local settled = snapshotMenu(runtime)
    Assert.deepEqual(settled.bounds, before.bounds, "reset never moves the menu anchor")
    Assert.equal(settled.preferredScale, before.preferredScale, "reset restores the interface scale")
  end)
  pcall(function()
    runtime:dispose()
  end)
  if not ok then
    error(tostring(err), 0)
  end
end

function T.narrow_density_uses_fit_policy_for_the_dialogue_strip()
  local width, height, ratio = 360, 800, 2
  local padTopology = worldTopology(width, height, {
    occupiedRegions = { { x = 0, y = 584, width = 360, height = 216 } },
  })
  local runtime = buildRuntime(width, height, ratio, padTopology, "fit")
  local ok, err = pcall(function()
    local context = runtime:menuPresentationContext()
    Assert.equal(context.mode or context.menuScaleMode, "fit", "the menu context follows the committed fit policy")
    Assert.equal(context.pixelRatio, ratio, "the menu context carries the hidpi ratio")

    local cursor = FieldUiFixture.manifest().dialogueFrames.continueCursor.placement
    local bounds = context.bounds
    local maxHostScale = math.min(bounds.width / 256, bounds.height / 48)
    local placement = LayoutGeometry.centeredFit(bounds, 256, 48, {
      pixelRatio = ratio,
      maxScale = maxHostScale,
      verticalAnchor = "bottom",
    })
    Assert.equal(placement.pixelMode, "fit", "the strip fit carries the fractional marker")
    Assert.near(
      placement.pixelScale,
      placement.scale * ratio,
      EPSILON,
      "host scale times the ratio equals the physical scale"
    )

    local presentation = DialoguePresentationLayout.compute(bounds, { placement = placement, cursorPlacement = cursor })
    Assert.near(presentation.outerRect.x, placement.frame.x, EPSILON, "the strip draws from the shared placement")
    Assert.near(presentation.outerRect.y, placement.frame.y, EPSILON, "the strip stays bottom anchored")
    Assert.near(presentation.outerRect.width, placement.frame.width, EPSILON, "draw and hit share the width")
    Assert.near(presentation.outerRect.height, placement.frame.height, EPSILON, "draw and hit share the height")

    local before = snapshotMenu(runtime)
    runtime.fieldPixelScale:zoomOut()
    runtime:applyFieldPixelScaleChange()
    runtime.fieldPixelScale:zoomIn()
    runtime:applyFieldPixelScaleChange()
    local after = snapshotMenu(runtime)
    Assert.deepEqual(after.bounds, before.bounds, "camera zoom never moves the fit anchor")
    Assert.equal(after.pixelRatio, before.pixelRatio, "camera zoom never changes the fit density")
  end)
  pcall(function()
    runtime:dispose()
  end)
  if not ok then
    error(tostring(err), 0)
  end
end

return { tests = T }
