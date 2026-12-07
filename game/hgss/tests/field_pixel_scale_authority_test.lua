-- Production field composition contracts for the canonical camera framing:
-- the integer physical pitch never exceeds the reference capacity and the
-- live projection fits the canonical frustum inside the central reference.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldPresentation = require("data.manifests.field_presentation")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local DisplayContext = require("libs.ui.src.DisplayContext")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")

local T = {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = { "field-runtime", "map:7", "map-data:7", "audio-bank:730" },
    tags = { "field", "presentation", "composition" },
  },
  tests = {},
}

local MAP = "MAP_BURNED_TOWER_1F"

local function topology(width, height)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    role = "world",
    touch = false,
  })
end

local function resize(game, width, height)
  game.runtime:resizePresentation(width, height, topology(width, height))
end

local function withProductionRuntime(fn)
  local harness = AcceptanceHarness.new()
  harness:forEachVersion(function(versionId)
    local game = harness:boot({
      versionId = versionId,
      map = MAP,
      save = "fresh",
      fieldOptions = { viewportWidth = 1280, viewportHeight = 720 },
    })
    local ok, err = xpcall(function()
      game:waitForFieldReady()
      fn(game)
      Assert.equal(game:renderAttempts(), 0, "field scale composition must stop before GPU rendering")
    end, debug.traceback)
    local closed, closeError = pcall(function()
      game:close()
    end)
    if not closed then
      error(closeError, 0)
    end
    if not ok then
      error(err, 0)
    end
  end)
end

local function canonicalCap(reference, world)
  local aspect = world.width / world.height
  return math.min(reference.height / world.height, (reference.width / world.width) * (aspect / (4 / 3)))
end

local function assertCameraFollowsCappedProjection(runtime, expected)
  local viewport = assert(runtime.viewport, "the field viewport must publish its rectangles")
  local reference = viewport.referenceFrame
  local world = viewport.worldViewport
  local grid = assert(viewport.pixelGrid, "the field viewport must publish one integer source grid before drawing")
  Assert.equal(grid.allocationWidth, expected.allocW, "the published grid must allocate the ceil-covered raster width")
  Assert.equal(
    grid.allocationHeight,
    expected.allocH,
    "the published grid must allocate the ceil-covered raster height"
  )
  Assert.equal(
    grid.placement.pixelScale,
    expected.pitch,
    "the published grid must carry the whole-physical-pixel scale"
  )
  Assert.equal(grid.placement.pixelRatio, expected.ratio, "the published grid must carry the measured pixel ratio")
  Assert.near(
    grid.placement.scale * grid.placement.pixelRatio,
    expected.pitch,
    1e-9,
    "host magnification times pixel ratio must equal the integer physical scale"
  )
  Assert.equal(
    runtime.fieldPixelScale:resolvedScale(),
    expected.pitch,
    "the resolved reference pitch is the published physical scale"
  )
  local aspect = world.width / world.height
  Assert.near(aspect, expected.aspect, 1e-9, "the expected aspect must match the actual world rectangle")
  Assert.near(
    runtime.camera.projectionAspect,
    aspect,
    1e-9,
    "the live camera must project the actual world aspect, not the rounded allocation"
  )
  Assert.near(runtime.camera.zoom, expected.zoom, 1e-9, "the live camera must carry the capped presentation zoom")
  local cap = canonicalCap(reference, world)
  Assert.isTrue(runtime.camera.zoom <= cap + 1e-9, "the live camera must stay within the canonical cap")
  local capPhysical = math.min(reference.width * expected.ratio / 256, reference.height * expected.ratio / 192)
  Assert.isTrue(
    expected.pitch <= math.max(1, math.floor(capPhysical + 1e-9)) + 1e-9,
    "the physical pitch must stay within the reference capacity"
  )
  Assert.keySet(FieldViewport, "__index,new,resize,worldAspect", "FieldViewport must expose geometry only")
end

T.tests.production_projection_caps_to_the_canonical_reference_frame = function()
  withProductionRuntime(function(game)
    local runtime = game.runtime
    local scale = runtime.fieldPixelScale
    Assert.notNil(scale, "FieldRuntime must own the field pixel-scale controller")

    resize(game, 1280, 720)
    Assert.near(runtime.camera.projectionAspect, 1280 / 720, 1e-9, "wide projection uses the actual world aspect")
    Assert.near(runtime.camera.zoom, 0.8, 1e-9, "wide projection minifies the triple pitch to the live height")
    Assert.isTrue(
      runtime.camera.zoom <= canonicalCap(runtime.viewport.referenceFrame, runtime.viewport.worldViewport) + 1e-9,
      "wide projection must stay within its canonical cap"
    )

    resize(game, 900, 900)
    Assert.deepEqual(
      { width = runtime.viewport.referenceFrame.width, height = runtime.viewport.referenceFrame.height },
      { width = 900, height = 675 },
      "narrow topology must use the fitted reference height"
    )
    Assert.near(runtime.camera.projectionAspect, 1, 1e-9, "square projection uses the actual world aspect")
    Assert.near(runtime.camera.zoom, 0.64, 1e-9, "square projection carries the capped pitch relation")
  end)
end

T.tests.wide_viewport_grid_matches_camera_projection_across_zoom = function()
  withProductionRuntime(function(game)
    local runtime = game.runtime
    resize(game, 1280, 720)
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 3,
      allocW = 427,
      allocH = 240,
      ratio = 1,
      zoom = 0.8,
      aspect = 1280 / 720,
    })

    runtime.fieldPixelScale:zoomIn()
    runtime:applyFieldPixelScaleChange()
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 3,
      allocW = 427,
      allocH = 240,
      ratio = 1,
      zoom = 0.8,
      aspect = 1280 / 720,
    })

    runtime.fieldPixelScale:zoomOut()
    runtime:applyFieldPixelScaleChange()
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 2,
      allocW = 640,
      allocH = 360,
      ratio = 1,
      zoom = 192 * 2 / 720,
      aspect = 1280 / 720,
    })

    runtime.fieldPixelScale:reset()
    runtime:applyFieldPixelScaleChange()
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 3,
      allocW = 427,
      allocH = 240,
      ratio = 1,
      zoom = 0.8,
      aspect = 1280 / 720,
    })

    resize(game, 1920, 1080)
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 4,
      allocW = 480,
      allocH = 270,
      ratio = 1,
      zoom = 192 * 4 / 1080,
      aspect = 1920 / 1080,
    })
  end)
end

T.tests.portrait_narrow_and_hidpi_viewports_share_one_integer_grid_rule = function()
  withProductionRuntime(function(game)
    local runtime = game.runtime
    resize(game, 750, 900)
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 2,
      allocW = 375,
      allocH = 450,
      ratio = 1,
      zoom = 192 * 2 / 900,
      aspect = 750 / 900,
    })

    resize(game, 1366, 768)
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 3,
      allocW = 456,
      allocH = 256,
      ratio = 1,
      zoom = 0.75,
      aspect = 1366 / 768,
    })

    runtime.displayContext = DisplayContext.new({
      graphics = {
        getDimensions = function()
          return 1280, 720
        end,
        getDPIScale = function()
          return 2
        end,
      },
      topologyProvider = function(topologyWidth, topologyHeight)
        return topology(topologyWidth, topologyHeight)
      end,
    })
    resize(game, 1280, 720)
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 7,
      allocW = 366,
      allocH = 206,
      ratio = 2,
      zoom = 192 * 7 / (720 * 2),
      aspect = 1280 / 720,
    })
    Assert.near(
      runtime.viewport.pixelGrid.placement.scale,
      3.5,
      1e-9,
      "doubled density must present three and a half host units per source pixel"
    )

    runtime.displayContext = DisplayContext.new({
      graphics = {
        getDimensions = function()
          return 1280, 720
        end,
        getDPIScale = function()
          return 1
        end,
      },
      topologyProvider = function(topologyWidth, topologyHeight)
        return topology(topologyWidth, topologyHeight)
      end,
    })
    resize(game, 1280, 720)
    assertCameraFollowsCappedProjection(runtime, {
      pitch = 3,
      allocW = 427,
      allocH = 240,
      ratio = 1,
      zoom = 0.8,
      aspect = 1280 / 720,
    })
  end)
end

T.tests.staged_map_camera_reuses_the_published_grid_projection = function()
  withProductionRuntime(function(game)
    local runtime = game.runtime
    resize(game, 1366, 768)
    Assert.notNil(runtime.viewport.pixelGrid, "the live viewport must publish its source grid before staging a swap")
    runtime.fieldPixelScale:zoomIn()
    runtime:applyFieldPixelScaleChange()
    local grid = runtime.viewport.pixelGrid
    local pitch = runtime.fieldPixelScale:resolvedScale()
    Assert.equal(pitch, 4, "the zoom step must move one integer level where the capacity admits it")

    local player = runtime.player
    local resolution = {
      destinationMap = runtime.runtimeMap,
      fieldX = player.fieldX,
      fieldZ = player.fieldZ,
      surfaceId = player.surfaceId,
      worldY = player.worldY,
    }
    local coordinator = assert(runtime.worldSwapCoordinator, "the field runtime must own its world-swap coordinator")
    local previousFade = runtime.transition.fadeAlpha
    runtime.transition.fadeAlpha = 1
    local preparedOk, prepared = pcall(function()
      return coordinator:prepare(resolution, "south")
    end)
    if not preparedOk then
      runtime.transition.fadeAlpha = previousFade
      error(prepared, 0)
    end
    local swapOk, swapError = pcall(function()
      local camera = assert(prepared.camera, "a staged swap must publish its replacement camera")
      Assert.near(
        camera.projectionAspect,
        runtime.camera.projectionAspect,
        1e-12,
        "the staged and live cameras must agree exactly at one grid"
      )
      Assert.near(camera.zoom, runtime.camera.zoom, 1e-12, "the staged and live cameras must agree exactly at one grid")
      Assert.isTrue(
        camera.zoom <= canonicalCap(runtime.viewport.referenceFrame, runtime.viewport.worldViewport) + 1e-9,
        "the staged camera must stay within the canonical cap"
      )
      Assert.equal(
        runtime.fieldPixelScale:resolvedScale(),
        pitch,
        "staging a swap must not disturb the manual scale offset"
      )
      Assert.equal(grid, runtime.viewport.pixelGrid, "staging a swap must not republish the source grid")
      coordinator:commit(resolution, "south", prepared)
      Assert.equal(runtime.camera, camera, "committing the swap must install the staged camera")
      Assert.near(
        runtime.camera.projectionAspect,
        runtime.viewport.worldViewport.width / runtime.viewport.worldViewport.height,
        1e-9,
        "the committed camera must keep the actual world aspect"
      )
    end)
    if not swapOk then
      pcall(function()
        coordinator:abort(resolution, prepared)
      end)
      runtime.transition.fadeAlpha = previousFade
      error(swapError, 0)
    end
    runtime.transition.fadeAlpha = previousFade
  end)
end

T.tests.field_presentation_publishes_one_scale_authority = function()
  Assert.isTrue(type(FieldPresentation.fieldScale) == "table", "field presentation must publish scale tuning")
  Assert.equal(FieldPresentation.fieldScale.baseCameraZoom, 1)
  Assert.equal(FieldPresentation.fieldScale.minCameraZoom, 0.5)
  Assert.equal(FieldPresentation.fieldScale.maxCameraZoom, 1)
  Assert.equal(FieldPresentation.fieldScale.referenceHeight, 600)
  Assert.equal(FieldPresentation.fieldScale.resizeCompensation, 0.7)

  withProductionRuntime(function(game)
    local runtime = game.runtime
    local scale = runtime.fieldPixelScale
    Assert.notNil(scale, "FieldRuntime must publish its scale authority")
    resize(game, 1920, 1080)
    local before = scale:resolvedScale()
    Assert.equal(before, 4, "the roomy baseline admits one manual zoom step")
    scale:zoomIn()
    Assert.equal(scale:resolvedScale(), before + 1, "the scale control must move one integer level")
    runtime:applyFieldPixelScaleChange()
    local world = runtime.viewport.worldViewport
    local reference = runtime.viewport.referenceFrame
    Assert.near(
      runtime.camera.zoom,
      math.min(192 * scale:resolvedScale() / world.height, canonicalCap(reference, world)),
      1e-9,
      "refreshing the scale control must refresh the derived camera projection"
    )
  end)
end

return T
