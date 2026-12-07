-- Tall-display field framing: the complete live camera view stays inside the
-- central 4:3 reference on phones, tablets, and desktops, at every zoom step.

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

local function perspectiveProfile()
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

local function orthographicProfile()
  return {
    projectionType = "orthographic",
    distanceTiles = 20,
    angleXRaw = -8192,
    angleYRaw = 0,
    halfFovRadians = math.rad(30),
    fullVerticalFovRadians = math.rad(60),
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
end

local function singleDisplay(width, height, extra)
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

local function buildRuntime(width, height, ratio, topology, profile)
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
      }),
    })
  end)
  FieldRuntime._load = originalLoad
  Assert.isTrue(ok, "field runtime builds for measurement: " .. tostring(err))
  runtime.viewport = FieldViewport.new(width, height, { mode = "expanded" })
  runtime.fieldPixelScale = FieldPixelScale.new(FieldPresentation.fieldScale)
  runtime.camera = FieldCamera.new(profile, { initialTarget = { x = 0, y = 0, z = 0 } })
  stubHosts(runtime)
  runtime:resizePresentation(width, height, topology)
  return runtime
end

local function capacities(runtime, ratio)
  local viewport = runtime.viewport
  local ref = viewport.referenceFrame
  local world = viewport.worldViewport
  local capPhysical = math.min(ref.width * ratio / 256, ref.height * ratio / 192)
  local aspect = world.width / world.height
  local capZoom = math.min(ref.height / world.height, (ref.width / world.width) * (aspect / (4 / 3)))
  return ref, world, capPhysical, capZoom, aspect
end

local function assertProjectionWithinCap(runtime, ratio, context)
  local ref, world, capPhysical, capZoom = capacities(runtime, ratio)
  local grid = assert(runtime.viewport.pixelGrid, context .. ": the viewport publishes its source grid")
  local physical = grid.placement.pixelScale
  if capPhysical >= 1 then
    Assert.isTrue(
      physical <= capPhysical + EPSILON,
      context .. ": physical pitch " .. tostring(physical) .. " exceeds reference capacity " .. tostring(capPhysical)
    )
  else
    Assert.equal(physical, 1, context .. ": a sub-pixel viewport keeps the raster allocation at one")
  end
  local appliedZoom = runtime.camera.zoom
  Assert.isTrue(
    appliedZoom <= capZoom + EPSILON,
    context .. ": presentation zoom " .. tostring(appliedZoom) .. " exceeds the canonical cap " .. tostring(capZoom)
  )
  local live = runtime.camera:projection()
  local canonical = runtime.camera:canonicalProjection()
  local scaleY = live[6] / canonical[6]
  local scaleX = live[1] / canonical[1]
  Assert.isTrue(
    scaleY <= ref.height / world.height + EPSILON,
    context .. ": vertical presentation scale " .. tostring(scaleY) .. " leaves the reference"
  )
  Assert.isTrue(
    scaleX <= ref.width / world.width + EPSILON,
    context .. ": horizontal presentation scale " .. tostring(scaleX) .. " leaves the reference"
  )
  return ref, world, capPhysical, capZoom
end

local function exerciseZoomRange(runtime, ratio, context)
  local _, _, capPhysical, capZoom = capacities(runtime, ratio)
  local baseline = runtime.fieldPixelScale:resolvedScale()
  for _ = 1, 6 do
    runtime.fieldPixelScale:zoomIn()
    runtime:applyFieldPixelScaleChange()
    assertProjectionWithinCap(runtime, ratio, context .. " zoomed in")
  end
  local top = runtime.fieldPixelScale:resolvedScale()
  runtime.fieldPixelScale:zoomIn()
  runtime:applyFieldPixelScaleChange()
  Assert.equal(runtime.fieldPixelScale:resolvedScale(), top, context .. ": repeated zoom in at the cap stays put")
  assertProjectionWithinCap(runtime, ratio, context .. " saturated")
  local previous = top
  for _ = 1, 10 do
    runtime.fieldPixelScale:zoomOut()
    runtime:applyFieldPixelScaleChange()
    local current = runtime.fieldPixelScale:resolvedScale()
    Assert.isTrue(current <= previous, context .. ": zoom out never increases the pitch")
    previous = current
    assertProjectionWithinCap(runtime, ratio, context .. " zoomed out")
  end
  runtime.fieldPixelScale:reset()
  runtime:applyFieldPixelScaleChange()
  Assert.equal(runtime.fieldPixelScale:resolvedScale(), baseline, context .. ": reset restores the automatic pitch")
  assertProjectionWithinCap(runtime, ratio, context .. " reset")
  if capPhysical < 1 then
    Assert.equal(runtime.fieldPixelScale:resolvedScale(), 1, context .. ": a tiny viewport rests at one pixel")
  end
  Assert.isTrue(capZoom > 0, context .. ": the canonical cap stays positive")
end

function T.tall_portrait_keeps_live_view_inside_reference()
  local cases = {
    { width = 720, height = 1600, ratio = 1, label = "physical portrait" },
    { width = 360, height = 800, ratio = 2, label = "twofold portrait" },
    { width = 360, height = 800, ratio = 3, label = "threefold portrait" },
    { width = 1280, height = 720, ratio = 1, label = "wide landscape" },
    { width = 1024, height = 768, ratio = 1, label = "four by three" },
    { width = 1366, height = 768, ratio = 1.25, label = "fractional density" },
    { width = 601, height = 481, ratio = 1, label = "odd dimensions" },
    { width = 100, height = 80, ratio = 1, label = "tiny viewport" },
  }
  for _, c in ipairs(cases) do
    local topology = singleDisplay(c.width, c.height)
    local runtime = buildRuntime(c.width, c.height, c.ratio, topology, perspectiveProfile())
    local ok, err = pcall(function()
      assertProjectionWithinCap(runtime, c.ratio, c.label)
      exerciseZoomRange(runtime, c.ratio, c.label)
    end)
    pcall(function()
      runtime:dispose()
    end)
    if not ok then
      error(c.label .. ": " .. tostring(err), 0)
    end
  end
end

function T.insets_and_reserved_regions_keep_live_view_inside_reference()
  local width, height, ratio = 800, 360, 1
  local topology = singleDisplay(width, height, {
    safeRect = { x = 12, y = 20, width = 776, height = 320 },
    occupiedRegions = { { x = 12, y = 304, width = 776, height = 36 } },
  })
  local runtime = buildRuntime(width, height, ratio, topology, perspectiveProfile())
  local ok, err = pcall(function()
    assertProjectionWithinCap(runtime, ratio, "inset landscape")
    exerciseZoomRange(runtime, ratio, "inset landscape")
  end)
  pcall(function()
    runtime:dispose()
  end)
  if not ok then
    error(tostring(err), 0)
  end

  local dual = ScreenTopology.dualDisplay(
    { id = "main", rect = { x = 0, y = 0, width = 800, height = 600 }, touch = false, role = "world" },
    { id = "aux", rect = { x = 800, y = 0, width = 400, height = 600 }, touch = false, role = "auxiliary" }
  )
  local dualRuntime = buildRuntime(800, 600, 1, dual, perspectiveProfile())
  local dualOk, dualErr = pcall(function()
    assertProjectionWithinCap(dualRuntime, 1, "dual display")
  end)
  pcall(function()
    dualRuntime:dispose()
  end)
  if not dualOk then
    error(tostring(dualErr), 0)
  end
end

function T.orthographic_camera_keeps_live_view_inside_reference()
  local cases = {
    { width = 720, height = 1600, ratio = 1, label = "orthographic portrait" },
    { width = 1280, height = 720, ratio = 1, label = "orthographic landscape" },
    { width = 360, height = 800, ratio = 2, label = "orthographic hidpi" },
  }
  for _, c in ipairs(cases) do
    local topology = singleDisplay(c.width, c.height)
    local runtime = buildRuntime(c.width, c.height, c.ratio, topology, orthographicProfile())
    local ok, err = pcall(function()
      assertProjectionWithinCap(runtime, c.ratio, c.label)
      exerciseZoomRange(runtime, c.ratio, c.label)
    end)
    pcall(function()
      runtime:dispose()
    end)
    if not ok then
      error(c.label .. ": " .. tostring(err), 0)
    end
  end
end

return { tests = T }
