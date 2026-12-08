-- Resize coupling: attached interface geometry follows the committed menu
-- policy and measured density, never the field camera pitch.

local Assert = require("tests.support.Assert")
local FieldReflections = require("libs.hgss.src.world.FieldReflections")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local FieldPixelScale = require("libs.hgss.src.presentation.FieldPixelScale")
local FieldPresentation = require("data.manifests.field_presentation")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FieldYesNoHost = require("libs.hgss.src.ui.FieldYesNoHost")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local FakeGraphics = require("tests.support.FakeGraphics")
local PixelScale = require("libs.ui.src.PixelScale")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local DisplayContext = require("libs.ui.src.DisplayContext")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")

local T = {}

-- No choice is ever presented on these resize draw paths: the shared host
-- stays idle and fails loudly if a choice layout is ever requested.
local function idleChoiceHost()
  return {
    isModal = function()
      return false
    end,
    presentation = function()
      return nil
    end,
    layoutFor = function()
      error("no choice is active in this fixture", 0)
    end,
  }
end

---@class ResizeTestRuntime
---@field resizeCalls integer?
---@field lastResize table?
---@field rendererObservations table?

local function drawState(topologyProvider, pollTopology)
  topologyProvider = topologyProvider
    or function(width, height)
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = width, height = height },
        touch = false,
        role = "world",
      })
    end
  ---@type ResizeTestRuntime
  local runtime = {
    session = {
      renderAlpha = function()
        return 0
      end,
    },
    overworld = {
      isPresent = function()
        return true
      end,
    },
    destinationWorldPresentable = function()
      return true
    end,
    acknowledgeDestinationPresentation = function() end,
    runtimeMap = { sceneRuntime = {} },
    camera = { zoom = 1 },
    viewport = {
      width = 800,
      height = 600,
      worldViewport = {},
      referenceFrame = { height = 600 },
      fieldPixelScale = FieldPixelScale.new(FieldPresentation.fieldScale),
    },
    fieldPixelScale = FieldPixelScale.new(FieldPresentation.fieldScale),
    applicationHost = {
      isActive = function()
        return false
      end,
      status = function()
        return { fadeAlpha = 0 }
      end,
    },
    pcApplicationHost = {
      isActive = function()
        return false
      end,
      cancelPointerCapture = function() end,
    },
    transition = { fadeAlpha = 0 },
    dialogue = {
      isModal = function()
        return false
      end,
    },
    scripts = {
      dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      },
    },
    contextChoiceProvider = {
      status = function()
        return nil
      end,
    },
    contextChoicePresentation = function()
      return nil
    end,
    signpost = {
      isModal = function()
        return false
      end,
    },
    menuHost = {
      presentation = function()
        return nil
      end,
    },
    yesNoHost = idleChoiceHost(),
    resizePresentation = function(self, width, height, topology)
      self.resizeCalls = (self.resizeCalls or 0) + 1
      self.lastResize = { width, height, topology }
      self.viewport.width = width
      self.viewport.height = height
    end,
  }
  local rendererObservations = {}
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = runtime,
    -- The depicted scene's actor visuals are ready, so draws present the
    -- world instead of holding it behind the cover.
    _actorDesiredReady = true,
    topologyProvider = topologyProvider,
    _pollPresentationTopology = pollTopology == true,
    presentationResources = {
      drawMart = function() end,
      renderer = {
        draw = function(_, _, _, _, _, viewport)
          rendererObservations[#rendererObservations + 1] = {
            width = viewport.width,
            height = viewport.height,
            resizeCalls = runtime.resizeCalls or 0,
          }
        end,
      },
    },
    actorPresentation = {
      drawItems = function()
        return {}
      end,
      records = function()
        return {}
      end,
    },
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
  }, FieldState))
  state._worldParts = function()
    return state.worldParts
  end
  runtime.rendererObservations = rendererObservations
  return state, runtime
end

local function oneDisplay(width, height, safeRect)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    safeRect = safeRect,
    touch = false,
    role = "world",
  })
end

function T.draw_uses_settled_viewport_until_explicit_resize()
  local topologyCalls = 0
  local state, runtime = drawState(function(width, height)
    topologyCalls = topologyCalls + 1
    return ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      touch = false,
      role = "world",
    })
  end, true)
  state:resize(800, 600)
  runtime.resizeCalls = 0
  runtime.lastResize = nil
  local originalGetDimensions = love.graphics.getDimensions
  local dimensions = { width = 1600, height = 900 }
  rawset(love.graphics, "getDimensions", function()
    return dimensions.width, dimensions.height
  end)
  local ok, err = pcall(function()
    state:draw()
    state:resize(1600, 900)
    state:draw()
  end)
  Assert.isTrue(ok, "explicit resize must publish settled geometry: " .. tostring(err))
  Assert.equal(runtime.resizeCalls, 1)
  Assert.equal(runtime.lastResize[1], 1600)
  Assert.equal(runtime.lastResize[2], 900)
  Assert.deepEqual(runtime.rendererObservations, {
    { width = 800, height = 600, resizeCalls = 0 },
    { width = 1600, height = 900, resizeCalls = 1 },
  })
  Assert.equal(topologyCalls, 4)

  dimensions.width, dimensions.height = 800, 600
  ok, err = pcall(function()
    state:draw()
    state:resize(800, 600)
    state:draw()
  end)
  love.graphics.getDimensions = originalGetDimensions
  Assert.isTrue(ok, "missed restore resize should be repaired: " .. tostring(err))
  Assert.equal(runtime.resizeCalls, 2)
  Assert.equal(runtime.lastResize[1], 800)
  Assert.equal(runtime.lastResize[2], 600)
  Assert.deepEqual(runtime.rendererObservations[2], {
    width = 1600,
    height = 900,
    resizeCalls = 1,
  })
  Assert.deepEqual(runtime.rendererObservations[3], {
    width = 1600,
    height = 900,
    resizeCalls = 1,
  })
  Assert.deepEqual(runtime.rendererObservations[4], {
    width = 800,
    height = 600,
    resizeCalls = 2,
  })
  Assert.equal(topologyCalls, 7)
end

function T.resize_event_applies_presentation_geometry_once_before_an_unchanged_draw()
  local topology = oneDisplay(1280, 720)
  local state, runtime = drawState(function()
    return topology
  end)
  state:resize(1280, 720)
  Assert.equal(runtime.resizeCalls, 1)
  Assert.deepEqual(runtime.lastResize, { 1280, 720, topology })

  local originalGetDimensions = love.graphics.getDimensions
  rawset(love.graphics, "getDimensions", function()
    return 1280, 720
  end)
  local ok, err = pcall(function()
    state:draw()
    state:draw()
  end)
  rawset(love.graphics, "getDimensions", originalGetDimensions)
  Assert.isTrue(ok, "unchanged draw must use the event-synchronized geometry: " .. tostring(err))
  Assert.equal(runtime.resizeCalls, 1)
  Assert.deepEqual(runtime.rendererObservations, {
    { width = 1280, height = 720, resizeCalls = 1 },
    { width = 1280, height = 720, resizeCalls = 1 },
  })
end

function T.injected_topology_provider_publishes_one_same_size_structural_change()
  local current = oneDisplay(1280, 720, { x = 0, y = 0, width = 1280, height = 700 })
  local state, runtime = drawState(function()
    return current
  end, true)
  state:resize(1280, 720)
  runtime.resizeCalls = 0
  runtime.lastResize = nil
  state._lastGeometrySignature = state:_geometrySignature(1280, 720, current)
  current = oneDisplay(1280, 720, { x = 0, y = 20, width = 1280, height = 700 })

  local originalGetDimensions = love.graphics.getDimensions
  rawset(love.graphics, "getDimensions", function()
    return 1280, 720
  end)
  local ok, err = pcall(function()
    state:draw()
    state:draw()
  end)
  rawset(love.graphics, "getDimensions", originalGetDimensions)
  Assert.isTrue(ok, "injected topology polling must remain supported: " .. tostring(err))
  Assert.equal(runtime.resizeCalls, 1)
  Assert.deepEqual(runtime.lastResize, { 1280, 720, current })
end

local function recordingPresentationHost(events, kind)
  local host = {}
  function host:resize(width, height)
    events[#events + 1] = { kind, "resize", width, height }
  end
  function host:setScreenTopology(topology)
    events[#events + 1] = { kind, "topology", topology }
  end
  return host
end

local function realResizeRuntime(topologyProvider)
  local originalLoad = FieldRuntime._load
  FieldRuntime._load = function() end
  local ok, runtimeOrError = pcall(FieldRuntime.new, { versionId = "heartgold", saveId = "save-00000001" }, {
    presentation = false,
    displayContext = DisplayContext.new({
      graphics = {
        getDimensions = function()
          return 360, 800
        end,
        getDPIScale = function()
          return 1
        end,
      },
      topologyProvider = topologyProvider,
    }),
  })
  FieldRuntime._load = originalLoad
  Assert.isTrue(ok, tostring(runtimeOrError))
  local runtime = runtimeOrError
  runtime.viewport = FieldViewport.new(360, 800, { mode = "expanded" })
  runtime.fieldPixelScale = FieldPixelScale.new(FieldPresentation.fieldScale)
  local projections = {}
  runtime.camera = {
    setProjectionAspect = function(_, aspect)
      projections[#projections + 1] = { "aspect", aspect }
    end,
    setZoom = function(_, zoom)
      projections[#projections + 1] = { "zoom", zoom }
    end,
  }
  local events = {}
  runtime.menuHost = recordingPresentationHost(events, "menu")
  runtime.yesNoHost = recordingPresentationHost(events, "choice")
  runtime.martHost = {
    refreshPresentation = function()
      events[#events + 1] = { "mart", "refresh" }
    end,
    dispose = function()
      events[#events + 1] = { "mart", "dispose" }
    end,
  }
  return runtime, events, projections
end

function T.real_runtime_resize_uses_the_largest_usable_world_rectangle_across_insets_and_orientations()
  local current = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 360, height = 800 },
    safeRect = { x = 0, y = 0, width = 360, height = 800 },
    occupiedRegions = { { x = 0, y = 584, width = 360, height = 216 } },
    touch = true,
    role = "world",
  })
  local runtime, events, projections = realResizeRuntime(function()
    return current
  end)
  local viewport = runtime.viewport
  runtime:resizePresentation(360, 800, current)
  Assert.isTrue(runtime.viewport == viewport, "resize retains the real viewport owner")
  Assert.equal(runtime.viewport.width, 360)
  Assert.equal(runtime.viewport.height, 800)
  Assert.deepEqual(runtime.viewport.worldViewport, { x = 0, y = 0, width = 360, height = 584 })
  Assert.deepEqual(runtime.viewport.referenceFrame, { x = 0, y = 157, width = 360, height = 270 })
  Assert.equal(runtime.presentationDisplay.width, 360)
  Assert.equal(runtime.presentationDisplay.height, 800)
  Assert.deepEqual(runtime.presentationDisplay.topology, current)
  Assert.notNil(runtime.viewport.pixelGrid)
  Assert.equal(#projections, 2, "camera projection follows the bounded world geometry")
  Assert.equal(#events, 5, "each presentation host receives one geometry publication")
  local hostEvents = {}
  for _, event in ipairs(events) do
    hostEvents[event[1]] = hostEvents[event[1]] or {}
    hostEvents[event[1]][#hostEvents[event[1]] + 1] = event
  end
  Assert.deepEqual(hostEvents.menu, {
    { "menu", "resize", 360, 800 },
    { "menu", "topology", current },
  })
  Assert.deepEqual(hostEvents.choice, {
    { "choice", "resize", 360, 800 },
    { "choice", "topology", current },
  })
  Assert.deepEqual(hostEvents.mart, { { "mart", "refresh" } })

  local before = #events
  runtime:resizePresentation(360, 800, current)
  Assert.equal(#events, before + 5, "an explicit repeated resize still refreshes each current host once")
  Assert.deepEqual(runtime.viewport.worldViewport, { x = 0, y = 0, width = 360, height = 584 })

  current = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 360, height = 800 },
    safeRect = { x = 12, y = 20, width = 336, height = 780 },
    occupiedRegions = { { x = 12, y = 544, width = 336, height = 216 } },
    touch = true,
    role = "world",
  })
  runtime:resizePresentation(360, 800, current)
  Assert.deepEqual(runtime.viewport.worldViewport, { x = 12, y = 20, width = 336, height = 524 })
  Assert.equal(runtime.viewport.width, 360, "safe-area changes never replace full host facts")
  Assert.equal(runtime.viewport.height, 800)

  current = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 800, height = 360 },
    occupiedRegions = {
      { x = 0, y = 0, width = 160, height = 360 },
      { x = 640, y = 0, width = 160, height = 360 },
    },
    touch = true,
    role = "world",
  })
  runtime:resizePresentation(800, 360, current)
  Assert.deepEqual(runtime.viewport.worldViewport, { x = 160, y = 0, width = 480, height = 360 })
  Assert.deepEqual(runtime.viewport.referenceFrame, { x = 160, y = 0, width = 480, height = 360 })
  Assert.equal(runtime.viewport.width, 800)
  Assert.equal(runtime.viewport.height, 360)

  current = oneDisplay(800, 360)
  runtime:resizePresentation(800, 360, current)
  Assert.deepEqual(runtime.viewport.worldViewport, { x = 0, y = 0, width = 800, height = 360 })
  Assert.deepEqual(runtime.viewport.referenceFrame, { x = 160, y = 0, width = 480, height = 360 })
  local measured = runtime.presentationDisplay
  local selected = ApplicationLayout.selectSurfaces(measured)
  Assert.deepEqual(selected.primary.usableBounds, { x = 0, y = 0, width = 800, height = 360 })
  runtime:dispose()
end

local function effectiveScaleAtHeight(height)
  local viewport = FieldViewport.new(1280, height, { mode = "expanded" })
  local scale = FieldPixelScale.new(FieldPresentation.fieldScale)
  scale:resize(viewport.referenceFrame.height)
  return scale:resolvedScale(), viewport
end

function T.field_scale_preserves_the_resize_curve()
  local scaleA = effectiveScaleAtHeight(600)
  local scaleB = effectiveScaleAtHeight(720)
  Assert.equal(scaleA, 3, "the resolved scale at the reference height follows the locked curve")
  Assert.equal(scaleB, 3, "the resolved scale after resize follows the locked curve")
end

-- Field dialogue shares one resolved presentation contract with Oak: the host
-- supplies real bounds plus the resolved field pixel scale as a cap, and the
-- renderer draws exactly the resulting presentation. The signpost draws at
-- its resolved placement's host scale, so a physically integer fit may be
-- fractional in host units.
local function fieldStateWithCapturedUi(worldViewport, cameraZoom, viewportWidth, viewportHeight, yesNoStatus)
  viewportWidth = viewportWidth or 1280
  viewportHeight = viewportHeight or 600
  local viewport = FieldViewport.new(viewportWidth, viewportHeight, { mode = "expanded" })
  local scale = FieldPixelScale.new(FieldPresentation.fieldScale)
  scale:resize(viewport.referenceFrame.height)
  local fieldScale = scale:resolvedScale()
  viewport.worldViewport = {
    x = worldViewport.x,
    y = worldViewport.y,
    width = worldViewport.width,
    height = worldViewport.height,
  }
  local uiManifest = FieldUiFixture.manifest()
  local presentationDisplay = { pixelRatio = 1, menuScaleMode = "integer" }
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = viewportWidth, height = viewportHeight },
    touch = false,
    role = "world",
  })
  local fakeRuntimeMap = {
    mapId = 1,
    mapSymbol = "MAP_FAKE",
    sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} },
  }
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      viewport = viewport,
      viewportWidth = viewportWidth,
      viewportHeight = viewportHeight,
      fieldPixelScale = scale,
      uiManifest = uiManifest,
      presentationDisplay = presentationDisplay,
      fieldUiPlacement = function(_, bounds, authoredWidth, authoredHeight, anchor)
        return FieldRuntime.fieldUiPlacement(
          { viewport = viewport, presentationDisplay = presentationDisplay },
          bounds,
          authoredWidth,
          authoredHeight,
          anchor
        )
      end,
      camera = { zoom = cameraZoom },
      runtimeMap = fakeRuntimeMap,
      player = { fieldX = 0, fieldZ = 0, worldY = 0, surfaceId = 0, facing = "south", motion = "idle" },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
      dialogue = {
        isModal = function()
          return true
        end,
      },
      scripts = {
        dialogueHost = {
          yesNoPresentation = function()
            return yesNoStatus
          end,
        },
      },
      contextChoiceProvider = {
        isActive = function()
          return false
        end,
        status = function()
          return nil
        end,
      },
      contextChoicePresentation = function()
        return nil
      end,
      screenTopology = topology,
      signpost = {
        isModal = function()
          return true
        end,
      },
      session = {
        renderAlpha = function()
          return 0
        end,
      },
      overworld = {
        isPresent = function()
          return true
        end,
      },
      destinationWorldPresentable = function()
        return true
      end,
      acknowledgeDestinationPresentation = function() end,
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { fadeAlpha = 0 }
        end,
      },
      pcApplicationHost = {
        isActive = function()
          return false
        end,
        cancelPointerCapture = function() end,
      },
      transition = { fadeAlpha = 0 },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      resizePresentation = function() end,
    },
    topologyProvider = function()
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = viewportWidth, height = viewportHeight },
        touch = false,
        role = "world",
      })
    end,
    presentationResources = {
      drawMart = function() end,
      renderer = { draw = function() end },
    },
    actorPresentation = {
      drawItems = function()
        return {}
      end,
      records = function()
        return {}
      end,
    },
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    _lastGeometrySignature = string.format(
      "%d:%d:main:world:0:0:%d:%d",
      viewportWidth,
      viewportHeight,
      viewportWidth,
      viewportHeight
    ),
  }, FieldState))
  state._worldParts = function()
    return {}
  end
  local dialogueCalls = {}
  local yesNoDraws = {}
  local choiceContext = nil
  -- The fixture shares a live choice host exactly as production does: the
  -- host pulls the dialogue-derived metrics through its presentation
  -- callback, mirroring the runtime choice context, and FieldState draws
  -- the resulting host presentation.
  local yesNoHost = FieldYesNoHost.new({
    width = viewportWidth,
    height = viewportHeight,
    input = {
      beginUi = function() end,
      clearUi = function() end,
    },
    screenTopology = topology,
    measureText = function(text)
      return #text * 8
    end,
    presentation = function()
      choiceContext = FieldRuntime.yesNoPresentationContext(state.runtime)
      return choiceContext
    end,
  })
  if yesNoStatus ~= nil then
    yesNoHost:openChoice({
      yesText = yesNoStatus.yesText,
      noText = yesNoStatus.noText,
      frameIndex = yesNoStatus.frameIndex,
      selectedIndex = yesNoStatus.selectedIndex or 0,
    }, 0)
  end
  state.runtime.yesNoHost = yesNoHost
  state.presentationResources.dialogueRenderer = {
    draw = function(_, a, b, c, d)
      dialogueCalls[#dialogueCalls + 1] = { controller = a, second = b, third = c, fourth = d }
    end,
  } --[[@as any]]
  local signpostScales = {}
  local presentationResources = state.presentationResources --[[@as any]]
  presentationResources.yesNoRenderer = {
    draw = function(_, status, layout)
      yesNoDraws[#yesNoDraws + 1] = { status = status, layout = layout }
    end,
  }
  presentationResources.signpostRenderer = {
    draw = function(_, _, _, alphaOrScale, maybeScale)
      if type(maybeScale) == "number" then
        signpostScales[#signpostScales + 1] = maybeScale
      elseif type(alphaOrScale) == "number" and alphaOrScale ~= 0 then
        signpostScales[#signpostScales + 1] = alphaOrScale
      end
    end,
  }
  local oldGetDimensions = love.graphics.getDimensions
  rawset(love.graphics, "getDimensions", function()
    return viewportWidth, viewportHeight
  end)
  local ok, err = pcall(function()
    state:draw()
  end)
  love.graphics.getDimensions = oldGetDimensions
  Assert.isTrue(ok, "FieldState draw should not throw: " .. tostring(err))
  return fieldScale, dialogueCalls, signpostScales, yesNoDraws, choiceContext
end

local function assertOuterRectInsideBounds(outerRect, bounds)
  Assert.isTrue(outerRect.x >= bounds.x - 1e-9, "dialogue stays inside the real host horizontally")
  Assert.isTrue(
    outerRect.x + outerRect.width <= bounds.x + bounds.width + 1e-9,
    "dialogue stays inside the real host horizontally"
  )
  Assert.isTrue(outerRect.y >= bounds.y - 1e-9, "dialogue stays inside the real host vertically")
  Assert.isTrue(
    outerRect.y + outerRect.height <= bounds.y + bounds.height + 1e-9,
    "dialogue stays inside the real host vertically"
  )
end

function T.constrained_dialogue_shrinks_to_fit_the_real_world_viewport()
  local realBounds = { x = 5, y = 7, width = 256, height = 48 }
  local fieldScale, dialogueCalls, signpostScales = fieldStateWithCapturedUi(realBounds, 1.25)
  Assert.equal(#dialogueCalls, 1, "field dialogue draws once per frame")
  local call = dialogueCalls[1]
  Assert.isNil(call.third, "dialogue renders from one resolved presentation, not viewport plus scale")
  Assert.isNil(call.fourth, "dialogue renders from one resolved presentation, not a four-argument call")
  local presentation = call.second
  Assert.deepEqual(
    presentation.bounds,
    realBounds,
    "field passes its real bounds unchanged: no inflated stand-in width or height"
  )
  local expectedScale = PixelScale.fitPreferred(realBounds, 256, 48, fieldScale)
  Assert.isTrue(expectedScale < fieldScale, "the fixture host must be too small for the field scale")
  Assert.equal(expectedScale % 1, 0, "a constrained dialogue must use an integer scale")
  Assert.near(presentation.scale, expectedScale, 1e-9)
  Assert.near(presentation.outerRect.width, 256 * expectedScale, 1e-9)
  Assert.near(presentation.outerRect.height, 48 * expectedScale, 1e-9)
  assertOuterRectInsideBounds(presentation.outerRect, realBounds)
  Assert.near(
    presentation.outerRect.x,
    realBounds.x + (realBounds.width - 256 * expectedScale) / 2,
    1e-9,
    "the shrunken dialogue stays horizontally centered"
  )
  Assert.near(
    presentation.outerRect.y,
    realBounds.y + realBounds.height - 48 * expectedScale,
    1e-9,
    "the shrunken dialogue stays bottom-aligned"
  )
  Assert.equal(#signpostScales, 1, "the signpost still draws in the same frame")
  -- The signpost draws at its resolved placement's host scale, never a
  -- floored physical scale: fitting the 192-row source into the 48-tall
  -- world strip resolves to a fractional host scale.
  local expectedSignpostScale = math.min(realBounds.width / 256, realBounds.height / 192)
  Assert.near(signpostScales[1], expectedSignpostScale, 1e-9, "the signpost draws at its resolved host scale")
  Assert.isTrue(signpostScales[1] < 1, "the constrained signpost keeps a fractional host scale")
end

function T.dialogue_and_signpost_fit_the_640_by_480_field_view()
  local fieldScale, dialogueCalls, signpostScales =
    fieldStateWithCapturedUi({ x = 0, y = 0, width = 640, height = 480 }, 0.25, 640, 480)
  local dialogue = dialogueCalls[1].second
  local expectedDialogueScale = PixelScale.fitPreferred(dialogue.bounds, 256, 48, fieldScale)
  local expectedSignpostScale =
    PixelScale.fitPreferred({ x = 0, y = 0, width = 640, height = 480 }, 256, 192, fieldScale)
  Assert.equal(expectedDialogueScale, 2, "the 640x480 dialogue uses the greatest fitting integer")
  Assert.equal(expectedSignpostScale, 2, "the 640x480 signpost uses the greatest fitting integer")
  Assert.equal(dialogue.scale, expectedDialogueScale, "FieldState publishes the fitted dialogue scale")
  Assert.equal(signpostScales[1], expectedSignpostScale, "FieldState publishes the fitted signpost scale")
  Assert.equal(dialogue.scale % 1, 0, "the dialogue scale is integral")
  Assert.equal(signpostScales[1] % 1, 0, "the signpost scale is integral")
end

function T.yes_no_receives_the_dialogue_bounds_and_fitted_scale()
  local bounds = { x = 40, y = 30, width = 640, height = 480 }
  local yesNoStatus = { active = true, selectedIndex = 0, yesText = "YES", noText = "NO" }
  local fieldScale, dialogueCalls, _, yesNoDraws, choiceContext =
    fieldStateWithCapturedUi(bounds, 0.25, 720, 540, yesNoStatus)
  local dialogueScale = PixelScale.fitPreferred(bounds, 256, 48, fieldScale)
  Assert.equal(#yesNoDraws, 1, "active field choice is drawn once")
  local drawn = assert(yesNoDraws[1])
  Assert.equal(drawn.status.selectedIndex, 0, "the drawn choice keeps the opened selection")
  Assert.notNil(drawn.layout, "the drawn choice carries its host layout")
  local context = assert(choiceContext, "the live host resolves its presentation while drawing")
  Assert.deepEqual(context.bounds, bounds, "the host observes the real field bounds")
  Assert.equal(context.preferredScale, dialogueScale, "the host observes the fitted dialogue scale")
  Assert.deepEqual(context.dialogueBox, dialogueCalls[1].second.outerRect)
end

function T.roomy_dialogue_keeps_the_field_scale_bottom_centered()
  local viewport = FieldViewport.new(1280, 600, { mode = "expanded" })
  local realBounds = {
    x = viewport.worldViewport.x,
    y = viewport.worldViewport.y,
    width = viewport.worldViewport.width,
    height = viewport.worldViewport.height,
  }
  local fieldScale, dialogueCalls, signpostScales = fieldStateWithCapturedUi(realBounds, 1.25)
  Assert.equal(#dialogueCalls, 1, "field dialogue draws once per frame")
  local call = dialogueCalls[1]
  Assert.isNil(call.third, "dialogue renders from one resolved presentation, not viewport plus scale")
  Assert.isNil(call.fourth, "dialogue renders from one resolved presentation, not a four-argument call")
  local presentation = call.second
  Assert.deepEqual(presentation.bounds, realBounds, "field passes its real bounds unchanged")
  Assert.near(presentation.scale, PixelScale.fitPreferred(realBounds, 256, 48, fieldScale), 1e-9)
  assertOuterRectInsideBounds(presentation.outerRect, realBounds)
  Assert.near(
    presentation.outerRect.x,
    realBounds.x + (realBounds.width - 256 * fieldScale) / 2,
    1e-9,
    "dialogue stays horizontally centered"
  )
  Assert.near(
    presentation.outerRect.y,
    realBounds.y + realBounds.height - 48 * fieldScale,
    1e-9,
    "dialogue stays bottom-aligned"
  )
  Assert.equal(#signpostScales, 1, "the signpost still draws in the same frame")
  Assert.equal(signpostScales[1], PixelScale.fitPreferred(realBounds, 256, 192, fieldScale))
end

function T.undersized_dialogue_width_uses_fractional_fit_without_overflow()
  local bounds = { x = 0, y = 0, width = 255, height = 48 }
  local _, dialogueCalls = fieldStateWithCapturedUi(bounds, 1.25)
  Assert.equal(#dialogueCalls, 1, "field dialogue draws once at the undersized width")

  local presentation = dialogueCalls[1].second
  Assert.near(presentation.scale, 255 / 256, 1e-9, "a one-pixel shortfall fits fractionally")
  Assert.equal(presentation.placement.pixelMode, "fit", "the shortfall carries the fractional marker")
  Assert.deepEqual(presentation.bounds, bounds, "field passes the real undersized bounds")
  local expectedHeight = 48 * (255 / 256)
  Assert.near(presentation.outerRect.x, 0, 1e-9, "the fitted strip starts on the host pixel lattice")
  Assert.near(presentation.outerRect.y, 48 - expectedHeight, 1e-9, "the fitted strip stays bottom anchored")
  Assert.near(presentation.outerRect.width, 255, 1e-9)
  Assert.near(presentation.outerRect.height, expectedHeight, 1e-9)
end

function T.undersized_dialogue_height_uses_fractional_fit_bottom_anchored()
  local bounds = { x = 11, y = 13, width = 256, height = 47 }
  local _, dialogueCalls = fieldStateWithCapturedUi(bounds, 1.25)
  Assert.equal(#dialogueCalls, 1, "field dialogue draws once at the undersized height")

  local presentation = dialogueCalls[1].second
  Assert.near(presentation.scale, 47 / 48, 1e-9, "a one-pixel shortfall fits fractionally")
  Assert.equal(presentation.placement.pixelMode, "fit", "the shortfall carries the fractional marker")
  Assert.deepEqual(presentation.bounds, bounds, "field passes the real undersized bounds")
  local expectedWidth = 256 * (47 / 48)
  local expectedX = 11 + (256 - expectedWidth) / 2
  Assert.near(presentation.outerRect.x, expectedX, 1e-9, "the fitted strip stays horizontally centered")
  Assert.near(presentation.outerRect.y, 13, 1e-9, "the fitted strip stays bottom anchored")
  Assert.near(presentation.outerRect.width, expectedWidth, 1e-9)
  Assert.near(presentation.outerRect.height, 47, 1e-9)
end

function T.undersized_dialogue_on_both_axes_uses_fractional_fit()
  local bounds = { x = 7, y = 9, width = 255, height = 47 }
  local _, dialogueCalls = fieldStateWithCapturedUi(bounds, 1.25)
  local presentation = dialogueCalls[1].second
  Assert.near(presentation.scale, 47 / 48, 1e-9, "the tighter shortfall decides the fractional fit")
  Assert.equal(presentation.placement.pixelMode, "fit", "the shortfall carries the fractional marker")
  Assert.deepEqual(presentation.bounds, bounds)
  local expectedWidth = 256 * (47 / 48)
  Assert.near(presentation.outerRect.x, 7 + (255 - expectedWidth) / 2, 1e-9)
  Assert.near(presentation.outerRect.y, 9, 1e-9, "the fitted strip stays bottom anchored")
  Assert.near(presentation.outerRect.width, expectedWidth, 1e-9)
  Assert.near(presentation.outerRect.height, 47, 1e-9)
end

-- Dialogue presentation geometry follows topology/density/policy invalidation,
-- not the frame clock or the camera zoom: repeated draws at unchanged bounds
-- resolve the layout once, while a resize or density/policy change rebuilds
-- it before the next draw with the same placement a fresh computation
-- produces.
function T.dialogue_layout_resolves_once_per_topology_policy_invalidation()
  local LayoutModule = require("libs.hgss.src.ui.DialoguePresentationLayout")
  local originalCompute = LayoutModule.compute
  local fitCalls, computeCalls = 0, 0
  LayoutModule.compute = function(...)
    computeCalls = computeCalls + 1
    return originalCompute(...)
  end
  local ok, err = pcall(function()
    local viewport = FieldViewport.new(640, 480, { mode = "expanded" })
    local scale = FieldPixelScale.new(FieldPresentation.fieldScale)
    scale:resize(viewport.referenceFrame.height)
    local uiManifest = FieldUiFixture.manifest()
    local manifestPlacement = uiManifest.dialogueFrames.continueCursor.placement
    local presentationDisplay = { pixelRatio = 1, menuScaleMode = "integer" }
    local worldDraws = 0
    local presentations = {}
    local runtime = {
      session = {
        renderAlpha = function()
          return 0
        end,
      },
      destinationWorldPresentable = function()
        return true
      end,
      acknowledgeDestinationPresentation = function() end,
      runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
      camera = { zoom = 1 },
      viewport = viewport,
      fieldPixelScale = scale,
      uiManifest = uiManifest,
      presentationDisplay = presentationDisplay,
      fieldUiPlacement = function(_, bounds, authoredWidth, authoredHeight, anchor)
        fitCalls = fitCalls + 1
        return FieldRuntime.fieldUiPlacement(
          { viewport = viewport, presentationDisplay = presentationDisplay },
          bounds,
          authoredWidth,
          authoredHeight,
          anchor
        )
      end,
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return {}
        end,
      },
      pcApplicationHost = {
        isActive = function()
          return false
        end,
        cancelPointerCapture = function() end,
      },
      transition = { fadeAlpha = 0 },
      dialogue = {
        isModal = function()
          return true
        end,
      },
      contextChoicePresentation = function()
        return nil
      end,
      signpost = {
        isModal = function()
          return false
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      resizePresentation = function(self, width, height)
        viewport.width = width
        viewport.height = height
        viewport.worldViewport = { x = 0, y = 0, width = width, height = height }
      end,
    }
    local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
      runtime = runtime,
      -- The depicted scene's actor visuals are ready, so every frame
      -- renders the world instead of holding it behind the cover.
      _actorDesiredReady = true,
      topologyProvider = function(width, height)
        return oneDisplay(width, height)
      end,
      _pollPresentationTopology = false,
      presentationResources = {
        drawMart = function() end,
        renderer = {
          draw = function()
            worldDraws = worldDraws + 1
          end,
        },
        dialogueRenderer = {
          draw = function(_, _, presentation)
            presentations[#presentations + 1] = presentation
          end,
        },
        fieldEntranceIndicatorRenderer = {
          drawItems = function()
            return {}
          end,
        },
        fieldEmoteRenderer = {
          drawItems = function()
            return {}
          end,
        },
      },
      actorPresentation = {
        drawItems = function()
          return {}
        end,
        records = function()
          return {}
        end,
      },
      worldParts = {},
      worldActorItems = {},
      spriteItems = {},
    }, FieldState))
    local function referencePlacement()
      local bounds = viewport.worldViewport
      local strip = FieldRuntime.fieldUiPlacement(
        { viewport = viewport, presentationDisplay = presentationDisplay },
        bounds,
        256,
        48,
        "bottom"
      )
      return originalCompute(bounds, {
        placement = strip,
        cursorPlacement = manifestPlacement,
      })
    end
    state:draw()
    state:draw()
    state:draw()
    Assert.equal(worldDraws, 3, "every frame still renders the world")
    Assert.equal(computeCalls, 1, "unchanged topology and policy resolve the dialogue layout once")
    Assert.equal(fitCalls, 1, "unchanged topology and policy fit the dialogue strip once")
    Assert.equal(#presentations, 3, "every frame still presents the dialogue")
    Assert.deepEqual(presentations[2].outerRect, presentations[1].outerRect)
    Assert.deepEqual(presentations[3].outerRect, presentations[1].outerRect)

    state:resize(800, 600)
    state:draw()
    Assert.equal(computeCalls, 2, "a resize rebuilds the dialogue layout exactly once")
    Assert.equal(fitCalls, 2, "a resize refits the dialogue strip exactly once")
    Assert.deepEqual(
      presentations[#presentations].outerRect,
      referencePlacement().outerRect,
      "the rebuilt dialogue keeps the freshly computed placement"
    )
    state:draw()
    Assert.equal(computeCalls, 2, "the rebuilt layout is reused until the next invalidation")

    scale:zoomIn()
    scale:zoomOut()
    scale:reset()
    state:draw()
    Assert.equal(computeCalls, 2, "camera zoom never rebuilds the attached dialogue")
    Assert.equal(fitCalls, 2, "camera zoom never refits the attached dialogue")
    Assert.deepEqual(
      presentations[#presentations].outerRect,
      referencePlacement().outerRect,
      "the zoomed dialogue keeps its interface placement"
    )
    state:draw()
    state:draw()
    Assert.equal(computeCalls, 2, "the zoomed layout is reused until the next invalidation")

    presentationDisplay.menuScaleMode = "fit"
    state:draw()
    Assert.equal(computeCalls, 3, "a policy change rebuilds the dialogue layout exactly once")
    Assert.equal(
      presentations[#presentations].placement.pixelMode,
      "fit",
      "the rebuilt dialogue carries the committed fit policy"
    )
    state:draw()
    Assert.equal(computeCalls, 3, "the policy layout is reused until the next invalidation")
  end)
  LayoutModule.compute = originalCompute
  if not ok then
    error(err, 0)
  end
end

-- Screen-fade cover rectangles follow the topology, not the frame clock or
-- the fade coefficient: repeated draws at unchanged topology read the
-- surface geometry once and repaint identical rectangles while only the
-- alpha changes, while a topology change rebuilds the cover before the
-- next draw.
function T.screen_fade_cover_rects_reused_until_topology_changes()
  local state, runtime = drawState()
  runtime.viewport.worldViewport = { x = 0, y = 0, width = 800, height = 600 }
  local alpha = 0.5
  runtime.screenFade = {
    presentationOverlay = function()
      return { r = 0, g = 0, b = 0, a = alpha, screenScope = "both" }
    end,
  }
  local rectReads = 0
  local function countedSurface(id, rect)
    return setmetatable({ id = id, role = "world" }, {
      __index = function(_, key)
        if key == "rect" then
          rectReads = rectReads + 1
          return { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
        end
        return nil
      end,
    })
  end
  local surfaces = {
    countedSurface("left", { x = 0, y = 0, width = 400, height = 600 }),
    countedSurface("right", { x = 400, y = 0, width = 400, height = 600 }),
  }
  runtime.screenTopology = { surfaces = surfaces }
  local lg = love.graphics
  local originalRectangle, originalSetColor = lg.rectangle, lg.setColor
  local fills, paintColors = {}, {}
  lg.rectangle = function(mode, x, y, width, height)
    fills[#fills + 1] = { mode = mode, x = x, y = y, width = width, height = height }
    return originalRectangle(mode, x, y, width, height)
  end
  lg.setColor = function(red, green, blue, opacity)
    paintColors[#paintColors + 1] = { red, green, blue, opacity }
    return originalSetColor(red, green, blue, opacity)
  end
  local ok, err = pcall(function()
    local function fadeFillsSince(mark)
      local rects = {}
      for index = mark + 1, #fills do
        rects[#rects + 1] = fills[index]
      end
      return rects
    end
    local mark = #fills
    state:draw()
    state:draw()
    state:draw()
    Assert.equal(rectReads, 2, "unchanged topology reads each fade surface rectangle once")
    local firstCover = fadeFillsSince(mark)
    Assert.equal(#firstCover, 6, "three frames repaint the two-rectangle cover")
    Assert.deepEqual({ firstCover[3], firstCover[4] }, { firstCover[1], firstCover[2] })
    Assert.deepEqual({ firstCover[5], firstCover[6] }, { firstCover[1], firstCover[2] })

    alpha = 0.8
    mark = #fills
    local colorsBefore = #paintColors
    state:draw()
    Assert.equal(rectReads, 2, "an alpha change alone rereads no surface geometry")
    local alphaCover = fadeFillsSince(mark)
    Assert.deepEqual(alphaCover, { firstCover[1], firstCover[2] }, "the cover geometry is reused while alpha changes")
    Assert.isTrue(#paintColors > colorsBefore, "the alpha change still repaints")
    Assert.equal(paintColors[#paintColors - 1][4], 0.8, "the repaint carries the new fade alpha")

    runtime.screenTopology = {
      surfaces = {
        countedSurface("left", { x = 0, y = 0, width = 400, height = 600 }),
        countedSurface("bottom", { x = 0, y = 400, width = 800, height = 200 }),
      },
    }
    mark = #fills
    state:draw()
    Assert.equal(rectReads, 4, "a topology change rebuilds the cover exactly once")
    local rebuiltCover = fadeFillsSince(mark)
    Assert.equal(#rebuiltCover, 2, "the rebuilt cover paints once for the new topology")
    Assert.deepEqual(rebuiltCover[1], { mode = "fill", x = 0, y = 0, width = 400, height = 600 })
    Assert.deepEqual(
      rebuiltCover[2],
      { mode = "fill", x = 400, y = 400, width = 400, height = 200 },
      "the union keeps the first surface whole and clips the overlap from the second"
    )
    mark = #fills
    state:draw()
    Assert.equal(rectReads, 4, "the rebuilt cover is reused until the next topology change")
    Assert.deepEqual(fadeFillsSince(mark), rebuiltCover)
  end)
  lg.rectangle = originalRectangle
  lg.setColor = originalSetColor
  if not ok then
    error(err, 0)
  end
end

-- Inactive Celebi presenters are owned by FieldState even while a covered
-- destination cannot be drawn. The cover remains the only visible output.
function T.inactive_celebi_presenters_retire_before_covered_return()
  local state, runtime = drawState()
  local topology = oneDisplay(800, 600)
  runtime.destinationWorldPresentable = function()
    return false
  end
  runtime.screenTopology = topology
  runtime.viewport.worldViewport = { x = 0, y = 0, width = 800, height = 600 }
  runtime.celebiTimeTravelScene = {
    status = function()
      return { active = false }
    end,
  }
  runtime.screenFade = {
    presentationOverlay = function()
      return { r = 1, g = 1, b = 1, a = 1, screenScope = "both" }
    end,
  }
  local disposed, released, rendererDraws = 0, 0, 0
  state._celebiRenderer = {
    dispose = function()
      disposed = disposed + 1
    end,
  }
  state._celebiBlur = {
    release = function()
      released = released + 1
    end,
  }
  local staleItem = { "stale Celebi draw item" }
  state.worldParts[12] = staleItem
  local ordinaryParts = {}
  for index = 1, 11 do
    ordinaryParts[index] = { index }
    state.worldParts[index] = ordinaryParts[index]
  end
  state.presentationResources.renderer.draw = function()
    rendererDraws = rendererDraws + 1
  end
  local graphics = FakeGraphics.new()
  local originalGraphics = love.graphics
  rawset(love, "graphics", graphics)
  local ok, err = pcall(function()
    state:draw()
    state:draw()

    Assert.equal(disposed, 1, "the cutscene model presenter retires once")
    Assert.equal(released, 1, "the blur presenter retires once")
    Assert.equal(state._celebiRenderer, nil)
    Assert.equal(state._celebiBlur, nil)
    Assert.isTrue(state.worldParts[12] ~= staleItem, "released draw records are not retained")
    Assert.equal(#state.worldParts[12], 0, "the retired Celebi draw slot is empty")
    for index = 1, 11 do
      Assert.equal(state.worldParts[index], ordinaryParts[index], "unrelated field parts stay untouched")
    end
    Assert.equal(rendererDraws, 0, "the covered return does not draw the destination world")
    Assert.deepEqual(graphics.rectangles[1], {
      mode = "fill",
      x = 0,
      y = 0,
      w = 800,
      h = 600,
      rx = nil,
      ry = nil,
      color = { 1, 1, 1, 1 },
      lineWidth = 1,
    }, "the opaque script cover remains visible")

    local modelOnly = drawState()
    local blurOnly = drawState()
    local modelOnlyItem = { "stale model item" }
    modelOnly.runtime.destinationWorldPresentable = function()
      return false
    end
    modelOnly.runtime.celebiTimeTravelScene = runtime.celebiTimeTravelScene
    modelOnly._celebiRenderer = {
      dispose = function()
        disposed = disposed + 1
      end,
    }
    modelOnly.worldParts[12] = modelOnlyItem
    blurOnly.runtime.destinationWorldPresentable = function()
      return false
    end
    blurOnly.runtime.celebiTimeTravelScene = runtime.celebiTimeTravelScene
    blurOnly._celebiBlur = {
      release = function()
        released = released + 1
      end,
    }
    modelOnly:draw()
    blurOnly:draw()
    Assert.equal(disposed, 2, "model-only ownership retires without a blur owner")
    Assert.equal(released, 2, "blur-only ownership retires without a model owner")
    Assert.isTrue(modelOnly.worldParts[12] ~= modelOnlyItem)
  end)
  rawset(love, "graphics", originalGraphics)
  if not ok then
    error(err, 0)
  end
end

-- Readiness alone does not end an active scene's presentation ownership.
function T.active_celebi_presenters_survive_covered_return()
  local state, runtime = drawState()
  runtime.destinationWorldPresentable = function()
    return false
  end
  runtime.screenTopology = oneDisplay(800, 600)
  runtime.viewport.worldViewport = { x = 0, y = 0, width = 800, height = 600 }
  local active = true
  runtime.celebiTimeTravelScene = {
    status = function()
      return { active = active }
    end,
  }
  runtime.screenFade = {
    presentationOverlay = function()
      return { r = 1, g = 1, b = 1, a = 1, screenScope = "both" }
    end,
  }
  local disposed, released = 0, 0
  state._celebiRenderer = {
    dispose = function()
      disposed = disposed + 1
    end,
  }
  state._celebiBlur = {
    release = function()
      released = released + 1
    end,
  }
  local activeDrawItem = { "active Celebi draw item" }
  state.worldParts[12] = activeDrawItem
  local graphics = FakeGraphics.new()
  local originalGraphics = love.graphics
  rawset(love, "graphics", graphics)
  local ok, err = pcall(function()
    state:draw()
    Assert.equal(disposed, 0, "an active scene keeps its model presenter")
    Assert.equal(released, 0, "an active scene keeps its blur presenter")
    Assert.equal(state.worldParts[12], activeDrawItem, "active scene draw records remain owned")

    active = false
    state:draw()
    Assert.equal(disposed, 1, "the first post-finish covered draw retires the model")
    Assert.equal(released, 1, "the first post-finish covered draw retires the blur")
    Assert.isTrue(state.worldParts[12] ~= activeDrawItem, "retired draw records are cleared")
    Assert.equal(#state.worldParts[12], 0, "the retired Celebi draw slot is empty")
    Assert.equal(#graphics.rectangles, 2, "both covered draws still paint the white warp cover")
  end)
  rawset(love, "graphics", originalGraphics)
  if not ok then
    error(err, 0)
  end
end

function T.attached_menus_ignore_camera_zoom_and_track_reference_and_policy()
  local mode = "integer"
  local function worldTopology(width, height)
    return ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      touch = false,
      role = "world",
    })
  end
  local currentTopology = worldTopology(1280, 720)
  local originalLoad = FieldRuntime._load
  FieldRuntime._load = function() end
  local runtime = nil
  local ok, bootErr = pcall(function()
    runtime = FieldRuntime.new({ versionId = "heartgold", saveId = "save-00000001" }, {
      presentation = false,
      displayContext = DisplayContext.new({
        graphics = {
          getDimensions = function()
            return 1280, 720
          end,
          getDPIScale = function()
            return 1
          end,
        },
        topologyProvider = function()
          return currentTopology
        end,
        menuScaleModeProvider = function()
          return mode
        end,
      }),
    })
  end)
  FieldRuntime._load = originalLoad
  Assert.isTrue(ok, "field runtime builds for menu measurement: " .. tostring(bootErr))
  runtime.viewport = FieldViewport.new(1280, 720, { mode = "expanded" })
  runtime.fieldPixelScale = FieldPixelScale.new(FieldPresentation.fieldScale)
  runtime.camera = {
    setProjectionAspect = function() end,
    setZoom = function() end,
  }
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
  local function dispose()
    pcall(function()
      runtime:dispose()
    end)
  end
  local okRun, runErr = pcall(function()
    runtime:resizePresentation(1280, 720, worldTopology(1280, 720))
    local baseline = runtime:menuPresentationContext()
    Assert.deepEqual(baseline.bounds, runtime.viewport.referenceFrame, "menus anchor to the fitted reference frame")
    Assert.equal(baseline.preferredScale, 3, "the wide reference admits a triple interface scale")
    Assert.equal(baseline.pixelRatio, 1, "the menu context carries the measured ratio")
    Assert.equal(baseline.mode, "integer", "the menu context carries the committed policy")
    Assert.notNil(baseline.placement, "menus resolve one shared draw and hit placement")

    local function snapshotMenu()
      local context = runtime:menuPresentationContext()
      return {
        bounds = context.bounds,
        preferredScale = context.preferredScale,
        pixelRatio = context.pixelRatio,
        mode = context.mode,
        placement = context.placement,
      }
    end
    local before = snapshotMenu()
    runtime.fieldPixelScale:zoomIn()
    runtime:applyFieldPixelScaleChange()
    Assert.deepEqual(snapshotMenu(), before, "zooming in never moves the attached menu")
    runtime.fieldPixelScale:zoomOut()
    runtime:applyFieldPixelScaleChange()
    runtime.fieldPixelScale:zoomOut()
    runtime:applyFieldPixelScaleChange()
    Assert.deepEqual(snapshotMenu(), before, "zooming out never moves the attached menu")
    runtime.fieldPixelScale:reset()
    runtime:applyFieldPixelScaleChange()
    Assert.deepEqual(snapshotMenu(), before, "reset never moves the attached menu")

    currentTopology = worldTopology(750, 900)
    runtime:resizePresentation(750, 900, currentTopology)
    local portrait = runtime:menuPresentationContext()
    Assert.deepEqual(portrait.bounds, runtime.viewport.referenceFrame, "menus track the refitted reference frame")
    Assert.equal(portrait.preferredScale, 2, "a portrait resize refits the interface scale to its capacity")
    Assert.equal(runtime.viewport.worldViewport.width, 750, "the world rectangle keeps its own width")
    Assert.equal(runtime.viewport.worldViewport.height, 900, "the world rectangle keeps its own height")

    mode = "fit"
    runtime:resizePresentation(750, 900, currentTopology)
    local fitted = runtime:menuPresentationContext()
    Assert.equal(fitted.mode, "fit", "the menu context follows the committed fit policy")
    Assert.deepEqual(fitted.bounds, portrait.bounds, "a policy change never moves the reference anchor")
    Assert.equal(fitted.placement.pixelMode, "fit", "the fit policy resolves the fractional interface placement")
  end)
  dispose()
  if not okRun then
    error(runErr, 0)
  end
end

function T.field_yes_no_layout_receives_the_resolved_dialogue_outer_rect()
  local _, dialogueCalls, _, yesNoDraws, choiceContext = fieldStateWithCapturedUi(
    { x = 20, y = 30, width = 500, height = 300 },
    1,
    640,
    480,
    { active = true, selectedIndex = 0, yesText = "YES", noText = "NO", frameIndex = 1 }
  )
  Assert.equal(#yesNoDraws, 1, "active field choice is drawn once")
  local context = assert(choiceContext, "the live host resolves its presentation while drawing")
  Assert.deepEqual(
    context.dialogueBox,
    dialogueCalls[1].second.outerRect,
    "single-display choice placement receives the exact rendered dialogue rectangle"
  )
  Assert.isFalse(
    context.dialogueBox == dialogueCalls[1].second.bounds,
    "the choice does not receive generic field bounds"
  )
end

return { tests = T }
