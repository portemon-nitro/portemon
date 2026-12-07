-- Cutscene and capture framing: scripted camera work keeps its timing while the
-- tall-viewport presentation fits the canonical view and restores the zoom.

local Assert = require("tests.support.Assert")
local DisplayContext = require("libs.ui.src.DisplayContext")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldPixelScale = require("libs.hgss.src.presentation.FieldPixelScale")
local FieldPresentation = require("data.manifests.field_presentation")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}
local EPSILON = 1e-9

local function fieldProfile()
  return {
    projectionType = "perspective",
    distanceTiles = 0x0029AEC1 / 65536,
    angleXRaw = 0xDD62 - 0x10000,
    angleYRaw = 0,
    halfFovRadians = (0x05C1 / 65536) * 2 * math.pi,
    fullVerticalFovRadians = (0x05C1 / 65536) * 4 * math.pi,
    nearTiles = 0x00096000 / 65536,
    farTiles = 0x004B0000 / 65536,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
end

local function tallTopology(width, height)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    touch = true,
    role = "world",
  })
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

local function buildRuntime(width, height, ratio, topology)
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
        topologyProvider = function(measuredWidth, measuredHeight)
          return tallTopology(measuredWidth, measuredHeight)
        end,
      }),
    })
  end)
  FieldRuntime._load = originalLoad
  Assert.isTrue(ok, "field runtime builds for measurement: " .. tostring(err))
  runtime.viewport = FieldViewport.new(width, height, { mode = "expanded" })
  runtime.fieldPixelScale = FieldPixelScale.new(FieldPresentation.fieldScale)
  runtime.camera = FieldCamera.new(fieldProfile(), { initialTarget = { x = 4, y = 0, z = 6 } })
  stubHosts(runtime)
  runtime:resizePresentation(width, height, topology)
  return runtime
end

local function canonicalCap(runtime, ratio)
  local ref = runtime.viewport.referenceFrame
  local world = runtime.viewport.worldViewport
  local aspect = world.width / world.height
  local capZoom = math.min(ref.height / world.height, (ref.width / world.width) * (aspect / (4 / 3)))
  local capPhysical = math.min(ref.width * ratio / 256, ref.height * ratio / 192)
  return capZoom, capPhysical
end

function T.scripted_camera_work_keeps_timing_while_tall_view_fits()
  Assert.equal(
    FieldPresentation.fieldScale.maxCameraZoom,
    1,
    "the presentation tuning caps manual magnification at the canonical view"
  )

  local width, height, ratio = 360, 800, 3
  local runtime = buildRuntime(width, height, ratio, tallTopology(width, height))
  local ok, err = pcall(function()
    local camera = runtime.camera
    camera:updateFixed({ x = 4, y = 0, z = 6 })
    camera:collapseRenderInterpolation()
    local eyeBefore = { x = camera.eye.x, y = camera.eye.y, z = camera.eye.z }
    local targetBefore = { x = camera.target.x, y = camera.target.y, z = camera.target.z }
    local rawBefore = camera:rawPerspective()
    local distanceBefore = camera:distanceTiles()

    local capZoom, capPhysical = canonicalCap(runtime, ratio)
    Assert.isTrue(capZoom < 1, "a tall portrait must shrink the presentation, not magnify it")
    Assert.isTrue(capPhysical > 1, "the hidpi portrait still admits more than one physical pixel")

    local canonical = camera:canonicalProjection()
    camera:setZoom(1)
    local unitLive = camera:projection()
    local unitX = unitLive[1] / canonical[1]
    local unitY = unitLive[6] / canonical[6]
    local ref = runtime.viewport.referenceFrame
    local world = runtime.viewport.worldViewport
    Assert.isTrue(
      unitX > ref.width / world.width + EPSILON or unitY > ref.height / world.height + EPSILON,
      "a full-height temporary shot cannot fit the tall canonical view"
    )
    camera:setZoom(math.min(1, capZoom))
    local cappedLive = camera:projection()
    Assert.isTrue(
      cappedLive[6] / canonical[6] <= ref.height / world.height + EPSILON,
      "the aspect-adapted temporary shot fits vertically"
    )
    Assert.isTrue(
      cappedLive[1] / canonical[1] <= ref.width / world.width + EPSILON,
      "the aspect-adapted temporary shot fits horizontally"
    )

    runtime:applyFieldPixelScaleChange()
    Assert.isTrue(runtime.camera.zoom <= capZoom + EPSILON, "the live tall presentation stays within the canonical cap")
    local fitted = runtime.camera:projection()
    Assert.isTrue(
      fitted[6] / canonical[6] <= ref.height / world.height + EPSILON,
      "the fitted live projection fits vertically"
    )

    Assert.deepEqual(camera.eye, eyeBefore, "presentation framing never moves the source eye")
    Assert.deepEqual(camera.target, targetBefore, "presentation framing never moves the source target")
    Assert.equal(camera:rawPerspective(), rawBefore, "presentation framing never steps the source angle")
    Assert.equal(camera:distanceTiles(), distanceBefore, "presentation framing never moves the source distance")

    for _ = 1, 8 do
      runtime.fieldPixelScale:zoomIn()
      runtime:applyFieldPixelScaleChange()
    end
    Assert.isTrue(runtime.camera.zoom <= capZoom + EPSILON, "repeated zoom in never escapes the canonical cap")
    Assert.deepEqual(camera.eye, eyeBefore, "manual zoom never moves the source eye")

    runtime:resizePresentation(800, 360, tallTopology(800, 360))
    local landscapeCap = canonicalCap(runtime, ratio)
    Assert.isTrue(runtime.camera.zoom <= landscapeCap + EPSILON, "rotation keeps the presentation within its own cap")
    Assert.deepEqual(camera.eye, eyeBefore, "rotation never moves the source eye")
    runtime:resizePresentation(width, height, tallTopology(width, height))
    Assert.isTrue(runtime.camera.zoom <= capZoom + EPSILON, "returning to portrait restores the portrait cap")
  end)
  pcall(function()
    runtime:dispose()
  end)
  if not ok then
    error(tostring(err), 0)
  end
end

function T.manual_magnification_overrides_cannot_escape_the_canonical_view()
  local scale = FieldPixelScale.new({
    baseCameraZoom = 1,
    minCameraZoom = 0.5,
    maxCameraZoom = 2.5,
    referenceHeight = 600,
    resizeCompensation = 0.7,
  })
  scale:resize(540, 1, 720)
  for _ = 1, 12 do
    scale:zoomIn()
  end
  local ref = { width = 720, height = 540 }
  local capPhysical = math.min(ref.width * 1 / 256, ref.height * 1 / 192)
  Assert.isTrue(
    scale:resolvedScale() <= math.max(1, math.floor(capPhysical + EPSILON)) + EPSILON,
    "an override above the canonical view still saturates at the reference capacity"
  )
end

return { tests = T }
