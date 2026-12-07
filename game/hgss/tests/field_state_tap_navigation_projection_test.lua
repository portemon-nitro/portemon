-- Presented-frame touch geometry: picks and markers track the actually rendered
-- world viewport, and a zoom reflow retires a pending gesture before release.

local Assert = require("tests.support.Assert")
local DisplayContext = require("libs.ui.src.DisplayContext")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldPicker = require("libs.hgss.src.field.FieldPicker")
local FieldPixelScale = require("libs.hgss.src.presentation.FieldPixelScale")
local FieldPresentation = require("data.manifests.field_presentation")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local Matrix4 = require("libs.math.src.Matrix4")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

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
  runtime.camera = FieldCamera.new(cameraProfile(), { initialTarget = { x = 0, y = 0, z = 0 } })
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
  runtime:resizePresentation(width, height, topology)
  return runtime
end

local function flatTerrain()
  return TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = -100,
        minZ = -100,
        maxX = 100,
        maxZ = 100,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        walkable = true,
      },
    },
  })
end

local function fixtureMap()
  return {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= -100 and x < 100 and z >= -100 and z < 100
      end,
      isBlockedLocal = function()
        return false
      end,
    },
    terrain = flatTerrain(),
  }
end

local function fixtureFacts(worldViewport, frameId)
  local view = Matrix4.lookAt({ 0, 10, 0.001 }, { 0, 0, 0 }, { 0, 0, -1 })
  local projection = Matrix4.orthographic(-12, 12, -9, 9, 0.5, 100)
  return {
    frameId = frameId or 3,
    view = view,
    projection = projection,
    worldViewport = {
      x = worldViewport.x,
      y = worldViewport.y,
      width = worldViewport.width,
      height = worldViewport.height,
    },
    actors = {},
  }
end

local function tileHost(facts, localX, localZ)
  local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
  local combined = Matrix4.multiply(facts.projection, facts.view)
  local clipX, clipY, _, clipW = Matrix4.transformVector4(combined, worldX, 0, worldZ, 1)
  local viewport = facts.worldViewport
  return viewport.x + ((clipX / clipW) * 0.5 + 0.5) * viewport.width,
    viewport.y + ((1 - clipY / clipW) * 0.5) * viewport.height
end

local function inputFake(calls)
  local fake = {}
  function fake:pointerDown(id, x, y)
    calls[#calls + 1] = { "down", id, x, y }
  end
  function fake:pointerMove(id, x, y)
    calls[#calls + 1] = { "move", id, x, y }
  end
  function fake:pointerUp(id, x, y)
    calls[#calls + 1] = { "up", id, x, y }
  end
  return fake
end

-- The presented facts are synthetic but layout faithful; the world geometry,
-- picker, and session seams are real. The live viewport/camera pair is the
-- real runtime pair so the production zoom path moves real presentation.
local function gestureState(realRuntime)
  local calls = {}
  local requests = {}
  local map = fixtureMap()
  local session = {
    requestNavigation = function(_, target)
      requests[#requests + 1] = target
      return true
    end,
    navigationMarker = function()
      return nil
    end,
    cancelPendingMenu = function() end,
  }
  local runtime = {
    input = inputFake(calls),
    runtimeMap = map,
    player = { worldY = 0 },
    actors = {
      getById = function()
        return nil
      end,
    },
    viewport = realRuntime.viewport,
    camera = realRuntime.camera,
    presentationDisplay = realRuntime.presentationDisplay,
    fieldPixelScale = realRuntime.fieldPixelScale,
    applyFieldPixelScaleChange = function(_)
      realRuntime:applyFieldPixelScaleChange()
    end,
    actionKeys = {},
    cancelKeys = {},
    menuKeys = {},
    session = session,
  }
  local state = setmetatable({
    runtime = runtime,
    _realRuntime = realRuntime,
    _closedHudRevision = 0,
    _worldCapture = nil,
    _pickFrame = nil,
    _stalePointerTails = {},
    _menuPresses = {},
    _shortcutTabPresses = {},
    _suppressedHudPointers = {},
  }, FieldState)
  state._acceptsWorldPointer = function()
    return true
  end
  state._pressClosedHud = function()
    return false
  end
  state._moveClosedHud = function()
    return false
  end
  state._releaseClosedHud = function()
    return false
  end
  state._routeBattlePointer = function()
    return false
  end
  return state, calls, requests, map
end

local function presentFrame(state, map, facts)
  state._pickFrame = {
    facts = facts,
    map = map,
    mapId = map.mapId,
    terrain = map.terrain,
    originX = map.coordinateOrigin.x,
    originZ = map.coordinateOrigin.z,
    physicalOriginX = map.physicalOrigin and map.physicalOrigin.x or nil,
    physicalOriginY = map.physicalOrigin and map.physicalOrigin.y or nil,
    physicalOriginZ = map.physicalOrigin and map.physicalOrigin.z or nil,
    hudRevision = state._closedHudRevision or 0,
  }
end

local function worldTopology(width, height)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    touch = true,
    role = "world",
  })
end

function T.tap_round_trip_matches_presented_terrain()
  local width, height, ratio = 360, 800, 1
  local realRuntime = buildRuntime(width, height, ratio, worldTopology(width, height))
  local ok, err = pcall(function()
    local state, calls, requests, map = gestureState(realRuntime)
    local facts = fixtureFacts(realRuntime.viewport.worldViewport, 3)
    presentFrame(state, map, facts)
    local hostX, hostY = tileHost(facts, 14, 15)
    state:mousepressed(hostX, hostY, 1)
    Assert.equal(#calls, 0, "a captured world press never reaches the input lane")
    state:mousereleased(hostX, hostY, 1)
    Assert.equal(#requests, 1, "one deliberate tap submits exactly one target")
    Assert.equal(requests[1].kind, "tile")
    Assert.equal(requests[1].fieldX, 14)
    Assert.equal(requests[1].fieldZ, 15)
    local marker = assert(requests[1].marker, "a picked tile carries its destination marker")
    local backX, backY = FieldPicker.reproject(marker, facts)
    Assert.notNil(backX, "the picked marker reprojects onto the eligible frame")
    Assert.near(backX, hostX, 1.5, "the reprojected marker matches the tap in x")
    Assert.near(backY, hostY, 1.5, "the reprojected marker matches the tap in y")
  end)
  pcall(function()
    realRuntime:dispose()
  end)
  if not ok then
    error(tostring(err), 0)
  end
end

function T.zoom_reflow_retires_the_pending_world_gesture()
  local width, height, ratio = 360, 800, 1
  local realRuntime = buildRuntime(width, height, ratio, worldTopology(width, height))
  local ok, err = pcall(function()
    local state, _, requests, map = gestureState(realRuntime)
    local facts = fixtureFacts(realRuntime.viewport.worldViewport, 3)
    presentFrame(state, map, facts)
    local hostX, hostY = tileHost(facts, 14, 15)
    state:mousepressed(hostX, hostY, 1)
    Assert.notNil(state._worldCapture, "the press captures the presented frame")

    state:keypressed("-", nil, nil)
    Assert.isNil(state._worldCapture, "a zoom reflow retires the pending capture")
    state:mousereleased(hostX, hostY, 1)
    Assert.equal(#requests, 0, "a release after a zoom reflow never navigates")

    local fresh = fixtureFacts(realRuntime.viewport.worldViewport, 4)
    presentFrame(state, map, fresh)
    local freshX, freshY = tileHost(fresh, 14, 15)
    state:mousepressed(freshX, freshY, 1)
    state:mousereleased(freshX, freshY, 1)
    Assert.equal(#requests, 1, "a fresh touch after the reflow selects its target")
    Assert.equal(requests[1].fieldX, 14)
    Assert.equal(requests[1].fieldZ, 15)
  end)
  pcall(function()
    realRuntime:dispose()
  end)
  if not ok then
    error(tostring(err), 0)
  end
end

return { tests = T }
