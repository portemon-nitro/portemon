-- FieldState presentation reads resolve through the canonical runtime
-- objects: ordered world parts read mapDraws/staticBuildingDraws/
-- animatedBuildingDraws off `runtimeMap.sceneRuntime`, the renderer receives
-- that scene runtime, and the developer HUD reports the player's state. The
-- runtime-level actor and runtime aliases are gone, so these reads must not
-- depend on them.

local AssetNeedsRegistry = require("libs.hgss.src.field.AssetNeedsRegistry")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local FieldReflections = require("libs.hgss.src.world.FieldReflections")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FieldActorPresentation = require("game.hgss.src.field.FieldActorPresentation")
local FieldSession = require("libs.hgss.src.field.FieldSession")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local InactiveMonNaming = require("tests.support.InactiveMonNaming")
local EcruteakGym = require("libs.hgss.src.field.gymmick.EcruteakGym")

local T = {}

-- No choice is ever presented on these draw paths: the shared host stays
-- idle and fails loudly if a choice layout is ever requested. It also
-- satisfies the session's host shape while staying non-modal.
local function idleChoiceHost()
  return {
    presentation = function()
      return nil
    end,
    layoutFor = function()
      error("no choice is active in this fixture", 0)
    end,
    isModal = function()
      return false
    end,
    inputEvents = function()
      return {}
    end,
    inputEventsFor = function()
      return {}
    end,
    clearBorrowedChoice = function() end,
  }
end

local function actorRecord(actorId, spriteId)
  return {
    actorId = actorId,
    spriteId = spriteId,
    world = { x = 0, y = 0, z = 0 },
    facing = "south",
    pose = "idle",
    poseTick = 0,
    visible = true,
  }
end

local function presentationEntry(spriteId)
  local visual = FieldActorFixture.visual(spriteId, { frameCount = 2 })
  local meshes = {}
  for frameIndex = 1, visual.render.frameCount do
    meshes[frameIndex] = { frameIndex = frameIndex }
  end
  return {
    spriteId = spriteId,
    visual = visual,
    image = {},
    meshes = meshes,
    billboardScales = { [visual.render.geometry] = { 1, 1, 1 } },
  }
end

local function presentationAssets(entries)
  return {
    entries = entries,
    acquisitions = {},
    releases = {},
    active = {},
    prepare = function(self, spriteId)
      assert(self.entries[spriteId], "no compiled visual for spriteId " .. tostring(spriteId))
      return true
    end,
    cancelPreparation = function(self, _)
      return false
    end,
    acquire = function(self, spriteId)
      self.acquisitions[spriteId] = (self.acquisitions[spriteId] or 0) + 1
      self.active[spriteId] = true
      return assert(self.entries[spriteId])
    end,
    resident = function(self, spriteId)
      return self.entries[spriteId]
    end,
    release = function(self, spriteId)
      self.releases[spriteId] = (self.releases[spriteId] or 0) + 1
      self.active[spriteId] = nil
    end,
    dispose = function(self)
      self.disposed = true
    end,
  }
end

-- A pooled-provider-shaped fake: atlas interest must be enrolled and polled
-- through `prepare` before `acquire` hands out the entry, and superseded or
-- abandoned interest is dropped through `cancelPreparation`. Entries named in
-- `pending` stay pending until the test clears them; entries named in
-- `failures` raise their named cause when polled. This mirrors the pooled
-- actor provider's nonblocking contract so the presentation transaction can
-- be exercised without the image worker.
local function stagedPresentationAssets(entries, options)
  options = options or {}
  local pendingIds = {}
  for spriteId in pairs(options.pending or {}) do
    pendingIds[spriteId] = true
  end
  local assets = {
    entries = entries,
    acquisitions = {},
    releases = {},
    prepares = {},
    cancels = {},
    tickets = {},
    refCounts = {},
    pending = pendingIds,
    failures = options.failures or {},
  }
  function assets:prepare(spriteId)
    self.prepares[spriteId] = (self.prepares[spriteId] or 0) + 1
    if self.failures[spriteId] ~= nil then
      error(self.failures[spriteId], 0)
    end
    assert(self.entries[spriteId], "no compiled visual for spriteId " .. tostring(spriteId))
    if (self.refCounts[spriteId] or 0) > 0 then
      return true
    end
    if self.pending[spriteId] then
      return false
    end
    self.tickets[spriteId] = true
    return true
  end
  function assets:acquire(spriteId)
    if (self.refCounts[spriteId] or 0) == 0 then
      assert(self.entries[spriteId], "no compiled visual for spriteId " .. tostring(spriteId))
      assert(
        self.tickets[spriteId],
        "pooled actor atlas for spriteId " .. tostring(spriteId) .. " needs a ready prepare before acquire"
      )
      self.tickets[spriteId] = nil
    end
    self.acquisitions[spriteId] = (self.acquisitions[spriteId] or 0) + 1
    self.refCounts[spriteId] = (self.refCounts[spriteId] or 0) + 1
    return assert(self.entries[spriteId])
  end
  function assets:resident(spriteId)
    if (self.refCounts[spriteId] or 0) > 0 then
      return self.entries[spriteId]
    end
    return nil
  end
  function assets:release(spriteId)
    local count = assert(self.refCounts[spriteId], "released spriteId " .. tostring(spriteId) .. " is not held")
    assert(count > 0, "released spriteId " .. tostring(spriteId) .. " more times than it was acquired")
    self.releases[spriteId] = (self.releases[spriteId] or 0) + 1
    if count == 1 then
      self.refCounts[spriteId] = nil
    else
      self.refCounts[spriteId] = count - 1
    end
  end
  function assets:cancelPreparation(spriteId)
    self.cancels[spriteId] = (self.cancels[spriteId] or 0) + 1
    if self.tickets[spriteId] then
      self.tickets[spriteId] = nil
      return true
    end
    return false
  end
  function assets:dispose()
    if self.disposed then
      return
    end
    self.disposed = true
    for spriteId in pairs(self.tickets) do
      self:cancelPreparation(spriteId)
    end
    for spriteId, count in pairs(self.refCounts) do
      for _ = 1, count do
        self:release(spriteId)
      end
    end
  end
  return assets
end

-- A minimal presentation runtime whose actor set the test drives directly:
-- the revision and sprite set advance only when the test mutates them.
local function stagedPresentationRuntime(spriteIds, records)
  local actors = { revision = 0, spriteIds = spriteIds, records = records or {} }
  function actors:visualRevision()
    return self.revision
  end
  function actors:collectSpriteIds(out)
    for spriteId in pairs(self.spriteIds) do
      out[spriteId] = true
    end
  end
  function actors:drawRecords()
    return self.records
  end
  local runtime = {
    actors = actors,
    fieldReflections = FieldReflections.new(),
    playerVisual = {
      spriteId = 99,
      drawRecord = function()
        return actorRecord("field:player", 99)
      end,
    },
    runtimeMap = { mapId = 61 },
  }
  return runtime, actors
end

local function drawIdentities(items)
  local identities = {}
  for _, item in ipairs(items) do
    identities[#identities + 1] = item.actorId
  end
  return identities
end

local function actorPresentationStub()
  return {
    drawItems = function()
      return {}
    end,
    records = function()
      return {}
    end,
  }
end

local function presentationResourcesStub(renderer)
  return {
    renderer = renderer,
    drawMart = function() end,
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
    gymMechanismRenderer = {
      drawItems = function(_, status)
        return { { kind = "gym-mechanism-prop", status = status } }
      end,
    },
    dispose = function() end,
  }
end

local function idlePcApplicationHost()
  return {
    isActive = function()
      return false
    end,
  }
end

local function presentationState(assets, actorIds)
  local actors = { revision = 0, spriteIds = actorIds }
  function actors:visualRevision()
    return self.revision
  end
  function actors:collectSpriteIds(out)
    for spriteId in pairs(self.spriteIds) do
      out[spriteId] = true
    end
  end
  local runtime = {
    monNaming = InactiveMonNaming.new(),
    update = function() end,
    dispose = function() end,
    actors = actors,
    fieldReflections = FieldReflections.new(),
    playerVisual = {
      spriteId = 99,
      drawRecord = function()
        return actorRecord("field:player", 99)
      end,
    } --[[@as any]],
    runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = {
      status = function()
        return { visible = false }
      end,
    },
  }
  local actorPresentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })
  return FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = runtime,
    actorPresentation = actorPresentation,
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    presentationResources = presentationResourcesStub(),
  }, FieldState)),
    actors,
    runtime
end

---@param assets table
---@param actors FieldActorManager
---@return FieldState state
local function presentationStateWithActors(assets, actors)
  local state, _, runtime = presentationState(assets, {})
  runtime.actors = actors
  runtime.dispose = function()
    actors:dispose()
  end
  return state
end

local ACTOR_POLICY = {
  variableSprites = { first = 101, last = 117, variableBase = 0x4020 },
}

local function actorEvent(objectEventId, spriteId)
  return {
    index = objectEventId,
    objectEventId = objectEventId,
    spriteId = spriteId,
    movementType = "stationary",
    type = 0,
    eventFlag = 0,
    scriptId = 1,
    facingDirection = "south",
    facingDirectionRaw = 1,
    param0 = 0,
    param1 = 0,
    param2 = 0,
    xRange = 0,
    yRange = 0,
    x = 2 + objectEventId,
    z = 3,
    y = 0,
  }
end

---@param mapId integer
---@param events table[]
---@return RuntimeFieldMap
local function actorMap(mapId, events)
  return {
    mapId = mapId,
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    mapSymbol = "test-map",
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, localX, localZ)
        return localX >= 0 and localX < 32 and localZ >= 0 and localZ < 32
      end,
    },
    terrain = TerrainSurface.new({
      plates = {
        {
          id = 0,
          minX = 0,
          minZ = 0,
          maxX = 32,
          maxZ = 32,
          normal = { x = 0, y = 1, z = 0 },
          distance = 0,
          slopeClass = "flat",
        },
      },
    }),
    fieldData = { events = { objects = events } },
    scene = {},
    cameraType = 4,
    release = function() end,
    updateAnimated = function() end,
  } --[[@as RuntimeFieldMap]]
end

---@return FieldActorAssets
local function actorDefinitionAssets()
  local known = { [99] = true, [34] = true }
  local assets = { references = {} }
  function assets:knows(spriteId)
    return known[spriteId] == true
  end
  function assets:acquire(spriteId)
    self.references[spriteId] = (self.references[spriteId] or 0) + 1
    return { spriteId = spriteId, visual = FieldActorFixture.visual(spriteId) }
  end
  function assets:release(spriteId)
    local count = assert(self.references[spriteId])
    assert(count > 0)
    self.references[spriteId] = count - 1
  end
  return assets --[[@as FieldActorAssets]]
end

local function realActorManager()
  local eventState = FieldEventState.new()
  local manager = FieldActorManager.new({ assets = actorDefinitionAssets(), policy = ACTOR_POLICY })
  return manager, eventState
end

-- A bare FieldState over a fake runtime that carries only the canonical
-- fields: no `runtime` sceneRuntime alias and no `actor` player alias.
local function stateWith(runtime)
  runtime.pcApplicationHost = runtime.pcApplicationHost or idlePcApplicationHost()
  runtime.fishingHost = { updateFixed = function() end, notice = function() end }
  runtime.fieldEntranceIndicator = {
    status = function()
      return { visible = false }
    end,
  }
  return FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = runtime,
    _pollPresentationTopology = false,
    -- The HUD only runs while the developer overlay is visible, which
    -- always initializes sampling state; the fake carries that same field.
    _fps = 0,
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    presentationResources = presentationResourcesStub({
      draw = function()
        error("renderer should be stubbed by the test")
      end,
    }),
    actorPresentation = actorPresentationStub(),
  }, FieldState))
end

local function drawOrderState(starterActive)
  local events = {}
  local starterDraws = {}
  local starter
  if starterActive then
    starter = {
      isActive = function()
        return true
      end,
      drawPresentation = function(_, text, windowRenderer, renderAlpha)
        events[#events + 1] = "starter"
        starterDraws[#starterDraws + 1] = { text = text, windowRenderer = windowRenderer, renderAlpha = renderAlpha }
      end,
    }
  end
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
      session = {
        renderAlpha = function()
          return 0.5
        end,
      },
      camera = { zoom = 1 },
      overworld = {
        isPresent = function()
          return true
        end,
      },
      destinationWorldPresentable = function()
        return true
      end,
      pcApplicationHost = idlePcApplicationHost(),
      acknowledgeDestinationPresentation = function() end,
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      pcApplicationHost = idlePcApplicationHost(),
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      starterChoice = starter,
      resizePresentation = function() end,
    },
    _pollPresentationTopology = false,
    renderer = { draw = function() end },
    worldParts = {},
    spriteItems = {},
    textRenderer = {},
    presentationResources = {
      textRenderer = {},
      windowRenderer = {},
      renderer = { draw = function() end },
      drawMart = function() end,
    },
  }, FieldState))
  state._worldParts = function()
    return {}
  end
  state._drawScriptScreenFadeIfNeeded = function()
    events[#events + 1] = "script_fade"
  end
  return state, events, starterDraws
end

function T.world_parts_refresh_replaced_scene_neighbor_and_actor_draws()
  local mapDraws = { { kind = "map" } }
  local staticBuildingDraws = { { kind = "static-building" } }
  local animatedBuildingDraws = { { kind = "animated-building" } }
  local neighborDraws = { { kind = "neighbor" } }
  local sceneRuntime = {
    mapDraws = mapDraws,
    staticBuildingDraws = staticBuildingDraws,
    animatedBuildingDraws = animatedBuildingDraws,
  }
  local state = stateWith({
    runtimeMap = { sceneRuntime = sceneRuntime, neighborRuntime = { draws = neighborDraws } },
  })
  local actorDraws = { { kind = "actor" } }
  local currentActorDraws = actorDraws
  state._actorDraws = function(_, alpha)
    Assert.equal(alpha, 0.5)
    return currentActorDraws
  end

  local parts = state:_worldParts(0.5)
  Assert.isTrue(parts == state.worldParts, "FieldState retains one parts array")
  Assert.isTrue(parts[1] == mapDraws)
  Assert.isTrue(parts[2] == staticBuildingDraws)
  Assert.isTrue(parts[3] == animatedBuildingDraws)
  Assert.isTrue(parts[4] == neighborDraws)
  Assert.isTrue(parts[6] == state.worldActorItems)
  Assert.equal(parts[6][1], actorDraws[1])

  local nextMapDraws = { { kind = "next-map" } }
  local nextAnimatedBuildingDraws = { { kind = "next-animated-building" } }
  local nextActorDraws = { { kind = "next-actor" } }
  sceneRuntime.mapDraws = nextMapDraws
  sceneRuntime.animatedBuildingDraws = nextAnimatedBuildingDraws
  state.runtime.runtimeMap.neighborRuntime = nil
  currentActorDraws = nextActorDraws

  local refreshed = state:_worldParts(0.5)
  Assert.isTrue(refreshed == parts, "refresh does not replace the parts array")
  Assert.isTrue(refreshed[1] == nextMapDraws)
  Assert.isTrue(refreshed[2] == staticBuildingDraws, "the static building list is not rebuilt on a fixed tick")
  Assert.isTrue(
    refreshed[3] == nextAnimatedBuildingDraws,
    "fixed-tick animated building replacement reaches the renderer"
  )
  Assert.deepEqual(refreshed[4], {})
  Assert.isTrue(refreshed[6] == state.worldActorItems)
  Assert.equal(refreshed[6][1], nextActorDraws[1])
end

-- A live presentation runtime always carries the transition, dialogue, and
-- menu host; draw consults all three unconditionally, and the renderer
-- receives the runtime map's render environment.
function T.draw_passes_the_render_environment_and_queries_the_menu_host()
  local sceneRuntime = {
    mapDraws = { { kind = "map" } },
    staticBuildingDraws = { { kind = "static-building" } },
    animatedBuildingDraws = { { kind = "animated-building" } },
  }
  local renderEnvironment = {
    lighting = { records = {} },
    edgeColors = { [0] = 0 },
    baseWeatherId = 0,
    baseFog = { enabled = false },
    fog = { enabled = false },
  }
  local presentations = 0
  local received
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    battleEnvelope = {
      ownsInput = function()
        return false
      end,
      cover = function()
        return { coefficient = 0 }
      end,
    },
    runtime = {
      pcApplicationHost = idlePcApplicationHost(),
      runtimeMap = {
        mapId = 61,
        mapSymbol = "MAP_NEW_BARK",
        sceneRuntime = sceneRuntime,
        renderEnvironment = renderEnvironment,
      },
      player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      gymMechanism = {
        presentation = function()
          return { car = { x = 15.5, y = 31, z = 20.5, rotationDegrees = 0 }, spiders = nil }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
      session = {
        renderAlpha = function()
          return 0.5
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
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      menuHost = {
        presentation = function()
          presentations = presentations + 1
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function() end,
    },
    _pollPresentationTopology = true,
    topologyProvider = function()
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        touch = false,
        role = "world",
      })
    end,
    presentationResources = presentationResourcesStub({
      draw = function(_, environment, camera, worldParts)
        received = { environment = environment, camera = camera, worldParts = worldParts }
      end,
    }),
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = actorPresentationStub(),
    _actorDesiredReady = true,
  }, FieldState))
  state:draw()
  Assert.equal(received.environment, renderEnvironment, "the renderer receives the runtime map's render environment")
  Assert.equal(received.camera, state.runtime.camera, "the draw path forwards the runtime camera")
  Assert.isTrue(received.worldParts == state.worldParts)
  Assert.isTrue(received.worldParts[1] == sceneRuntime.mapDraws)
  Assert.isTrue(received.worldParts[2] == sceneRuntime.staticBuildingDraws)
  Assert.isTrue(received.worldParts[3] == sceneRuntime.animatedBuildingDraws)
  Assert.deepEqual(received.worldParts[4], {})
  Assert.deepEqual(received.worldParts[5], {})
  local mechanismDraw = assert(received.worldParts[16][1], "the mechanism's own snapshot draws as a world part")
  Assert.equal(mechanismDraw.kind, "gym-mechanism-prop")
  Assert.equal(mechanismDraw.status.car.y, 31, "the draw reads the mechanism's own presentation snapshot")
  Assert.isNil(received.capture, "ordinary field draw does not create transition planes")
  Assert.equal(presentations, 1, "draw always queries the menu host presentation")
end

function T.transition_capture_reads_fresh_field_planes_without_drawing_the_field()
  local camera = { frame = 1 }
  local viewport = { worldViewport = { x = 0, y = 0, width = 256, height = 192 } }
  local captures = {}
  local fieldParts = { { kind = "world" } }
  local renderer = {
    captureTransitionLayers = function(_, environment, capturedCamera, parts, sprites, capturedViewport, alpha, scale)
      local capture = { world = {}, dispose = function() end }
      captures[#captures + 1] = {
        environment = environment,
        camera = capturedCamera,
        parts = parts,
        sprites = sprites,
        viewport = capturedViewport,
        alpha = alpha,
        scale = scale,
        result = capture,
      }
      return capture
    end,
  }
  local environment = { lighting = { records = {} } }
  local alpha = 0.25
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      runtimeMap = { renderEnvironment = environment },
      camera = camera,
      viewport = viewport,
      session = {
        renderAlpha = function()
          return alpha
        end,
      },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
    },
    presentationResources = { renderer = renderer },
    worldParts = fieldParts,
    spriteItems = {},
    _worldParts = function()
      return fieldParts
    end,
  }, FieldState))

  local first = state:_captureTransitionLayers()
  alpha = 0.75
  camera = { frame = 2 }
  state.runtime.camera = camera
  local second = state:_captureTransitionLayers()

  Assert.equal(#captures, 2, "each source tick requests a fresh native field render")
  Assert.equal(captures[1].environment, environment)
  Assert.equal(captures[1].camera.frame, 1)
  Assert.equal(captures[1].alpha, 0.25)
  Assert.equal(captures[2].camera.frame, 2)
  Assert.equal(captures[2].alpha, 0.75)
  Assert.equal(captures[1].parts, fieldParts)
  Assert.equal(captures[1].sprites, state.spriteItems)
  Assert.equal(captures[1].viewport, viewport)
  Assert.equal(captures[1].scale, 3)
  Assert.equal(first, captures[1].result)
  Assert.equal(second, captures[2].result)
end

-- A physical-coverage map whose active logical map has no realized scene
-- still draws: world parts come from coverage and the renderer receives
-- exactly the active map's render environment. No scene runtime is
-- fabricated to satisfy the draw.
function T.physical_coverage_draws_without_a_realized_scene()
  local coverageParts = { { kind = "coverage" } }
  local renderEnvironment = {
    lighting = { records = {} },
    edgeColors = { [0] = 0 },
    baseWeatherId = 0,
    baseFog = { enabled = false },
    fog = { enabled = false },
  }
  local received
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      pcApplicationHost = idlePcApplicationHost(),
      runtimeMap = {
        mapId = 60,
        mapSymbol = "MAP_NEW_BARK",
        sceneRuntime = nil,
        renderEnvironment = renderEnvironment,
        coverage = {
          worldParts = function()
            return coverageParts
          end,
        },
      },
      player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
      session = {
        renderAlpha = function()
          return 0.5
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
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function() end,
    },
    _pollPresentationTopology = false,
    presentationResources = presentationResourcesStub({
      draw = function(_, environment, _, worldParts)
        received = { environment = environment, worldParts = worldParts }
      end,
    }),
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = actorPresentationStub(),
    _actorDesiredReady = true,
  }, FieldState))
  state:draw()
  Assert.notNil(received, "the draw reaches the renderer with coverage geometry")
  Assert.equal(
    received.environment,
    renderEnvironment,
    "the renderer receives the active map's render environment, not a fabricated scene"
  )
  Assert.isTrue(received.worldParts[1] == coverageParts, "world parts come from physical coverage")
  Assert.isNil(state.runtime.runtimeMap.sceneRuntime, "the draw fabricates no scene runtime")
end

function T.active_starter_presentation_is_drawn_after_the_script_fade()
  local state, events, starterDraws = drawOrderState(true)
  state:draw()
  Assert.deepEqual(events, { "script_fade", "starter" }, "the chooser owns the top application layer")
  Assert.equal(#starterDraws, 1, "the active chooser draws once")
  Assert.equal(starterDraws[1].renderAlpha, 0.5, "the active chooser receives the field's existing render alpha")
  Assert.isTrue(
    starterDraws[1].windowRenderer == state.presentationResources.windowRenderer,
    "the chooser draws through the field-owned window renderer"
  )
end

function T.active_care_presentation_is_drawn_after_the_script_fade()
  local state, events = drawOrderState(false)
  state.runtime.pokemonCareHost = {
    isActive = function()
      return true
    end,
    snapshot = function()
      return { presentationReady = true }
    end,
    presentation = function()
      return {}
    end,
  }
  state.presentationResources.drawPokemonCare = function()
    events[#events + 1] = "care"
  end
  state:draw()
  Assert.deepEqual(
    events,
    { "script_fade", "care" },
    "the trade scene paints over the opaque task fade like the party picker"
  )
end

function T.inactive_starter_preserves_the_script_fade_as_the_final_cover()
  local state, events = drawOrderState(false)
  state:draw()
  Assert.deepEqual(events, { "script_fade" }, "the field fade remains visible without the chooser")
end

function T.draw_sends_static_actor_models_to_world_and_billboards_to_presentation()
  local sceneRuntime = {
    mapDraws = {},
    staticBuildingDraws = {},
    animatedBuildingDraws = {},
  }
  local staticModel = { kind = "actor", billboardProjection = false }
  local sprite = { kind = "actor", billboardProjection = true }
  local received
  local topologyShifted = false
  local resizeCalls = {}
  local dimensionReads = 0
  local originalGetDimensions = love.graphics.getDimensions
  love.graphics.getDimensions = function()
    dimensionReads = dimensionReads + 1
    return 640, 480
  end
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      pcApplicationHost = idlePcApplicationHost(),
      runtimeMap = { sceneRuntime = sceneRuntime },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
      session = {
        renderAlpha = function()
          return 0.5
        end,
      },
      destinationWorldPresentable = function()
        return true
      end,
      acknowledgeDestinationPresentation = function() end,
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      pcApplications = {
        isActive = function()
          return false
        end,
        cancelPointerCapture = function() end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function(_, width, height, topology)
        resizeCalls[#resizeCalls + 1] = { width, height, topology }
      end,
    },
    _pollPresentationTopology = true,
    topologyProvider = function()
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = topologyShifted and 1 or 0, y = 0, width = 640, height = 480 },
        touch = false,
        role = "world",
      })
    end,
    presentationResources = presentationResourcesStub({
      draw = function(_, _, _, worldParts, spriteItems)
        received = { worldParts = worldParts, spriteItems = spriteItems }
      end,
    }),
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = actorPresentationStub(),
    _actorDesiredReady = true,
  }, FieldState))
  state._actorDraws = function()
    return { staticModel, sprite }
  end

  local ok, err = pcall(function()
    state:draw()
    Assert.equal(#resizeCalls, 1, "initial custom topology is published once")
    state:draw()
    Assert.equal(#resizeCalls, 1, "unchanged topology is not republished")
    topologyShifted = true
    state:draw()
    Assert.equal(#resizeCalls, 2, "same-size custom topology changes remain observable")
    Assert.equal(resizeCalls[2][1], 640)
    Assert.equal(resizeCalls[2][2], 480)
    Assert.equal(dimensionReads, 0, "field draw consumes settled viewport dimensions")
  end)
  love.graphics.getDimensions = originalGetDimensions
  if not ok then
    error(err, 0)
  end
  Assert.equal(received.worldParts[6][1], staticModel)
  Assert.equal(received.spriteItems[1], sprite)
  Assert.equal(#received.worldParts[6], 1)
  Assert.equal(#received.spriteItems, 1)
end

-- A billboard movement-emote (the exclamation badge) must composite in the
-- same presentation sprite layer as the acting actor's own billboard, not the
-- bounded-resolution world queue: the world queue resolves before the sprite
-- layer composites unconditionally on top of it, so an emote left in the
-- world queue could never win visibility against the actor it floats above.
function T.draw_sends_billboard_emote_items_to_presentation_not_world_queue()
  local sceneRuntime = {
    mapDraws = {},
    staticBuildingDraws = {},
    animatedBuildingDraws = {},
  }
  local emoteItem = { kind = "emote", billboardProjection = true }
  local received
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      pcApplicationHost = idlePcApplicationHost(),
      runtimeMap = { sceneRuntime = sceneRuntime },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
      session = {
        renderAlpha = function()
          return 0.5
        end,
      },
      destinationWorldPresentable = function()
        return true
      end,
      acknowledgeDestinationPresentation = function() end,
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      pcApplications = {
        isActive = function()
          return false
        end,
        cancelPointerCapture = function() end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function() end,
    },
    _pollPresentationTopology = false,
    presentationResources = {
      renderer = {
        draw = function(_, _, _, worldParts, spriteItems)
          received = { worldParts = worldParts, spriteItems = spriteItems }
        end,
      },
      drawMart = function() end,
      fieldEntranceIndicatorRenderer = {
        drawItems = function()
          return {}
        end,
      },
      fieldEmoteRenderer = {
        drawItems = function()
          return { emoteItem }
        end,
      },
      dispose = function() end,
    },
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = actorPresentationStub(),
    _actorDesiredReady = true,
  }, FieldState))
  state._actorDraws = function()
    return {}
  end

  state:draw()

  Assert.equal(received.spriteItems[1], emoteItem, "a billboard emote composites in the presentation sprite layer")
  Assert.equal(#received.worldParts[7], 0, "the billboard emote must not be left in the bounded-resolution world queue")
end

function T.field_move_emote_is_composed_at_the_live_subject_world_position()
  local playerRecord = actorRecord("field:player", 1)
  local followerRecord = actorRecord("field:partner", 2)
  local cueRecord = {
    actorId = "field:partner",
    anchor = { fieldX = 4, fieldZ = 5, worldY = 0.5, facing = "east" },
    kind = "exclamation",
    tick = 12,
  }
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    actorPresentation = {
      records = function()
        return { playerRecord, followerRecord }
      end,
    },
    runtime = {
      fishingHost = {
        notice = function()
          return nil
        end,
      },
      scripts = {
        fieldMoveCue = {
          emotePresentation = function()
            return cueRecord
          end,
        },
      },
    },
    _emoteRecordScratch = {},
  }, FieldState))
  local records = state:_emoteRecords()
  Assert.equal(#records, 3, "the cue mark joins the current actor records")
  Assert.equal(records[3].actorId, "field:partner:field_move_mark")
  Assert.isTrue(records[3].world == followerRecord.world, "the mark follows the presented actor")
  Assert.equal(records[3].activeEmoteKind, "exclamation")
  Assert.equal(records[3].activeEmoteTick, 12)
  Assert.isNil(followerRecord.activeEmoteKind, "composition does not mutate a borrowed actor record")
end

-- The fishing "!" composes over whichever subject noticed the bite: the
-- follower when it noticed, the player otherwise (surfing included,
-- decided by the fishing task), at that actor's live world position and
-- with the mark's own tick, without mutating the borrowed actor records.
function T.the_fishing_mark_composes_over_the_subject_that_noticed_the_bite()
  local function markState(onFollower)
    local playerRecord = actorRecord("field:player", 1)
    local followerRecord = actorRecord("field:partner", 2)
    local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
      actorPresentation = {
        records = function()
          return { playerRecord, followerRecord }
        end,
      },
      runtime = {
        fishingHost = {
          notice = function()
            return { onFollower = onFollower, tick = 3 }
          end,
        },
        followingMon = {
          partnerActorId = function()
            return "field:partner"
          end,
        },
      },
      _emoteRecordScratch = {},
    }, FieldState))
    return state, playerRecord, followerRecord
  end

  local followerState, _, followerRecord = markState(true)
  local followerRecords = followerState:_emoteRecords()
  Assert.equal(#followerRecords, 3, "the fishing mark joins the current actor records")
  Assert.equal(followerRecords[3].actorId, "field:partner:fishing_mark", "the mark sits on the noticing follower")
  Assert.isTrue(followerRecords[3].world == followerRecord.world, "the mark follows the follower's presented position")
  Assert.equal(followerRecords[3].activeEmoteKind, "exclamation")
  Assert.equal(followerRecords[3].activeEmoteTick, 3)
  Assert.isNil(followerRecord.activeEmoteKind, "composition does not mutate a borrowed actor record")

  local playerState, playerRecord = markState(false)
  local playerRecords = playerState:_emoteRecords()
  Assert.equal(playerRecords[3].actorId, "field:player:fishing_mark", "the mark sits on the player when they notice")
  Assert.isTrue(playerRecords[3].world == playerRecord.world, "the mark follows the player's presented position")
end

function T.draw_hud_reads_the_player_state()
  local state = stateWith({
    assetNeeds = AssetNeedsRegistry.new(),
    runtimeMap = { mapId = 61, mapSymbol = "MAP_NEW_BARK" },
    player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
  })
  state:_drawHud()
end

-- A live presentation runtime always carries the menu host, so a state
-- without one has no zombie mode: drawing it is a programming error, not a
-- silently skipped menu query.
function T.draw_without_a_menu_host_is_a_programming_error()
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      runtimeMap = {
        mapId = 61,
        mapSymbol = "MAP_NEW_BARK",
        sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} },
      },
      player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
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
      session = {
        renderAlpha = function()
          return 0.5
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
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      resizePresentation = function() end,
    },
    _pollPresentationTopology = true,
    topologyProvider = function()
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        touch = false,
        role = "world",
      })
    end,
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    presentationResources = presentationResourcesStub({ draw = function() end }),
    actorPresentation = actorPresentationStub(),
  }, FieldState))
  Assert.throws(function()
    state:draw()
  end)
end

function T.presentation_residency_is_distinct_change_driven_and_balanced()
  local assets = presentationAssets({ [99] = presentationEntry(99), [34] = presentationEntry(34) })
  local state, actors = presentationState(assets, { [99] = true })
  state:update(0.016)
  state:update(0.016)
  Assert.equal(assets.acquisitions[99], 1, "player and sharing actors use one presentation reference")

  actors.revision = actors.revision + 1
  actors.spriteIds[34] = true
  state:update(0.016)
  Assert.equal(assets.acquisitions[34], 1, "an arriving sprite is acquired once")

  actors.revision = actors.revision + 1
  actors.spriteIds[34] = nil
  state:update(0.016)
  Assert.equal(assets.releases[34], 1, "a sprite is released after its last actor leaves")

  state.runtime.playerVisual.spriteId = 34
  state:update(0.016)
  Assert.equal(assets.acquisitions[34], 2, "a changed player sprite is synchronized")

  state:dispose()
  Assert.equal(assets.releases[99], 1, "disposal releases the player reference")
  Assert.equal(assets.releases[34], 2, "disposal releases the changed player reference")
  Assert.isTrue(assets.disposed)
end

function T.activated_actor_revision_refreshes_presentation_assets()
  local assets = presentationAssets({ [99] = presentationEntry(99), [34] = presentationEntry(34) })
  local actors, eventState = realActorManager()
  actors:enterMap(actorMap(61, { actorEvent(0, 99) }), eventState)
  local state = presentationStateWithActors(assets, actors)
  local revisionBeforeActivation = actors:visualRevision()

  state:update(0.016)
  Assert.isNil(assets.acquisitions[34], "a map that was never activated has no presentation assets")

  actors:enterMap(actorMap(60, { actorEvent(1, 34) }), eventState)
  Assert.isTrue(
    actors:visualRevision() > revisionBeforeActivation,
    "activating a nonempty actor map must invalidate presentation synchronization"
  )
  state:update(0.016)
  Assert.equal(assets.acquisitions[34], 1, "the published actor sprite is acquired before drawing")

  local destinationDraw
  for _, item in ipairs(state:_actorDraws(0.5)) do
    if item.actorId == "map:60:object:1" then
      destinationDraw = item
      break
    end
  end
  Assert.notNil(destinationDraw, "the published destination actor has a presentation draw item")
  state:dispose()
end

function T.presentation_sync_releases_partial_acquisition_on_failure()
  local assets = presentationAssets({ [99] = presentationEntry(99), [34] = presentationEntry(34) })
  local acquireCalls = 0
  local released = 0
  assets.acquire = function(self, spriteId)
    acquireCalls = acquireCalls + 1
    if acquireCalls == 2 then
      error("injected presentation acquire failure")
    end
    return assert(self.entries[spriteId])
  end
  assets.release = function()
    released = released + 1
  end
  local state = presentationState(assets, { [34] = true })
  local err = Assert.throws(function()
    state:update(0.016)
  end)
  Assert.isTrue(tostring(err):find("injected presentation acquire failure", 1, true) ~= nil)
  Assert.equal(acquireCalls, 2)
  Assert.equal(released, 1, "the earlier acquisition is released after a later failure")
  Assert.isNil(next(assets.active), "a failed synchronization leaves no acquired presentation residency")
end

function T.presentation_sync_restarts_for_a_replaced_actor_manager()
  local assets = presentationAssets({ [99] = presentationEntry(99), [34] = presentationEntry(34) })
  local state, actors, runtime = presentationState(assets, { [34] = true })
  state:update(0.016)
  Assert.equal(assets.acquisitions[99], 1)
  Assert.equal(assets.acquisitions[34], 1)

  local replacement = {
    visualRevision = function()
      return 0
    end,
    collectSpriteIds = function() end,
  }
  runtime.actors = replacement
  state:update(0.016)

  Assert.equal(assets.releases[34], 1, "the old manager's sprite is released")
  state:update(0.016)
  Assert.equal(assets.releases[34], 1, "the replacement manager remains synchronized without churn")
  Assert.equal(actors.revision, 0)
end

function T.presentation_sync_reconciles_apricorn_assets_only_after_their_revision_changes()
  local assets = presentationAssets({
    [99] = presentationEntry(99),
    [262] = presentationEntry(262),
    [270] = presentationEntry(270),
  })
  local state = presentationState(assets, {})
  local revision, depleted, fruit, collects = 0, false, false, 0
  state.runtime.apricornTreePresentation = {
    assetRevision = function()
      return revision
    end,
    collectSpriteIds = function(_, spriteIds)
      collects = collects + 1
      if depleted then
        spriteIds[262] = true
      end
      if fruit then
        spriteIds[270] = true
      end
    end,
  }

  state.actorPresentation:sync()
  state.actorPresentation:sync()
  Assert.equal(collects, 1, "an unchanged Apricorn state keeps the field asset cache fast path")
  Assert.isNil(assets.acquisitions[262])

  revision = revision + 1
  depleted, fruit = true, true
  state.actorPresentation:sync()
  Assert.equal(collects, 2, "a tree or fruit asset change invalidates presentation residency")
  Assert.equal(assets.acquisitions[262], 1)
  Assert.equal(assets.acquisitions[270], 1)
  state.actorPresentation:dispose()
end

function T.presentation_requests_enroll_shake_assets_without_acquiring_them()
  local assets = stagedPresentationAssets({
    [99] = presentationEntry(99),
    [34] = presentationEntry(34),
  }, { pending = { [34] = true } })
  local state, actors = presentationState(assets, {})
  local presentation = assert(state.actorPresentation)
  Assert.isTrue(presentation:sync())

  Assert.isFalse(
    presentation:requestSprites({ 34, 99 }),
    "a pending shake sprite is not ready to present"
  )
  Assert.isTrue((assets.prepares[34] or 0) >= 1, "the shake sprite preparation is enrolled")
  Assert.isNil(assets.acquisitions[34], "enrollment alone acquires no residency")

  presentation:releaseSpriteRequests({ 34, 99 })
  Assert.equal(assets.cancels[34], 1, "releasing a request drops its pending ticket")

  assets.pending[34] = nil
  Assert.isTrue(presentation:requestSprites({ 34 }), "a prepared shake sprite reports ready")
  Assert.isTrue(assets.tickets[34], "the ready ticket stays staged for the admission sync")
  Assert.isNil(assets.acquisitions[34])

  state.runtime.playerVisual.spriteId = 34
  actors.revision = actors.revision + 1
  Assert.isTrue(presentation:sync(), "the staged shake sprite admits on the transition tick")
  Assert.equal(assets.acquisitions[34], 1)
  state.actorPresentation:dispose()
end

function T.draw_rejects_a_sprite_without_presentation_residency()
  local acquisitions = 0
  local assets = {
    resident = function(_, _)
      return nil
    end,
    acquire = function()
      acquisitions = acquisitions + 1
      return nil
    end,
  }
  local actorPresentation = FieldActorPresentation.new({
    runtimeMap = { mapId = 61 },
    fieldReflections = FieldReflections.new(),
    playerVisual = {
      drawRecord = function()
        return actorRecord("field:player", 99)
      end,
    } --[[@as any]],
    actors = {
      drawRecords = function()
        return {}
      end,
    } --[[@as any]],
  }, {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return actorRecord("field:player", 99)
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
    },
    actorPresentation = actorPresentation,
  }, FieldState))
  Assert.throws(function()
    state:_actorDraws(0)
  end)
  Assert.equal(acquisitions, 0)
end

function T.actor_draws_reuse_state_storage_without_acquiring_assets()
  local assets = presentationAssets({ [99] = presentationEntry(99) })
  local state, actors = presentationState(assets, { [99] = true })
  actors.records = { actorRecord("map:61:object:0", 99) }
  function actors:drawRecords()
    return self.records
  end

  local items = state:_actorDraws(0.5)
  local actorItem = items[2]
  actors.records[1].world.x = 7
  local updated = state:_actorDraws(0.5)

  Assert.isTrue(updated == items, "FieldState reuses the actor item array")
  Assert.isTrue(updated[2] == actorItem, "FieldState reuses the actor item skeleton")
  Assert.equal(updated[2].transform[13], 7)
  Assert.isNil(assets.acquisitions[99], "draw reads residency without acquiring assets")

  local owner = assert(state.actorPresentation)
  state:dispose()
  Assert.throws(function()
    owner:records()
  end, "disposal drops borrowed actor records")
  Assert.throws(function()
    owner:drawItems(0.5)
  end, "disposal drops borrowed draw items")
end

-- Presentation reads must go through the explicit `runtime` reference: the
-- catch-all proxy that forwarded any unknown instance read into the runtime is
-- gone, so a forwarded field name on the instance itself is nil and a typo
-- cannot silently resolve. The reads go through the instance (not rawget, which
-- would bypass the proxy and pass even with it present).
function T.runtime_fields_are_not_forwarded_onto_the_instance()
  local state = stateWith({
    viewport = { width = 640, height = 480 },
    session = {
      renderAlpha = function()
        return 0.5
      end,
    },
  })
  Assert.isNil(state["viewport"])
  Assert.isNil(state["session"])
  Assert.isNil(state["player"])
  Assert.isNil(state["zoom"])
end

function T.destination_world_is_not_drawn_before_entry_presentation_is_ready()
  local draws = 0
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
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
      session = {
        renderAlpha = function()
          return 0.5
        end,
      },
      overworld = {
        isPresent = function()
          return true
        end,
      },
      destinationWorldPresentable = function()
        return false
      end,
      acknowledgeDestinationPresentation = function()
        error("hidden destination must not be acknowledged")
      end,
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function() end,
    },
    _pollPresentationTopology = false,
    topologyProvider = function()
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        touch = false,
        role = "world",
      })
    end,
    presentationResources = presentationResourcesStub({
      draw = function()
        draws = draws + 1
      end,
    }),
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = actorPresentationStub(),
  }, FieldState))

  state:draw()
  Assert.equal(draws, 0, "destination world presentation waits for load completion")
end

-- Shared synthetic map-entry scenario for first-destination reveal coverage: a
-- real FieldSession entry controller, a real FieldActorPresentation over a
-- deterministic staged provider, and the real FieldState draw boundary. The
-- state is assembled through setmetatable exactly like the neighboring draw
-- fixtures; no production seam is bypassed.
local function gatedSessionOptions(input, lifecycles, enterMapActors)
  return {
    versionId = "heartgold",
    currentMap = { fieldData = { events = { warps = {} } }, updateAnimated = function() end },
    player = {
      worldX = 0,
      worldY = 0,
      worldZ = 0,
      motion = "idle",
      updateFixed = function()
        return false
      end,
      advanceTickMotion = function()
        return false
      end,
      clearGesturePresentation = function() end,
      presentationState = function(self)
        local locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
        return {
          locomotionActive = locomotionActive,
          gesturePose = nil,
          gestureTick = nil,
          gestureOffsetY = 0,
        }
      end,
      presentationStateInto = function(self, out)
        out.locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
        out.gesturePose = nil
        out.gestureTick = nil
        out.gestureOffsetY = 0
        return out
      end,
      collisionCandidatesInto = function(self, out)
        local current = out[1]
        if current == nil then
          current = {}
          out[1] = current
        end
        current.fieldX = self.fieldX
        current.fieldZ = self.fieldZ
        current.surfaceId = self.surfaceId
        out[2] = nil
        return out
      end,
    },
    camera = { updateFixed = function() end },
    transition = {
      phase = "idle",
      locked = false,
      updateFixed = function() end,
      start = function()
        error("unexpected transition", 2)
      end,
    },
    actors = { step = function() end },
    input = input,
    dialogue = {
      isModal = function()
        return false
      end,
    },
    scripts = { dialogueHost = {
      yesNoPresentation = function()
        return nil
      end,
    } },
    contextChoiceProvider = {
      status = function()
        return nil
      end,
    },
    contextChoicePresentation = function()
      return nil
    end,
    scriptScheduler = {
      step = function() end,
      playerInputLocked = function()
        return false
      end,
      playerInputOwned = function()
        return false
      end,
      foregroundEnvironmentId = function()
        return nil
      end,
      foregroundTrigger = function()
        return nil
      end,
    },
    scriptClient = { consume = function() end },
    enterMapActors = enterMapActors,
    initController = {
      hasLifecycle = function(_, lifecycle)
        return lifecycles[lifecycle] == true
      end,
      startLifecycle = function()
        return true
      end,
      isLifecycleSettled = function()
        return true
      end,
    },
    menuHost = {
      isModal = function()
        return false
      end,
      advance = function() end,
    },
    yesNoHost = idleChoiceHost(),
    contextChoice = {
      isActive = function()
        return false
      end,
    },
    signpost = {
      isModal = function()
        return false
      end,
    },
    applicationHost = {
      isActive = function()
        return false
      end,
      updateFixed = function() end,
      requestOpen = function()
        return false
      end,
      requestReopen = function() end,
      takeReopen = function()
        return false
      end,
    },
    pcApplications = {
      isActive = function()
        return false
      end,
      cancelPointerCapture = function() end,
    },
    interactions = {
      resolve = function()
        return nil
      end,
    },
    bagUnlocked = function()
      return true
    end,
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = {
      updateFixed = function() end,
    },
    eventResolver = {
      resolveCoordinate = function() end,
      resolvePassiveSign = function() end,
    },
    eventState = {
      getVar = function()
        return 0
      end,
      setFlag = function() end,
      clearTempFieldEventData = function() end,
    },
  }
end

local function gatedEntryScene()
  return { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} }
end

-- Builds a FieldState over a real session and a real actor presentation so
-- reveal tests observe the production draw/acknowledge boundary. The actor
-- set, provider stalls, and lifecycle surface stay under test control
-- through the returned handles.
local function gatedEntryState(renderer, options)
  options = options or {}
  local input = options.input
    or {
      snapshot = function()
        return {}
      end,
      uiSnapshot = function()
        return {}
      end,
      clearEdges = function() end,
    }
  local session = FieldSession.new(
    gatedSessionOptions(input, options.lifecycles or { on_resume = true }, options.enterMapActors or function() end)
  )
  session:beginMapEntry()
  local spriteList = options.sprites or { 99, 34, 35 }
  local seedRecords = options.records or { actorRecord("map:61:object:1", 34), actorRecord("map:61:object:2", 35) }
  local entries = {}
  for _, spriteId in ipairs(spriteList) do
    entries[spriteId] = presentationEntry(spriteId)
  end
  for _, record in ipairs(seedRecords) do
    if entries[record.spriteId] == nil then
      entries[record.spriteId] = presentationEntry(record.spriteId)
    end
  end
  local assets = stagedPresentationAssets(entries, { pending = options.pending, failures = options.failures })
  local playerFacts = { x = 0, z = 0, facing = "south", poseTick = 0 }
  local actors = {
    revision = 0,
    spriteIds = {},
    records = {},
  }
  for _, record in ipairs(seedRecords) do
    actors.spriteIds[record.spriteId] = true
  end
  actors.records = seedRecords
  function actors:visualRevision()
    return self.revision
  end
  function actors:collectSpriteIds(out)
    for spriteId in pairs(self.spriteIds) do
      out[spriteId] = true
    end
  end
  function actors:drawRecords()
    return self.records
  end
  local runtime = {
    update = function() end,
    monNaming = InactiveMonNaming.new(),
    actors = actors,
    fieldReflections = FieldReflections.new(),
    playerVisual = {
      spriteId = 99,
      drawRecord = function()
        local record = actorRecord("field:player", 99)
        record.world.x, record.world.z = playerFacts.x, playerFacts.z
        record.facing, record.poseTick = playerFacts.facing, playerFacts.poseTick
        return record
      end,
    },
    runtimeMap = { mapId = 61, sceneRuntime = gatedEntryScene(), renderEnvironment = options.environment },
    session = session,
    overworld = {
      isPresent = function()
        return true
      end,
    },
    destinationWorldPresentable = function(self)
      return self.session:destinationWorldPresentable()
    end,
    acknowledgeDestinationPresentation = function(self)
      self.session:acknowledgeDestinationPresentation()
    end,
    viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
    camera = { zoom = 1 },
    transition = { fadeAlpha = 0 },
    fieldPixelScale = {
      resolvedScale = function()
        return 3
      end,
    },
    dialogue = {
      isModal = function()
        return false
      end,
    },
    scripts = { dialogueHost = {
      yesNoPresentation = function()
        return nil
      end,
    } },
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
    applicationHost = {
      isActive = function()
        return false
      end,
      status = function()
        return { phase = "closed", fadeAlpha = 0 }
      end,
    },
    menuHost = {
      presentation = function()
        return nil
      end,
    },
    yesNoHost = idleChoiceHost(),
    pcApplicationHost = idlePcApplicationHost(),
    actionKeys = options.actionKeys or {},
    cancelKeys = options.cancelKeys or {},
    menuKeys = options.menuKeys or {},
    input = input,
    resizePresentation = function() end,
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = {
      status = function()
        return { visible = false }
      end,
    },
  }
  local presentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = runtime,
    _pollPresentationTopology = false,
    presentationResources = presentationResourcesStub(renderer),
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = presentation,
  }, FieldState))
  return {
    state = state,
    session = session,
    runtime = runtime,
    actors = actors,
    assets = assets,
    playerFacts = playerFacts,
  }
end

-- Records every world-renderer draw with the actor identities it carried,
-- snapshotted before the retained parts arrays are reused.
local function drawRecorder()
  local calls = {}
  local renderer = {
    draw = function(_, environment, _, worldParts, spriteItems)
      local identities = {}
      for _, item in ipairs((worldParts or {})[6] or {}) do
        identities[#identities + 1] = item.actorId
      end
      for _, item in ipairs(spriteItems or {}) do
        identities[#identities + 1] = item.actorId
      end
      table.sort(identities)
      calls[#calls + 1] = { environment = environment, actorIds = identities }
    end,
  }
  return calls, renderer
end

-- Captures the opaque cover rectangles painted while a destination is held.
-- The fixture draw path issues no other host-graphics rectangles, so every
-- captured rectangle is a world-cover candidate.
local function captureCover()
  local lg = assert(love.graphics, "cover capture needs the host graphics namespace")
  local realSetColor, realRectangle = lg.setColor, lg.rectangle
  local calls = { colors = {}, rectangles = {}, events = {} }
  lg.setColor = function(r, g, b, a)
    local color = { r = r, g = g, b = b, a = a }
    calls.colors[#calls.colors + 1] = color
    calls.events[#calls.events + 1] = { kind = "color", color = color }
  end
  lg.rectangle = function(mode, x, y, w, h)
    local rectangle = { mode = mode, x = x, y = y, width = w, height = h }
    calls.rectangles[#calls.rectangles + 1] = rectangle
    calls.events[#calls.events + 1] = { kind = "rectangle", rectangle = rectangle }
  end
  return calls, function()
    lg.setColor = realSetColor
    lg.rectangle = realRectangle
  end
end

function T.destination_frames_draw_and_acknowledge_only_after_successful_presentation()
  local function makeState(renderer)
    local session = FieldSession.new({
      versionId = "heartgold",
      currentMap = { fieldData = { events = { warps = {} } }, updateAnimated = function() end },
      player = {
        worldX = 0,
        worldY = 0,
        worldZ = 0,
        motion = "idle",
        updateFixed = function()
          return false
        end,
        advanceTickMotion = function()
          return false
        end,
        clearGesturePresentation = function() end,
        presentationState = function(self)
          local locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
          return {
            locomotionActive = locomotionActive,
            gesturePose = nil,
            gestureTick = nil,
            gestureOffsetY = 0,
          }
        end,
        presentationStateInto = function(self, out)
          out.locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
          out.gesturePose = nil
          out.gestureTick = nil
          out.gestureOffsetY = 0
          return out
        end,
        collisionCandidatesInto = function(self, out)
          local current = out[1]
          if current == nil then
            current = {}
            out[1] = current
          end
          current.fieldX = self.fieldX
          current.fieldZ = self.fieldZ
          current.surfaceId = self.surfaceId
          out[2] = nil
          return out
        end,
      },
      camera = { updateFixed = function() end },
      transition = {
        phase = "idle",
        locked = false,
        updateFixed = function() end,
        start = function()
          error("unexpected transition", 2)
        end,
      },
      actors = { step = function() end },
      input = {
        snapshot = function()
          return {}
        end,
        uiSnapshot = function()
          return {}
        end,
        clearEdges = function() end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
      contextChoiceProvider = {
        status = function()
          return nil
        end,
      },
      contextChoicePresentation = function()
        return nil
      end,
      scriptScheduler = {
        step = function() end,
        playerInputLocked = function()
          return false
        end,
        playerInputOwned = function()
          return false
        end,
        foregroundEnvironmentId = function()
          return nil
        end,
        foregroundTrigger = function()
          return nil
        end,
      },
      scriptClient = { consume = function() end },
      enterMapActors = function() end,
      initController = {
        hasLifecycle = function(_, lifecycle)
          return lifecycle == "on_resume"
        end,
        startLifecycle = function()
          return true
        end,
        isLifecycleSettled = function()
          return true
        end,
      },
      menuHost = {
        isModal = function()
          return false
        end,
        advance = function() end,
      },
      yesNoHost = idleChoiceHost(),
      contextChoice = {
        isActive = function()
          return false
        end,
      },
      signpost = {
        isModal = function()
          return false
        end,
      },
      applicationHost = {
        isActive = function()
          return false
        end,
        updateFixed = function() end,
        requestOpen = function()
          return false
        end,
        requestReopen = function() end,
        takeReopen = function()
          return false
        end,
      },
      pcApplications = {
        isActive = function()
          return false
        end,
        cancelPointerCapture = function() end,
      },
      interactions = {
        resolve = function()
          return nil
        end,
      },
      bagUnlocked = function()
        return true
      end,
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        updateFixed = function() end,
      },
      eventResolver = {
        resolveCoordinate = function() end,
        resolvePassiveSign = function() end,
      },
      eventState = {
        getVar = function()
          return 0
        end,
        setFlag = function() end,
        clearTempFieldEventData = function() end,
      },
    })
    session:beginMapEntry()
    local runtime = {
      runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
      pcApplicationHost = idlePcApplicationHost(),
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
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
      session = session,
      overworld = {
        isPresent = function()
          return true
        end,
      },
      destinationWorldPresentable = function(self)
        return self.session:destinationWorldPresentable()
      end,
      acknowledgeDestinationPresentation = function(self)
        self.session:acknowledgeDestinationPresentation()
      end,
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function() end,
    }
    local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
      runtime = runtime,
      _pollPresentationTopology = false,
      presentationResources = presentationResourcesStub(renderer),
      worldParts = {},
      worldActorItems = {},
      spriteItems = {},
      actorPresentation = actorPresentationStub(),
      _actorDesiredReady = true,
    }, FieldState))
    return state, session
  end

  local draws = 0
  local state, session = makeState({
    draw = function()
      draws = draws + 1
    end,
  })
  state:draw()
  Assert.equal(draws, 0)
  session.mapEntryController:advance(1)
  session.mapEntryController:advance(2)
  session.mapEntryController:advance(3)
  session.mapEntryController:advance(4)
  state:draw()
  Assert.equal(draws, 1)
  Assert.equal(session.mapEntryStage, "resume")
  session.mapEntryController:advance(5)
  state:draw()
  session.mapEntryController:advance(6)
  session.mapEntryController:advance(7)
  state:draw()
  Assert.equal(draws, 3)

  local failedDraws = 0
  local failedState, failedSession = makeState({
    draw = function()
      failedDraws = failedDraws + 1
      error("destination renderer failed")
    end,
  })
  failedSession.mapEntryController:advance(1)
  failedSession.mapEntryController:advance(2)
  failedSession.mapEntryController:advance(3)
  failedSession.mapEntryController:advance(4)
  Assert.throws(function()
    failedState:draw()
  end)
  Assert.equal(failedDraws, 1)
  Assert.equal(failedSession.mapEntryStage, "await_presentation")
end

-- A cold first destination holds three distinct sprites (player plus two
-- map actors) against the two-new-acquisitions-per-update quota: no world
-- frame renders and no acknowledgement fires until the final admission,
-- and a failed first draw leaves the destination unacknowledged for retry.
function T.first_destination_frame_waits_for_the_complete_actor_set()
  local cover, restoreCover = captureCover()
  local ok, err = pcall(function()
    local drawCalls, renderer = drawRecorder()
    local handles = gatedEntryState(renderer, { sprites = { 99, 34, 35 } })
    local state, session = handles.state, handles.session
    state:draw()
    Assert.equal(#drawCalls, 0, "a hidden destination draws nothing before entry completes")
    session.mapEntryController:advance(1)
    session.mapEntryController:advance(2)
    session.mapEntryController:advance(3)
    session.mapEntryController:advance(4)
    Assert.equal(session.mapEntryStage, "await_presentation")
    state:update(0.016)
    state:draw()
    Assert.equal(#drawCalls, 0, "a partially admitted destination draws no world frame")
    Assert.equal(session.mapEntryStage, "await_presentation", "a held destination is never acknowledged")
    Assert.equal(#cover.rectangles, 1, "the held destination paints one opaque cover")
    local heldCover = cover.rectangles[1]
    Assert.equal(heldCover.mode, "fill")
    Assert.deepEqual(
      { heldCover.x, heldCover.y, heldCover.width, heldCover.height },
      { 0, 0, 640, 480 },
      "the cover spans the current host viewport"
    )
    -- The cover paints black, then the draw restores the caller's tint;
    -- the held color is the one in effect at the rectangle, not the
    -- last color recorded after the restore.
    local heldColor
    for index, event in ipairs(cover.events) do
      if event.kind == "rectangle" and event.rectangle.width == 640 and event.rectangle.height == 480 then
        local previous = cover.events[index - 1]
        Assert.isTrue(previous ~= nil and previous.kind == "color", "the cover rectangle follows its setColor")
        heldColor = assert(previous.color, "the cover color is set before painting")
        break
      end
    end
    Assert.deepEqual(
      { (assert(heldColor)).r, heldColor.g, heldColor.b, heldColor.a },
      { 0, 0, 0, 1 },
      "the held cover is opaque black"
    )
    state:update(0.016)
    state:draw()
    Assert.equal(#drawCalls, 1, "the admitted destination draws exactly one first frame")
    Assert.deepEqual(
      drawCalls[1].actorIds,
      { "field:player", "map:61:object:1", "map:61:object:2" },
      "the first frame admits the player and both map actors at once"
    )
    Assert.equal(session.mapEntryStage, "resume", "the first complete draw acknowledges the destination once")
    Assert.equal(#cover.rectangles, 1, "the presented destination paints no further cover")
    session.mapEntryController:advance(5)
    state:draw()
    session.mapEntryController:advance(6)
    session.mapEntryController:advance(7)
    state:draw()
    Assert.equal(#drawCalls, 3, "settled frames keep drawing after acknowledgement")

    local failedCalls, failedRenderer = drawRecorder()
    local failedDraws = 0
    failedRenderer.draw = function()
      failedDraws = failedDraws + 1
      error("destination renderer failed")
    end
    local failed = gatedEntryState(failedRenderer, { sprites = { 99, 34, 35 } })
    failed.session.mapEntryController:advance(1)
    failed.session.mapEntryController:advance(2)
    failed.session.mapEntryController:advance(3)
    failed.session.mapEntryController:advance(4)
    failed.state:update(0.016)
    failed.state:update(0.016)
    Assert.throws(function()
      failed.state:draw()
    end)
    Assert.equal(failedDraws, 1)
    Assert.equal(
      failed.session.mapEntryStage,
      "await_presentation",
      "a failed first draw leaves the destination unacknowledged"
    )
    Assert.equal(#failedCalls, 0, "a failed first draw publishes no world frame")
    failed.state.presentationResources.renderer = {
      draw = function(_, environment, _, worldParts, spriteItems)
        local identities = {}
        for _, item in ipairs((worldParts or {})[6] or {}) do
          identities[#identities + 1] = item.actorId
        end
        for _, item in ipairs(spriteItems or {}) do
          identities[#identities + 1] = item.actorId
        end
        table.sort(identities)
        failedCalls[#failedCalls + 1] = { environment = environment, actorIds = identities }
      end,
    }
    failed.state:draw()
    Assert.equal(#failedCalls, 1, "the retry presents the destination exactly once")
    Assert.equal(failed.session.mapEntryStage, "resume", "the retry acknowledges the destination")
  end)
  restoreCover()
  if not ok then
    error(err, 0)
  end
end

-- A seamless connection never leaves the world: the neighbor's actors are
-- already held and admitted before the crossing, so the destination draws in
-- its first frame under no cover, whatever entry stage its lifecycle is in. A
-- neighbor actor whose atlas is still pending only delays that actor.
function T.seamless_connection_keeps_the_world_drawn_through_its_entry()
  local cover, restoreCover = captureCover()
  local ok, err = pcall(function()
    local drawCalls, renderer = drawRecorder()
    local handles = gatedEntryState(renderer, {
      sprites = { 99, 34, 77, 78 },
      records = { actorRecord("map:61:object:1", 34), actorRecord("map:62:object:7", 77) },
      lifecycles = { on_transition = true, on_resume = true },
    })
    local state, session, actors, runtime, assets =
      handles.state, handles.session, handles.actors, handles.runtime, handles.assets
    local environmentA = { id = "A" }
    runtime.runtimeMap.renderEnvironment = environmentA
    for tick = 1, 5 do
      session.mapEntryController:advance(tick)
    end
    Assert.equal(session.mapEntryStage, "await_presentation")
    state:update(0.016)
    state:update(0.016)
    state:draw()
    Assert.equal(#drawCalls, 1, "the first map presents normally before the connection")
    Assert.deepEqual(drawCalls[1].actorIds, { "field:player", "map:61:object:1", "map:62:object:7" })

    local environmentB = { id = "B" }
    runtime.runtimeMap = { mapId = 62, sceneRuntime = gatedEntryScene(), renderEnvironment = environmentB }
    session.mapEntryController:begin("connection")
    local expected = 1
    for tick = 1, 3 do
      state:update(0.016)
      state:draw()
      expected = expected + 1
      Assert.equal(#drawCalls, expected, "the connection draws in every entry stage")
      Assert.isTrue(drawCalls[expected].environment == environmentB, "the frame carries the new map environment")
      Assert.deepEqual(drawCalls[expected].actorIds, { "field:player", "map:61:object:1", "map:62:object:7" })
      session.mapEntryController:advance(tick)
    end
    Assert.equal(session.mapEntryStage, "ready")
    runtime.viewport:resize(800, 600)
    state:draw()
    Assert.equal(#cover.rectangles, 0, "a connection never paints a world cover")

    local environmentC = { id = "C" }
    actors.revision = actors.revision + 1
    actors.spriteIds[78] = true
    actors.records = {
      actorRecord("map:61:object:1", 34),
      actorRecord("map:62:object:7", 77),
      actorRecord("map:63:object:9", 78),
    }
    assets.pending[78] = true
    runtime.runtimeMap = { mapId = 63, sceneRuntime = gatedEntryScene(), renderEnvironment = environmentC }
    session.mapEntryController:begin("connection")
    state:update(0.016)
    state:draw()
    local last = drawCalls[#drawCalls]
    Assert.isTrue(last.environment == environmentC, "an unadmitted neighbor atlas does not hold the world")
    Assert.deepEqual(last.actorIds, { "field:player", "map:61:object:1", "map:62:object:7" })
    assets.pending[78] = nil
    state:update(0.016)
    state:draw()
    Assert.deepEqual(
      drawCalls[#drawCalls].actorIds,
      { "field:player", "map:61:object:1", "map:62:object:7", "map:63:object:9" },
      "the late actor joins once its atlas is admitted"
    )
    Assert.equal(#cover.rectangles, 0)
  end)
  restoreCover()
  if not ok then
    error(err, 0)
  end
end

-- An already presented world keeps rendering live actor transforms while a
-- same-map atlas revision pends, while a covered new destination keeps its
-- scripted modal drawn and answerable, drops stale held gameplay input
-- once, and resumes ordinary input only after its first revealed frame.
function T.presented_world_keeps_rendering_while_new_destination_holds_gameplay_input()
  local cover, restoreCover = captureCover()
  local ok, err = pcall(function()
    local input = FieldInput.new()
    local drawCalls = {}
    local drawPositions = {}
    local renderer = {
      draw = function(_, environment, _, worldParts, spriteItems)
        local identities = {}
        local positions = {}
        local function note(item)
          identities[#identities + 1] = item.actorId
          if item.transform ~= nil then
            positions[item.actorId] = item.transform[13]
          end
        end
        for _, item in ipairs((worldParts or {})[6] or {}) do
          note(item)
        end
        for _, item in ipairs(spriteItems or {}) do
          note(item)
        end
        table.sort(identities)
        drawCalls[#drawCalls + 1] = { environment = environment, actorIds = identities }
        drawPositions[#drawPositions + 1] = positions
      end,
    }
    local dialogueDraws = 0
    local dialogueSeen = nil
    local handles = gatedEntryState(renderer, {
      sprites = { 99, 34, 77, 78 },
      input = input,
      actionKeys = { space = true },
      lifecycles = { on_transition = true, on_resume = true },
    })
    local state, session, actors, runtime, assets =
      handles.state, handles.session, handles.actors, handles.runtime, handles.assets
    session.mapEntryController:advance(1)
    session.mapEntryController:advance(2)
    session.mapEntryController:advance(3)
    session.mapEntryController:advance(4)
    session.mapEntryController:advance(5)
    Assert.equal(session.mapEntryStage, "await_presentation")
    state:update(0.016)
    state:update(0.016)
    state:draw()
    Assert.equal(#drawCalls, 1, "the first map presents before the pending revision")
    Assert.equal(session.mapEntryStage, "resume")
    state:keypressed("d")
    Assert.equal(input:heldDirection(), "east", "gameplay input reaches the presented map")

    actors.revision = actors.revision + 1
    actors.spriteIds[77] = true
    actors.records[#actors.records + 1] = actorRecord("map:61:object:7", 77)
    actors.records[1].world.x = 9
    assets.pending[77] = true
    state:update(0.016)
    state:draw()
    Assert.equal(#drawCalls, 2, "the presented map keeps rendering while its revision pends")
    Assert.equal(#cover.rectangles, 0, "a same-map revision never paints the world cover")
    Assert.deepEqual(
      drawCalls[2].actorIds,
      { "field:player", "map:61:object:1", "map:61:object:2" },
      "the pending newcomer stays out of the live frame"
    )
    Assert.equal(drawPositions[2]["map:61:object:1"], 9, "the admitted actor tracks live simulation")

    local environmentB = { id = "B" }
    actors.revision = actors.revision + 1
    actors.spriteIds = { [78] = true }
    actors.records = { actorRecord("map:62:object:7", 78) }
    assets.pending[78] = true
    runtime.runtimeMap = { mapId = 62, sceneRuntime = gatedEntryScene(), renderEnvironment = environmentB }
    session.mapEntryController:begin("full")
    for tick = 1, 5 do
      session.mapEntryController:advance(tick)
    end
    Assert.equal(session.mapEntryStage, "await_presentation")
    state:update(0.016)
    Assert.equal(input:heldDirection(), nil, "entering the visual hold drops stale held gameplay input")
    state:draw()
    Assert.equal(#drawCalls, 2, "the unadmitted destination draws no world frame")
    Assert.equal(#cover.rectangles, 1, "the held destination paints its opaque cover")
    state:keypressed("d")
    Assert.equal(input:heldDirection(), nil, "gameplay presses are ignored behind the cover")
    state:keypressed("space")
    Assert.equal(input:heldDirection(), nil, "ordinary action presses are ignored without a modal")
    Assert.isNil(input:snapshot().actionPressed, "no action edge survives the hold without a modal")
    runtime.dialogue = {
      isModal = function()
        return true
      end,
    }
    state._dialoguePresentation = function()
      return {}
    end
    state.presentationResources.dialogueRenderer = {
      draw = function(_, dialogue)
        dialogueDraws = dialogueDraws + 1
        dialogueSeen = dialogue
      end,
    }
    state:draw()
    Assert.equal(#drawCalls, 2, "a scripted modal never lifts the world hold")
    Assert.equal(dialogueDraws, 1, "the scripted modal still draws above the cover")
    Assert.isTrue(dialogueSeen == runtime.dialogue, "the drawn modal is the live scripted dialogue")
    state:keypressed("space")
    Assert.isTrue(input:snapshot().actionPressed == true, "modal action input stays answerable behind the cover")
    state:keyreleased("space")
    Assert.isNil(input:snapshot().actionPressed, "modal releases clear the answered edge")
    runtime.dialogue = {
      isModal = function()
        return false
      end,
    }
    state:keypressed("d")
    Assert.equal(input:heldDirection(), nil, "gameplay stays held until the first revealed frame")
    assets.pending[78] = nil
    state:update(0.016)
    state:update(0.016)
    state:draw()
    Assert.equal(#drawCalls, 3, "the admitted destination reveals exactly once")
    Assert.isTrue(drawCalls[3].environment == environmentB, "the revealed frame carries the new map environment")
    Assert.equal(input:heldDirection(), nil, "no phantom press survives the hold")
    state:keypressed("d")
    Assert.equal(input:heldDirection(), "east", "ordinary input resumes after the reveal")
    state:keyreleased("d")
    Assert.equal(input:heldDirection(), nil, "releases keep clearing after the reveal")
  end)
  restoreCover()
  if not ok then
    error(err, 0)
  end
end

function T.avatar_sprite_change_acquires_before_releasing_without_churn()
  local assets = presentationAssets({ [1001] = presentationEntry(1001), [1008] = presentationEntry(1008) })
  local state, _ = presentationState(assets, {})
  state.runtime.playerVisual.spriteId = 1001
  state:update(0.016)
  Assert.equal(assets.acquisitions[1001], 1)

  local order = {}
  local sequencedAcquire = assets.acquire
  local sequencedRelease = assets.release
  assets.acquire = function(self, spriteId)
    order[#order + 1] = "acquire:" .. spriteId
    return sequencedAcquire(self, spriteId)
  end
  assets.release = function(self, spriteId)
    order[#order + 1] = "release:" .. spriteId
    return sequencedRelease(self, spriteId)
  end

  state.runtime.playerVisual.spriteId = 1008
  state:update(0.016)
  Assert.deepEqual(
    order,
    { "acquire:1008", "release:1001" },
    "the replacement sprite must be resident before the old one is released"
  )

  state:update(0.016)
  Assert.equal(assets.acquisitions[1008], 1, "an unchanged avatar sprite must not churn resources")
  Assert.equal(assets.releases[1001], 1)

  state.runtime.playerVisual.spriteId = 1001
  state:update(0.016)
  Assert.equal(assets.acquisitions[1001], 2, "returning to the earlier visual re-acquires it")
  state:dispose()
end

function T.presentation_sync_never_touches_simulation_side_avatar_references()
  local assets = presentationAssets({ [1001] = presentationEntry(1001), [1010] = presentationEntry(1010) })
  local state, _ = presentationState(assets, {})
  local simulationCalls = 0
  state.runtime.actorAssets = {
    knows = function()
      return true
    end,
    acquire = function()
      simulationCalls = simulationCalls + 1
      return { spriteId = 0, visual = {}, references = 0 }
    end,
    release = function()
      simulationCalls = simulationCalls + 1
    end,
  }
  state.runtime.playerVisual.spriteId = 1001
  state:update(0.016)
  state.runtime.playerVisual.spriteId = 1010
  state:update(0.016)
  Assert.equal(simulationCalls, 0, "dynamic residency must not acquire or release simulation-side references")
  state.runtime.actorAssets = nil
  state:dispose()
end

function T.surf_draw_items_adapt_active_state_and_bypass_inactive_surf()
  local anchor = { x = 2.25, y = 10.5, z = -3.75 }
  local originalAnchor = { x = anchor.x, y = anchor.y, z = anchor.z }
  local renderPositionCalls = 0
  local surfActive = true
  local capturedStatuses = {}
  local drawItems = { { kind = "surf-attachment" } }
  local player = {
    facing = "east",
    renderPosition = function()
      error("surf draw must use the allocation-free render position", 2)
    end,
    renderPositionInto = function(_, out, alpha)
      Assert.equal(alpha, 0.25, "surf uses the frame's interpolated render alpha")
      renderPositionCalls = renderPositionCalls + 1
      out.x, out.y, out.z = anchor.x, anchor.y, anchor.z
      return out
    end,
  }
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      playerAvatar = {
        presentationState = function()
          error("surf draw must use the allocation-free avatar presentation", 2)
        end,
        presentationStateInto = function(_, out)
          out.surf.active = surfActive
          out.surf.attachmentOffsetY = 0.25
          return out
        end,
      },
      player = player,
    },
    presentationResources = {
      surfPresentation = {
        yawDegrees = { north = 211, south = 17, west = 293, east = 137 },
      },
      fieldSurfRenderer = {
        drawItems = function(_, status)
          capturedStatuses[#capturedStatuses + 1] = status
          return drawItems
        end,
      },
    },
    _surfPresentation = { playerOffset = {}, surf = {} },
    _surfAnchor = { x = 0, y = 0, z = 0 },
  }, FieldState))

  local first = state:_surfDrawItems(0.25)
  Assert.equal(#first, 1)
  Assert.equal(first[1], drawItems[1])
  Assert.equal(#capturedStatuses, 1)
  local status = capturedStatuses[1]
  Assert.isTrue(status.visible)
  Assert.isFalse(status.position == anchor, "the normalized status owns an ephemeral position table")
  Assert.deepEqual(status.position, { x = 2.25, y = 10.75, z = -3.75 })
  Assert.equal(status.rotationDegrees, 137, "surf uses the generated yaw for the live facing")
  Assert.equal(status.scale, 1)
  Assert.equal(status.fieldEffect, "surf_attachment")
  Assert.deepEqual(anchor, originalAnchor, "drawing must not mutate the player's render anchor")
  Assert.equal(player.facing, "east", "drawing must not mutate the player's facing")
  Assert.equal(renderPositionCalls, 1)

  surfActive = false
  local second = state:_surfDrawItems(0.25)
  local third = state:_surfDrawItems(0.25)
  Assert.isTrue(second == third, "an inactive surf must reuse one shared empty draw list")
  Assert.deepEqual(second, {})
  Assert.equal(#capturedStatuses, 1, "an inactive surf must bypass the renderer")
  Assert.equal(renderPositionCalls, 1, "an inactive surf must not query the player anchor")
end

-- The field render alpha reaches object actor records: the presentation seam
-- forwards its alpha argument unchanged instead of collecting records at the
-- latest fixed position.
function T.actor_presentation_forwards_render_alpha_to_actor_records()
  local calls = 0
  local forwardedAlpha = nil
  local actorsStub = {
    drawRecords = function(_, alpha)
      calls = calls + 1
      forwardedAlpha = alpha
      return {}
    end,
  }
  local assets = presentationAssets({ [99] = presentationEntry(99) })
  local presentation = FieldActorPresentation.new({
    runtimeMap = { mapId = 61 },
    fieldReflections = FieldReflections.new(),
    playerVisual = {
      drawRecord = function()
        return actorRecord("field:player", 99)
      end,
    } --[[@as any]],
    actors = actorsStub --[[@as any]],
  }, {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })
  presentation:drawItems(0.37)
  Assert.equal(calls, 1, "actor records are collected once per draw")
  Assert.equal(forwardedAlpha, 0.37, "the field render alpha reaches object actor records")
  presentation:dispose()
end

-- The idle field frame is world rendering plus cheap modal gates: with no
-- application, transition overlay, dialogue, choice, or signpost active,
-- repeated draws resolve no application/transition status records and no
-- modal geometry, while the world still reaches the renderer every frame.
function T.idle_field_draw_resolves_no_modal_status_or_layout()
  local PixelScale = require("libs.ui.src.PixelScale")
  local DialoguePresentationLayout = require("libs.hgss.src.ui.DialoguePresentationLayout")
  local originalFit = PixelScale.fitPreferred
  local originalCompute = DialoguePresentationLayout.compute
  local fitCalls, computeCalls = 0, 0
  PixelScale.fitPreferred = function(...)
    fitCalls = fitCalls + 1
    return originalFit(...)
  end
  DialoguePresentationLayout.compute = function(...)
    computeCalls = computeCalls + 1
    return originalCompute(...)
  end
  local ok, err = pcall(function()
    local counts = {
      applicationStatus = 0,
      transitionStatus = 0,
      yesNoPresentation = 0,
      contextChoice = 0,
    }
    local worldDraws = 0
    local lastParts = nil
    local state = stateWith({
      runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
      session = {
        renderAlpha = function()
          return 0.5
        end,
      },
      destinationWorldPresentable = function()
        return true
      end,
      acknowledgeDestinationPresentation = function() end,
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = {
        fadeAlpha = 0,
        isActive = function()
          return false
        end,
        presentationStatus = function()
          counts.transitionStatus = counts.transitionStatus + 1
          return { overlay = nil }
        end,
      },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      contextChoicePresentation = function()
        counts.contextChoice = counts.contextChoice + 1
        return nil
      end,
      signpost = {
        isModal = function()
          return false
        end,
      },
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          counts.applicationStatus = counts.applicationStatus + 1
          return {}
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = {
        isModal = function()
          return false
        end,
        presentation = function()
          counts.yesNoPresentation = counts.yesNoPresentation + 1
          return nil
        end,
        layoutFor = function()
          error("no choice is active in this fixture", 0)
        end,
      },
    })
    state._actorDesiredReady = true
    state.presentationResources.renderer = {
      draw = function(_, _, _, worldParts)
        worldDraws = worldDraws + 1
        lastParts = worldParts
      end,
    }
    state.presentationResources.dialogueRenderer = {
      draw = function()
        error("idle field draws no dialogue", 0)
      end,
    }
    state.presentationResources.yesNoRenderer = {
      draw = function()
        error("idle field draws no choice", 0)
      end,
    }
    state.presentationResources.signpostRenderer = {
      draw = function()
        error("idle field draws no signpost", 0)
      end,
    }
    state:draw()
    state:draw()
    state:draw()
    Assert.equal(counts.applicationStatus, 0, "idle draws allocate no application status record")
    Assert.equal(counts.transitionStatus, 0, "idle draws allocate no transition status record")
    Assert.equal(counts.yesNoPresentation, 0, "idle draws resolve no live choice presentation")
    Assert.equal(counts.contextChoice, 0, "idle draws resolve no contextual choice record")
    Assert.equal(fitCalls, 0, "idle draws fit no modal pixel scale")
    Assert.equal(computeCalls, 0, "idle draws compute no modal geometry")
    Assert.equal(worldDraws, 3, "world rendering still runs on every idle frame")
    Assert.isTrue(lastParts == state.worldParts, "idle draws keep presenting the retained world parts")
  end)
  PixelScale.fitPreferred = originalFit
  DialoguePresentationLayout.compute = originalCompute
  if not ok then
    error(err, 0)
  end
end

function T.cut_in_created_during_runtime_update_is_prepared_and_admitted_before_draw()
  local events = {}
  local cue
  cue = {
    cutInAdmissionRequest = function()
      if not cue.pending then
        return nil
      end
      return { id = 7, playerGender = nil }
    end,
    admitCutIn = function(_, id)
      Assert.equal(id, 7)
      cue.pending = false
      cue.admitted = true
      events[#events + 1] = "admit"
    end,
    cutInPresentation = function()
      return cue.admitted and { id = 7 } or nil
    end,
    landingPresentation = function()
      return nil
    end,
  }
  local runtime = {
    update = function()
      events[#events + 1] = "runtime"
      cue.pending = true
    end,
    playerData = { profile = { gender = 0 }, options = {} },
    scripts = { fieldMoveCue = cue },
    runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
    monNaming = InactiveMonNaming.new(),
    pcApplicationHost = idlePcApplicationHost(),
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = { status = function() return { visible = false } end },
    applicationHost = { isActive = function() return false end },
    session = { mapEntryMode = "initial" },
  }
  local state = stateWith(runtime)
  state.actorPresentation = { sync = function() return true end }
  state.presentationResources.prepareFieldMoveCutIn = function(_, request)
    events[#events + 1] = "prepare"
    Assert.equal(request.id, 7)
    Assert.equal(request.playerGender, "male")
    return 7
  end
  state.presentationResources.syncPlayerOptions = function() end
  state:update(0)
  Assert.deepEqual(events, { "runtime", "prepare", "admit" })
  Assert.equal(state.runtime.scripts.fieldMoveCue:cutInPresentation().id, 7)
end

function T.cut_in_created_during_runtime_update_waits_for_its_cold_portrait_page()
  local events = {}
  local cue
  cue = {
    cutInAdmissionRequest = function()
      if not cue.pending then
        return nil
      end
      return { id = 7, playerGender = nil }
    end,
    admitCutIn = function(_, id)
      Assert.equal(id, 7)
      cue.pending = false
      cue.admitted = true
      events[#events + 1] = "admit"
    end,
    cutInPresentation = function()
      return cue.admitted and { id = 7 } or nil
    end,
    landingPresentation = function()
      return nil
    end,
  }
  local runtime = {
    update = function()
      events[#events + 1] = "runtime"
      cue.pending = true
    end,
    playerData = { profile = { gender = 0 }, options = {} },
    scripts = { fieldMoveCue = cue },
    runtimeMap = { sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
    monNaming = InactiveMonNaming.new(),
    pcApplicationHost = idlePcApplicationHost(),
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = { status = function() return { visible = false } end },
    applicationHost = { isActive = function() return false end },
    session = { mapEntryMode = "initial" },
  }
  local state = stateWith(runtime)
  state.actorPresentation = { sync = function() return true end }
  local pageReady = false
  state.presentationResources.prepareFieldMoveCutIn = function(_, request, derivedAssets)
    Assert.equal(request.id, 7)
    Assert.equal(request.playerGender, "male")
    Assert.equal(derivedAssets, runtime.derivedAssets)
    events[#events + 1] = "prepare"
    if pageReady then
      return 7
    end
    return nil
  end
  state.presentationResources.syncPlayerOptions = function() end
  state:update(0)
  Assert.deepEqual(events, { "runtime", "prepare" }, "a cold portrait page reports pending, never admitted")
  Assert.isNil(state.runtime.scripts.fieldMoveCue:cutInPresentation())
  pageReady = true
  state:update(0)
  Assert.deepEqual(events, { "runtime", "prepare", "runtime", "prepare", "admit" })
  Assert.equal(state.runtime.scripts.fieldMoveCue:cutInPresentation().id, 7)
end

function T.dark_weather_prepares_exact_composition_and_releases_it_on_exit()
  local runtime = {
    update = function() end,
    playerData = { profile = { gender = 0 }, options = {} },
    runtimeMap = { flashDarknessScale = 1, sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} } },
    monNaming = InactiveMonNaming.new(),
    pcApplicationHost = idlePcApplicationHost(),
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = { status = function() return { visible = false } end },
    applicationHost = { isActive = function() return false end },
  }
  local state = stateWith(runtime)
  state.actorPresentation = { sync = function() return true end }
  local prepared, released = 0, 0
  state.presentationResources.prepareExactFogRenderer = function()
    prepared = prepared + 1
  end
  state.presentationResources.releaseExactFogRenderer = function()
    released = released + 1
  end
  state.presentationResources.syncPlayerOptions = function() end
  state:update(0)
  Assert.equal(prepared, 1, "a live Flash aperture prepares its exact field compositor before draw")
  Assert.equal(released, 0)
  runtime.runtimeMap.flashDarknessScale = nil
  state:update(0)
  Assert.equal(prepared, 1, "leaving dark weather does not prepare another compositor")
  Assert.equal(released, 1, "leaving dark weather releases its exact field compositor")
  -- The Ecruteak Gym's candle spots are the same translucent fog-exempt
  -- overlay over a saturating fog: the gym fog alone selects the exact
  -- compositor, and leaving it releases it again.
  runtime.runtimeMap.renderEnvironment = { fog = EcruteakGym.FOG }
  state:update(0)
  Assert.equal(prepared, 2, "the Ecruteak Gym fog prepares its exact field compositor before draw")
  runtime.runtimeMap.renderEnvironment = { fog = {} }
  state:update(0)
  Assert.equal(prepared, 2, "leaving the gym fog does not prepare another compositor")
  Assert.equal(released, 2, "leaving the gym fog releases its exact field compositor")
end

-- The field update prepares Bag visuals before drawing: the active menu
-- application and the script Mart sale each advance the shared Bag leaf
-- through the update phase, idle hosts prepare nothing, and a failed
-- preparation propagates its cause instead of drawing an incomplete menu.
function T.update_prepares_the_active_bag_leaf_and_the_mart_sale()
  local assets = presentationAssets({ [99] = presentationEntry(99), [34] = presentationEntry(34) })
  local state, _, runtime = presentationState(assets, { [99] = true })
  local prepared = {}
  local failNext = nil
  state.presentationResources.prepareBagApplication = function(_, status)
    prepared[#prepared + 1] = status
    if failNext ~= nil then
      local failure = failNext
      failNext = nil
      return false, failure
    end
    return true
  end
  local bagLeaf = { presentation = { inputKey = "bag" } }
  runtime.applicationHost = {
    isActive = function()
      return true
    end,
    status = function()
      return { application = bagLeaf }
    end,
  }
  local sell = { martKind = "sell", presentation = { inputKey = "bag" } }
  runtime.martHost = {
    isActive = function()
      return true
    end,
    status = function()
      return sell
    end,
  }
  state:update(0.016)
  Assert.equal(#prepared, 2, "the update prepares the active Bag leaf and the Mart sale")
  Assert.isTrue(prepared[1] == bagLeaf, "the active application status reaches preparation")
  Assert.isTrue(prepared[2] == sell, "the Mart sale status reaches preparation")
  -- Idle hosts prepare nothing and publish no status.
  prepared = {}
  runtime.applicationHost = {
    isActive = function()
      return false
    end,
    status = function()
      error("an idle application host publishes no status")
    end,
  }
  runtime.martHost = {
    isActive = function()
      return false
    end,
    status = function()
      error("an idle mart host publishes no status")
    end,
  }
  state:update(0.016)
  Assert.equal(#prepared, 0, "idle hosts prepare nothing")
  -- A failed Bag preparation propagates its cause instead of continuing
  -- toward an incomplete menu draw.
  runtime.applicationHost = {
    isActive = function()
      return true
    end,
    status = function()
      return { application = bagLeaf }
    end,
  }
  failNext = "injected bag preparation failure"
  local err = Assert.throws(function()
    state:update(0.016)
  end, "a failed Bag preparation propagates its cause")
  Assert.isTrue(
    tostring(err):find("injected bag preparation failure", 1, true) ~= nil,
    "the update propagates the preparation cause unwrapped"
  )
  state:dispose()
end

-- The default presented actor presentation borrows the runtime-owned
-- session image owner instead of privately uploading atlases: the
-- provider behind a real FieldActorPresentation holds the identical pool
-- object the runtime owns.
function T.actor_presentation_borrows_the_runtime_image_pool_by_default()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(FieldActorCache.indexPath(), {
    schema = FieldActorCache.INDEX_SCHEMA,
    romVersion = "heartgold",
    spriteIds = { 0 },
    runtime = { avatars = {}, variableSprites = { first = 1, last = 1, variableBase = 0 } },
    variableSprites = {},
    recordCount = 1,
  })
  cache:writeLua(FieldActorCache.visualPath(0), FieldActorFixture.visual(0, { frameCount = 2 }))
  cache:write(FieldActorCache.atlasPath(0), "png-bytes")
  local pool = SharedImagePoolFake.new()
  local savedLove = rawget(_G, "love")
  rawset(_G, "love", {
    graphics = {
      newImage = function()
        error("default actor presentation must not construct a private image", 0)
      end,
      newQuad = function(x, y, w, h)
        return { x = x, y = y, w = w, h = h }
      end,
      newMesh = function()
        error("default actor presentation construction stages no mesh", 0)
      end,
    },
  })
  local ok, err = pcall(function()
    local presentation = FieldActorPresentation.new({ cacheFs = cache, imageAssets = pool })
    Assert.isTrue(
      presentation.assets._imageAssets == pool,
      "the default actor provider borrows the runtime-owned shared image owner"
    )
    presentation:dispose()
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

-- Resident actors keep simulating while an unrelated atlas prepares: every draw
-- and emote record follows the live simulation, the pending sprite stays
-- absent, and the admitted set still appears atomically once it is ready.
function T.stalled_actor_revision_keeps_prior_draws_until_atomic_admission()
  local assets = stagedPresentationAssets({
    [99] = presentationEntry(99),
    [34] = presentationEntry(34),
    [77] = presentationEntry(77),
  }, {
    pending = { [77] = true },
  })
  local state, actors = presentationState(assets, { [34] = true })
  local updates = 0
  local baseUpdate = state.runtime.update
  state.runtime.update = function(...)
    updates = updates + 1
    return baseUpdate(...)
  end
  -- The producers hand out fresh records every draw, so stale snapshots are
  -- observable as old values rather than aliasing the mutated facts.
  local playerFacts = { x = 0, z = 0, facing = "south", poseTick = 0 }
  state.runtime.playerVisual.drawRecord = function()
    local record = actorRecord("field:player", 99)
    record.world.x, record.world.z = playerFacts.x, playerFacts.z
    record.facing, record.poseTick = playerFacts.facing, playerFacts.poseTick
    return record
  end
  local npcFacts = { x = 3, z = 1, facing = "south", poseTick = 0, emoteTick = 0 }
  local newcomerFacts = { x = 11, z = 2 }
  local newcomerPresent = false
  function actors:drawRecords()
    local npc = actorRecord("map:61:object:1", 34)
    npc.world.x, npc.world.z = npcFacts.x, npcFacts.z
    npc.facing, npc.poseTick = npcFacts.facing, npcFacts.poseTick
    npc.activeEmoteKind, npc.activeEmoteTick = "exclamation", npcFacts.emoteTick
    if not newcomerPresent then
      return { npc }
    end
    local newcomer = actorRecord("map:61:object:2", 77)
    newcomer.world.x, newcomer.world.z = newcomerFacts.x, newcomerFacts.z
    return { npc, newcomer }
  end
  local capturedEmoteRecords = nil
  state.presentationResources.fieldEmoteRenderer.drawItems = function(_, records)
    capturedEmoteRecords = records
    return {}
  end

  state:update(0.016)
  local settled = state:_actorDraws(0.5)
  Assert.deepEqual(
    drawIdentities(settled),
    { "field:player", "map:61:object:1" },
    "the committed set draws before the revision arrives"
  )

  actors.revision = actors.revision + 1
  actors.spriteIds[77] = true
  newcomerPresent = true

  for cycle = 1, 3 do
    playerFacts.x, playerFacts.z = cycle * 2, cycle
    playerFacts.facing = (cycle % 2 == 1) and "north" or "south"
    playerFacts.poseTick = cycle
    npcFacts.x, npcFacts.z = 10 + cycle, 4 + cycle
    npcFacts.facing = (cycle % 2 == 1) and "north" or "south"
    npcFacts.poseTick = cycle * 2
    npcFacts.emoteTick = cycle
    state:update(SourceTick.DT)
    local held = state:_actorDraws(0.5)
    Assert.isTrue(held == settled, "a pending atlas reuses the established item array")
    Assert.deepEqual(
      drawIdentities(held),
      { "field:player", "map:61:object:1" },
      "a pending atlas keeps every admitted actor and adds nothing partial"
    )
    local playerItem, npcItem = held[1], held[2]
    Assert.equal(playerItem.transform[13], playerFacts.x, "the player draw tracks live simulation")
    Assert.equal(playerItem.transform[15], playerFacts.z, "the player draw tracks live simulation")
    Assert.equal(npcItem.transform[13], npcFacts.x, "the admitted actor draw tracks live simulation")
    Assert.equal(npcItem.transform[15], npcFacts.z, "the admitted actor draw tracks live simulation")
    local expectedFrame = (cycle % 2 == 1) and 1 or 2
    Assert.equal(playerItem.frameIndex, expectedFrame, "the player frame tracks live facing")
    Assert.equal(npcItem.frameIndex, expectedFrame, "the admitted actor frame tracks live facing")
    local heldRecords = state.actorPresentation:records()
    Assert.equal(#heldRecords, 2, "emote consumers see the live admitted snapshot")
    Assert.equal(heldRecords[1].poseTick, cycle)
    Assert.equal(heldRecords[2].activeEmoteTick, cycle)
    Assert.equal(heldRecords[2].world.x, npcFacts.x)
    state:_worldParts(0.5)
    Assert.isTrue(capturedEmoteRecords == heldRecords, "the emote renderer sees the same live snapshot")
  end
  Assert.isTrue(updates >= 4, "semantic updates keep running while admission is pending")
  Assert.isNil(assets.acquisitions[77], "no reference is taken before the atlas is ready")

  assets.pending[77] = nil
  newcomerFacts.x = 21
  state:update(0.016)
  local published = state:_actorDraws(0.5)
  Assert.deepEqual(
    drawIdentities(published),
    { "field:player", "map:61:object:1", "map:61:object:2" },
    "admission publishes the whole new set at once"
  )
  Assert.equal(published[3].transform[13], 21, "the admitted actor draws its live position")
  Assert.equal(assets.acquisitions[77], 1, "the admitted atlas is referenced exactly once")
  state:dispose()
end

-- A superseding revision retires only staged (never committed) ownership:
-- the committed set stays visible, stale interest returns exactly once, and
-- a late stale completion never publishes.
function T.superseded_revision_returns_only_staged_ownership()
  local assets = stagedPresentationAssets({
    [99] = presentationEntry(99),
    [34] = presentationEntry(34),
    [35] = presentationEntry(35),
    [36] = presentationEntry(36),
    [37] = presentationEntry(37),
  }, {
    pending = { [36] = true },
  })
  local runtime, actors = stagedPresentationRuntime({ [34] = true }, { actorRecord("map:61:object:1", 34) })
  local presentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })

  actors.records[1].activeEmoteKind = "exclamation"
  actors.records[1].activeEmoteTick = 4
  presentation:sync()
  local committedIdentities = drawIdentities(presentation:drawItems(0.5))
  Assert.isTrue(#committedIdentities > 0, "the first revision commits before staging begins")

  actors.revision = 1
  actors.spriteIds = { [35] = true, [36] = true }
  actors.records = { actorRecord("map:61:object:2", 35), actorRecord("map:61:object:3", 36) }
  presentation:sync()
  Assert.deepEqual(
    drawIdentities(presentation:drawItems(0.5)),
    { "field:player" },
    "a half-ready revision draws only live records with installed sprites"
  )
  local pendingRecords = presentation:records()
  Assert.equal(#pendingRecords, 1, "emote consumers see the same filtered snapshot")
  Assert.equal(pendingRecords[1].actorId, "field:player")
  Assert.equal(assets.acquisitions[35], 1, "the ready member is staged while its sibling pends")
  Assert.isNil(assets.acquisitions[36], "the pending member takes no reference yet")

  actors.revision = 2
  actors.spriteIds = { [37] = true }
  actors.records = { actorRecord("map:61:object:4", 37) }
  presentation:sync()
  Assert.equal(assets.releases[35], 1, "supersede returns the staged reference exactly once")
  Assert.equal(assets.cancels[36], 1, "supersede drops the pending interest")
  Assert.equal(assets.releases[34], 1, "publication retires the obsolete committed sprite")
  Assert.equal(assets.acquisitions[37], 1, "the superseding sprite is admitted")
  local publishedIdentities = drawIdentities(presentation:drawItems(0.5))
  Assert.deepEqual(publishedIdentities, { "field:player", "map:61:object:4" })

  assets.pending[36] = nil
  presentation:sync()
  Assert.isNil(assets.acquisitions[36], "a late stale completion is never adopted")
  Assert.deepEqual(
    drawIdentities(presentation:drawItems(0.5)),
    publishedIdentities,
    "stale work cannot disturb the committed set"
  )

  presentation:dispose()
  presentation:dispose()
  local acquired, released = 0, 0
  for _, count in pairs(assets.acquisitions) do
    acquired = acquired + count
  end
  for _, count in pairs(assets.releases) do
    released = released + count
  end
  Assert.equal(released, acquired, "disposal leaves zero outstanding references")
end

-- A failing new sprite propagates its named cause, returns staged
-- ownership, keeps the committed set drawable, and leaves the next valid
-- revision free to complete.
function T.failed_revision_keeps_committed_draws_and_recovers()
  local assets = stagedPresentationAssets({
    [99] = presentationEntry(99),
    [34] = presentationEntry(34),
    [35] = presentationEntry(35),
  }, {
    failures = { [36] = "shared atlas missing for sprite 36" },
  })
  local firstNpc = actorRecord("map:61:object:1", 34)
  firstNpc.activeEmoteKind = "exclamation"
  firstNpc.activeEmoteTick = 2
  local runtime, actors = stagedPresentationRuntime({ [34] = true }, {
    firstNpc,
    actorRecord("map:61:object:2", 34),
  })
  local playerFacts = { x = 0 }
  runtime.playerVisual.drawRecord = function()
    local record = actorRecord("field:player", 99)
    record.world.x = playerFacts.x
    return record
  end
  local presentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })

  presentation:sync()
  Assert.deepEqual(
    drawIdentities(presentation:drawItems(0.5)),
    { "field:player", "map:61:object:1", "map:61:object:2" },
    "the first revision commits before the failing one begins"
  )

  actors.revision = 1
  actors.spriteIds = { [35] = true, [36] = true }
  local changedNpc = actorRecord("map:61:object:1", 36)
  changedNpc.world.x = 8
  actors.records = { changedNpc, actorRecord("map:61:object:3", 35) }
  local err = Assert.throws(function()
    presentation:sync()
  end)
  Assert.isTrue(
    tostring(err):find("shared atlas missing for sprite 36", 1, true) ~= nil,
    "the original failure propagates unwrapped"
  )
  local acquired, released = 0, 0
  for _, count in pairs(assets.acquisitions) do
    acquired = acquired + count
  end
  for _, count in pairs(assets.releases) do
    released = released + count
  end
  Assert.equal(released, acquired - 2, "only the two committed references stay held after the failure")
  Assert.isNil(assets.releases[34], "committed ownership survives the failure")
  Assert.isNil(assets.releases[99], "the player reference survives the failure")
  playerFacts.x = 5
  local keptItems = presentation:drawItems(0.5)
  Assert.deepEqual(
    drawIdentities(keptItems),
    { "field:player" },
    "removed actors and unadmitted sprites leave no draw behind"
  )
  Assert.equal(keptItems[1].transform[13], 5, "the retained player draw tracks live simulation")
  local keptRecords = presentation:records()
  Assert.equal(#keptRecords, 1, "emote consumers see the same filtered snapshot")
  Assert.equal(keptRecords[1].actorId, "field:player")

  actors.revision = 2
  actors.spriteIds = { [35] = true }
  actors.records = { actorRecord("map:61:object:4", 35) }
  presentation:sync()
  local recoveredIdentities = drawIdentities(presentation:drawItems(0.5))
  Assert.deepEqual(recoveredIdentities, { "field:player", "map:61:object:4" })
  presentation:dispose()
end

-- Admission is bounded per update: with three ready new sprites, one sync
-- adopts at most two, the draw still holds the old set, and the next sync
-- finishes the atomic publication.
function T.ready_revision_admits_at_most_two_sprites_per_sync()
  local assets = stagedPresentationAssets({
    [99] = presentationEntry(99),
    [40] = presentationEntry(40),
    [41] = presentationEntry(41),
    [42] = presentationEntry(42),
  })
  local runtime, actors = stagedPresentationRuntime({}, {})
  local presentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })

  presentation:sync()
  local committedIdentities = drawIdentities(presentation:drawItems(0.5))

  actors.revision = 1
  actors.spriteIds = { [40] = true, [41] = true, [42] = true }
  actors.records = {
    actorRecord("map:61:object:1", 40),
    actorRecord("map:61:object:2", 41),
    actorRecord("map:61:object:3", 42),
  }
  presentation:sync()
  local firstPass = 0
  for _, spriteId in ipairs({ 40, 41, 42 }) do
    firstPass = firstPass + (assets.acquisitions[spriteId] or 0)
  end
  Assert.isTrue(firstPass <= 2, "one sync adopts at most two new sprites")
  for _, spriteId in ipairs({ 40, 41, 42 }) do
    Assert.isTrue(
      (assets.prepares[spriteId] or 0) >= 1,
      "every desired sprite is polled even after the admission budget is spent"
    )
  end
  Assert.deepEqual(
    drawIdentities(presentation:drawItems(0.5)),
    committedIdentities,
    "the set publishes only once every member is admitted"
  )

  presentation:sync()
  for _, spriteId in ipairs({ 40, 41, 42 }) do
    Assert.equal(assets.acquisitions[spriteId], 1, "each admitted sprite is referenced exactly once")
  end
  Assert.equal(assets.acquisitions[99], 1, "the unchanged player sprite never churns")
  Assert.isNil(assets.releases[99], "the unchanged player sprite is never released")
  Assert.equal(#presentation:drawItems(0.5), #committedIdentities + 3, "the whole new set appears at once")
  presentation:dispose()
end

-- A presentation constructed but never admitted draws a safe empty actor
-- set and still cleans up: no wait, no missing-residency failure.
function T.pending_initial_presentation_draws_empty_and_disposes_cleanly()
  local assets = stagedPresentationAssets({ [99] = presentationEntry(99) }, {
    pending = { [99] = true },
  })
  local runtime, _ = stagedPresentationRuntime({}, {})
  local presentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })

  presentation:sync()
  Assert.isTrue((assets.prepares[99] or 0) >= 1, "the first sync polls instead of spinning")
  Assert.isNil(assets.acquisitions[99], "nothing is referenced before readiness")
  local items = presentation:drawItems(0.5)
  Assert.isTrue(type(items) == "table", "the pending first draw returns an actor-item list")
  Assert.equal(#items, 0, "the pending first draw is an empty complete set")
  Assert.deepEqual(presentation:records(), {}, "records match the pending empty draw")
  presentation:dispose()
  presentation:dispose()
  Assert.isTrue(assets.disposed, "cleanup still releases the provider")
end

-- Rebinding the runtime map object, even to the same numeric map, retires
-- the old admission: readiness is re-earned per map object and the
-- unchanged sprite set reconciles without new acquisition.
function T.rebound_runtime_map_with_same_id_is_not_covered_by_prior_admission()
  local assets = stagedPresentationAssets({ [99] = presentationEntry(99), [34] = presentationEntry(34) })
  local runtime, actors = stagedPresentationRuntime({ [34] = true }, { actorRecord("map:61:object:1", 34) })
  local presentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })

  runtime.runtimeMap = { mapId = 61 }
  Assert.isTrue(presentation:sync())
  local committedItems = presentation:drawItems(0.5)
  Assert.deepEqual(drawIdentities(committedItems), { "field:player", "map:61:object:1" })

  runtime.runtimeMap = { mapId = 61 }
  Assert.isFalse(presentation:sync(), "a rebound map object with the same id earns admission anew")
  Assert.isTrue(presentation:sync(), "the unchanged sprite set reconciles without new acquisition")
  Assert.isNil(assets.prepares[36], "reconciliation requests no sprite that was never desired")
  actors.records[1].world.x = 9
  local rebound = presentation:drawItems(0.5)
  Assert.deepEqual(drawIdentities(rebound), { "field:player", "map:61:object:1" })
  Assert.equal(rebound[2].transform[13], 9, "the rebound map draws live records")
  Assert.isTrue(rebound == committedItems, "reconciliation reuses the established item array")
  presentation:dispose()
  local acquired, released = 0, 0
  for _, count in pairs(assets.acquisitions) do
    acquired = acquired + count
  end
  for _, count in pairs(assets.releases) do
    released = released + count
  end
  Assert.equal(released, acquired, "disposal leaves zero outstanding references")
end

-- While a new map's revision is still preparing, neither old-map draws nor
-- old-map emote records leak into the new scene; admission still publishes
-- the whole live set at once when it completes.
function T.pending_new_map_revision_draws_no_old_map_records_or_emotes()
  local assets = stagedPresentationAssets({
    [99] = presentationEntry(99),
    [34] = presentationEntry(34),
    [36] = presentationEntry(36),
  }, {
    pending = { [36] = true },
  })
  local runtime, actors = stagedPresentationRuntime({ [34] = true }, { actorRecord("map:61:object:1", 34) })
  local presentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]], {
    assets = assets --[[@as FieldActorPresentationAssets]],
  })

  runtime.runtimeMap = { mapId = 61 }
  actors.records[1].activeEmoteKind = "exclamation"
  actors.records[1].activeEmoteTick = 1
  Assert.isTrue(presentation:sync())
  Assert.deepEqual(
    drawIdentities(presentation:drawItems(0.5)),
    { "field:player", "map:61:object:1" },
    "the old map commits before the swap"
  )

  runtime.runtimeMap = { mapId = 61 }
  actors.revision = actors.revision + 1
  actors.spriteIds[36] = true
  actors.records = { actorRecord("map:61:object:2", 36) }
  Assert.isFalse(presentation:sync())
  Assert.equal(#presentation:drawItems(0.5), 0, "a pending new-map revision draws no old-map actors")
  Assert.deepEqual(presentation:records(), {}, "no old-map emote records leak into the new scene")
  Assert.isNil(assets.acquisitions[36], "no reference is taken before the atlas is ready")

  assets.pending[36] = nil
  local ready = presentation:sync()
  local rounds = 1
  while not ready and rounds < 3 do
    ready = presentation:sync()
    rounds = rounds + 1
  end
  Assert.isTrue(ready, "the new map admits once its atlas is ready")
  Assert.deepEqual(
    drawIdentities(presentation:drawItems(0.5)),
    { "field:player", "map:61:object:2" },
    "admission publishes the new map's live set exactly once"
  )
  presentation:dispose()
  local acquired, released = 0, 0
  for _, count in pairs(assets.acquisitions) do
    acquired = acquired + count
  end
  for _, count in pairs(assets.releases) do
    released = released + count
  end
  Assert.equal(released, acquired, "disposal leaves zero outstanding references")
end

-- An ordinary outdoor draw hands the renderer the trusted coverage
-- groups behind its world lane: the descriptor borrows the committed
-- groups without replacing the flat world parts the queue traverses.
function T.ordinary_outdoor_draw_supplies_committed_coverage_groups()
  local coverageParts = { { kind = "coverage" } }
  local coverageGroups = { { items = coverageParts, bounds = nil, renderRevision = 1, membershipRevision = 1 } }
  local coverage = {
    worldParts = function()
      return coverageParts
    end,
    renderGroups = function()
      return coverageGroups
    end,
  }
  local renderEnvironment = {
    lighting = { records = {} },
    edgeColors = { [0] = 0 },
    baseWeatherId = 0,
    baseFog = { enabled = false },
    fog = { enabled = false },
  }
  local receivedParts
  local receivedInput
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      pcApplicationHost = idlePcApplicationHost(),
      runtimeMap = {
        mapId = 60,
        mapSymbol = "MAP_NEW_BARK",
        sceneRuntime = nil,
        renderEnvironment = renderEnvironment,
        coverage = coverage,
      },
      player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
      session = {
        renderAlpha = function()
          return 0.5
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
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function() end,
    },
    _pollPresentationTopology = false,
    presentationResources = presentationResourcesStub({
      draw = function(_, _, _, worldParts, _, _, _, _, _, _, _, retentionInput)
        receivedParts = worldParts
        receivedInput = retentionInput
      end,
    }),
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = actorPresentationStub(),
    _actorDesiredReady = true,
  }, FieldState))
  state:draw()
  Assert.notNil(receivedParts, "the outdoor draw reaches the renderer")
  Assert.isTrue(receivedParts[1] == coverageParts, "the flat coverage parts stay the traversed world lane")
  local input = assert(receivedInput, "the ordinary draw supplies its trusted retention descriptor")
  Assert.notNil(input.lanes, "the descriptor describes every ordered world lane")
  local lane = assert(input.lanes[1], "the outdoor world lane carries its coverage groups")
  Assert.isTrue(lane.groups == coverageGroups, "the descriptor borrows the committed coverage groups")
  Assert.isTrue(lane.identity == coverage, "the lane pairs its groups with the owning coverage")
end

-- An ordinary indoor draw trusts scene lanes carrying owner revisions and
-- distrusts the neighbor lane without one: only provable lanes participate
-- in reuse, while empty lanes stay stable.
function T.ordinary_indoor_draw_trusts_only_revisioned_scene_lanes()
  local sceneRuntime = {
    mapDraws = { { kind = "map" } },
    staticBuildingDraws = { { kind = "static-building" } },
    animatedBuildingDraws = {},
    runtimePropDraws = {},
    renderRevision = 5,
    membershipRevision = 7,
  }
  local neighborDraws = { { kind = "neighbor" } }
  local receivedInput
  local state = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = {
      pcApplicationHost = idlePcApplicationHost(),
      runtimeMap = {
        mapId = 61,
        mapSymbol = "MAP_NEW_BARK",
        sceneRuntime = sceneRuntime,
        neighborRuntime = { draws = neighborDraws },
        renderEnvironment = {
          lighting = { records = {} },
          edgeColors = { [0] = 0 },
          baseWeatherId = 0,
          baseFog = { enabled = false },
          fog = { enabled = false },
        },
      },
      player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
      session = {
        renderAlpha = function()
          return 0.5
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
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
      camera = { zoom = 1 },
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 3
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = { dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      } },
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
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      menuHost = {
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      resizePresentation = function() end,
    },
    _pollPresentationTopology = false,
    presentationResources = presentationResourcesStub({
      draw = function(_, _, _, _, _, _, _, _, _, _, _, retentionInput)
        receivedInput = retentionInput
      end,
    }),
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    actorPresentation = actorPresentationStub(),
    _actorDesiredReady = true,
  }, FieldState))
  state:draw()
  local input = assert(receivedInput, "the ordinary draw supplies its trusted retention descriptor")
  local first = assert(input.lanes[1], "the indoor map lane is described")
  Assert.isTrue(first.identity == sceneRuntime, "the scene lane pairs revisions with its owning runtime")
  Assert.equal(first.renderRevision, 5, "the scene lane carries the owner content revision")
  Assert.equal(first.membershipRevision, 7, "the scene lane carries the owner membership revision")
  local neighbor = assert(input.lanes[4], "the neighbor lane is described")
  Assert.isTrue(
    neighbor.volatile == true,
    "the neighbor lane without an owner revision is distrusted while nonempty"
  )
  local emptyAnimated = assert(input.lanes[3], "the empty animated lane is described")
  Assert.isTrue(
    emptyAnimated.volatile ~= true,
    "an empty lane stays stable instead of disabling all retention"
  )
end

return { tests = T }
