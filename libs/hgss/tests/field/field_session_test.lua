-- Fixed-step session tests prove deterministic tick counts, catch-up capping,
-- and that the camera consumes the player's continuous 3D target.

local Assert = require("tests.support.Assert")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldApplicationRegistry = require("libs.hgss.src.field.FieldApplicationRegistry")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldPlayerModule = require("libs.hgss.src.actors.FieldPlayer")
local FieldPlayerVisual = require("libs.hgss.src.actors.FieldPlayerVisual")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldSessionModule = require("libs.hgss.src.field.FieldSession")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local FieldOverworldLifecycle = require("libs.hgss.src.field.FieldOverworldLifecycle")
local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local TilePermissions = require("tests.support.TilePermissions")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local S = require("gen4.script")
local Registry = require("libs.script.src.Registry")
local Composition = require("libs.script.src.Composition")
local TaskRegistry = require("libs.script.src.TaskRegistry")
local Scheduler = require("libs.script.src.Scheduler")
local MovementBarrierTask = require("libs.hgss.src.script.tasks.MovementBarrierTask")
local MovementTask = require("libs.hgss.src.script.tasks.MovementTask")
local WaitTicksTask = require("libs.script.src.tasks.WaitTicksTask")
local ScriptActorWorld = require("libs.hgss.src.script.ScriptActorWorld")
local FakeServices = require("tests.support.script.FakeServices")

local T = {}

function T.navigation_directional_query_distinguishes_a_standing_warp_from_a_step()
  local warp = { x = 4, z = 13, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  local player = {
    fieldX = 4,
    fieldZ = 13,
    surfaceId = 2,
    worldY = 0,
    facing = "north",
    resolveStep = function(_, direction)
      if direction == "east" then
        return { fieldX = 5, fieldZ = 13, surfaceId = 2 }
      end
      return nil
    end,
  }
  local session = setmetatable({
    player = player,
    playerAvatar = nil,
    currentMap = {
      mapId = 61,
      coordinateOrigin = { x = 0, z = 0 },
      collision = TilePermissions.new({ ["4:13"] = { behavior = MetatileBehavior.BEHAVIOR.WARP_EAST } }),
      fieldData = { events = { warps = { warp }, coordinates = {} } },
    },
    transition = { suppression = nil },
    navigationBoundary = nil,
    eventResolver = {
      resolveCoordinate = function()
        return nil
      end,
    },
    _tickScratch = { coordinateProbe = {} },
    _navigation = { goal = { kind = "tile", fieldX = 8, fieldZ = 13 } },
  }, FieldSessionModule)
  local query = session:_navigationQuery()
  Assert.isNil(query.resolveDirection("east"), "an unrelated standing warp owns the input before movement")

  session._navigation.goal = { kind = "entry", targetX = 4, targetZ = 13 }
  query = session:_navigationQuery()
  local standing = query.resolveDirection("east")
  Assert.equal(standing.kind, "trigger", "the live input path remains distinct from an ordinary step")
  Assert.equal(standing.fieldX, 4, "a standing warp outcome keeps its owning coordinate")
  Assert.equal(standing.fieldZ, 13, "a standing warp outcome does not assume a one-tile landing")
  Assert.isTrue(query.isLiveIntendedEntry("east", 4, 13), "the same gated input admits its intended standing entry")
end

---@class FieldSessionTest.Module : FieldSession
---@field FIXED_DT number
---@field FIXED_HZ number
---@field MAX_CATCH_UP_TICKS integer
---@field new fun(options: table): FieldSession
local FieldSession = {
  FIXED_DT = FieldSessionModule.FIXED_DT,
  FIXED_HZ = FieldSessionModule.FIXED_HZ,
  MAX_CATCH_UP_TICKS = FieldSessionModule.MAX_CATCH_UP_TICKS,
}
function FieldSession.new(options)
  return FieldSessionModule.new(options --[[@as FieldSessionOptions]])
end

---@class FieldSessionTest.PlayerModule : FieldPlayer
---@field WALK_STEP_TICKS integer
---@field new fun(options: table): FieldPlayer
local FieldPlayer = {
  WALK_STEP_TICKS = FieldPlayerModule.WALK_STEP_TICKS,
}
function FieldPlayer.new(options)
  return FieldPlayerModule.new(options --[[@as FieldPlayerOptions]])
end

-- Complete fakes for the collaborators FieldSession requires at
-- construction: an idle transition (never completes, never locks, never
-- starts a warp), an input that snapshots nothing, and a manager that steps
-- no actors.
local function idleTransition()
  return {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function()
      error("idle transition must never start a warp", 2)
    end,
  }
end

local function idleInput()
  return {
    snapshot = function()
      return {}
    end,
    uiSnapshot = function()
      return {}
    end,
    clearEdges = function() end,
  }
end

-- The application-host boundary the session steps: closed by default, with
-- the tick ownership and open/reopen surfaces the session calls.
local function applicationHostFake(overrides)
  local host = {
    active = false,
    openedTicks = {},
    reopenRequests = 0,
    updateCalls = 0,
    events = nil,
    activeWhileStepped = false,
  }
  function host:isActive()
    return self.active
  end
  function host:phase()
    return self.active and "application" or "closed"
  end
  function host:updateFixed(uiInput)
    self.updateCalls = self.updateCalls + 1
    self.events = uiInput
  end
  function host:requestOpen(tick)
    self.openedTicks[#self.openedTicks + 1] = tick
    self.active = true
    return true
  end
  function host:requestReopen()
    self.reopenRequests = self.reopenRequests + 1
  end
  function host:activeUiInput()
    return nil
  end
  function host:takeReopen(tick)
    if self.reopenRequests > 0 then
      self.reopenRequests = self.reopenRequests - 1
      self.openedTicks[#self.openedTicks + 1] = tick
      self.active = true
      return true
    end
    return false
  end
  for key, value in pairs(overrides or {}) do
    host[key] = value
  end
  return host
end

local function idleActors()
  return {
    beginFixedStep = function() end,
    step = function() end,
    cameraTargetId = function()
      return nil
    end,
  }
end

local function defaultPlayer()
  local stub = {
    fieldX = 4,
    fieldZ = 13,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    traversalMode = "walking",
    updateFixed = function()
      return false
    end,
    setTraversalMode = function(self, mode)
      assert(mode == "walking" or mode == "surfing", "traversal mode must be walking or surfing")
      self.traversalMode = mode
    end,
    cycling = false,
    setCycling = function(self, cycling)
      self.cycling = cycling
    end,
    stepDecision = function(_)
      return { kind = "step" }
    end,
    collisionCandidates = function(self)
      return { { fieldX = self.fieldX, fieldZ = self.fieldZ, surfaceId = self.surfaceId } }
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
    clearGesturePresentation = function() end,
    collapseRenderInterpolation = function() end,
  }
  function stub:presentationState()
    local locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
    return {
      locomotionActive = locomotionActive,
      gesturePose = nil,
      gestureTick = nil,
      gestureOffsetY = 0,
    }
  end
  function stub:presentationStateInto(out)
    out.locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
    out.gesturePose = nil
    out.gestureTick = nil
    out.gestureOffsetY = 0
    return out
  end
  return stub
end

-- Every collaborator the production runtime supplies is required at
-- construction; these defaults implement the full required interface so a
-- fixture overrides only the collaborators it exercises. The default map
-- carries empty warp events so a pressed direction reaches the warp check
-- safely.
local function baseOptions(overrides)
  local options = {
    versionId = "heartgold",
    currentMap = {
      mapId = 61,
      fieldData = { events = { warps = {} } },
      -- Mirrors the simulation-only aggregate: no presentation runtimes, so
      -- the map clock entry is a safe no-op.
      updateAnimated = function() end,
    },
    player = defaultPlayer(),
    camera = { updateFixed = function() end },
    transition = idleTransition(),
    actors = idleActors(),
    input = idleInput(),
    dialogue = {
      isModal = function()
        return false
      end,
    },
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
    menuHost = {
      isModal = function()
        return false
      end,
      advance = function() end,
    },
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
    applicationHost = applicationHostFake(),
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
    fieldEntranceIndicator = { updateFixed = function() end },
    eventResolver = {
      resolveCoordinate = function()
        return nil
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    eventState = { getVar = function() end, setFlag = function() end, clearTempFieldEventData = function() end },
  }
  for key, value in pairs(overrides) do
    rawset(options, key, value)
  end
  local scheduler = options.scriptScheduler
  options.actors.beginFixedStep = options.actors.beginFixedStep or function() end
  options.actors.takeCommittedSteps = options.actors.takeCommittedSteps or function()
    return nil
  end
  scheduler.autonomousActorsLocked = scheduler.autonomousActorsLocked or function()
    return false
  end
  scheduler.autonomousActorLocked = scheduler.autonomousActorLocked or function()
    return false
  end
  local player = options.player
  player.collisionCandidates = player.collisionCandidates
    or function(self)
      return { { fieldX = self.fieldX, fieldZ = self.fieldZ, surfaceId = self.surfaceId } }
    end
  player.collisionCandidatesInto = player.collisionCandidatesInto
    or function(self, out)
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
    end
  player.clearGesturePresentation = player.clearGesturePresentation or function() end
  player.presentationState = player.presentationState
    or function(self)
      local locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
      return {
        locomotionActive = locomotionActive,
        gesturePose = nil,
        gestureTick = nil,
        gestureOffsetY = 0,
      }
    end
  player.presentationStateInto = player.presentationStateInto
    or function(self, out)
      out.locomotionActive = self.motion == "walking" or self.motion == "turning" or self.motion == "jumping"
      out.gesturePose = nil
      out.gestureTick = nil
      out.gestureOffsetY = 0
      return out
    end
  player.takeCommittedTerrainSteps = player.takeCommittedTerrainSteps or function()
    return nil
  end
  player.takeSpinSlideEvents = player.takeSpinSlideEvents or function()
    return nil
  end
  player.takeInputMovementStart = player.takeInputMovementStart or function()
    return nil
  end
  player.playOutWallBump = player.playOutWallBump or function() end
  player.advanceTickMotion = player.advanceTickMotion or function()
    return false
  end
  player.isForcedMoving = player.isForcedMoving or function()
    return false
  end
  player.isIceForcedMoving = player.isIceForcedMoving or function()
    return false
  end
  player.stopAndFace = player.stopAndFace or function() end
  return options
end

local function fixedSession()
  local targets = {}
  local camera = {
    updateFixed = function(_, target)
      targets[#targets + 1] = { x = target.x, y = target.y, z = target.z }
    end,
  }
  local player = {
    worldX = 1.25,
    worldY = 2.5,
    worldZ = 3.75,
    updateFixed = function()
      return false
    end,
  }
  return FieldSession.new(baseOptions({ player = player, camera = camera })), targets
end

-- This fixture keeps the complete actor-step seam intact: a real manager owns
-- the ordinary actor, a real scheduler owns the lock query, and the session
-- composes the callback that joins them for one fixed tick. `options.behaviors`
-- keys tile behaviors by "fieldX:fieldZ"; `options.terrainEffects` receives the
-- session's published responses.
local function realActorStepSession(options)
  options = options or {}
  local behaviors = options.behaviors or {}
  local map = {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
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
    collision = {
      containsLocal = function(_, fieldX, fieldZ)
        return fieldX >= 0 and fieldX < 32 and fieldZ >= 0 and fieldZ < 32
      end,
      getLocal = function(_, fieldX, fieldZ)
        return { behavior = behaviors[fieldX .. ":" .. fieldZ] or 0 }
      end,
    },
    fieldData = {
      events = {
        objects = {
          {
            index = 0,
            objectEventId = 0,
            spriteId = 99,
            movementType = "look_north",
            type = 0,
            eventFlag = 0,
            scriptId = 0,
            facingDirection = "south",
            facingDirectionRaw = 1,
            param0 = 0,
            param1 = 0,
            param2 = 0,
            xRange = 0,
            yRange = 0,
            x = 2,
            z = 3,
            y = 0,
          },
        },
        background = {},
        warps = {},
        coordinates = {},
      },
    },
    mapSymbol = "test-map",
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    scene = {},
    cameraType = 0,
    release = function() end,
    updateAnimated = function() end,
  }
  local manager = FieldActorManager.new({
    assets = {
      knows = function(_, spriteId)
        return spriteId == 99
      end,
      acquire = function(_, spriteId)
        return { spriteId = spriteId, visual = FieldActorFixture.visual(spriteId), references = 1 }
      end,
      release = function() end,
    },
    policy = { variableSprites = { first = 101, last = 117, variableBase = 0x4020 } },
  })
  manager:enterMap(map, FieldEventState.new())

  local scheduler = Scheduler.new({ services = {}, taskRegistry = TaskRegistry.new() })
  local lockQueries = {}
  local schedulerLockQuery = scheduler.autonomousActorLocked
  function scheduler:autonomousActorLocked(actorId)
    lockQueries[#lockQueries + 1] = actorId
    return schedulerLockQuery(self, actorId)
  end

  local session = FieldSession.new(baseOptions({
    currentMap = map,
    actors = manager,
    scriptScheduler = scheduler,
    terrainEffects = options.terrainEffects,
  }))
  return session, manager, lockQueries
end

function T.real_field_session_actor_step_passes_the_stable_id_to_the_scheduler()
  local session, manager, lockQueries = realActorStepSession()
  local ok, err = pcall(function()
    session:updateFixed({})
  end)
  Assert.isTrue(ok, "a real actor step must not fail the scheduler lock query: " .. tostring(err))
  Assert.deepEqual(lockQueries, { "map:61:object:0" }, "the scheduler must receive the manager actor's stable ID")
  manager:dispose()
end

function T.field_session_captures_actor_baselines_before_scheduler_mutation()
  local session, manager = realActorStepSession()
  local actorId = "map:61:object:0"
  local actor = assert(manager:getById(actorId))
  local start = actor:renderPosition(1)
  manager:beginScriptedAction(actorId, { action = "walk", direction = "east", speed = "normal" })

  local scheduler = session.scriptScheduler
  local schedulerStep = scheduler.step
  scheduler.step = function(self, tick, input)
    manager:advanceScriptedAction(actorId, 1, 8)
    return schedulerStep(self, tick, input)
  end
  session:updateFixed({})

  local current = actor:renderPosition(1)
  local previous = actor:renderPosition(0)
  local midpoint = actor:renderPosition(0.5)
  Assert.isTrue(current.x ~= start.x, "scheduler movement changes the actor's world position")
  Assert.equal(previous.x, start.x, "FieldSession captures the actor baseline before scheduler motion")
  Assert.equal(midpoint.x, (start.x + current.x) / 2, "the composed field tick exposes a scripted midpoint")
  Assert.equal(midpoint.z, (start.z + current.z) / 2, "the composed field tick keeps the other axis stable")
  manager:dispose()
end

-- Every map object's committed step publishes that object's own source terrain
-- response at its own tile, exactly once, so an object walking into grass
-- rustles it. An invisible object spawns no presentation response (the source
-- hides its billboard), and an in-flight step never publishes early.
function T.committed_actor_steps_publish_their_own_terrain_response()
  local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
  local emitted = {}
  local terrainEffects = {
    updateFixed = function() end,
    emitAll = function(_, responses)
      for _, response in ipairs(responses) do
        emitted[#emitted + 1] = response
      end
    end,
  }
  local session, manager = realActorStepSession({
    behaviors = {
      ["2:3"] = MetatileBehavior.BEHAVIOR.TALL_GRASS,
      ["3:3"] = MetatileBehavior.BEHAVIOR.TALL_GRASS,
    },
    terrainEffects = terrainEffects,
  })
  local actorId = "map:61:object:0"
  local scheduler = session.scriptScheduler
  local schedulerStep = scheduler.step
  local pending, progress = nil, 0
  scheduler.step = function(self, tick, input)
    if pending ~= nil then
      progress = progress + 1
      manager:advanceScriptedAction(actorId, progress, FieldPlayerModule.WALK_STEP_TICKS)
      if progress == FieldPlayerModule.WALK_STEP_TICKS then
        manager:commitScriptedAction(actorId)
        pending = nil
      end
    end
    return schedulerStep(self, tick, input)
  end
  local function walk(direction)
    manager:beginScriptedAction(actorId, { action = "walk", direction = direction, speed = "normal" })
    pending, progress = direction, 0
  end
  local function runTicks(count)
    for _ = 1, count do
      session:updateFixed({})
    end
  end

  walk("east")
  runTicks(FieldPlayerModule.WALK_STEP_TICKS - 1)
  Assert.equal(#emitted, 0, "an in-flight step publishes no response")
  runTicks(1)
  Assert.equal(#emitted, 1, "the committed step publishes its own grass response")
  Assert.equal(emitted[1].kind, "tall_grass")
  Assert.equal(emitted[1].fieldX, 3, "the response anchors the object's committed tile")
  Assert.equal(emitted[1].fieldZ, 3)
  Assert.equal(emitted[1].ownerKey, actorId, "the stepping object owns its response")
  runTicks(2)
  Assert.equal(#emitted, 1, "the published step is never repeated")

  manager:hide(actorId)
  walk("west")
  runTicks(FieldPlayerModule.WALK_STEP_TICKS)
  Assert.equal(#emitted, 1, "an invisible object spawns no presentation response")
  manager:dispose()
end

function T.fixed_tick_runs_the_major_arbitration_phases_in_order()
  local order = {}
  local function mark(phase)
    order[#order + 1] = phase
  end

  local options = baseOptions({
    terrainEffects = {
      updateFixed = function()
        mark("terrain")
      end,
    },
    transition = {
      phase = "idle",
      locked = false,
      updateFixed = function()
        mark("transition")
      end,
      start = function()
        mark("transition-start")
      end,
    },
    currentMap = {
      mapId = 61,
      fieldData = { events = { warps = {}, background = {}, coordinates = {} } },
      updateAnimated = function()
        mark("map-animation")
      end,
    },
    applicationHost = {
      isActive = function()
        mark("application-check")
        return false
      end,
      updateFixed = function()
        mark("application-update")
      end,
      requestOpen = function()
        mark("application-open")
      end,
      takeReopen = function()
        mark("application-reopen")
        return false
      end,
    },
    dialogue = {
      isModal = function()
        mark("dialogue-check")
        return false
      end,
    },
    scriptScheduler = {
      playerMovementLocked = function()
        mark("script-lock-check")
        return false
      end,
      foregroundTrigger = function()
        return nil
      end,
      step = function()
        mark("script-step")
      end,
    },
    menuHost = {
      isModal = function()
        mark("menu-check")
        return false
      end,
      advance = function()
        mark("menu-step")
      end,
    },
    contextChoice = {
      isActive = function()
        mark("context-check")
        return false
      end,
    },
    actors = {
      cameraTargetId = function()
        return nil
      end,
      step = function()
        mark("actors")
      end,
    },
    interactions = {
      resolve = function()
        mark("interaction")
      end,
    },
    player = {
      fieldX = 4,
      fieldZ = 13,
      worldX = 0,
      worldY = 0,
      worldZ = 0,
      surfaceId = 0,
      facing = "south",
      motion = "idle",
      updateFixed = function()
        mark("player")
      end,
      collapseRenderInterpolation = function() end,
    },
    playerVisual = {
      updateFixed = function()
        mark("player-visual")
      end,
    },
    camera = {
      updateFixed = function()
        mark("camera")
      end,
      collapseRenderInterpolation = function() end,
    },
    fieldEntranceIndicator = {
      updateFixed = function()
        mark("tick-advance")
      end,
    },
  })
  local session = FieldSession.new(options)
  session:updateFixed({ actionPressed = true })

  local positions = {}
  for index, phase in ipairs(order) do
    positions[phase] = positions[phase] or index
  end
  local function before(first, second)
    Assert.isTrue(
      positions[first] < positions[second],
      first .. " must run before " .. second .. "; observed arbitration order was not preserved"
    )
  end

  before("terrain", "transition")
  before("transition", "application-check")
  before("application-check", "dialogue-check")
  before("dialogue-check", "map-animation")
  before("map-animation", "script-step")
  before("script-step", "actors")
  before("actors", "interaction")
  before("interaction", "player")
  before("player", "player-visual")
  before("player-visual", "camera")
  before("camera", "tick-advance")
  Assert.equal(session.tick, 1)
end

function T.actor_only_construction_is_rejected()
  local actor = { worldX = 1.25, worldY = 2.5, worldZ = 3.75 }
  local camera = { updateFixed = function() end }
  -- Intentional: the obsolete actor-only options shape must be rejected by the
  -- constructor's required-player contract.
  local options = {
    versionId = "heartgold",
    currentMap = { mapId = 61 },
    actor = actor,
    camera = camera,
  }
  ---@cast options FieldSessionOptions
  local ok, err = pcall(FieldSession.new, options)
  Assert.isFalse(ok, "a session must require the player, not fall back to an actor option: " .. tostring(err))
end

function T.player_is_used_as_the_session_player()
  local player = {
    worldX = 1.25,
    worldY = 2.5,
    worldZ = 3.75,
    updateFixed = function() end,
  }
  local camera = { updateFixed = function() end }
  local s = FieldSession.new(baseOptions({ player = player, camera = camera }))
  Assert.equal(s.player, player)
  Assert.deepEqual(s:actorTarget(), { x = 1.25, y = 2.5, z = 3.75 })
end

-- The transition, input, and actor manager are tick-path collaborators every
-- production session supplies; construction must require them instead of
-- letting a session run with half its tick machinery missing. The dialogue,
-- script scheduler/client, menu host, context choice, and interaction
-- resolver complete the production composition set and are required the same
-- way.
function T.required_collaborators_are_validated_at_construction()
  local required = {
    "versionId",
    "currentMap",
    "player",
    "camera",
    "transition",
    "actors",
    "input",
    "dialogue",
    "scriptScheduler",
    "scriptClient",
    "menuHost",
    "contextChoice",
    "signpost",
    "applicationHost",
    "interactions",
  }
  for _, missing in ipairs(required) do
    local partial = baseOptions({})
    partial[missing] = nil
    local ok, err = pcall(FieldSession.new, partial)
    Assert.isFalse(ok, "a session must require " .. missing .. ": " .. tostring(err))
  end
end

-- The session calls required collaborator operations unconditionally on its
-- tick paths, so a collaborator missing one of those methods is the same
-- composition fault as a missing collaborator.
function T.required_collaborator_methods_are_validated_at_construction()
  local cases = {
    { key = "transition", method = "start", label = "transition.start" },
    { key = "dialogue", method = "isModal", label = "dialogue.isModal" },
    { key = "currentMap", method = "updateAnimated", label = "currentMap.updateAnimated" },
    { key = "signpost", method = "isModal", label = "signpost.isModal" },
    { key = "applicationHost", method = "isActive", label = "applicationHost.isActive" },
    { key = "applicationHost", method = "updateFixed", label = "applicationHost.updateFixed" },
    { key = "applicationHost", method = "requestOpen", label = "applicationHost.requestOpen" },
    { key = "applicationHost", method = "takeReopen", label = "applicationHost.takeReopen" },
  }
  for _, case in ipairs(cases) do
    local options = baseOptions({})
    options[case.key][case.method] = nil
    local ok, err = pcall(FieldSession.new, options)
    Assert.isFalse(ok, "a session must require " .. case.label .. ": " .. tostring(err))
  end
end

-- A session with an audio collaborator requires the field-policy method it
-- actually invokes at construction. The save gate never consults a
-- save-stability predicate (transient audio is discarded on load and the
-- restored wait tasks complete against the fresh service), so a collaborator
-- that only provides field-policy work is complete. A session without audio
-- has no audio collaborator at all. The session must never require a separate
-- sound-frame method: FieldRuntime composes the post-field semantic audio
-- source-frame stage after each fixed field tick.
function T.audio_collaborator_requires_field_policy_and_effect_playback()
  local complete = { updateField = function() end, play = function() end }
  Assert.notNil(FieldSession.new(baseOptions({ audio = complete })))
  local ok, err = pcall(FieldSession.new, baseOptions({ audio = {} }))
  Assert.isFalse(ok, "a session with audio must require audio.updateField: " .. tostring(err))
  local missingPlay, missingPlayErr = pcall(
    FieldSession.new,
    baseOptions({
      audio = { updateField = function() end },
    })
  )
  Assert.isFalse(missingPlay, "a session with audio must require audio.play: " .. tostring(missingPlayErr))
  Assert.notNil(FieldSession.new(baseOptions({})))
end

function T.session_requires_player_presentation_state()
  local playerWithoutPresentation = {
    fieldX = 4,
    fieldZ = 13,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    updateFixed = function()
      return false
    end,
    collisionCandidates = function(self)
      return { { fieldX = self.fieldX, fieldZ = self.fieldZ, surfaceId = self.surfaceId } }
    end,
  }
  local options = {
    versionId = "heartgold",
    currentMap = { mapId = 61, fieldData = { events = { warps = {} } }, updateAnimated = function() end },
    player = playerWithoutPresentation,
    camera = { updateFixed = function() end },
    transition = { phase = "idle", locked = false, updateFixed = function() end, start = function() end },
    actors = {
      step = function() end,
      cameraTargetId = function()
        return nil
      end,
    },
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
    scriptScheduler = {
      step = function() end,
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
    menuHost = {
      isModal = function()
        return false
      end,
      advance = function() end,
    },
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
      takeReopen = function()
        return false
      end,
    },
    interactions = {
      resolve = function()
        return nil
      end,
    },
    fieldEntranceIndicator = { updateFixed = function() end },
    eventResolver = {
      resolveCoordinate = function()
        return nil
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    eventState = { getVar = function() end, setFlag = function() end },
  }
  local ok, err = pcall(FieldSession.new, options)
  Assert.isFalse(ok, "session must require player presentationState: " .. tostring(err))
end

function T.camera_follows_the_player_xyz_each_fixed_tick()
  local s, targets = fixedSession()
  s:updateFixed()
  Assert.deepEqual(targets[1], { x = 1.25, y = 2.5, z = 3.75 })
end

function T.absent_overworld_keeps_scripts_running_and_suspends_actor_activity()
  local lifecycle = FieldOverworldLifecycle.new()
  lifecycle:requestLeave()
  local scriptTicks, actorSteps = 0, 0
  local options = baseOptions({
    overworld = lifecycle,
    scriptScheduler = {
      step = function()
        scriptTicks = scriptTicks + 1
      end,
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
    actors = {
      cameraTargetId = function()
        return nil
      end,
      beginFixedStep = function() end,
      step = function()
        actorSteps = actorSteps + 1
      end,
      finishFixedStep = function() end,
    },
  })
  local session = FieldSession.new(options)
  session:updateFixed({})
  Assert.equal(lifecycle:phase(), "absent")
  Assert.equal(scriptTicks, 1, "script scheduler continues while overworld is absent")
  Assert.equal(actorSteps, 0, "autonomous actors stay suspended")
end

function T.map_init_claims_the_tick_before_scheduler_and_player_input()
  local order = {}
  local controller = {
    evaluate = function(_, tick)
      order[#order + 1] = "init:" .. tick
      return true
    end,
  }
  local scheduler = {
    step = function()
      order[#order + 1] = "scheduler"
    end,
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
  }
  local input = idleInput()
  input.snapshot = function()
    return { pressedDirection = "south" }
  end
  local player = defaultPlayer()
  player.updateFixed = function()
    order[#order + 1] = "player"
    return false
  end
  local session = FieldSession.new(baseOptions({
    initController = controller,
    scriptScheduler = scheduler,
    input = input,
    player = player,
  }))

  session:updateFixed()

  Assert.deepEqual(order, { "init:1" })
end

function T.map_lifecycle_events_are_queued_and_drained_before_frame_checks()
  local order = {}
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle == "on_transition" or lifecycle == "on_load" or lifecycle == "on_resume"
    end,
    startLifecycle = function(_, lifecycle, tick)
      order[#order + 1] = lifecycle .. ":" .. tick
      return true
    end,
    isLifecycleSettled = function()
      return true
    end,
    evaluateFrame = function(_, tick)
      order[#order + 1] = "frame:" .. tick
      return true
    end,
  }
  local scheduler = {
    busy = false,
    step = function(self)
      order[#order + 1] = "scheduler"
      self.busy = false
    end,
    playerInputLocked = function(self)
      return self.busy
    end,
    playerInputOwned = function(self)
      return self.busy
    end,
    foregroundEnvironmentId = function(self)
      return self.busy and "foreground" or nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local s = FieldSession.new(baseOptions({
    initController = controller,
    scriptScheduler = scheduler,
    autoAcknowledgePresentation = true,
    enterMapActors = function()
      order[#order + 1] = "actors"
    end,
  }))
  s:beginMapEntry()
  for _ = 1, 9 do
    s:updateFixed()
  end
  Assert.deepEqual(order, {
    "on_transition:1",
    "actors",
    "on_load:4",
    "on_resume:7",
    "scheduler",
    "frame:9",
  })
end

function T.map_entry_lifecycle_has_a_dedicated_session_owner()
  local session = FieldSession.new(baseOptions({
    initController = {
      hasLifecycle = function()
        return false
      end,
      startLifecycle = function()
        return false
      end,
    },
  }))

  Assert.notNil(session.mapEntryController, "map-entry phase state must have one explicit owner")
  Assert.equal(type(session.mapEntryController.advance), "function")
  Assert.equal(type(session.mapEntryController.begin), "function")
end

function T.destination_presentability_is_monotonic_through_map_entry()
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle == "on_transition" or lifecycle == "on_load" or lifecycle == "on_resume"
    end,
    startLifecycle = function()
      return true
    end,
    isLifecycleSettled = function()
      return true
    end,
  }
  local s = FieldSession.new(baseOptions({
    initController = controller,
    autoAcknowledgePresentation = false,
  }))

  s:beginMapEntry()
  Assert.isFalse(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.equal(s.mapEntryController:currentStage(), "transition_running")
  Assert.isFalse(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.equal(s.mapEntryController:currentStage(), "actors")
  Assert.isFalse(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.equal(s.mapEntryController:currentStage(), "load")
  Assert.isFalse(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.equal(s.mapEntryController:currentStage(), "load_running")
  Assert.isFalse(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.equal(s.mapEntryController:currentStage(), "await_presentation")
  Assert.isTrue(s:destinationWorldPresentable())

  s:acknowledgeDestinationPresentation()
  Assert.equal(s.mapEntryController:currentStage(), "resume")
  Assert.isTrue(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.equal(s.mapEntryController:currentStage(), "resume_running")
  Assert.isTrue(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.equal(s.mapEntryController:currentStage(), "ready")
  Assert.isTrue(s:destinationWorldPresentable())
  s:updateFixed({})
  Assert.isNil(s.mapEntryController:currentStage())
  Assert.isTrue(s:destinationWorldPresentable())
end

function T.blocked_lifecycle_stays_at_head_until_foreground_is_free()
  local starts = {}
  local scheduler = {
    busy = true,
    step = function() end,
    playerInputLocked = function(self)
      return self.busy
    end,
    playerInputOwned = function(self)
      return self.busy
    end,
    foregroundEnvironmentId = function(self)
      return self.busy and "busy" or nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle == "on_transition"
    end,
    startLifecycle = function(_, lifecycle, tick)
      starts[#starts + 1] = { lifecycle = lifecycle, tick = tick }
      return not scheduler.busy
    end,
    isLifecycleSettled = function()
      return not scheduler.busy
    end,
    evaluateFrame = function()
      error("frame lifecycle overtook pending work")
    end,
  }
  local s = FieldSession.new(baseOptions({ initController = controller, scriptScheduler = scheduler }))
  s:beginMapEntry()
  s:updateFixed({})
  Assert.deepEqual(starts, {})
  scheduler.busy = false
  s:updateFixed({})
  s:updateFixed({})
  Assert.deepEqual(starts, { { lifecycle = "on_transition", tick = 2 } })
end

function T.lifecycle_start_retry_keeps_the_entry_stage_pending()
  local starts = 0
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle == "on_transition"
    end,
    startLifecycle = function()
      starts = starts + 1
      return starts > 1
    end,
  }
  local entered = 0
  local s = FieldSession.new(baseOptions({
    initController = controller,
    enterMapActors = function()
      entered = entered + 1
    end,
  }))
  s:beginMapEntry()
  s:updateFixed({})
  Assert.equal(starts, 1)
  Assert.equal(entered, 0)
  Assert.equal(s.mapEntryController:currentStage(), "transition")
  s:updateFixed({})
  Assert.equal(starts, 2)
  Assert.equal(s.mapEntryController:currentStage(), "transition_running")
  Assert.equal(entered, 0)
end

function T.absent_lifecycle_falls_through_and_each_start_consumes_a_tick()
  local starts = {}
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle ~= "on_transition"
    end,
    startLifecycle = function(_, lifecycle, tick)
      starts[#starts + 1] = { lifecycle = lifecycle, tick = tick }
      return true
    end,
    evaluateFrame = function(_, tick)
      starts[#starts + 1] = { lifecycle = "frame", tick = tick }
      return true
    end,
  }
  local s = FieldSession.new(baseOptions({ initController = controller }))
  s:beginMapEntry()
  s:updateFixed({})
  Assert.deepEqual(starts, {})
  s:updateFixed({})
  s:updateFixed({})
  Assert.deepEqual(starts, { { lifecycle = "on_load", tick = 3 } })
end

function T.child_resume_appends_without_resetting_map_entry_queue()
  local s = FieldSession.new(baseOptions({
    initController = {
      hasLifecycle = function()
        return false
      end,
      startLifecycle = function()
        return false
      end,
    },
  }))
  s:onChildApplicationResume()
  Assert.isTrue(s.childResumePending)
end

function T.new_map_entry_discards_previous_generation_requests()
  local s = FieldSession.new(baseOptions({
    initController = {
      hasLifecycle = function()
        return true
      end,
      startLifecycle = function()
        return true
      end,
    },
  }))
  s:beginMapEntry()
  s:beginMapEntry()
  Assert.equal(s.mapEntryController:currentStage(), "transition")
end

function T.distinct_resume_requests_execute_separately()
  local starts = 0
  local s = FieldSession.new(baseOptions({
    initController = {
      hasLifecycle = function(_, lifecycle)
        return lifecycle == "on_resume"
      end,
      startLifecycle = function(_, lifecycle)
        Assert.equal(lifecycle, "on_resume")
        starts = starts + 1
        return true
      end,
    },
  }))
  s:onChildApplicationResume()
  s:onChildApplicationResume()
  s:updateFixed({})
  s:updateFixed({})
  Assert.equal(starts, 1)
end

function T.battle_return_load_runs_once_only_while_engaging_a_static()
  local engaging = false
  local settled = true
  local starts = {}
  local s = FieldSession.new(baseOptions({
    eventState = {
      getVar = function() end,
      setFlag = function() end,
      clearTempFieldEventData = function() end,
      isFlagSet = function()
        return engaging
      end,
    },
    initController = {
      hasLifecycle = function(_, lifecycle)
        return lifecycle == "on_load"
      end,
      startLifecycle = function(_, lifecycle, tick)
        starts[#starts + 1] = { lifecycle = lifecycle, tick = tick }
        settled = false
        return true
      end,
      isLifecycleSettled = function()
        return settled
      end,
    },
  }))
  Assert.isTrue(s:advanceBattleReturnInit(), "an ordinary battle return owes no load")
  Assert.deepEqual(starts, {}, "no load starts while no static is engaging")
  engaging = true
  s.tick = 41
  Assert.isFalse(s:advanceBattleReturnInit(), "the return waits for its load lifecycle")
  Assert.deepEqual(starts, { { lifecycle = "on_load", tick = 42 } }, "the load starts once at the next tick")
  Assert.isFalse(s:advanceBattleReturnInit(), "polling while unsettled does not restart the load")
  Assert.equal(#starts, 1)
  settled = true
  Assert.isTrue(s:advanceBattleReturnInit(), "the return settles once the load completes")
  engaging = false -- the load script itself clears the engaging flag
  Assert.isTrue(s:advanceBattleReturnInit(), "the cleared flag owes nothing on later polls")
  Assert.equal(#starts, 1)
  engaging = true
  Assert.isFalse(s:advanceBattleReturnInit(), "a later static battle return owes its load again")
  Assert.equal(#starts, 2)
end

-- Retail FieldMap_Init runs its on-resume script on every return to the
-- field, before the suspended script resumes: a map whose on-resume swaps
-- a battled trainer for its post-battle stand-in depends on that ordering,
-- so the battle return owes the resume lifecycle even with no static
-- encounter engaging, and only settles once it completes.
function T.battle_return_runs_on_resume_once_before_settling()
  local settled = true
  local starts = {}
  local s = FieldSession.new(baseOptions({
    eventState = {
      getVar = function() end,
      setFlag = function() end,
      clearTempFieldEventData = function() end,
      isFlagSet = function()
        return false
      end,
    },
    initController = {
      hasLifecycle = function(_, lifecycle)
        return lifecycle == "on_resume"
      end,
      startLifecycle = function(_, lifecycle, tick)
        starts[#starts + 1] = { lifecycle = lifecycle, tick = tick }
        settled = false
        return true
      end,
      isLifecycleSettled = function()
        return settled
      end,
    },
  }))
  s.tick = 41
  Assert.isFalse(s:advanceBattleReturnInit(), "the return waits for its resume lifecycle")
  Assert.deepEqual(starts, { { lifecycle = "on_resume", tick = 42 } }, "the resume starts once at the next tick")
  Assert.isFalse(s:advanceBattleReturnInit(), "polling while unsettled does not restart the resume")
  Assert.equal(#starts, 1)
  settled = true
  Assert.isTrue(s:advanceBattleReturnInit(), "the return settles once the resume completes")
  Assert.isFalse(s:advanceBattleReturnInit(), "a later battle return owes its resume again")
  Assert.deepEqual(starts[2], { lifecycle = "on_resume", tick = 42 }, "the second return runs the resume again")
end

-- When a static encounter's load is owed, the resume still runs after it:
-- the load settles first (and clears the engaging flag), then the resume
-- starts, and the return settles only once the resume completes.
function T.battle_return_runs_resume_after_the_engaging_load()
  local engaging = true
  local settled = true
  local starts = {}
  local s = FieldSession.new(baseOptions({
    eventState = {
      getVar = function() end,
      setFlag = function() end,
      clearTempFieldEventData = function() end,
      isFlagSet = function()
        return engaging
      end,
    },
    initController = {
      hasLifecycle = function()
        return true
      end,
      startLifecycle = function(_, lifecycle, tick)
        starts[#starts + 1] = { lifecycle = lifecycle, tick = tick }
        settled = false
        return true
      end,
      isLifecycleSettled = function()
        return settled
      end,
    },
  }))
  s.tick = 41
  Assert.isFalse(s:advanceBattleReturnInit(), "the return waits for its load lifecycle")
  Assert.deepEqual(starts, { { lifecycle = "on_load", tick = 42 } }, "the load runs first")
  settled = true
  engaging = false -- the load script itself clears the engaging flag
  Assert.isFalse(s:advanceBattleReturnInit(), "the return then waits for its resume lifecycle")
  Assert.deepEqual(starts[2], { lifecycle = "on_resume", tick = 42 }, "the resume runs after the load")
  settled = true
  Assert.isTrue(s:advanceBattleReturnInit(), "the return settles once the resume completes")
  Assert.equal(#starts, 2)
end

function T.child_resume_without_lifecycle_still_arbitrates_the_menu_edge()
  local host = applicationHostFake()
  local input = idleInput()
  input.snapshot = function()
    return { menuPressed = true }
  end
  local s = FieldSession.new(baseOptions({
    initController = {
      hasLifecycle = function()
        return false
      end,
      startLifecycle = function()
        return false
      end,
    },
    input = input,
    applicationHost = host,
  }))
  s:onChildApplicationResume()
  Assert.isTrue(s.childResumePending)
  s:updateFixed()
  Assert.isFalse(s.childResumePending, "the resume flag clears on the return-to-field tick")
  Assert.deepEqual(
    host.openedTicks,
    { 1 },
    "without an on_resume lifecycle the resume tick must reach menu arbitration"
  )
end

function T.completed_transition_holds_the_arrival_tile_for_autosave()
  local updates = 0
  local player = {
    fieldX = 4,
    fieldZ = 14,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    updateFixed = function()
      updates = updates + 1
    end,
    collapseRenderInterpolation = function() end,
  }
  local transition = {
    phase = "fade_in",
    locked = true,
    updateFixed = function(self)
      self.phase, self.locked = "idle", false
      self.completed = { destinationMapId = 61 }
    end,
    start = function()
      error("a completing transition never starts a warp", 2)
    end,
  }
  local map = { mapId = 61, cameraType = 4, updateAnimated = function() end }
  local camera = { updateFixed = function() end }
  local s = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
  }))
  s:updateFixed({ heldDirection = "south" })
  Assert.equal(updates, 0)
  Assert.equal(player.fieldZ, 14)
  Assert.notNil(transition.completed)
end

-- Running Shoes gating: the session asks the player to run only when B is
-- held, the progression owns the shoes, and the avatar is in its walking
-- state (cycling and surfing never run).
local function runSession(overrides)
  local runs = {}
  local player = defaultPlayer()
  player.updateFixed = function(_, _, run)
    runs[#runs + 1] = run
    return false
  end
  local options = baseOptions({ player = player })
  options.progression = {
    hasRunningShoes = function()
      return overrides.shoes
    end,
    runningShoesLock = function()
      return overrides.lock == true
    end,
  }
  if overrides.avatar then
    options.playerAvatar = {
      updateFixed = function() end,
      durableState = function()
        return overrides.avatar
      end,
      visualState = function()
        return overrides.avatar
      end,
    }
  end
  local session = FieldSession.new(options)
  session:updateFixed({ heldDirection = "south", cancelDown = overrides.held })
  return runs[1]
end

function T.held_cancel_runs_only_with_the_shoes_on_a_walking_avatar()
  Assert.equal(runSession({ shoes = true, held = true, avatar = "walking" }), true)
  Assert.equal(runSession({ shoes = true, held = true }), true, "no avatar owner means ordinary walking physics")
  Assert.equal(runSession({ shoes = false, held = true, avatar = "walking" }), false, "no shoes, no run")
  Assert.equal(runSession({ shoes = true, held = false, avatar = "walking" }), false, "B must be held")
  Assert.equal(runSession({ shoes = true, held = true, avatar = "cycling" }), false)
  Assert.equal(runSession({ shoes = true, held = true, avatar = "surfing" }), false)
end

-- The Start Menu lock holds B for the player (retail ORs B into the held
-- keys), but only with the shoes on a walking avatar.
-- The idle player rides the bike exactly while the avatar's durable state
-- is cycling.
function T.an_idle_player_rides_while_the_avatar_cycles()
  for _, case in ipairs({ { avatar = "cycling", cycling = true }, { avatar = "walking", cycling = false } }) do
    local player = defaultPlayer()
    local options = baseOptions({ player = player })
    options.playerAvatar = {
      updateFixed = function() end,
      durableState = function()
        return case.avatar
      end,
      visualState = function()
        return case.avatar
      end,
    }
    FieldSession.new(options):updateFixed({})
    Assert.equal(player.cycling, case.cycling, case.avatar)
  end
end

function T.running_shoes_lock_runs_without_holding_cancel()
  Assert.equal(runSession({ shoes = true, lock = true, held = false, avatar = "walking" }), true)
  Assert.equal(runSession({ shoes = false, lock = true, held = false, avatar = "walking" }), false)
  Assert.equal(runSession({ shoes = true, lock = true, held = false, avatar = "cycling" }), false)
end

function T.script_completion_consumes_its_final_action_edge()
  local resolved = 0
  local locked = true
  local scheduler = {
    step = function()
      locked = false
    end,
    playerInputLocked = function()
      return locked
    end,
    playerInputOwned = function()
      return locked
    end,
    foregroundEnvironmentId = function()
      return locked and "foreground" or nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local player = {
    fieldX = 0,
    fieldZ = 0,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    motion = "idle",
    collapseRenderInterpolation = function() end,
    updateFixed = function() end,
  }
  local map = { mapId = 61, updateAnimated = function() end } --[[@as any]]
  local camera = { updateFixed = function() end } --[[@as any]]
  local interactions = {
    resolve = function()
      resolved = resolved + 1
    end,
  } --[[@as FieldSession.Interactions]]
  local client = {
    consume = function()
      error("the script client must not be reached while the scheduler owns the tick", 2)
    end,
  }
  local s = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    scriptScheduler = scheduler,
    interactions = interactions,
    scriptClient = client,
  }))
  s:updateFixed({ actionPressed = true })
  Assert.equal(resolved, 0)
end

-- The Action edge's interaction snapshot carries the facts the metatile
-- script order needs: the avatar surfing state, and Surf permission (Fog
-- badge plus a party mon knowing Surf).
function T.action_snapshot_carries_the_surfing_state_and_surf_permission()
  local function snapshotFor(avatarState, hasBadge, knowsSurf)
    local captured
    local player = defaultPlayer()
    player.facing = "north"
    local options = baseOptions({
      player = player,
      interactions = {
        resolve = function(_, snapshot)
          captured = snapshot
          return nil
        end,
      },
      partyKnowsMove = function(move)
        Assert.equal(move, "SURF", "party move knowledge uses the mon catalog's move key")
        return knowsSurf
      end,
    })
    options.progression = {
      hasRunningShoes = function()
        return false
      end,
      runningShoesLock = function()
        return false
      end,
      hasBadge = function(_, key)
        Assert.equal(key, "fog")
        return hasBadge
      end,
    }
    options.playerAvatar = {
      updateFixed = function() end,
      durableState = function()
        return avatarState
      end,
      visualState = function()
        return avatarState
      end,
    }
    FieldSession.new(options):updateFixed({ actionPressed = true })
    return captured
  end
  local walking = snapshotFor("walking", true, true)
  Assert.isFalse(walking.surfing)
  Assert.isTrue(walking.surfAllowed)
  Assert.isFalse(snapshotFor("walking", false, true).surfAllowed, "no badge refuses Surf")
  Assert.isFalse(snapshotFor("walking", true, false).surfAllowed, "no Surf mon refuses Surf")
  Assert.isTrue(snapshotFor("surfing", true, true).surfing)
end

-- The input snapshot vocabulary is actionPressed/cancelPressed; the
-- While a runtime-owned application script (field-move entries and their menu
-- scripts) owns the foreground, held and pressed directions never reach the
-- player's ordinary stepping: the warp and traversal sequences drive facing
-- and scripted motion themselves, and live steps would flap the avatar
-- between turn frames and scripted facings. Button edges stay live for the
-- scripts' own waits, and scripted motion still advances through the normal
-- stepping path.
local function applicationHoldSession(recorded)
  local player = defaultPlayer()
  player.updateFixed = function(_, input)
    recorded[#recorded + 1] = {
      pressedDirection = input.pressedDirection,
      heldDirection = input.heldDirection,
    }
    return false
  end
  local scheduler = {
    step = function() end,
    playerInputLocked = function()
      return false
    end,
    playerInputOwned = function()
      return false
    end,
    foregroundEnvironmentId = function()
      return "env-application"
    end,
    foregroundTrigger = function()
      return { type = "application", scriptId = "runtime.field_move_entry" }
    end,
  }
  return FieldSession.new(baseOptions({ player = player, scriptScheduler = scheduler }))
end

function T.application_foreground_holds_held_directions_out_of_player_steps()
  local recorded = {}
  local session = applicationHoldSession(recorded)
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.isTrue(#recorded > 0, "the player must still step while an application script runs")
  for _, input in ipairs(recorded) do
    Assert.isNil(input.pressedDirection, "pressed directions must not reach the player under an application foreground")
    Assert.isNil(input.heldDirection, "held directions must not reach the player under an application foreground")
  end
end

function T.non_application_foreground_leaves_held_directions_alone()
  local recorded = {}
  local player = defaultPlayer()
  player.updateFixed = function(_, input)
    recorded[#recorded + 1] = {
      pressedDirection = input.pressedDirection,
      heldDirection = input.heldDirection,
    }
    return false
  end
  local scheduler = {
    step = function() end,
    playerInputLocked = function()
      return false
    end,
    playerInputOwned = function()
      return false
    end,
    foregroundEnvironmentId = function()
      return "env-interaction"
    end,
    foregroundTrigger = function()
      return { type = "field_interaction" }
    end,
  }
  local session = FieldSession.new(baseOptions({ player = player, scriptScheduler = scheduler }))
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.isTrue(#recorded > 0, "the player must step")
  Assert.equal(recorded[#recorded].heldDirection, "east", "other foreground origins keep live directions")
end

-- scheduler receives edges only through that vocabulary. Snapshot properties
-- outside it are ignored -- the scheduler's own step-input vocabulary
-- (pressedAction/pressedCancel) is a separate contract.
function T.scheduler_edges_come_only_from_current_snapshot_properties()
  local received
  local scheduler = {
    step = function(_, _, snapshot)
      received = snapshot
    end,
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
  }
  local s = FieldSession.new(baseOptions({ scriptScheduler = scheduler }))
  s:updateFixed({ pressedAction = true, pressedCancel = true })
  Assert.isNil(received.pressedAction, "snapshot pressedAction is not scheduler input")
  Assert.isNil(received.pressedCancel, "snapshot pressedCancel is not scheduler input")
end

-- A modal menu receives normalized UI events through the scheduler input,
-- while its physical edge remains unavailable to field interaction handling.
function T.modal_menu_routes_ui_events_to_the_script_scheduler()
  local input = FieldInput.new()
  local received
  local menuHost = {
    isModal = function()
      return true
    end,
    inputEvents = function(_, events)
      received = events
      return events
    end,
    advance = function() end,
  }
  local scheduler = {
    step = function(_, _, snapshot)
      Assert.equal(snapshot.menuEvents[1].type, "navigate")
      Assert.equal(snapshot.menuEvents[1].direction, "down")
    end,
    playerInputLocked = function()
      return true
    end,
    playerInputOwned = function()
      return true
    end,
    foregroundEnvironmentId = function()
      return "foreground"
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local player = {
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    updateFixed = function()
      return false
    end,
  }
  local map = { mapId = 61, updateAnimated = function() end }
  local camera = { updateFixed = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    input = input,
    menuHost = menuHost,
    scriptScheduler = scheduler,
  }))

  input:beginUi(0)
  input:pressDirection("south", "key:s")
  session:updateFixed()
  Assert.equal(received[1].type, "navigate")
end

function T.the_player_pose_clock_advances_once_per_tick_and_freezes_under_a_transition()
  local steps = 0
  local playerVisual = {
    updateFixed = function()
      steps = steps + 1
    end,
  }
  local player = {
    fieldX = 0,
    fieldZ = 0,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    updateFixed = function()
      return false
    end,
    collapseRenderInterpolation = function() end,
  }
  local transition = {
    phase = "idle",
    updateFixed = function() end,
    start = function()
      error("idle transition must never start a warp", 2)
    end,
  }
  local map = { mapId = 61, cameraType = 4, updateAnimated = function() end }
  local camera = { updateFixed = function() end }
  local s = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    playerVisual = playerVisual,
  }))
  s:updateFixed({})
  s:updateFixed({})
  Assert.equal(steps, 2)

  transition.locked = true
  s:updateFixed({})
  Assert.equal(steps, 2, "a locked transition owns the tick, so no pose advances")
end

local function warpSession(options)
  local starts = {}
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function(_, map, trigger, facing)
      starts[#starts + 1] = { map = map, warp = trigger.warp, facing = facing }
    end,
  }
  local warp = { index = 0, x = options.warpX, z = options.warpZ, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  local map = {
    mapId = 61,
    cameraType = 4,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = { warp } } },
    updateAnimated = function() end,
    collision = TilePermissions.new(options.tiles),
  }
  local player = {
    fieldX = options.fieldX,
    fieldZ = options.fieldZ,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    collapseRenderInterpolation = function() end,
  }
  function player:updateFixed()
    if options.commit then
      self.fieldX, self.fieldZ = options.warpX, options.warpZ
      options.commit = false
      return true
    end
    return false
  end
  local camera = { updateFixed = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
  }))
  return session, transition, starts, warp
end

-- The facing-tile door: warp tile (4,14) is a blocked DOOR ahead of the idle
-- player at (4,13) facing south. Behavior bytes come from MetatileBehavior's
-- TILE_BEHAVIOR_* table.
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local DOOR = MetatileBehavior.BEHAVIOR.DOOR
local ENTRANCE_SOUTH = MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_SOUTH
local ENTRANCE_NORTH = MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_NORTH
local WARP_EAST = MetatileBehavior.BEHAVIOR.WARP_EAST

function T.door_warp_starts_before_player_collision()
  local session, _, starts, warp = warpSession({
    fieldX = 4,
    fieldZ = 13,
    warpX = 4,
    warpZ = 14,
    tiles = { ["4:14"] = { behavior = DOOR, blocked = true } },
  })
  session:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(#starts, 1)
  Assert.equal(starts[1].warp, warp)
  Assert.equal(starts[1].facing, "south")
  Assert.equal(session.player.fieldZ, 13)
end

function T.actor_on_a_blocked_door_cell_does_not_block_the_facing_warp()
  -- A permission-blocked cell with a door warp (the town door pattern)
  -- triggers the warp before a movement start is ever attempted, so occupancy
  -- must not interfere with it.
  local starts = {}
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function(_, map, trigger, facing)
      starts[#starts + 1] = { map = map, warp = trigger.warp, facing = facing }
    end,
  }
  local warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  local map = {
    mapId = 61,
    cameraType = 4,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = { warp } } },
    updateAnimated = function() end,
    collision = TilePermissions.new({ ["4:14"] = { behavior = DOOR, blocked = true } }),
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
  }
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 4,
    fieldZ = 13,
    surfaceId = 0,
    facing = "south",
    occupancy = function(candidate)
      if candidate.fieldX == 4 and candidate.fieldZ == 14 and candidate.surfaceId == 0 then
        return "map:61:object:0"
      end
      return nil
    end,
  })
  local camera = { updateFixed = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
  }))
  session:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(#starts, 1)
  Assert.equal(starts[1].warp, warp)
  Assert.equal(player.fieldZ, 13)
  Assert.equal(player.motion, "idle")
end

function T.actor_on_an_open_warp_cell_blocks_the_walk_but_not_the_route()
  -- A walkable warp cell is entered by stepping in. An actor standing on it
  -- blocks that step -- the original engine's NPC-on-warp-tile behavior --
  -- and the facing path never fires because the tile ahead is walkable
  -- (no door), so no trigger precedes the blocked move.
  local starts = {}
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function(_, map, trigger, facing)
      starts[#starts + 1] = { map = map, warp = trigger.warp, facing = facing }
    end,
  }
  local warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  local map = {
    mapId = 61,
    cameraType = 4,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = { warp } } },
    updateAnimated = function() end,
    collision = TilePermissions.new(),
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
  }
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 4,
    fieldZ = 13,
    surfaceId = 0,
    facing = "south",
    occupancy = function(candidate)
      if candidate.fieldX == 4 and candidate.fieldZ == 14 and candidate.surfaceId == 0 then
        return "map:61:object:0"
      end
      return nil
    end,
  })
  local camera = { updateFixed = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
  }))
  session:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(#starts, 0)
  Assert.equal(player.fieldZ, 13)
  Assert.equal(player.motion, "idle")
end

function T.standing_generic_warp_starts_when_a_step_commits()
  -- A step onto a north-entrance tile (the step-path generic kind) starts
  -- immediately on the committing tick, matching FieldSystem_CheckTransition.
  local session, _, starts, warp = warpSession({
    fieldX = 4,
    fieldZ = 13,
    warpX = 4,
    warpZ = 14,
    commit = true,
    tiles = { ["4:14"] = { behavior = ENTRANCE_NORTH } },
  })
  session:updateFixed({ heldDirection = "south" })
  Assert.equal(#starts, 1)
  Assert.equal(starts[1].warp, warp)
  Assert.equal(session.player.fieldZ, 14)
end

function T.entrance_south_warp_starts_on_the_facing_path_after_the_step()
  -- The Elm Lab door pattern: stepping onto the walkable WARP_ENTRANCE_SOUTH
  -- tile starts nothing (step path is generic-only); the trigger fires the
  -- next tick through the facing path, while the idle player holds south
  -- toward the blocked wall tile ahead.
  local session, _, starts, warp = warpSession({
    fieldX = 4,
    fieldZ = 13,
    warpX = 4,
    warpZ = 14,
    commit = true,
    tiles = {
      ["4:14"] = { behavior = ENTRANCE_SOUTH },
      ["4:15"] = { blocked = true },
    },
  })
  session:updateFixed({ heldDirection = "south" })
  Assert.equal(#starts, 0, "the step path must not fire a direction-gated warp")
  session:updateFixed({ heldDirection = "south" })
  Assert.equal(#starts, 1)
  Assert.equal(starts[1].warp, warp)
  Assert.equal(starts[1].facing, "south")
end

function T.entrance_south_warp_does_not_start_without_its_facing_direction()
  local session, _, starts = warpSession({
    fieldX = 4,
    fieldZ = 14,
    warpX = 4,
    warpZ = 14,
    tiles = {
      ["4:14"] = { behavior = ENTRANCE_SOUTH },
      ["4:15"] = { blocked = true },
    },
  })
  session:updateFixed({ heldDirection = "north" })
  Assert.equal(#starts, 0)
end

function T.standing_directional_warp_outranks_a_zone_seam()
  -- Violet's east gate: the player stands on the walkable WARP_EAST door
  -- tile pressing east while the tile ahead belongs to Route 31's zone.
  -- The explicit warp owns a press its trigger admits: the facing-trigger
  -- path never steps, so the boundary can never complete a crossing for
  -- it and must not veto the warp.
  local session, _, starts, warp = warpSession({
    fieldX = 4,
    fieldZ = 13,
    warpX = 4,
    warpZ = 13,
    tiles = { ["4:13"] = { behavior = WARP_EAST } },
  })
  session.navigationBoundary = {
    crossesLogicalZone = function()
      return true
    end,
  }
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(#starts, 1, "a standing warp fires across a reported zone seam")
  Assert.equal(starts[1].warp, warp)
  Assert.equal(starts[1].facing, "east")
end

function T.facing_door_warp_outranks_a_zone_seam()
  -- The same ownership for the facing shape: a blocked DOOR tile across a
  -- reported seam can never be stepped onto, so the boundary owns no
  -- crossing there and the door warp must fire.
  local session, _, starts, warp = warpSession({
    fieldX = 4,
    fieldZ = 13,
    warpX = 4,
    warpZ = 14,
    tiles = { ["4:14"] = { behavior = DOOR, blocked = true } },
  })
  session.navigationBoundary = {
    crossesLogicalZone = function()
      return true
    end,
  }
  session:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(#starts, 1, "a facing door fires across a reported zone seam")
  Assert.equal(starts[1].warp, warp)
  Assert.equal(starts[1].facing, "south")
end

function T.arrival_suppression_prevents_immediate_standing_bounce()
  local session, transition, starts = warpSession({
    fieldX = 4,
    fieldZ = 14,
    warpX = 4,
    warpZ = 14,
    commit = true,
    tiles = { ["4:14"] = { behavior = ENTRANCE_NORTH } },
  })
  transition.suppression = { mapId = 61, fieldX = 4, fieldZ = 14 }
  session:updateFixed({ heldDirection = "south" })
  Assert.equal(#starts, 0)
  Assert.notNil(transition.suppression)
  session.player.fieldZ = 15
  session:updateFixed({})
  Assert.isNil(transition.suppression)
end

local function dialogueSession(opts)
  opts = opts or {}
  local worldSteps = { player = 0, actors = 0, camera = 0, visual = 0 }
  local dialogueSteps = 0
  local received
  local dialogue = {
    modal = opts.modal ~= false,
    isModal = function(self)
      return self.modal
    end,
    step = function(_, snapshot)
      dialogueSteps = dialogueSteps + 1
      received = snapshot
    end,
  }
  local player = {
    fieldX = 4,
    fieldZ = 13,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    collapseRenderInterpolation = function() end,
    updateFixed = function()
      worldSteps.player = worldSteps.player + 1
      return false
    end,
  }
  local camera = {
    updateFixed = function()
      worldSteps.camera = worldSteps.camera + 1
    end,
  }
  local actors = {
    cameraTargetId = function()
      return nil
    end,
    step = function()
      worldSteps.actors = worldSteps.actors + 1
    end,
  }
  local playerVisual = {
    updateFixed = function()
      worldSteps.visual = worldSteps.visual + 1
    end,
  }
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function()
      error("dialogue fixture never starts a warp", 2)
    end,
  }
  local map = { mapId = 61, cameraType = 4, fieldData = { events = { warps = {} } }, updateAnimated = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    actors = actors,
    playerVisual = playerVisual,
    dialogue = dialogue,
  }))
  return session, worldSteps, function()
    return dialogueSteps, received
  end, dialogue
end

function T.modal_dialogue_freezes_every_world_step_and_steps_the_dialogue()
  local session, worldSteps, dialogueState, _ = dialogueSession()
  session:updateFixed({ heldDirection = "south", actionDown = true })
  Assert.equal(worldSteps.player, 0, "player does not move")
  Assert.equal(worldSteps.actors, 0, "visibility changes do not apply")
  Assert.equal(worldSteps.camera, 0, "camera holds its target")
  Assert.equal(worldSteps.visual, 0, "pose clocks pause")
  local steps, received = dialogueState()
  Assert.equal(steps, 1)
  Assert.equal(received.actionDown, true)
  Assert.equal(received.heldDirection, "south")
end

function T.modal_dialogue_blocks_warp_evaluation()
  local session, _, _ = dialogueSession()
  local map = { mapId = 61, fieldData = { events = { warps = {} } }, updateAnimated = function() end }
  session.currentMap = map --[[@as RuntimeFieldMap]]
  session:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(session.player.fieldZ, 13, "no movement and no warp from the modal tick")
end

function T.world_resumes_once_the_dialogue_closes()
  local session, worldSteps, _, dialogue = dialogueSession()
  session:updateFixed({})
  Assert.equal(worldSteps.player, 0)
  -- The dialogue closes (its own step dispatches the completion); the next
  -- session tick runs the world again.
  dialogue.modal = false
  session:updateFixed({ heldDirection = "south" })
  Assert.equal(worldSteps.player, 1)
  Assert.equal(worldSteps.camera, 1)
end

function T.transition_commit_clears_stale_action_edges()
  local input = FieldInput.new()
  input:pressAction("key:space")
  local player = {
    fieldX = 4,
    fieldZ = 14,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    updateFixed = function()
      return false
    end,
    collapseRenderInterpolation = function() end,
  }
  local transition = {
    phase = "fade_in",
    locked = true,
    updateFixed = function(self)
      self.phase, self.locked = "idle", false
      self.completed = { destinationMapId = 60 }
    end,
    start = function()
      error("a completing transition never starts a warp", 2)
    end,
  }
  local camera = { updateFixed = function() end }
  local map = { mapId = 61, cameraType = 4, updateAnimated = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    input = input,
  }))
  session:updateFixed({ actionPressed = true })
  -- The commit tick consumed the snapshot edge and cleared the input object's
  -- pending edges, so a later tick cannot act on a stale action edge after
  -- the fade; held state legitimately survives.
  Assert.isFalse(input.actionPressed, "no stale pressed edge survives the commit")
  Assert.equal(input.actionDown, true, "held state survives the commit")
end

local function interactionSession(opts)
  opts = opts or {}
  local interactions
  interactions = {
    resolve = function(_, snapshot)
      interactions.resolveSnapshot = snapshot
      return opts.intent or nil
    end,
  }
  local client = {
    consume = function(_, intent, _)
      interactions.consumedIntent = intent
      return opts.result or ScriptInteractionClient.RESULTS.started
    end,
  }
  local steps = 0
  local player = {
    fieldX = 4,
    fieldZ = 14,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "north",
    motion = "idle",
    updateFixed = function()
      steps = steps + 1
      return false
    end,
    collapseRenderInterpolation = function() end,
  }
  local camera = { updateFixed = function() end }
  local actors = {
    step = function() end,
    cameraTargetId = function()
      return nil
    end,
  }
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function()
      error("interaction fixture never starts a warp", 2)
    end,
  }
  local map = { mapId = 61, cameraType = 4, fieldData = { events = { warps = {} } }, updateAnimated = function() end }
  local dialogue = {
    isModal = function()
      return opts.modalDialogue == true
    end,
    step = function() end,
  }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    actors = actors,
    interactions = interactions,
    scriptClient = client,
    dialogue = dialogue,
  }))
  return session, player, interactions, function()
    return steps
  end
end

function T.consumed_interaction_owns_the_tick()
  local session, player, interactions, steps = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
  })
  session:updateFixed({ actionPressed = true, heldDirection = "north" })
  assert(interactions.resolveSnapshot, "the resolver must have been consulted")
  assert(interactions.consumedIntent, "the resolved intent must be dispatched")
  Assert.equal(steps(), 0, "a consumed interaction blocks movement on the same tick")
  Assert.equal(player.facing, "north", "the held direction did not start a step")
  Assert.equal(session.tick, 1)
end

function T.unresolved_interaction_falls_through_to_movement()
  local session, player, _, steps = interactionSession()
  session:updateFixed({ actionPressed = true, heldDirection = "north" })
  Assert.equal(steps(), 1, "a nil intent leaves the tick to movement")
  Assert.equal(player.facing, "north")
end

-- The binding audit guarantees every interactable event is bound; an
-- unmapped intent reaching the session is a composition fault that must fail
-- loudly, never a silently absorbed Action press.
function T.unmapped_interaction_is_a_composition_fault()
  local session, _, _, steps = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
    result = ScriptInteractionClient.RESULTS.unmapped,
  })
  Assert.throws(function()
    session:updateFixed({ actionPressed = true, heldDirection = "north" })
  end)
  Assert.equal(steps(), 0, "a faulting interaction must not start movement")
end

-- An intent whose raw script id addresses a global standard script this
-- composition does not carry has nothing to run: the press claims nothing and
-- the tick runs on instead of faulting.
function T.unavailable_interaction_leaves_the_tick_unclaimed()
  local session, player, interactions, steps = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
    result = ScriptInteractionClient.RESULTS.unavailable,
  })
  session:updateFixed({ actionPressed = true, heldDirection = "north" })
  assert(interactions.consumedIntent, "the resolved intent is still dispatched")
  Assert.equal(steps(), 1, "an unavailable interaction leaves the tick to movement")
  Assert.equal(player.facing, "north")
  Assert.equal(session.tick, 1, "the ordinary tick still advanced once")
end

-- A foreground script already owning the field blocks the new interaction;
-- the tick is still consumed.
function T.blocked_interaction_still_consumes_the_tick()
  local session, player, _, steps = interactionSession({
    intent = { kind = "background" },
    result = ScriptInteractionClient.RESULTS.blocked,
  })
  session:updateFixed({ actionPressed = true, heldDirection = "north" })
  Assert.equal(steps(), 0, "a blocked interaction consumes the tick")
  Assert.equal(player.facing, "north")
end

function T.interaction_resolve_snapshot_carries_the_player_state()
  local session, _, interactions = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
  })
  session:updateFixed({ actionPressed = true })
  local snapshot = interactions.resolveSnapshot
  assert(snapshot, "the resolver must have been consulted")
  Assert.equal(snapshot.runtimeMap.mapId, 61)
  Assert.equal(snapshot.fieldX, 4)
  Assert.equal(snapshot.fieldZ, 14)
  Assert.equal(snapshot.facing, "north")
  Assert.equal(snapshot.tick, 1)
end

function T.interaction_never_resolves_while_walking()
  local session, _, interactions = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
  })
  session.player.motion = "walking"
  session:updateFixed({ actionPressed = true })
  Assert.isNil(interactions.resolveSnapshot, "a moving player is never asked to interact")
end

function T.interaction_never_resolves_without_the_action_edge()
  local session, _, interactions = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
  })
  session:updateFixed({ actionDown = true, heldDirection = "north" })
  Assert.isNil(interactions.resolveSnapshot, "held Action alone never resolves")
end

function T.interaction_never_resolves_under_a_locked_transition_or_modal()
  local session, _, interactions, steps = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
  })
  session.transition.locked = true
  session:updateFixed({ actionPressed = true })
  Assert.isNil(interactions.resolveSnapshot, "a locked transition owns the tick")
  Assert.equal(steps(), 0)

  local modalSession, _, modalInteractions, modalSteps = interactionSession({
    intent = { kind = "object", object = { actorId = "map:61:object:0" } },
    modalDialogue = true,
  })
  modalSession:updateFixed({ actionPressed = true })
  Assert.isNil(modalInteractions.resolveSnapshot, "modal ownership blocks new interactions")
  Assert.equal(modalSteps(), 0)
end

function T.catch_up_ticks_do_not_replay_one_action_edge()
  local input = FieldInput.new()
  input:pressAction("key:space")
  local resolved = 0
  local interactions = {
    resolve = function()
      resolved = resolved + 1
      return { kind = "object", object = { actorId = "map:61:object:0" } }
    end,
  }
  local client = {
    consume = function()
      return ScriptInteractionClient.RESULTS.started
    end,
  }
  local player = {
    fieldX = 4,
    fieldZ = 14,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "north",
    motion = "idle",
    collapseRenderInterpolation = function() end,
    updateFixed = function()
      return false
    end,
  }
  local camera = { updateFixed = function() end }
  local actors = {
    step = function() end,
    cameraTargetId = function()
      return nil
    end,
  }
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function()
      error("catch-up fixture never starts a warp", 2)
    end,
  }
  local map = { mapId = 61, cameraType = 4, updateAnimated = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    actors = actors,
    input = input,
    interactions = interactions,
    scriptClient = client,
  }))
  -- A host update spanning several fixed ticks drives each without a
  -- snapshot: the one Action edge must be consumed by the first tick's
  -- sample and never replayed by the catch-up ticks.
  for _ = 1, FieldSession.MAX_CATCH_UP_TICKS do
    session:updateFixed()
  end
  Assert.equal(session.tick, FieldSession.MAX_CATCH_UP_TICKS, "the full catch-up ran")
  Assert.equal(resolved, 1, "one Action edge must not be replayed over catch-up ticks")
  Assert.isFalse(input.actionPressed, "the first tick consumed the edge")
  Assert.equal(input.actionDown, true, "held state survives the edge")
end

-- renderAlpha is an interpolation factor the renderer forwards to the
-- camera. The host's catch-up and drop arithmetic can leave a float residual
-- just outside [0, FIXED_DT), which must not push the factor out of [0, 1].
function T.render_alpha_stays_in_unit_range_for_host_residuals()
  local session, _, _, _ = warpSession({
    fieldX = 4,
    fieldZ = 14,
    warpX = 4,
    warpZ = 14,
  })
  session.accumulator = -1e-15
  Assert.equal(session:renderAlpha(), 0, "a negative drop residual clamps to 0")
  session.accumulator = FieldSession.FIXED_DT * (1 + 1e-12)
  Assert.equal(session:renderAlpha(), 1, "a residual past one tick clamps to 1")
  session.accumulator = FieldSession.FIXED_DT / 2
  Assert.near(session:renderAlpha(), 0.5, 1e-12, "an in-range residual interpolates")
end

-- The session captures the player's walking state before the movement update
-- and hands it to the pose clock, so a two-tile walk (16 ticks, the ROM's full
-- gait range) keeps one continuous phase instead of restarting at each commit.
function T.a_two_tile_walk_keeps_one_phase_across_the_session_ticks()
  local map = {
    mapId = 61,
    cameraType = 4,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = {} } },
    updateAnimated = function() end,
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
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
  }
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 4,
    fieldZ = 13,
    surfaceId = 0,
    facing = "east",
    occupancy = function()
      return nil
    end,
  })
  local visual = FieldPlayerVisual.new({
    player = player,
    spriteId = 0,
  })
  local camera = { updateFixed = function() end }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    playerVisual = visual,
  }))

  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 2, 16 do
    session:updateFixed({ heldDirection = "east" })
  end

  Assert.equal(player.fieldX, 6, "two eight-tick steps committed")
  Assert.equal(player.motion, "idle")
  Assert.equal(visual.pose, "walk")
  Assert.equal(visual.poseTick, 16, "the session never lets the gait phase restart mid-walk")
end

function T.held_direction_walks_only_after_turn_completion_reenters_idle_arbitration()
  local map = {
    mapId = 61,
    cameraType = 4,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = {} } },
    updateAnimated = function() end,
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
      end,
      getLocal = function()
        return { behavior = nil }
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
  }
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 4,
    fieldZ = 13,
    surfaceId = 0,
    facing = "east",
  })
  local visual = FieldPlayerVisual.new({ player = player, spriteId = 0 })
  local session = FieldSession.new(baseOptions({ currentMap = map, player = player, playerVisual = visual }))
  local startX, startY, startZ = player.worldX, player.worldY, player.worldZ

  session:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(player.motion, "turning")
  Assert.equal(player.fieldZ, 13)
  Assert.equal(player.facing, "north")
  Assert.equal(visual.pose, "idle")
  Assert.equal(visual.poseTick, 0)

  session:updateFixed({ heldDirection = "north" })
  Assert.equal(player.motion, "turning")
  Assert.equal(visual.pose, "idle")
  Assert.equal(visual.poseTick, 0)
  session:updateFixed({ heldDirection = "north" })
  Assert.equal(player.motion, "turning")
  Assert.equal(visual.pose, "idle")
  Assert.equal(visual.poseTick, 0)
  session:updateFixed({ heldDirection = "north" })
  Assert.equal(player.motion, "idle")
  Assert.equal(player.fieldZ, 13)
  Assert.equal(player.worldX, startX)
  Assert.equal(player.worldY, startY)
  Assert.equal(player.worldZ, startZ)
  Assert.equal(visual.pose, "idle")
  Assert.equal(visual.poseTick, 0)

  session:updateFixed({ heldDirection = "north" })
  Assert.equal(player.motion, "walking")
  Assert.equal(player.fieldZ, 13)
  Assert.equal(player.facing, "north")
  Assert.equal(visual.pose, "walk", "the pose begins when translation starts")
  Assert.equal(visual.poseTick, 1)

  session:updateFixed({ heldDirection = "north" })
  Assert.equal(player.motion, "walking")
  Assert.equal(visual.pose, "walk")
  Assert.equal(visual.poseTick, 2)
end

-- A locked door transition reports whether the choreography moved the player
-- this tick; the session then advances the pose clock (only on moved ticks),
-- the camera (every locked tick, so interpolation pairs never replay), and
-- the scene's animated props -- the door opening/closing -- while everything
-- else stays frozen.
function T.door_transition_ticks_advance_the_world_while_locked()
  local visualSteps, cameraSteps, animatedSteps = 0, 0, 0
  local transition = {
    phase = "fade_out",
    locked = true,
    moved = false,
    updateFixed = function(self)
      return self.moved
    end,
    start = function() end,
  }
  local player = {
    fieldX = 4,
    fieldZ = 14,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "walking",
    updateFixed = function()
      return false
    end,
  }
  local camera = {
    updateFixed = function()
      cameraSteps = cameraSteps + 1
    end,
  }
  local playerVisual = {
    updateFixed = function(_, walking)
      Assert.isTrue(walking, "the pose clock hears the mid-step tick")
      visualSteps = visualSteps + 1
    end,
  }
  local map = {
    mapId = 61,
    cameraType = 4,
    sceneRuntime = {
      updateAnimated = function()
        animatedSteps = animatedSteps + 1
      end,
    },
    updateAnimated = function(self)
      if self.sceneRuntime then
        self.sceneRuntime:updateAnimated()
      end
    end,
  }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    playerVisual = playerVisual,
  }))

  transition.moved = true
  session:updateFixed({ heldDirection = "south" })
  Assert.equal(visualSteps, 1, "the walk pose advances during the choreography")
  Assert.equal(cameraSteps, 1, "the camera follows the ingress/egress")
  Assert.equal(animatedSteps, 1, "the door animation advances under the locked transition")

  transition.moved = false
  session:updateFixed({ heldDirection = "south" })
  Assert.equal(visualSteps, 1, "a standing door tick does not advance the pose clock")
  Assert.equal(cameraSteps, 2, "the camera still samples the standing player (no replayed interpolation)")
  Assert.equal(animatedSteps, 2, "the door open/close keeps advancing while the player stands")
end

-- A locked stair transition advances the scene's animated props and samples
-- the camera each tick but never reports locomotion: the climb is in place,
-- so the pose clock stays frozen while the props keep animating.
function T.stair_transition_ticks_advance_props_but_not_the_pose_clock()
  local visualSteps, cameraSteps, animatedSteps = 0, 0, 0
  local transition = {
    phase = "fade_out",
    locked = true,
    updateFixed = function()
      return false
    end,
    start = function() end,
  }
  local player = {
    fieldX = 3,
    fieldZ = 3,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "west",
    motion = "idle",
    updateFixed = function()
      return false
    end,
    collapseRenderInterpolation = function() end,
  }
  local camera = {
    updateFixed = function()
      cameraSteps = cameraSteps + 1
    end,
  }
  local playerVisual = {
    updateFixed = function()
      visualSteps = visualSteps + 1
    end,
  }
  local map = {
    mapId = 63,
    cameraType = 4,
    sceneRuntime = {
      updateAnimated = function()
        animatedSteps = animatedSteps + 1
      end,
    },
    updateAnimated = function(self)
      if self.sceneRuntime then
        self.sceneRuntime:updateAnimated()
      end
    end,
  }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    playerVisual = playerVisual,
  }))

  session:updateFixed({ heldDirection = "west" })
  Assert.equal(animatedSteps, 1, "the scene props advance under the stair climb")
  Assert.equal(visualSteps, 0, "the in-place climb does not advance the pose clock")
  Assert.equal(cameraSteps, 1, "the camera samples the standing player (zero delta)")
  session:updateFixed({ heldDirection = "west" })
  Assert.equal(animatedSteps, 2, "the props keep advancing while the player stands")
  Assert.equal(cameraSteps, 2)
end

-- A plain locked transition advances the scene's animated props and samples
-- the camera, but never the pose clock: the scene clock runs on every locked
-- tick, while locomotion-driven state stays frozen.
function T.plain_locked_transition_stays_frozen()
  local visualSteps, cameraSteps, animatedSteps = 0, 0, 0
  local transition = {
    phase = "fade_out",
    locked = true,
    updateFixed = function()
      return false
    end,
    start = function() end,
  }
  local player = {
    fieldX = 4,
    fieldZ = 14,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "walking",
    updateFixed = function()
      return false
    end,
  }
  local camera = {
    updateFixed = function()
      cameraSteps = cameraSteps + 1
    end,
  }
  local playerVisual = {
    updateFixed = function()
      visualSteps = visualSteps + 1
    end,
  }
  local map = {
    mapId = 61,
    cameraType = 4,
    sceneRuntime = {
      updateAnimated = function()
        animatedSteps = animatedSteps + 1
      end,
    },
    updateAnimated = function(self)
      if self.sceneRuntime then
        self.sceneRuntime:updateAnimated()
      end
    end,
  }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    playerVisual = playerVisual,
  }))
  session:updateFixed({})
  Assert.equal(visualSteps, 0, "no locomotion: the pose clock stays frozen")
  Assert.equal(cameraSteps, 1, "the camera still samples every locked tick")
  Assert.equal(animatedSteps, 1, "the scene clock advances on every locked tick")
end


-- The ladder avatar animates its climb clip for the whole locked transition:
-- the transition owns the vertical motion and the ladder sprite advances on
-- every field update even on ticks that report no player step completion.
function T.locked_transition_keeps_the_ladder_clip_running()
  local avatar = {
    state = "ladder",
    updateFixed = function() end,
    visualState = function(self)
      return self.state
    end,
  }
  local player = defaultPlayer()
  player.renderPositionInto = function(self, out)
    out.x, out.y, out.z = self.worldX, self.worldY, self.worldZ
    return out
  end
  local visual = FieldPlayerVisual.new({
    player = player,
    spriteId = 1009,
    playerAvatar = avatar,
  })
  local transition = {
    phase = "fade_out",
    locked = true,
    updateFixed = function()
      return false
    end,
    start = function() end,
  }
  local session = FieldSession.new(baseOptions({
    currentMap = { mapId = 61, cameraType = 4, updateAnimated = function() end },
    player = player,
    camera = { updateFixed = function() end },
    transition = transition,
    playerAvatar = avatar,
    playerVisual = visual,
  }))
  session:updateFixed({})
  Assert.equal(visual.pose, "walk", "the ladder sprite selects its climb clip under the locked transition")
  Assert.equal(visual.poseTick, 1, "the climb clip advances on the first locked tick")
  session:updateFixed({})
  Assert.equal(visual.poseTick, 2, "the climb clip advances even while the transition reports no step")
end

-- The visual shake regression: during choreo_hold there is no player step, so
-- both the camera and player sprite must collapse stale interpolation pairs.
-- Otherwise every render interval replays the final fraction of the egress
-- step while the door animation runs. This is most visible as vertical shake
-- for north/south doors, whose Z movement projects vertically on screen.
function T.choreo_hold_ticks_never_replay_camera_or_player_interpolation()
  local FieldCamera = require("libs.hgss.src.field.FieldCamera")
  local profile = {
    projectionType = "orthographic",
    distanceTiles = 10,
    angleXRaw = 0,
    angleYRaw = 0,
    halfFovRadians = math.rad(45),
    fullVerticalFovRadians = math.rad(45),
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
  local function matrixEquals(a, b)
    for i = 1, 16 do
      if math.abs(a[i] - b[i]) > 1e-9 then
        return false
      end
    end
    return true
  end

  local function pointEquals(a, b)
    return math.abs(a.x - b.x) <= 1e-9 and math.abs(a.y - b.y) <= 1e-9 and math.abs(a.z - b.z) <= 1e-9
  end

  local function snapshot(view)
    local copy = {}
    for i = 1, 16 do
      copy[i] = view[i]
    end
    return copy
  end

  local function runDoorClose(withVisual)
    local camera = FieldCamera.new(profile, { initialTarget = { x = 0, y = 0, z = 0 } })
    local map = {
      mapId = 61,
      cameraType = 4,
      coordinateOrigin = { x = 0, z = 0 },
      updateAnimated = function() end,
      collision = TilePermissions.new(),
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
    }
    local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 14, surfaceId = 0, facing = "south" })
    Assert.isTrue(player:scriptedStep("south"))
    for _ = 1, FieldPlayer.WALK_STEP_TICKS do
      player:updateFixed({})
    end
    Assert.isFalse(
      pointEquals(player:renderPosition(0), player:renderPosition(1)),
      "the completed egress leaves one real interpolation pair"
    )
    local playerVisual = withVisual and {
      updateFixed = function() end,
    } or nil
    local transition = {
      phase = "choreo_hold",
      locked = true,
      updateFixed = function()
        return false
      end,
      start = function() end,
    }
    local session = FieldSession.new(baseOptions({
      currentMap = map,
      player = player,
      camera = camera,
      transition = transition,
      playerVisual = playerVisual,
    }))
    -- Prime the interpolation pair with a real movement.
    camera:updateFixed({ x = 2, y = 0, z = 2 })
    local primedPrevious = snapshot(camera:view(0))
    Assert.isFalse(matrixEquals(primedPrevious, camera:view(1)), "the primed pair differs")
    -- The first stationary door-close tick collapses the player's final step;
    -- the second also collapses the camera pair after its last real target.
    session:updateFixed({})
    Assert.isTrue(
      pointEquals(player:renderPosition(0), player:renderPosition(1)),
      "the first door-close tick settles player interpolation"
    )
    session:updateFixed({})
    local collapsedPrevious = snapshot(camera:view(0))
    Assert.isTrue(matrixEquals(collapsedPrevious, camera:view(1)), "no replayed interpolation while the door closes")
    -- The completion tick also samples before the session consumes it.
    transition.completed = { destinationMapId = 60 }
    session:updateFixed({})
    local completedPrevious = snapshot(camera:view(0))
    Assert.isTrue(matrixEquals(completedPrevious, camera:view(1)), "the completion tick samples the camera too")
  end

  runDoorClose(true)
  runDoorClose(false)
end

-- The scene animation clock also runs on script-locked ticks: a script that
-- takes movement ownership freezes the player but not the world's props.
function T.script_locked_ticks_still_advance_the_scene_clock()
  local animatedSteps = 0
  local player = {
    fieldX = 4,
    fieldZ = 14,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    collapseRenderInterpolation = function() end,
    updateFixed = function()
      return false
    end,
  }
  local camera = { updateFixed = function() end }
  local map = {
    mapId = 61,
    cameraType = 4,
    sceneRuntime = {
      updateAnimated = function()
        animatedSteps = animatedSteps + 1
      end,
    },
    updateAnimated = function(self)
      if self.sceneRuntime then
        self.sceneRuntime:updateAnimated()
      end
    end,
  }
  local scheduler = {
    step = function() end,
    playerInputLocked = function()
      return true
    end,
    playerInputOwned = function()
      return true
    end,
    foregroundEnvironmentId = function()
      return "foreground"
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    scriptScheduler = scheduler,
  }))
  session:updateFixed({})
  Assert.equal(animatedSteps, 1, "a script-locked tick advances the scene clock once")
  Assert.equal(session.tick, 1)
end

-- The field clock contract: FieldSession steps one aggregate map entry point
-- per fixed tick; FieldMapLoader owns the fan-out to the central scene
-- runtime and the neighbor coverage runtime. This fake mirrors that
-- aggregate so a branch can only pass by going through the map clock.
local function clockMap()
  local calls = { aggregate = 0, scene = 0, coverage = 0 }
  local map = {
    mapId = 61,
    cameraType = 4,
    sceneRuntime = {
      updateAnimated = function()
        calls.scene = calls.scene + 1
      end,
    },
    coverageRuntime = {
      updateAnimated = function()
        calls.coverage = calls.coverage + 1
      end,
    },
    updateAnimated = function(self)
      calls.aggregate = calls.aggregate + 1
      if self.sceneRuntime then
        self.sceneRuntime:updateAnimated()
      end
      if self.coverageRuntime then
        self.coverageRuntime:updateAnimated()
      end
    end,
  }
  return map, calls
end

-- An ordinary tick advances the central scene runtime and the neighbor
-- coverage runtime exactly once each, through the aggregate map clock.
function T.normal_ticks_advance_scene_and_coverage_once_through_the_map_clock()
  local map, calls = clockMap()
  local session = FieldSession.new(baseOptions({ currentMap = map }))
  session:updateFixed({})
  Assert.equal(calls.aggregate, 1, "the normal tick advances the aggregate map clock exactly once")
  Assert.equal(calls.scene, 1, "the central scene runtime advances exactly once")
  Assert.equal(calls.coverage, 1, "the coverage runtime advances exactly once")
  session:updateFixed({})
  Assert.equal(calls.aggregate, 2, "each normal tick advances the aggregate map clock exactly once")
  Assert.equal(calls.scene, 2, "each normal tick advances the scene runtime exactly once")
  Assert.equal(calls.coverage, 2, "each normal tick advances the coverage runtime exactly once")
end

-- A locked transition tick advances both runtimes exactly once through the
-- aggregate map clock, alongside the camera sampling and pose freezing.
function T.locked_transition_ticks_advance_scene_and_coverage_once_through_the_map_clock()
  local player = defaultPlayer()
  player.collapseRenderInterpolation = function() end
  local transition = {
    phase = "fade_out",
    locked = true,
    updateFixed = function()
      return false
    end,
    start = function() end,
  }
  local map, calls = clockMap()
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    transition = transition,
  }))
  session:updateFixed({})
  Assert.equal(calls.aggregate, 1, "the locked transition tick advances the aggregate map clock exactly once")
  Assert.equal(calls.scene, 1, "the central scene runtime advances exactly once")
  Assert.equal(calls.coverage, 1, "the coverage runtime advances exactly once")
end

-- A modal-dialogue tick owns the field while the world steps freeze, but the
-- scene clock keeps running: both runtimes advance exactly once through the
-- aggregate map clock.
function T.modal_dialogue_ticks_advance_scene_and_coverage_once_through_the_map_clock()
  local dialogue = {
    isModal = function()
      return true
    end,
    step = function() end,
  }
  local map, calls = clockMap()
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    dialogue = dialogue,
  }))
  session:updateFixed({})
  Assert.equal(calls.aggregate, 1, "the modal-dialogue tick advances the aggregate map clock exactly once")
  Assert.equal(calls.scene, 1, "the central scene runtime advances exactly once")
  Assert.equal(calls.coverage, 1, "the coverage runtime advances exactly once")
end

-- A tick that reaches the absent-overworld branch has already advanced the
-- aggregate map clock at the ordinary position and stepped the scheduler, so
-- the branch must complete the tick without advancing the map again. The
-- lifecycle moves from leaving to absent during this same tick, which proves
-- the branch is genuinely entered rather than inferred from static code.
function T.absent_overworld_tick_advances_the_map_clock_once()
  local lifecycle = FieldOverworldLifecycle.new()
  lifecycle:requestLeave()
  local map, calls = clockMap()
  local scriptTicks, audioCalls = 0, 0
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    overworld = lifecycle,
    audio = {
      updateField = function()
        audioCalls = audioCalls + 1
      end,
      play = function() end,
    },
    scriptScheduler = {
      step = function()
        scriptTicks = scriptTicks + 1
      end,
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
  }))
  session:updateFixed({})
  Assert.equal(lifecycle:phase(), "absent", "the tick enters the absent-overworld branch")
  Assert.equal(scriptTicks, 1, "the scheduler steps after the ordinary map clock advance")
  Assert.equal(calls.aggregate, 1, "the absent-overworld tick advances the aggregate map clock exactly once")
  Assert.equal(calls.scene, 1, "the central scene runtime advances exactly once")
  Assert.equal(calls.coverage, 1, "the coverage runtime advances exactly once")
  Assert.equal(audioCalls, 1, "field audio still runs once on the absent-overworld tick")
  Assert.equal(session.tick, 1, "the absent-overworld tick completes exactly once")
end

-- The application host is the one application modal owner: while it is
-- active, the session steps only the host (once per fixed tick, with the
-- tick's UI event list plus the synthesized menu edge) and freezes world
-- simulation -- no player step, no actor step, no scheduler step, no
-- interaction, no movement.
function T.application_host_owns_the_tick_and_freezes_world_simulation()
  local stepped = { player = 0, actors = 0, scheduler = 0, map = 0 }
  local player = defaultPlayer()
  player.updateFixed = function()
    stepped.player = stepped.player + 1
    return false
  end
  local actors = {
    cameraTargetId = function()
      return nil
    end,
    step = function()
      stepped.actors = stepped.actors + 1
    end,
  }
  local scheduler = {
    step = function()
      stepped.scheduler = stepped.scheduler + 1
    end,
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
  }
  local map = {
    mapId = 61,
    fieldData = { events = { warps = {} } },
    updateAnimated = function()
      stepped.map = stepped.map + 1
    end,
  }
  local host = applicationHostFake({ active = true })
  local input = idleInput()
  input.uiSnapshot = function()
    return { { type = "navigate", direction = "down" } }
  end
  local session = FieldSession.new(baseOptions({
    player = player,
    actors = actors,
    scriptScheduler = scheduler,
    currentMap = map,
    applicationHost = host,
    input = input,
  }))
  session:updateFixed({ menuPressed = true })
  Assert.equal(host.updateCalls, 1, "the host is stepped exactly once per tick")
  Assert.equal(host.events[1].type, "navigate", "the host receives the tick's UI events")
  Assert.equal(host.events[2].type, "menu", "a menu edge while active closes through the synthesized menu event")
  Assert.equal(stepped.player, 0, "the player is not stepped while the host owns the tick")
  Assert.equal(stepped.actors, 0, "actors are not stepped while the host owns the tick")
  Assert.equal(stepped.scheduler, 0, "the script scheduler is not stepped while the host owns the tick")
  Assert.equal(stepped.map, 0, "the scene animation clock is frozen while the host owns the tick")
  Assert.equal(session.tick, 1)
end

function T.while_the_host_is_active_no_other_modal_may_own_the_tick()
  local dialogue = {
    isModal = function()
      return true
    end,
  }
  local host = applicationHostFake({ active = true })
  local session = FieldSession.new(baseOptions({
    dialogue = dialogue,
    applicationHost = host,
  }))
  Assert.throws(function()
    session:updateFixed({})
  end)
end

-- The menu edge is checked after the script-scheduler step and before
-- actor stepping/interaction/warps/movement; an eligible open consumes the
-- tick so the same edge cannot also start a move or interaction.
function T.an_eligible_menu_edge_opens_the_menu_and_consumes_the_tick()
  local stepped = { player = 0, actors = 0 }
  local player = defaultPlayer()
  player.updateFixed = function()
    stepped.player = stepped.player + 1
    return false
  end
  local actors = {
    cameraTargetId = function()
      return nil
    end,
    step = function()
      stepped.actors = stepped.actors + 1
    end,
  }
  local host = applicationHostFake()
  local session = FieldSession.new(baseOptions({
    player = player,
    actors = actors,
    applicationHost = host,
  }))
  session:updateFixed({ menuPressed = true })
  Assert.equal(host.openedTicks[1], 1, "the eligible menu edge opens the menu at the session tick")
  Assert.equal(stepped.player, 0, "a successful open consumes the tick")
  Assert.equal(stepped.actors, 0, "a successful open consumes the tick before actor stepping")
  Assert.equal(session.tick, 1)
end

function T.menu_acknowledgement_waits_for_a_buffered_mid_step_request()
  local player = defaultPlayer()
  player.motion = "walking"
  local host = applicationHostFake()
  local session = FieldSession.new(baseOptions({ player = player, applicationHost = host }))
  session:updateFixed({ menuPressed = true, menuPressedFeedbackSource = "touch" })
  Assert.isNil(session:takeMenuAcknowledgementOutcome(), "a buffered request has no outcome yet")
  player.motion = "idle"
  session:updateFixed({})
  local outcome = session:takeMenuAcknowledgementOutcome()
  Assert.isTrue(outcome ~= nil and outcome.accepted, "the later menu admission acknowledges the tap")
  Assert.equal(outcome.source, "touch")
end

function T.fresh_menu_edge_owns_feedback_when_it_supersedes_a_buffered_request()
  local player = defaultPlayer()
  player.motion = "walking"
  local host = applicationHostFake()
  local session = FieldSession.new(baseOptions({ player = player, applicationHost = host }))
  session:updateFixed({ menuPressed = true, menuPressedFeedbackSource = "touch" })
  player.motion = "idle"
  session:updateFixed({ menuPressed = true })
  local outcome = session:takeMenuAcknowledgementOutcome()
  Assert.equal(#host.openedTicks, 1, "the fresh eligible edge opens the menu")
  Assert.isNil(outcome, "the fresh keyboard edge has no touch acknowledgement")
end

function T.lost_menu_edge_does_not_acknowledge_a_later_menu_open()
  local claims = 0
  local host = applicationHostFake()
  local session = FieldSession.new(baseOptions({
    applicationHost = host,
    trainerSightClaim = function()
      claims = claims + 1
      return claims == 1
    end,
  }))
  session:updateFixed({ menuPressed = true, menuPressedFeedbackSource = "touch" })
  Assert.equal(#host.openedTicks, 0, "trainer sight consumes the tap edge before menu arbitration")

  session:updateFixed({ menuPressed = true })
  Assert.equal(#host.openedTicks, 1, "a later independent menu edge opens the menu")
  Assert.isNil(session:takeMenuAcknowledgementOutcome(), "the lost touch edge cannot acknowledge the later open")
end

function T.cancelled_buffered_menu_request_does_not_acknowledge()
  local player = defaultPlayer()
  player.motion = "walking"
  local host = applicationHostFake()
  local session = FieldSession.new(baseOptions({ player = player, applicationHost = host }))
  session:updateFixed({ menuPressed = true, menuPressedFeedbackSource = "touch" })
  session:updateFixed({ pressedDirection = "east" })
  local outcome = session:takeMenuAcknowledgementOutcome()
  Assert.isNil(outcome, "manual movement discards the buffered feedback with its request")
end

function T.menu_wins_over_a_simultaneous_action_edge_at_an_eligible_boundary()
  local interactions = 0
  local host = applicationHostFake()
  local session = FieldSession.new(baseOptions({
    applicationHost = host,
    interactions = {
      resolve = function()
        interactions = interactions + 1
        return {}
      end,
    },
  }))
  session:updateFixed({ menuPressed = true, actionPressed = true })
  Assert.equal(host.openedTicks[1], 1, "the menu edge wins at an eligible boundary")
  Assert.equal(interactions, 0, "the cleared Action edge must not trigger the facing interaction")
end

-- A zero-action menu open is a no-op at the session boundary too: when the
-- host reports that nothing opened (requestOpen false), the tick is not
-- consumed by the open and the field continues stepping normally.
function T.an_open_that_opens_nothing_leaves_the_tick_to_the_field()
  local stepped = { player = 0, actors = 0 }
  local player = defaultPlayer()
  player.updateFixed = function()
    stepped.player = stepped.player + 1
    return false
  end
  local actors = {
    cameraTargetId = function()
      return nil
    end,
    step = function()
      stepped.actors = stepped.actors + 1
    end,
  }
  local host = applicationHostFake()
  host.requestOpen = function(_, tick)
    host.openedTicks[#host.openedTicks + 1] = tick
    return false
  end
  local session = FieldSession.new(baseOptions({
    player = player,
    actors = actors,
    applicationHost = host,
  }))
  session:updateFixed({ menuPressed = true })
  Assert.equal(host.openedTicks[1], 1, "the eligible edge still reaches the open gate")
  Assert.equal(stepped.player, 1, "a no-op open must not consume the tick from the field")
  Assert.equal(stepped.actors, 1, "a no-op open must leave the field stepping normally")
  Assert.equal(session.tick, 1)
end

function T.an_ineligible_menu_edge_acquires_nothing()
  local host = applicationHostFake()
  local player = defaultPlayer()
  player.motion = "walking"
  local session = FieldSession.new(baseOptions({
    player = player,
    applicationHost = host,
  }))
  session:updateFixed({ menuPressed = true })
  Assert.equal(host.openedTicks[1], nil, "an ineligible open edge must not open the menu")
  Assert.equal(session.tick, 1, "the tick still advances normally")
end

function T.a_movement_lock_blocks_the_menu_edge()
  local host = applicationHostFake()
  local scheduler = {
    step = function() end,
    playerInputLocked = function()
      return true
    end,
    playerInputOwned = function()
      return true
    end,
    foregroundEnvironmentId = function()
      return "foreground"
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local session = FieldSession.new(baseOptions({
    applicationHost = host,
    scriptScheduler = scheduler,
  }))
  session:updateFixed({ menuPressed = true })
  Assert.equal(host.openedTicks[1], nil, "a foreground script lock must block the open")
end

-- The script-side reopen request (opcode 61) is consumed at the same
-- arbitration point, unconditionally: a pending reopen opens the menu and
-- consumes the tick.
function T.a_pending_reopen_opens_the_menu_at_the_arbitration_point()
  local stepped = { player = 0 }
  local player = defaultPlayer()
  player.updateFixed = function()
    stepped.player = stepped.player + 1
    return false
  end
  local host = applicationHostFake()
  host:requestReopen()
  local session = FieldSession.new(baseOptions({
    player = player,
    applicationHost = host,
  }))
  session:updateFixed({})
  Assert.equal(host.openedTicks[1], 1, "the pending reopen opens the menu")
  Assert.equal(host.reopenRequests, 0, "the reopen request is consumed once")
  Assert.equal(stepped.player, 0, "the reopen open consumes the tick")
end

-- The faulting-tick freeze contract, proven through the real
-- FieldApplicationHost: the host's open/reopen return value is the session's
-- arbitration signal, so the real composition boundary decides whether the
-- field continues or freezes on the tick that pressed the menu edge.
local function applicationCompositionFixture(menuFactory)
  local worldSteps = { player = 0, actors = 0, camera = 0, resolved = 0 }
  local player = defaultPlayer()
  player.updateFixed = function()
    worldSteps.player = worldSteps.player + 1
    return false
  end
  local actors = {
    cameraTargetId = function()
      return nil
    end,
    step = function()
      worldSteps.actors = worldSteps.actors + 1
    end,
  }
  local camera = {
    updateFixed = function()
      worldSteps.camera = worldSteps.camera + 1
    end,
  }
  local input = idleInput()
  input.beginUiTicks = {}
  input.beginUi = function(_, tick)
    input.beginUiTicks[#input.beginUiTicks + 1] = tick
  end
  input.clearUiCalls = 0
  input.clearUi = function()
    input.clearUiCalls = input.clearUiCalls + 1
  end
  ---@cast input FieldInput
  local host = FieldApplicationHost.new({
    registry = FieldApplicationRegistry.new({}),
    menuFactory = menuFactory,
    input = input,
    fieldAction = function() end,
  })
  local session = FieldSession.new(baseOptions({
    player = player,
    actors = actors,
    camera = camera,
    input = input,
    applicationHost = host,
    interactions = {
      resolve = function()
        worldSteps.resolved = worldSteps.resolved + 1
        return nil
      end,
    },
  }))
  return session, host, input, worldSteps
end

-- A fatal Start Menu composition failure consumes the faulting tick: the
-- host enters its terminal failed state, and the session must not fall
-- through to actor stepping, interaction resolution, player movement, or
-- the camera on that same tick. The simultaneous Action edge must not reach
-- the interaction resolver either: the failed open still owns the tick.
function T.a_fatal_menu_composition_failure_freezes_the_faulting_tick()
  local session, host, _, world = applicationCompositionFixture(function()
    error("injected menu composition failure")
  end)
  session:updateFixed({ menuPressed = true, actionPressed = true })
  Assert.equal(host:status().phase, "failed", "the host enters its terminal failed state")
  Assert.equal(host:isActive(), true, "the failed host stays active so later ticks freeze")
  Assert.equal(world.player, 0, "the faulting tick must not step the player")
  Assert.equal(world.actors, 0, "the faulting tick must not step actors")
  Assert.equal(world.resolved, 0, "the faulting tick must not resolve interactions")
  Assert.equal(world.camera, 0, "the faulting tick must not move the camera")
  Assert.equal(session.tick, 1)
end

-- The pending script reopen path obeys the same contract: a throwing
-- menuFactory consumes the faulting tick and freezes every world step.
function T.a_failing_pending_reopen_freezes_the_faulting_tick()
  local session, host, _, world = applicationCompositionFixture(function()
    error("injected reopen composition failure")
  end)
  host:requestReopen()
  session:updateFixed({})
  Assert.equal(host:status().phase, "failed", "the failing reopen enters the terminal failed state")
  Assert.equal(world.player, 0, "the faulting reopen tick must not step the player")
  Assert.equal(world.actors, 0, "the faulting reopen tick must not step actors")
  Assert.equal(world.camera, 0, "the faulting reopen tick must not move the camera")
  Assert.equal(session.tick, 1)
end

-- An unavailable menu (nil factory result) stays a genuine no-op at the
-- session boundary: the host stays closed, no UI lifetime begins, and the
-- field continues stepping normally on the same tick.
function T.an_unavailable_menu_leaves_the_tick_to_the_field()
  local session, host, input, world = applicationCompositionFixture(function()
    return nil
  end)
  session:updateFixed({ menuPressed = true })
  Assert.equal(host:status().phase, "closed", "an unavailable menu is a no-op open")
  Assert.equal(host:isActive(), false)
  local beginUiTicks = assert(rawget(input, "beginUiTicks"))
  Assert.equal(beginUiTicks[1], nil, "an unavailable menu begins no UI lifetime")
  Assert.equal(world.player, 1, "an unavailable menu leaves the tick to the field")
  Assert.equal(world.actors, 1)
  Assert.equal(world.camera, 1)
end

-- A successful open keeps its existing contract: the host enters the menu
-- phase, beginUi happens exactly once on the opening tick, the opener tick
-- never steps the menu controller, and the world stays frozen.
function T.a_successful_open_consumes_the_tick_without_stepping_the_world()
  local menu = {
    updateFixedCalls = 0,
    disposeCount = 0,
  }
  function menu:updateFixed()
    self.updateFixedCalls = self.updateFixedCalls + 1
  end
  function menu:takeResult()
    return nil
  end
  function menu:status()
    return { open = true }
  end
  function menu:dispose()
    self.disposeCount = self.disposeCount + 1
  end
  function menu:cancelPointerCapture() end
  local session, host, input, world = applicationCompositionFixture(function()
    return menu
  end)
  session:updateFixed({ menuPressed = true })
  Assert.equal(host:status().phase, "menu", "the host enters the menu phase")
  Assert.equal(host:isActive(), true)
  local beginUiTicks = assert(rawget(input, "beginUiTicks"))
  Assert.equal(beginUiTicks[1], 1, "beginUi happens once on the opening tick")
  Assert.equal(menu.updateFixedCalls, 0, "the opener tick never steps the menu controller")
  Assert.equal(world.player, 0, "the successful open consumes the tick")
  Assert.equal(world.actors, 0)
  Assert.equal(world.camera, 0)
  Assert.equal(session.tick, 1)
end

function T.mon_naming_owns_normalized_ui_input_and_balances_capture_lifetime()
  local active = false
  local captured, cleared = 0, 0
  ---@type table<string, unknown>|nil
  local forwarded = nil
  local input = idleInput()
  function input:uiSnapshot()
    return { { type = "confirm" } }
  end
  function input:beginUi()
    captured = captured + 1
  end
  function input:clearUi()
    cleared = cleared + 1
  end
  local naming = {
    isActive = function()
      return active
    end,
  }
  local scheduler = baseOptions({}).scriptScheduler
  scheduler.step = function(_, tick, inputSnapshot)
    if tick == 1 then
      active = true
    elseif tick == 2 then
      forwarded = inputSnapshot
      active = false
    end
  end
  local session = FieldSession.new(baseOptions({ input = input, monNaming = naming, scriptScheduler = scheduler }))
  session:updateFixed({ actionPressed = "a", cancelPressed = "b", pressedDirection = "north" })
  Assert.equal(captured, 1, "opening the naming modal begins UI capture once")
  session:updateFixed({ actionPressed = "a", cancelPressed = "b", pressedDirection = "north" })
  local routed = assert(forwarded, "the active modal receives its scheduler snapshot")
  Assert.deepEqual(routed.uiEvents, { { type = "confirm" } }, "the active modal receives normalized events")
  Assert.isNil(routed.pressedAction)
  Assert.isNil(routed.pressedCancel)
  Assert.isNil(routed.pressedDirection)
  Assert.equal(cleared, 1, "closing the naming modal clears UI capture once")
end

function T.script_owned_field_modals_cannot_be_active_together()
  local active = {
    isActive = function()
      return true
    end,
  }
  local session = FieldSession.new(baseOptions({ starterChoice = active, monNaming = active }))
  local ok, err = pcall(function()
    session:updateFixed({})
  end)
  Assert.isFalse(ok)
  Assert.isTrue(tostring(err):find("mutually exclusive", 1, true) ~= nil)
end

-- The ordinary field-audio event is the completed step: only a committing
-- tick advances the soundplate selection (not every fixed tick, and not the
-- modal early-return ticks). While movement is stalled or locked the tick
-- carries no audio event.
function T.audio_update_field_runs_once_per_completed_step_before_early_returns()
  local audioCalls = 0
  local committed = false
  local state = { transitionLocked = false, dialogueModal = false, scriptLocked = false }
  local audio = {
    updateField = function()
      audioCalls = audioCalls + 1
    end,
    play = function() end,
  }
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function(self)
      self.locked = state.transitionLocked
    end,
    start = function()
      error("idle transition must never start a warp", 2)
    end,
  }
  local map = {
    mapId = 61,
    fieldData = { events = { warps = {} } },
    updateAnimated = function() end,
  }
  local dialogue = {
    isModal = function()
      return state.dialogueModal
    end,
    step = function() end,
  }
  local scheduler = {
    step = function() end,
    playerInputLocked = function()
      return state.scriptLocked
    end,
    playerInputOwned = function()
      return state.scriptLocked
    end,
    foregroundEnvironmentId = function()
      return state.scriptLocked and "foreground" or nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local player = {
    fieldX = 4,
    fieldZ = 13,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    updateFixed = function()
      if committed then
        committed = false
        return true
      end
      return false
    end,
    collapseRenderInterpolation = function() end,
  }
  local camera = { updateFixed = function() end }
  local s = FieldSession.new(baseOptions({
    audio = audio,
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    dialogue = dialogue,
    scriptScheduler = scheduler,
  }))

  s:updateFixed({})
  Assert.equal(audioCalls, 0, "an idle tick with no completed step carries no audio event")
  committed = true
  s:updateFixed({})
  Assert.equal(audioCalls, 1, "a committing tick runs the field audio once")
  state.transitionLocked = true
  s:updateFixed({})
  Assert.equal(audioCalls, 1, "a locked transition tick carries no ordinary audio")
  state.transitionLocked = false
  state.dialogueModal = true
  s:updateFixed({})
  Assert.equal(audioCalls, 1, "a modal dialogue tick carries no ordinary audio")
  state.dialogueModal = false
  state.scriptLocked = true
  s:updateFixed({})
  Assert.equal(audioCalls, 1, "a script-locked tick carries no ordinary audio")
end

-- The session's audio work is limited to field policy and semantic effects: an
-- audio collaborator that records both calls and exposes no separate sound-frame
-- method proves the session does not step semantic audio. FieldRuntime
-- composes that stage after each fixed field tick. A completing-step tick runs
-- the field event once; idle/modal ticks do not.
function T.field_policy_runs_once_per_completed_step_without_stepping_semantic_audio()
  local fieldCalls = 0
  local audio = {
    updateField = function()
      fieldCalls = fieldCalls + 1
    end,
    play = function() end,
  }
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function()
      error("idle transition must never start a warp", 2)
    end,
  }
  local map = {
    mapId = 61,
    fieldData = { events = { warps = {} } },
    updateAnimated = function() end,
  }
  local dialogue = {
    isModal = function()
      return false
    end,
    step = function() end,
  }
  local scheduler = {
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
  }
  local committed = false
  local player = {
    fieldX = 4,
    fieldZ = 13,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    updateFixed = function()
      if committed then
        committed = false
        return true
      end
      return false
    end,
    collapseRenderInterpolation = function() end,
  }
  local camera = { updateFixed = function() end }
  local s = FieldSession.new(baseOptions({
    audio = audio,
    currentMap = map,
    player = player,
    camera = camera,
    transition = transition,
    dialogue = dialogue,
    scriptScheduler = scheduler,
  }))

  s:updateFixed({})
  Assert.equal(fieldCalls, 0, "an idle tick carries no field-audio event")
  committed = true
  s:updateFixed({})
  Assert.equal(fieldCalls, 1, "a completing-step tick runs the field-audio event once")
  s:updateFixed({})
  Assert.equal(fieldCalls, 1, "an idle follow-up tick carries no further event")
end

function T.map_entry_waits_for_yielding_transition_before_entering_actors()
  local starts = {}
  local order = {}
  local scheduler = {
    busy = false,
    step = function(self)
      order[#order + 1] = "scheduler"
      self.busy = false
    end,
    playerInputLocked = function(self)
      return self.busy
    end,
    playerInputOwned = function(self)
      return self.busy
    end,
    foregroundEnvironmentId = function(self)
      return self.busy and "transition" or nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle == "on_transition" or lifecycle == "on_load" or lifecycle == "on_resume"
    end,
    startLifecycle = function(_, lifecycle, tick)
      starts[#starts + 1] = { lifecycle = lifecycle, tick = tick }
      order[#order + 1] = lifecycle
      if lifecycle == "on_transition" then
        scheduler.busy = true
      end
      return true
    end,
    isLifecycleSettled = function()
      return not scheduler.busy
    end,
    evaluateFrame = function(_, tick)
      order[#order + 1] = "frame:" .. tick
      return true
    end,
  }
  local entered = 0
  local session = FieldSession.new(baseOptions({
    initController = controller,
    scriptScheduler = scheduler,
    enterMapActors = function()
      entered = entered + 1
      order[#order + 1] = "actors"
    end,
  }))

  session:beginMapEntry()
  session:updateFixed({})
  Assert.equal(entered, 0, "yielding transition keeps destination actors out")
  session:updateFixed({})
  Assert.equal(entered, 0, "actors remain blocked on the scheduler completion tick")
  session:updateFixed({})
  Assert.equal(entered, 1, "actor entry follows transition completion")
  Assert.equal(order[1], "on_transition")
  Assert.equal(order[#order], "actors")
end

-- A seamless logical-zone change is a connection entry: it runs only the
-- destination's transition-init lifecycle, activates destination actors
-- exactly once, and defers the arrival tile's event until activation
-- completes. The arrival kind selects which event the destination tile
-- carries; everything else about the crossing is identical.
---@param arrivalKind "coordinate"|"passive"
---@return table
local function connectionSeamScenario(arrivalKind)
  local scenario = { order = {}, entered = 0, arrivalResolves = 0, consumedIntents = {}, strengthClears = 0 }
  local order = scenario.order
  local sourceMap = {
    mapId = 61,
    fieldData = { events = { warps = {}, background = {}, coordinates = {} } },
    updateAnimated = function() end,
  }
  local destinationMap = {
    mapId = 62,
    fieldData = { events = { warps = {}, background = {}, coordinates = {} } },
    updateAnimated = function() end,
  }
  scenario.destinationMap = destinationMap
  local scheduler = {
    busy = false,
    step = function(self)
      order[#order + 1] = "scheduler"
      self.busy = false
    end,
    playerInputLocked = function(self)
      return self.busy
    end,
    playerInputOwned = function(self)
      return self.busy
    end,
    foregroundEnvironmentId = function(self)
      return self.busy and "transition" or nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle == "on_transition" or lifecycle == "on_load" or lifecycle == "on_resume"
    end,
    startLifecycle = function(_, lifecycle)
      order[#order + 1] = lifecycle
      if lifecycle == "on_transition" then
        scheduler.busy = true
      end
      return true
    end,
    isLifecycleSettled = function()
      return not scheduler.busy
    end,
  }
  local stepCompletedOnce = false
  local player = defaultPlayer()
  player.updateFixed = function()
    if stepCompletedOnce then
      return false
    end
    stepCompletedOnce = true
    return true
  end
  player.collapseRenderInterpolation = function() end
  -- The destination tile carries exactly one arrival event; the other
  -- resolver answers nothing, as an ordinary tile would.
  local function resolveArrival(kind)
    if kind ~= arrivalKind then
      return nil
    end
    scenario.arrivalResolves = scenario.arrivalResolves + 1
    return { kind = kind }
  end
  scenario.session = FieldSession.new(baseOptions({
    currentMap = sourceMap,
    player = player,
    fieldMoves = {
      tryStrengthPush = function()
        return { kind = "not_here" }
      end,
      discardPending = function() end,
      requestDisembark = function()
        return { kind = "not_here" }
      end,
      clearTransient = function()
        scenario.strengthClears = scenario.strengthClears + 1
      end,
      requestWaterfallDescent = function()
        return { kind = "not_here" }
      end,
    },
    initController = controller,
    scriptScheduler = scheduler,
    navigationBoundary = {
      zoneController = { currentMap = destinationMap },
      afterCommittedMove = function()
        return { newMapId = destinationMap.mapId }
      end,
    },
    scriptClient = {
      consume = function(_, intent)
        scenario.consumedIntents[#scenario.consumedIntents + 1] = intent
        order[#order + 1] = "arrival"
        return ScriptInteractionClient.RESULTS.started
      end,
    },
    eventResolver = {
      resolveCoordinate = function()
        return resolveArrival("coordinate")
      end,
      resolvePassiveSign = function()
        return resolveArrival("passive")
      end,
    },
    enterMapActors = function()
      scenario.entered = scenario.entered + 1
      order[#order + 1] = "actors"
    end,
  }))
  return scenario
end

-- Runs destination transition init to completion, then actor entry, then the
-- deferred arrival event.
local function advanceUntilArrivalConsumed(scenario)
  for _ = 1, 8 do
    if scenario.entered > 0 and #scenario.consumedIntents > 0 then
      return
    end
    scenario.session:updateFixed({})
  end
end

-- Asserts the one ordering the connection lifecycle exists to guarantee:
-- transition init, then actor activation, then the arrival event -- and no
-- full-entry-only lifecycle in between.
local function assertDeferredArrivalOrder(scenario)
  local transitionIndex, actorsIndex, arrivalIndex
  for index, item in ipairs(scenario.order) do
    if item == "on_transition" and transitionIndex == nil then
      transitionIndex = index
    elseif item == "actors" and actorsIndex == nil then
      actorsIndex = index
    elseif item == "arrival" and arrivalIndex == nil then
      arrivalIndex = index
    end
    Assert.isFalse(item == "on_load", "a connection entry must never run on_load")
    Assert.isFalse(item == "on_resume", "a connection entry must never run on_resume")
  end
  Assert.isTrue(transitionIndex ~= nil, "destination on_transition must run")
  Assert.isTrue(actorsIndex ~= nil and transitionIndex < actorsIndex, "actor entry must follow transition init")
  Assert.isTrue(
    arrivalIndex ~= nil and actorsIndex < arrivalIndex,
    "the arrival event must be consumed only after actor entry"
  )
end

-- Source FieldSystem_ResetStateOnMapConnection / _ResetStateOnWarp: entering
-- a map by connection crossing or by warp swap clears Strength enablement.
function T.map_connection_crossing_clears_the_strength_enablement()
  local scenario = connectionSeamScenario("coordinate")
  scenario.session:updateFixed({})
  Assert.equal(scenario.strengthClears, 1, "the crossing clears the map-lifetime enablement once")
end

function T.warp_map_entry_clears_the_strength_enablement()
  local clears = 0
  local session = FieldSession.new(baseOptions({
    initController = {
      hasLifecycle = function()
        return false
      end,
      startLifecycle = function() end,
    },
    fieldMoves = {
      tryStrengthPush = function()
        return { kind = "not_here" }
      end,
      discardPending = function() end,
      requestDisembark = function()
        return { kind = "not_here" }
      end,
      clearTransient = function()
        clears = clears + 1
      end,
      requestWaterfallDescent = function()
        return { kind = "not_here" }
      end,
    },
  }))
  session:beginMapEntry()
  Assert.equal(clears, 1, "a full map entry clears the enablement")
end

-- Source FlypointFlagAction runs from both resets: entering a fly map by
-- connection or by warp marks its flypoint visited; a load does not.
local FIRST_FLYPOINT_FLAG = assert(FieldScriptSymbols.flagsByName.FLAG_SYS_FLYPOINT_PALLET)

---@return table eventState, integer[] set flags
local function recordingEventState()
  local set = {}
  return {
    getVar = function() end,
    setFlag = function(_, flag)
      set[#set + 1] = flag
    end,
    clearTempFieldEventData = function() end,
  }, set
end

function T.map_connection_crossing_into_a_fly_map_marks_its_flypoint()
  local scenario = connectionSeamScenario("coordinate")
  local eventState, set = recordingEventState()
  scenario.session.eventState = eventState
  scenario.destinationMap.fieldData.entryFlypoint = 12
  scenario.session:updateFixed({})
  Assert.deepEqual(set, { FIRST_FLYPOINT_FLAG + 12 }, "the crossing marks the destination flypoint once")
end

function T.warp_entry_marks_the_fly_map_flypoint_but_a_load_does_not()
  for _, case in ipairs({ { mode = "full", expected = { FIRST_FLYPOINT_FLAG + 11 } }, { mode = "load", expected = {} } }) do
    local eventState, set = recordingEventState()
    local session = FieldSession.new(baseOptions({
      currentMap = {
        mapId = 60,
        fieldData = { events = { warps = {} }, entryFlypoint = 11 },
        updateAnimated = function() end,
      },
      eventState = eventState,
      initController = {
        hasLifecycle = function()
          return false
        end,
        startLifecycle = function() end,
      },
    }))
    session:beginMapEntry(case.mode)
    Assert.deepEqual(set, case.expected, case.mode .. " entry flypoint marking")
  end
end

-- Retail FieldSystem_InitMapOnEnter clears the map-temp flags and temp
-- variables on warp/connection entry (ClearTempFieldEventData) but a
-- restored-game load keeps them; durable state always survives.
function T.warp_entry_clears_map_temp_state_but_a_load_keeps_it()
  for _, case in ipairs({ { mode = "full", cleared = true }, { mode = "load", cleared = false } }) do
    local eventState = FieldEventState.new({
      flags = { [16] = true, [401] = true },
      vars = { [0x4000] = 7, [1234] = 13 },
    })
    local session = FieldSession.new(baseOptions({
      currentMap = {
        mapId = 60,
        fieldData = { events = { warps = {} } },
        updateAnimated = function() end,
      },
      eventState = eventState,
      initController = {
        hasLifecycle = function()
          return false
        end,
        startLifecycle = function() end,
      },
    }))
    session:beginMapEntry(case.mode)
    Assert.equal(eventState:isFlagSet(16), not case.cleared, case.mode .. " entry map-temp flag")
    Assert.equal(eventState:getVar(0x4000) ~= 0, not case.cleared, case.mode .. " entry temp variable")
    Assert.isTrue(eventState:isFlagSet(401), case.mode .. " entry keeps the durable flag")
    Assert.equal(eventState:getVar(1234), 13, case.mode .. " entry keeps the durable variable")
  end
end

function T.seamless_zone_change_defers_the_arrival_coordinate_until_destination_activation_completes()
  local scenario = connectionSeamScenario("coordinate")
  local session = scenario.session

  -- The completed movement tick crosses the seam.
  session:updateFixed({})
  Assert.equal(session.currentMap, scenario.destinationMap, "the seam crossing must switch the active map")
  Assert.isTrue(
    session:destinationWorldPresentable(),
    "a seamless connection must remain presentable throughout its lifecycle"
  )
  Assert.equal(scenario.arrivalResolves, 0, "the destination coordinate must not resolve on the crossing tick itself")
  Assert.equal(scenario.entered, 0, "destination actors must not enter before destination transition init runs")

  advanceUntilArrivalConsumed(scenario)

  Assert.equal(scenario.entered, 1, "destination actors must enter exactly once")
  Assert.equal(#scenario.consumedIntents, 1, "the deferred landing coordinate must be consumed exactly once")
  Assert.equal(scenario.consumedIntents[1].kind, "coordinate")
  assertDeferredArrivalOrder(scenario)
end

-- A crossing that lands on a passive-sign tile defers the sign exactly as it
-- defers a landing coordinate, and the one-shot marker must never replay it.
function T.seamless_zone_change_defers_the_arrival_passive_sign_until_destination_activation_completes()
  local scenario = connectionSeamScenario("passive")
  local session = scenario.session

  session:updateFixed({})
  Assert.equal(scenario.arrivalResolves, 0, "the arrival passive sign must not resolve on the crossing tick itself")
  Assert.equal(scenario.entered, 0, "destination actors must not enter before destination transition init runs")

  advanceUntilArrivalConsumed(scenario)

  Assert.equal(scenario.entered, 1, "destination actors must enter exactly once")
  Assert.equal(#scenario.consumedIntents, 1, "the deferred arrival passive sign must be consumed exactly once")
  Assert.equal(scenario.consumedIntents[1].kind, "passive")
  assertDeferredArrivalOrder(scenario)

  session:updateFixed({})
  Assert.equal(#scenario.consumedIntents, 1, "the arrival passive sign must not replay on a later tick")
end

function T.zone_change_owns_crossing_audio_selection_while_same_zone_keeps_step_audio()
  local function run(zoneChanged)
    local events = {}
    local map = {
      mapId = 61,
      fieldData = { events = { warps = {}, background = {}, coordinates = {} } },
      updateAnimated = function() end,
    }
    local player = defaultPlayer()
    player.updateFixed = function()
      return true
    end
    local audio = {
      updateField = function()
        events[#events + 1] = "ordinary audio"
      end,
      play = function() end,
    }
    local boundary = {
      zoneController = { currentMap = map },
      afterCommittedMove = function()
        if zoneChanged then
          events[#events + 1] = "zone-entry audio"
          return { newMapId = 62 }
        end
        return nil
      end,
    }
    local session = FieldSession.new(baseOptions({
      audio = audio,
      currentMap = map,
      player = player,
      navigationBoundary = boundary,
      -- A seamless crossing starts a connection map entry, so the lifecycle
      -- controller production always supplies is required here too.
      initController = {
        hasLifecycle = function()
          return false
        end,
        startLifecycle = function()
          return true
        end,
      },
    }))
    session:updateFixed({})
    return events
  end

  Assert.deepEqual(
    run(true),
    { "zone-entry audio" },
    "a zone-changing completed step must not repeat ordinary field audio"
  )
  Assert.deepEqual(
    run(false),
    { "ordinary audio" },
    "a same-zone completed step must keep one ordinary field-audio update"
  )
end

-- These tests use the real player and session together over a small flat field.
-- Only the collision/event/audio seams are deterministic fixtures; movement
-- classification and fixed-duration motion remain production behavior.
local function movementMap(tiles)
  local permissions = TilePermissions.new(tiles)
  local getLocal = permissions.getLocal
  permissions.getLocal = function(self, localX, localZ)
    local record = getLocal(self, localX, localZ)
    return {
      behavior = record.behavior,
      terrainResponseId = record.terrainResponseId,
      blocked = record.hardBlocked == true,
    }
  end
  return {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = {}, background = {}, coordinates = {} } },
    collision = permissions,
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
    updateAnimated = function() end,
  }
end

local function movementSession(options)
  options = options or {}
  local map = options.map or movementMap(options.tiles)
  local player = options.player
    or FieldPlayer.new({
      currentMap = map,
      fieldX = options.fieldX or 0,
      fieldZ = options.fieldZ or 4,
      surfaceId = 0,
      facing = options.facing or "east",
      occupancy = options.occupancy,
    })
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    audio = options.audio,
    transition = options.transition,
    scriptScheduler = options.scriptScheduler,
    scriptClient = options.scriptClient,
    eventResolver = options.eventResolver,
    eventState = options.eventState,
    interactions = options.interactions,
    gymMechanism = options.gymMechanism,
  }))
  return session, player, map
end

function T.navigation_waits_for_forced_movement_then_resumes_control()
  local map = movementMap({ ["5:4"] = { behavior = MetatileBehavior.BEHAVIOR.ICE } })
  local session, player = movementSession({ map = map, fieldX = 4, fieldZ = 4, facing = "east" })
  player:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  while player.motion ~= "idle" do
    player:updateFixed({})
  end
  Assert.equal(player.fieldX, 5)
  Assert.isTrue(player:isForcedMoving())
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 6, fieldZ = 4 }))

  local duringSlide = session:_admitNavigationIntent({}, false, false)
  Assert.isNil(duringSlide.pressedDirection, "forced movement owns the idle interval between slide steps")
  Assert.isTrue(session._navigation:isActive(), "the tap request waits for forced movement to settle")

  player:stopForcedMovement()
  local afterSlide = session:_admitNavigationIntent({}, false, false)
  Assert.equal(afterSlide.pressedDirection, "east", "ordinary tap navigation resumes after the forced slide stops")
end

function T.navigation_waits_for_a_wall_bump_to_settle()
  local session, player = movementSession()
  player.motion = "bumping"
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 0, fieldZ = 5 }))

  local duringBump = session:_admitNavigationIntent({}, false, false)
  Assert.isNil(duringBump.pressedDirection, "navigation waits for the bump animation to settle")
  player.motion = "idle"
  local resumedDirection = nil
  for _ = 1, 80 do
    local intent = session:_admitNavigationIntent({}, false, false)
    if intent.pressedDirection ~= nil then
      resumedDirection = intent.pressedDirection
      break
    end
  end
  Assert.equal(resumedDirection, "south", "ordinary input resumes at the settled boundary")
end

function T.navigation_walks_to_a_standing_warp_before_triggering_it()
  local map = movementMap({
    ["4:14"] = { behavior = ENTRANCE_SOUTH },
    ["4:15"] = { blocked = true },
  })
  local warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  map.fieldData.events.warps = { warp }
  local starts = {}
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function(_, _, trigger, facing)
      starts[#starts + 1] = { warp = trigger.warp, facing = facing }
    end,
  }
  local session, player =
    movementSession({ map = map, fieldX = 4, fieldZ = 13, facing = "south", transition = transition })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 4, fieldZ = 14 }))

  for _ = 1, 80 do
    session:updateFixed({})
    if #starts > 0 then
      break
    end
  end

  Assert.equal(#starts, 1, "navigation first commits onto the entry tile, then triggers its standing warp")
  Assert.equal(starts[1].warp, warp)
  Assert.equal(starts[1].facing, "south")
  Assert.equal(player.fieldZ, 14, "the player never attempts to walk through the blocked tile beyond the warp")
end

function T.navigation_walks_to_a_standing_staircase_before_triggering_it()
  local map = movementMap({ ["4:14"] = { behavior = MetatileBehavior.BEHAVIOR.WARP_STAIRS_EAST } })
  local warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  map.fieldData.events.warps = { warp }
  local starts = {}
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function(_, _, trigger, facing)
      starts[#starts + 1] = { warp = trigger.warp, facing = facing }
    end,
  }
  local session, player =
    movementSession({ map = map, fieldX = 4, fieldZ = 13, facing = "south", transition = transition })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 4, fieldZ = 14 }))

  for _ = 1, 80 do
    session:updateFixed({})
    if #starts > 0 then
      break
    end
  end

  Assert.equal(#starts, 1, "navigation enters the stair tile before its direction-gated trigger")
  Assert.equal(starts[1].warp, warp)
  Assert.equal(starts[1].facing, "east")
  Assert.equal(player.fieldZ, 14)
end

function T.navigation_can_deliberately_arrive_on_a_step_trigger_warp()
  local map = movementMap({ ["5:4"] = { behavior = MetatileBehavior.BEHAVIOR.WARP_PANEL } })
  local warp = { index = 0, x = 5, z = 4, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  map.fieldData.events.warps = { warp }
  local starts = {}
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function(_, _, trigger, facing)
      starts[#starts + 1] = { warp = trigger.warp, facing = facing }
    end,
  }
  local session, player = movementSession({
    map = map,
    fieldX = 4,
    fieldZ = 4,
    facing = "east",
    transition = transition,
  })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 5, fieldZ = 4 }))

  for _ = 1, 80 do
    session:updateFixed({})
    if #starts > 0 then
      break
    end
  end

  Assert.equal(#starts, 1, "the selected step-trigger tile is reached through ordinary movement")
  Assert.equal(starts[1].warp, warp, "the committed-step owner starts the selected warp")
  Assert.equal(player.fieldX, 5)

  local unrelatedStarts = {}
  local unrelatedTransition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function(_, _, trigger)
      unrelatedStarts[#unrelatedStarts + 1] = trigger.warp
    end,
  }
  local unrelatedSession = movementSession({
    map = map,
    fieldX = 4,
    fieldZ = 4,
    facing = "east",
    transition = unrelatedTransition,
  })
  Assert.isTrue(unrelatedSession:requestNavigation({ kind = "tile", fieldX = 6, fieldZ = 4 }))
  for _ = 1, 80 do
    unrelatedSession:updateFixed({})
  end
  Assert.equal(#unrelatedStarts, 0, "a route beyond the terminal tile never activates its unrelated warp")
end

function T.navigation_can_deliberately_arrive_on_an_active_coordinate_tile()
  local map = movementMap()
  local coordinate = { x = 5, z = 4, width = 1, height = 1, variableId = 9, requiredValue = 1 }
  map.fieldData.events.coordinates = { coordinate }
  local intent = { mapId = map.mapId, scriptId = "route.coordinate" }
  local consumed = 0
  local session, player = movementSession({
    map = map,
    fieldX = 4,
    fieldZ = 4,
    facing = "east",
    eventState = {
      clearTempFieldEventData = function() end,
      getVar = function(_, variableId)
        Assert.equal(variableId, 9)
        return 1
      end,
      setFlag = function() end,
    },
    eventResolver = {
      resolveCoordinate = function()
        return intent
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    scriptClient = {
      consume = function(_, received)
        Assert.equal(received, intent)
        consumed = consumed + 1
        return "started"
      end,
    },
  })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 5, fieldZ = 4 }))

  for _ = 1, 80 do
    session:updateFixed({})
    if consumed > 0 then
      break
    end
  end

  Assert.equal(consumed, 1, "the selected coordinate tile is reached and claimed by its event owner")
  Assert.equal(player.fieldX, 5)
end

function T.session_passes_committed_step_speed_to_the_player_visual()
  local map = movementMap()
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 0,
    fieldZ = 4,
    surfaceId = 0,
    facing = "east",
  })
  local visual = FieldPlayerVisual.new({ player = player, spriteId = 0 })
  local locked = false
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    playerVisual = visual,
    progression = {
      hasRunningShoes = function()
        return true
      end,
      runningShoesLock = function()
        return locked
      end,
    },
  }))

  session:updateFixed({ heldDirection = "east", pressedDirection = "east", cancelDown = true })
  Assert.equal(player:movementTransaction().speed, "run")
  Assert.equal(visual.pose, "run", "the held-button run plays the run clip")
  Assert.equal(visual.poseTick, 1, "the initial held-button run advances by one")
  for _ = 1, 3 do
    session:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(player.fieldX, 1, "releasing B does not change the active four-tick step")
  Assert.equal(visual.poseTick, 4, "the run's commit tick retains its speed")

  for _ = 1, 8 do
    session:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(player.fieldX, 2, "without B or lock, the next step is an eight-tick walk")
  Assert.equal(visual.pose, "walk", "walking resumes the walk clip")
  Assert.equal(visual.poseTick, 12, "walking resumes at one pose tick per update")

  locked = true
  for _ = 1, 4 do
    session:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(player.fieldX, 3, "the auto-run lock applies to the following step")
  Assert.equal(visual.pose, "run", "the locked run keeps the run clip")
  Assert.equal(visual.poseTick, 16, "the locked run keeps the source gait cadence")
end

-- The source samples field-locking edges only on a settled avatar
-- (FieldInput_Update admits PLAYER_MOVE_STATE_END/NONE), so a Start Menu or
-- interaction edge read while the player's own step is in flight dies with
-- its tick instead of taking the field later at the settle boundary.
function T.field_locking_edges_read_mid_step_die_with_their_tick()
  local interactionsResolved = 0
  local session, player = movementSession({
    interactions = {
      resolve = function()
        interactionsResolved = interactionsResolved + 1
        return nil
      end,
    },
  })
  local host = session.applicationHost
  session:updateFixed({ pressedDirection = "east" })
  session:updateFixed({ heldDirection = "east" })
  Assert.isTrue(player.motion ~= "idle", "setup starts an ordinary step")
  local startX = player.fieldX

  session:updateFixed({ heldDirection = "east", menuPressed = true, actionPressed = true })
  Assert.isFalse(host:isActive(), "a mid-step menu edge does not take the field")
  Assert.equal(interactionsResolved, 0, "a mid-step interaction edge does not resolve")

  for _ = 1, 16 do
    session:updateFixed({ heldDirection = "east" })
    if player.motion == "idle" then
      break
    end
  end
  Assert.equal(player.motion, "idle", "the in-flight step commits its whole tile")
  Assert.equal(player.fieldX, startX + 1, "the step reaches its own destination tile")

  -- The first settled arbitration tick is where a retained edge would fire.
  session:updateFixed({ heldDirection = "east" })
  Assert.equal(player.motion, "walking", "the held direction keeps walking through the settle tick")
  Assert.isFalse(host:isActive(), "the mid-step menu edge never opens the field")
  Assert.equal(interactionsResolved, 0, "the mid-step interaction edge never resolves")

  -- A fresh edge on a settled tick opens: the player presses again.
  for _ = 1, 16 do
    session:updateFixed({ heldDirection = "east" })
    if player.motion == "idle" then
      break
    end
  end
  Assert.equal(player.motion, "idle", "the next step commits")
  session:updateFixed({ menuPressed = true })
  Assert.isTrue(host:isActive(), "a fresh edge on the settled boundary opens the menu")
end

-- A script's Start Menu reopen request arrives at the post-scheduler
-- arbitration point, which is also reachable while a step is in flight: the
-- request stays queued instead of freezing the unfinished step.
function T.script_reopen_mid_step_waits_for_the_step_to_commit()
  local session, player = movementSession()
  local host = session.applicationHost
  session:updateFixed({ pressedDirection = "east" })
  session:updateFixed({ heldDirection = "east" })
  Assert.isTrue(player.motion ~= "idle", "setup starts an ordinary step")
  local startX = player.fieldX

  host:requestReopen()
  session:updateFixed({ heldDirection = "east" })
  Assert.isFalse(host:isActive(), "the mid-step reopen request does not take the field")
  Assert.equal(host.reopenRequests, 1, "the request stays queued until the step settles")

  for _ = 1, 12 do
    if host:isActive() then
      break
    end
    session:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(player.fieldX, startX + 1, "the in-progress step commits its whole tile first")
  Assert.isTrue(host:isActive(), "the queued request opens the menu on the settled boundary")
end

-- One foreground field script driving the real player through the real
-- Scheduler + MovementTask stack. The player facade forwards the scripted
-- action owners directly to the live FieldPlayer, so the session tick sees
-- exactly the production split between the script phase and the field update.
---@param map RuntimeFieldMap
---@param player FieldPlayer
---@param steps table[]
---@param visual FieldPlayerVisual?
---@param terrainEffects table?
---@return FieldSession session, table scheduler, FakeServices services, string instanceId
local function scriptedPlayerSession(map, player, steps, visual, terrainEffects)
  local manager = {
    getActor = function()
      return nil
    end,
    show = function() end,
    hide = function() end,
    setPosition = function() end,
    setFacing = function() end,
    setMovementType = function() end,
    setAnimationPaused = function() end,
    getPosition = function()
      error("unexpected manager getPosition")
    end,
    getFacing = function()
      error("unexpected manager getFacing")
    end,
    numericId = function()
      return nil
    end,
    actorIdForMapIndex = function()
      return nil
    end,
    cameraTargetId = function()
      return nil
    end,
    partnerId = function()
      return nil
    end,
    isVisible = function()
      return true
    end,
    setPresentationOffset = function() end,
    clearPresentationOffset = function() end,
    removePresence = function() end,
    deleteSourceObject = function() end,
    materializeObject = function() end,
    allPausable = function()
      return true
    end,
  }
  local facade = {
    position = function()
      return { fieldX = player.fieldX, fieldZ = player.fieldZ, worldY = player.worldY }
    end,
    facing = function()
      return player.facing
    end,
    turn = function(_, direction)
      player:turn(direction)
    end,
    setPosition = function(_, position)
      player:setScriptPosition(position)
    end,
    beginScriptedAction = function(_, action)
      player:beginScriptedAction(action)
    end,
    advanceScriptedAction = function(_, progress, duration)
      player:advanceScriptedAction(progress, duration)
    end,
    commitScriptedAction = function()
      player:commitScriptedAction()
    end,
    cancelScriptedMovement = function()
      player:cancelScriptedMovement()
    end,
    isScriptedMoving = function()
      return player:isScriptedMoving()
    end,
    gender = function()
      return 0
    end,
    name = function()
      return "Gold"
    end,
  }
  local world = ScriptActorWorld.new(manager --[[@as ScriptActorManager]], facade)
  local services = FakeServices.new()
  services.actors = world --[[@as unknown as ScriptActorManager]]
  services.player = facade --[[@as unknown as FieldPlayer]]
  local registry = Registry.new()
  local composition = Composition.new(registry)
  local taskRegistry = TaskRegistry.new()
  taskRegistry:register("wait_ticks", 1, WaitTicksTask --[[@as unknown as TaskImplementation]])
  taskRegistry:register("movement", 1, MovementTask --[[@as unknown as TaskImplementation]])
  taskRegistry:register("movement_barrier", 1, MovementBarrierTask --[[@as unknown as TaskImplementation]])
  local scheduler = Scheduler.new({
    services = services,
    taskRegistry = taskRegistry,
    semantics = require("libs.hgss.src.script.RuntimeValues"),
    resolveComposition = function(id)
      return composition:effective(id)
    end,
  })
  local resource = S.script({ api = 1, id = "test.scripted_player_walk", steps = steps })
  registry:installBase(resource.id, resource, "generated")
  local composed = assert(composition:effective(resource.id))
  local instanceId = assert(scheduler:createForeground(composed, nil, 0))
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    playerVisual = visual,
    scriptScheduler = scheduler,
    terrainEffects = terrainEffects,
  }))
  return session, scheduler, services, instanceId
end

-- A foreground script that walks the player without an explicit input lock is
-- a legal source script (ApplyMovement itself never locks). The movement task
-- owns that step: it must take exactly the calibrated number of field ticks,
-- the script must complete without faulting on a motion the ordinary update
-- advanced out from under it, and the player must land on the committed tile.
-- A scripted walk is also a real map-object step, so each entered grass tile
-- spawns that step's own source response, owned by the player.
function T.unlocked_scripted_player_walk_keeps_its_owner_and_cadence()
  local map = movementMap({
    ["1:4"] = { behavior = MetatileBehavior.BEHAVIOR.TALL_GRASS },
    ["2:4"] = { behavior = MetatileBehavior.BEHAVIOR.TALL_GRASS },
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 0, fieldZ = 4, surfaceId = 0, facing = "south" })
  local visual = FieldPlayerVisual.new({ player = player, spriteId = 0 })
  local emitted = {}
  local terrainEffects = {
    updateFixed = function() end,
    emitAll = function(_, responses)
      for _, response in ipairs(responses) do
        emitted[#emitted + 1] = response
      end
    end,
  }
  local session, scheduler, services, instanceId = scriptedPlayerSession(map, player, {
    S.applyMovement({ actor = "player", movement = { S.m.walk({ direction = "east", speed = "normal", tiles = 2 }) } }),
    S.waitMovement(),
    S.stop(),
  }, visual, terrainEffects)

  local poses = {}
  local posesAtCommit = {}
  for _ = 1, 60 do
    session:updateFixed({})
    if visual.pose == "walk" then
      poses[#poses + 1] = visual.poseTick
    end
    if player.fieldX > 0 and posesAtCommit[player.fieldX] == nil then
      posesAtCommit[player.fieldX] = #poses
    end
    if player.fieldX == 2 and player.motion == "idle" and visual.pose == "idle" then
      break
    end
  end

  local expected = {}
  for index = 1, 16 do
    expected[index] = index
  end
  Assert.deepEqual(poses, expected, "two normal scripted tiles advance one pose frame per field tick")
  Assert.equal(posesAtCommit[1], 8, "the first scripted tile commits on its own eight-tick calibration")
  Assert.equal(posesAtCommit[2], 16, "the second scripted tile commits on its own eight-tick calibration")
  Assert.equal(player.fieldX, 2, "the scripted walk reaches its destination")
  Assert.equal(visual.pose, "idle", "the finished scripted walk releases the pose clock")
  for _ = 1, 8 do
    session:updateFixed({})
  end
  Assert.isNil(services.events:eventFor("script.error", instanceId), "an unlocked scripted walk must not fault")
  Assert.isNil(scheduler:foregroundEnvironmentId(), "the walking script reaches its own stop command")

  Assert.equal(#emitted, 2, "each committed scripted step spawns exactly one grass response")
  Assert.equal(emitted[1].kind, "tall_grass", "the scripted step names the entered tile's grass")
  Assert.equal(emitted[1].fieldX, 1, "the responses anchor the entered tiles")
  Assert.equal(emitted[1].fieldZ, 4)
  Assert.equal(emitted[2].fieldX, 2, "the responses anchor the entered tiles")
  Assert.equal(emitted[1].ownerKey, "player", "the player owns the scripted step's response")
end

-- A locked scripted walk renders every tick of its step: the arrival tick
-- interpolates its last fraction like any other tick instead of snapping onto
-- the destination ahead of the camera, and the following still tick settles.
function T.locked_scripted_player_walk_interpolates_its_arrival_tick()
  local map = movementMap()
  local player = FieldPlayer.new({ currentMap = map, fieldX = 0, fieldZ = 4, surfaceId = 0, facing = "east" })
  local session = scriptedPlayerSession(map, player, {
    S.lockAll(),
    S.applyMovement({ actor = "player", movement = { S.m.walk({ direction = "east", speed = "normal", tiles = 1 }) } }),
    S.waitMovement(),
    S.waitTicks({ ticks = 4 }),
    S.releaseAll(),
    S.stop(),
  })

  local startX = player.worldX
  local stepTicks = 0
  repeat
    local before = player.worldX
    session:updateFixed({})
    stepTicks = stepTicks + 1
    Assert.isTrue(stepTicks <= 20, "the scripted step never committed")
    local from, to = player:renderPosition(0).x, player:renderPosition(1).x
    Assert.equal(from, before, "tick " .. stepTicks .. " renders from where the previous tick left the player")
    Assert.equal(to, player.worldX, "tick " .. stepTicks .. " renders to its own position")
  until player.fieldX == 1
  Assert.isTrue(player.worldX > startX, "the step moved the player")
  Assert.isTrue(player:renderPosition(0).x < player.worldX, "the arrival tick still interpolates its last fraction")

  session:updateFixed({})
  Assert.equal(player:renderPosition(0).x, player.worldX, "a still tick after arrival settles the render pair")
end

-- The terrain-effect clock advances with every live owner: the player plus
-- every object published on the actor world's current map, keyed by its actor
-- identity so each held effect releases on the object that stepped into it.
function T.session_publishes_every_live_actor_as_a_terrain_effect_owner()
  local captured = {}
  local terrainEffects = {
    updateFixed = function(_, owners)
      local first = owners["map:61:object:0"]
      local second = owners["map:61:object:1"]
      captured[#captured + 1] = {
        playerX = owners.player.fieldX,
        playerZ = owners.player.fieldZ,
        playerFacing = owners.player.facing,
        firstX = first and first.fieldX or nil,
        firstZ = first and first.fieldZ or nil,
        firstFacing = first and first.facing or nil,
        secondX = second and second.fieldX or nil,
        secondFacing = second and second.facing or nil,
      }
    end,
    emitAll = function() end,
    emit = function() end,
  }
  local objects = {
    { id = "map:61:object:0", fieldX = 4, fieldZ = 6, facing = "north" },
    { id = "map:61:object:1", fieldX = 9, fieldZ = 2, facing = "west" },
  }
  local actors = {
    currentMapId = 61,
    beginFixedStep = function() end,
    step = function() end,
    cameraTargetId = function()
      return nil
    end,
    actorsOf = function(_, mapId)
      Assert.equal(mapId, 61, "only the current actor map supplies owners")
      local view = {}
      for index, object in ipairs(objects) do
        view[index] = {
          actorId = object.id,
          facing = object.facing,
          numericState = function()
            return { fieldX = object.fieldX, fieldZ = object.fieldZ }
          end,
        }
      end
      return view
    end,
  }
  local player = defaultPlayer()
  local session = FieldSession.new(baseOptions({
    player = player,
    actors = actors,
    terrainEffects = terrainEffects,
  }))

  session:updateFixed({})
  Assert.equal(#captured, 1)
  Assert.equal(captured[1].playerX, player.fieldX)
  Assert.equal(captured[1].playerFacing, player.facing)
  Assert.equal(captured[1].firstX, 4, "every live object joins the owner set at its tile")
  Assert.equal(captured[1].firstZ, 6)
  Assert.equal(captured[1].firstFacing, "north", "each owner carries its own facing")
  Assert.equal(captured[1].secondX, 9, "all live objects own their effects, not only the partner")
  Assert.equal(captured[1].secondFacing, "west")

  objects[1].fieldX, objects[1].fieldZ, objects[1].facing = 5, 6, "east"
  session:updateFixed({})
  Assert.equal(captured[2].firstX, 5, "an owner record follows the live actor tile")
  Assert.equal(captured[2].firstFacing, "east")
end

-- On-frame map scripts are only evaluated on a settled player boundary. A
-- script that started while the player was mid-step froze that step (and its
-- follower trail) and then refused the player movement it issued, because the
-- player was still physically walking.
function T.on_frame_map_scripts_start_only_on_a_settled_player_boundary()
  local map = movementMap()
  local player = FieldPlayer.new({ currentMap = map, fieldX = 0, fieldZ = 4, surfaceId = 0, facing = "east" })
  local calls = {}
  local started = false
  local controller = {
    hasLifecycle = function()
      return false
    end,
    startLifecycle = function()
      return false
    end,
    evaluateFrame = function(_, tick)
      calls[#calls + 1] = tick
      if started then
        return false
      end
      started = true
      return true
    end,
  }
  local session = FieldSession.new(baseOptions({ currentMap = map, player = player, initController = controller }))

  Assert.isTrue(player:tryStep("east"), "the fixture step must start")
  for _ = 1, 12 do
    session:updateFixed({})
    if player.motion == "idle" then
      break
    end
  end
  Assert.equal(player.fieldX, 1, "the ordinary step commits before any frame rule runs")
  Assert.deepEqual(calls, {}, "no on-frame rule is evaluated while the player is mid-step")

  session:updateFixed({})
  Assert.equal(#calls, 1, "the settled step boundary offers the frame rule")
  Assert.equal(calls[1], session.tick, "the rule sees the settled tick")
end

local function ledgeSession(options)
  options = options or {}
  local tiles = options.tiles or { ["1:4"] = { behavior = MetatileBehavior.BEHAVIOR.JUMP_EAST } }
  local map = movementMap(tiles)
  local played = {}
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 0,
    fieldZ = 4,
    surfaceId = 0,
    facing = options.facing or "east",
    occupancy = options.occupancy,
  })
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    audio = {
      updateField = function() end,
      play = function(_, idOrSymbol)
        played[#played + 1] = idOrSymbol
      end,
      playFootstep = function() end,
    },
  }))
  return session, player, played
end

function T.accepted_ledge_starts_one_audio_effect_and_lands_silently()
  local session, player, played = ledgeSession()
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(player.motion, "jumping", "an accepted ledge must enter jumping on its start tick")
  Assert.deepEqual(played, { "SEQ_SE_DP_DANSA" }, "the ledge start must emit its effect once")

  for _ = 1, 14 do
    session:updateFixed({ heldDirection = "east" })
    Assert.equal(player.motion, "jumping", "the ledge must remain in flight before its final tick")
  end
  session:updateFixed({ heldDirection = "east" })
  Assert.equal(player.motion, "idle", "the ledge must land on its sixteenth update")
  Assert.deepEqual(played, { "SEQ_SE_DP_DANSA" }, "landing must not emit a second ledge effect")
end

function T.rejected_ledge_attempts_and_ordinary_steps_stay_silent()
  local cases = {
    {
      name = "wrong direction",
      facing = "north",
      direction = "north",
    },
    {
      name = "blocked landing",
      tiles = {
        ["1:4"] = { behavior = MetatileBehavior.BEHAVIOR.JUMP_EAST },
        ["2:4"] = { blocked = true },
      },
      direction = "east",
    },
    {
      name = "occupied landing",
      occupancy = function(candidate)
        return candidate.fieldX == 2 and candidate.fieldZ == 4 and "map:61:object:0" or nil
      end,
      direction = "east",
    },
    {
      name = "ordinary floor",
      tiles = {},
      direction = "east",
    },
  }
  for _, case in ipairs(cases) do
    local session, player, played = ledgeSession(case)
    session:updateFixed({ heldDirection = case.direction, pressedDirection = case.direction })
    Assert.isFalse(player.motion == "jumping", case.name .. " must not start a jump")
    for _, sequence in ipairs(played) do
      Assert.isFalse(sequence == "SEQ_SE_DP_DANSA", case.name .. " must not emit a ledge effect")
    end
  end
end

local function soundSession(tiles)
  local played = {}
  local session, player = movementSession({
    tiles = tiles,
    audio = {
      updateField = function() end,
      play = function(_, sequence)
        played[#played + 1] = sequence
      end,
      playFootstep = function(_, sequence, fieldBank)
        played[#played + 1] = (fieldBank and "field-footstep:" or "footstep:") .. sequence
      end,
    },
  })
  return session, player, played
end

-- Retail PlayerAvatar_FootStep / PlayTerrainSounds: holding into a wall
-- thuds and steps in place once per sixteen-update bump; walking sounds the
-- entered tile's footstep on every other continuous step.
function T.held_walls_thud_once_per_bump_and_steps_play_alternating_footsteps()
  local session, player, played = soundSession({ ["1:4"] = { blocked = true } })
  for _ = 1, 2 * FieldPlayerModule.WALL_BUMP_TICKS do
    session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  end
  Assert.equal(player.fieldX, 0, "the wall holds the player")
  Assert.deepEqual(played, {
    "SEQ_SE_DP_WALL_HIT",
    "footstep:SEQ_SE_GS_ASHIOTO_A_WALK",
    "SEQ_SE_DP_WALL_HIT",
    "footstep:SEQ_SE_GS_ASHIOTO_A_WALK",
  })

  local walker, walking, steps = soundSession({ ["0:5"] = { terrainResponseId = 5 } })
  walking.facing = "south"
  for _ = 1, 3 * FieldPlayerModule.WALK_STEP_TICKS do
    walker:updateFixed({ heldDirection = "south" })
  end
  Assert.equal(walking.fieldZ, 7, "three continuous steps")
  Assert.deepEqual(steps, {
    "field-footstep:SEQ_SE_GS_ASHIOTO_B",
    "footstep:SEQ_SE_GS_ASHIOTO_A_WALK",
  }, "the first and third steps sound")
end

-- The avatar's bump keeps running while another owner holds player input,
-- so it plays out to its end rather than vanishing; talking to an object
-- stops it at once (PlayerAvatar_StopAndFace), after which a new direction
-- turns before it walks.
function T.held_ticks_play_a_wall_bump_out_and_object_talk_stops_it()
  local wall = { ["1:4"] = { blocked = true } }
  local session, player = movementSession({ tiles = wall })
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  session:setBattleActive(true)
  for _ = 2, FieldPlayerModule.WALL_BUMP_TICKS do
    session:updateFixed({})
    Assert.isTrue(player:presentationState().locomotionActive, "a held tick keeps walking in place")
  end
  session:updateFixed({})
  Assert.isFalse(player:presentationState().locomotionActive, "the held bump still ends after sixteen updates")

  local talking, talker = movementSession({
    tiles = wall,
    interactions = {
      resolve = function()
        return { kind = "object", object = { actorId = "map:61:object:0" } }
      end,
    },
    scriptClient = {
      consume = function()
        return ScriptInteractionClient.RESULTS.started
      end,
    },
  })
  talking:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  talking:updateFixed({ actionPressed = true })
  Assert.isFalse(talker:presentationState().locomotionActive, "talking to an object stops the bump")
  talking:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(talker.motion, "turning", "the stopped avatar turns before it walks")
end

-- The fixed field update owns "tick"-advancement scripted motion
-- (field-move traversal): while a script lock holds player input, the
-- session still progresses the traversal one tick per suppressed tick and
-- never runs ordinary player updates.
function T.suppressed_ticks_advance_session_owned_traversal_motion()
  local session, player = movementSession({
    scriptScheduler = {
      step = function() end,
      playerInputOwned = function()
        return true
      end,
      foregroundEnvironmentId = function()
        return nil
      end,
      foregroundTrigger = function()
        return nil
      end,
    },
  })
  local updates = 0
  local realUpdate = player.updateFixed
  player.updateFixed = function(self, input, run)
    updates = updates + 1
    return realUpdate(self, input, run)
  end
  player:beginScriptedAction({ action = "traverse", direction = "south", speed = "normal", mode = "walking" }, "tick")
  Assert.isTrue(player:isScriptedMoving())
  for _ = 1, FieldPlayerModule.WALK_STEP_TICKS do
    session:updateFixed({})
  end
  Assert.equal(updates, 0, "suppressed ticks never run ordinary player updates")
  Assert.isFalse(player:isScriptedMoving(), "session-owned traversal settles on suppressed ticks")
  Assert.equal(player.fieldX, 0)
  Assert.equal(player.fieldZ, 5)
end

local function completeWalkWithBoundaryInput(session, direction)
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 1, 6 do
    session:updateFixed({})
  end
  session:updateFixed({ heldDirection = direction, pressedDirection = direction })
end

function T.final_walk_tick_direction_survives_release_for_one_admission()
  local session, player = movementSession()
  completeWalkWithBoundaryInput(session, "north")
  Assert.equal(player.motion, "idle", "the completion tick must settle the walk")
  Assert.equal(player.fieldX, 1)

  session:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(player.motion, "turning", "the carried completion direction must outrank newer raw movement input")
  Assert.equal(player.facing, "north")
  session:updateFixed({})
  Assert.equal(player.motion, "turning")
  session:updateFixed({})
  Assert.equal(player.motion, "turning")
  session:updateFixed({})
  Assert.equal(player.motion, "idle")
  session:updateFixed({})
  Assert.equal(player.motion, "idle", "the one-boundary direction must not replay")
end

function T.released_precompletion_walk_tap_is_not_remembered()
  local session, player = movementSession()
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  session:updateFixed({ pressedDirection = "north" })
  for _ = 1, 6 do
    session:updateFixed({})
  end
  session:updateFixed({})
  Assert.equal(player.motion, "idle", "an earlier released tap must not start a turn")
  Assert.equal(player.facing, "east")
  Assert.equal(player.fieldX, 1)
end

function T.turn_completion_uses_the_same_one_boundary_direction()
  local session, player = movementSession({ facing = "south" })
  session:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(player.motion, "turning")
  session:updateFixed({ pressedDirection = "west" })
  Assert.equal(player.motion, "turning")
  session:updateFixed({})
  Assert.equal(player.motion, "turning")
  session:updateFixed({})
  Assert.equal(player.motion, "idle", "the turn must complete on its fourth update")
  Assert.equal(player.facing, "north")

  session:updateFixed({ heldDirection = "west" })
  Assert.equal(player.motion, "idle", "held completion input must resolve the blocked boundary")
  Assert.equal(player.facing, "west")
  Assert.equal(player.fieldX, 0)

  local absentSession, absentPlayer = movementSession({ facing = "south" })
  absentSession:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  absentSession:updateFixed({})
  absentSession:updateFixed({})
  absentSession:updateFixed({})
  Assert.equal(absentPlayer.motion, "idle", "a direction absent on the turn boundary must not be remembered")
end

local function eventBoundarySession(kind)
  local tiles = {}
  local warps = {}
  if kind == "standing" then
    tiles["1:4"] = { behavior = MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_NORTH }
    warps[1] = { index = 0, x = 1, z = 4, destinationMapId = 60, destinationWarpId = 0, y = 0 }
  end
  local map = movementMap(tiles)
  map.fieldData.events.warps = warps
  local lockTicks = 0
  local consumed = 0
  local transitionStarts = 0
  local scheduler = {
    step = function()
      if lockTicks > 0 then
        lockTicks = lockTicks - 1
      end
    end,
    playerInputOwned = function()
      return lockTicks > 0
    end,
    foregroundEnvironmentId = function()
      return lockTicks > 0 and "script" or nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function(self)
      if self.locked then
        if self.holdTicks > 0 then
          self.holdTicks = self.holdTicks - 1
        else
          self.locked = false
          self.phase = "idle"
        end
      end
    end,
    start = function(self)
      transitionStarts = transitionStarts + 1
      self.locked = true
      self.phase = "fade_out"
      self.holdTicks = 2
    end,
  }
  local eventResolver = {
    resolveCoordinate = function()
      return kind == "coordinate" and { kind = "coordinate" } or nil
    end,
    resolvePassiveSign = function()
      return nil
    end,
  }
  local scriptClient = {
    consume = function()
      consumed = consumed + 1
      lockTicks = 2
      return ScriptInteractionClient.RESULTS.started
    end,
  }
  local session, player = movementSession({
    map = map,
    transition = transition,
    scriptScheduler = scheduler,
    scriptClient = scriptClient,
    eventResolver = eventResolver,
  })
  return session, player, function()
    return consumed, transitionStarts
  end
end

function T.step_owned_events_discard_completion_direction_after_ownership_ends()
  for _, kind in ipairs({ "coordinate", "standing" }) do
    local session, player, observations = eventBoundarySession(kind)
    completeWalkWithBoundaryInput(session, "north")
    local consumed, transitionStarts = observations()
    if kind == "coordinate" then
      Assert.equal(consumed, 1, "the coordinate event must own the completed-step boundary")
      Assert.equal(transitionStarts, 0)
    else
      Assert.equal(consumed, 0)
      Assert.equal(transitionStarts, 1, "the standing transition must own the completed-step boundary")
    end
    Assert.equal(player.fieldX, 1)
    Assert.equal(player.fieldZ, 4)

    for _ = 1, 3 do
      session:updateFixed({})
    end
    Assert.equal(player.motion, "idle", kind .. " ownership must release before the neutral check")
    Assert.equal(player.facing, "east", kind .. " ownership must discard the completion direction")
    Assert.equal(player.fieldX, 1)
    Assert.equal(player.fieldZ, 4)
  end
end

function T.warp_gestures_remain_idle_while_vertical_offset_progresses_through_composed_session()
  local function runWarp(gestureName, expectedOffsets)
    local map = movementMap()
    local player = FieldPlayer.new({ currentMap = map, fieldX = 2, fieldZ = 3, surfaceId = 0, facing = "south" })
    local visual = FieldPlayerVisual.new({ player = player, spriteId = 0 })
    local initialY = player.worldY
    local dummyManager = {
      getActor = function()
        return nil
      end,
      show = function() end,
      hide = function() end,
      setPosition = function() end,
      setFacing = function() end,
      setMovementType = function() end,
      setAnimationPaused = function() end,
      getPosition = function()
        error("unexpected manager getPosition")
      end,
      getFacing = function()
        error("unexpected manager getFacing")
      end,
      numericId = function()
        return nil
      end,
      actorIdForMapIndex = function()
        return nil
      end,
      cameraTargetId = function()
        return nil
      end,
      partnerId = function()
        return nil
      end,
      isVisible = function()
        return true
      end,
      setPresentationOffset = function() end,
      clearPresentationOffset = function() end,
      removePresence = function() end,
      deleteSourceObject = function() end,
      materializeObject = function() end,
    }
    local facade = {
      position = function()
        return { fieldX = player.fieldX, fieldZ = player.fieldZ, worldY = player.worldY }
      end,
      facing = function()
        return player.facing
      end,
      turn = function(_, dir)
        player:turn(dir)
      end,
      setPosition = function(_, pos)
        player:setScriptPosition(pos)
      end,
      beginScriptedAction = function(_, a)
        player:beginScriptedAction(a)
      end,
      advanceScriptedAction = function(_, p, d)
        player:advanceScriptedAction(p, d)
      end,
      commitScriptedAction = function(_)
        player:commitScriptedAction()
      end,
      cancelScriptedMovement = function(_)
        player:cancelScriptedMovement()
      end,
      isScriptedMoving = function(_)
        return player:isScriptedMoving()
      end,
      gender = function()
        return 0
      end,
      name = function()
        return "Gold"
      end,
    }
    local world = ScriptActorWorld.new(dummyManager --[[@as ScriptActorManager]], facade)
    local services = FakeServices.new()
    services.actors = world --[[@as unknown as ScriptActorManager]]
    services.player = facade --[[@as unknown as FieldPlayer]]
    local registry = Registry.new()
    local composition = Composition.new(registry)
    local taskRegistry = TaskRegistry.new()
    taskRegistry:register("wait_ticks", 1, WaitTicksTask --[[@as unknown as TaskImplementation]])
    taskRegistry:register("movement", 1, MovementTask --[[@as unknown as TaskImplementation]])
    local scheduler = Scheduler.new({
      services = services,
      taskRegistry = taskRegistry,
      semantics = require("libs.hgss.src.script.RuntimeValues"),
      resolveComposition = function(id)
        return composition:effective(id)
      end,
    })
    local resource = S.script({ api = 1, id = "test.warp_" .. gestureName, steps = { S.waitTicks({ ticks = 100 }) } })
    registry:installBase(resource.id, resource, "generated")
    local composed = assert(composition:effective(resource.id))
    local instanceId = scheduler:createForeground(composed, nil, 0, true)
    local instance = assert(scheduler:instance(instanceId))
    scheduler:createTask(
      "movement",
      { actor = "player", sequence = { { action = "gesture", name = gestureName } }, blocking = true },
      instance,
      0,
      nil
    )
    local camera = { updateFixed = function() end }
    local session = FieldSession.new(baseOptions({
      currentMap = map,
      player = player,
      camera = camera,
      playerVisual = visual,
      scriptScheduler = scheduler,
    }))
    for tick = 1, 20 do
      session:updateFixed({})
      local status = visual:status()
      Assert.equal(status.pose, "idle", gestureName .. " tick " .. tick .. " must stay idle through session")
      Assert.equal(status.poseTick, 0, gestureName .. " tick " .. tick .. " poseTick stays 0")
      local record = visual:drawRecord(0)
      Assert.isNil(record.gesturePose, gestureName .. " has no clip")
      Assert.isNil(record.gestureTick)
      local expectedOffset = expectedOffsets[tick]
      Assert.near(record.world.y, initialY + expectedOffset, 1e-9, gestureName .. " tick " .. tick .. " offset")
      Assert.equal(player.worldY, initialY, gestureName .. " logical Y unchanged")
      Assert.equal(player.fieldX, 2)
      Assert.equal(player.fieldZ, 3)
    end
    Assert.isNil(
      scheduler:activeMovementForActor(scheduler:foregroundEnvironmentId() or "", "player"),
      gestureName .. " movement should be done after 20 ticks"
    )
  end

  local warpOutOffsets = {}
  for i = 1, 20 do
    warpOutOffsets[i] = i
  end
  runWarp("warp_out", warpOutOffsets)
  local warpInOffsets = {}
  for i = 1, 20 do
    warpInOffsets[i] = 20 - i
  end
  runWarp("warp_in", warpInOffsets)
end

function T.supplied_avatar_state_advances_once_per_fixed_tick_in_every_branch()
  local function avatarFake()
    local fake = { updates = 0 }
    function fake:updateFixed()
      self.updates = self.updates + 1
    end
    function fake:status()
      return { durableState = "walking" }
    end
    function fake:durableState()
      return "walking"
    end
    function fake:visualState()
      return "walking"
    end
    return fake
  end
  local function sessionWithAvatar(overrides)
    local avatar = avatarFake()
    local options = baseOptions({ playerAvatar = avatar })
    for key, value in pairs(overrides or {}) do
      options[key] = value
    end
    -- baseOptions replaces the whole table entry, so re-attach the avatar
    -- after overrides are applied.
    options.playerAvatar = avatar
    return FieldSession.new(options), avatar
  end

  local ordinary, ordinaryAvatar = sessionWithAvatar()
  ordinary:updateFixed({})
  Assert.equal(ordinaryAvatar.updates, 1, "an ordinary tick advances the avatar presentation once")
  ordinary:updateFixed({})
  Assert.equal(ordinaryAvatar.updates, 2, "the next tick advances it exactly once more")

  local dialogue, dialogueAvatar = sessionWithAvatar({
    dialogue = {
      isModal = function()
        return true
      end,
      step = function() end,
    },
  })
  dialogue:updateFixed({})
  Assert.equal(dialogueAvatar.updates, 1, "a dialogue-owned tick still advances the surf phase")

  local application, applicationAvatar = sessionWithAvatar({
    applicationHost = applicationHostFake({ active = true }),
  })
  application:updateFixed({})
  Assert.equal(applicationAvatar.updates, 1, "an application-owned tick still advances the surf phase")

  local transition, transitionAvatar = sessionWithAvatar({
    player = {
      fieldX = 4,
      fieldZ = 13,
      worldX = 0,
      worldY = 0,
      worldZ = 0,
      surfaceId = 0,
      facing = "south",
      motion = "walking",
      updateFixed = function()
        return false
      end,
      advanceTickMotion = function()
        return false
      end,
      collapseRenderInterpolation = function() end,
      collisionCandidates = function(self)
        return { { fieldX = self.fieldX, fieldZ = self.fieldZ, surfaceId = self.surfaceId } }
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
    },
    transition = {
      phase = "fade_in",
      locked = true,
      completed = nil,
      updateFixed = function()
        return false
      end,
      start = function()
        error("avatar fixture never starts a warp", 2)
      end,
    },
  })
  transition:updateFixed({})
  Assert.equal(transitionAvatar.updates, 1, "a transition-owned tick still advances the surf phase")
end

-- The child-return resume obligation follows the settled host states: a tick
-- that starts in application and ends in menu or closed queues the field
-- resume, while a terminal failure or a tick that never ran a child queues
-- nothing.
local function sessionWithScriptedHost(firstPhase, lastPhase)
  local host = applicationHostFake({ active = true })
  host.currentPhase = firstPhase
  host.lastPhase = lastPhase
  function host:phase()
    return self.currentPhase
  end
  function host:status()
    error("fixed-tick arbitration must not build an application snapshot", 2)
  end
  local stepped = host.updateFixed
  function host:updateFixed(uiInput)
    stepped(self, uiInput)
    self.currentPhase = self.lastPhase
  end
  return FieldSession.new(baseOptions({ applicationHost = host }))
end

function T.a_tick_returning_from_application_to_menu_queues_the_child_resume()
  local session = sessionWithScriptedHost("application", "menu")
  session:updateFixed({})
  Assert.isTrue(session.childResumePending, "returning to the menu must queue the field resume")
end

function T.a_tick_returning_from_application_to_closed_queues_the_child_resume()
  local session = sessionWithScriptedHost("application", "closed")
  session:updateFixed({})
  Assert.isTrue(session.childResumePending, "returning to the field must queue the field resume")
end

function T.a_tick_failing_from_application_queues_no_child_resume()
  local session = sessionWithScriptedHost("application", "failed")
  session:updateFixed({})
  Assert.isFalse(session.childResumePending, "a terminal failure must never queue the field resume")
end

function T.a_tick_staying_in_application_queues_no_child_resume()
  local session = sessionWithScriptedHost("application", "application")
  session:updateFixed({})
  Assert.isFalse(session.childResumePending, "a child that remains active must not queue the field resume")
end

function T.a_tick_staying_in_menu_queues_no_child_resume()
  local session = sessionWithScriptedHost("menu", "menu")
  session:updateFixed({})
  Assert.isFalse(session.childResumePending, "a tick that ran no child must not queue the field resume")
end

-- Strength-push arbitration: an idle step into an enabled boulder queues
-- one push and claims the entry script instead of stepping; a blocked
-- claim discards the queue and bumps normally.
local function pushSession(overrides)
  overrides = overrides or {}
  local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
  local claims = {}
  local discards = 0
  local attempts = {}
  local player = defaultPlayer()
  player.fieldX = 4
  player.fieldZ = 5
  player.surfaceId = 0
  player.motion = "idle"
  local stepped = 0
  local ostensiblyUpdateFixed = player.updateFixed
  player.updateFixed = function(...)
    stepped = stepped + 1
    return ostensiblyUpdateFixed(...)
  end
  local boulder = {
    actorId = "map:61:object:2",
    sourceEvent = { obstacleKind = "strength_boulder" },
  }
  local options = baseOptions({
    player = player,
    actors = {
      cameraTargetId = function()
        return nil
      end,
      step = function() end,
      getAt = function(_, _, _)
        if overrides.boulder == false then
          return nil
        end
        return boulder
      end,
    },
    scriptClient = {
      consume = function()
        return "blocked"
      end,
      startApplicationScript = function(_, scriptId, tick)
        claims[#claims + 1] = { scriptId = scriptId, tick = tick }
        if overrides.claim == "blocked" then
          return "blocked"
        end
        return "instance-1"
      end,
    },
    fieldMoves = {
      tryStrengthPush = function(_, snapshot)
        attempts[#attempts + 1] = snapshot
        if overrides.port == "declined" then
          return { kind = "not_here", reason = "strength_not_enabled" }
        end
        return { kind = "accepted" }
      end,
      discardPending = function()
        discards = discards + 1
      end,
      requestDisembark = function()
        error("push arbitration never requests disembark", 2)
      end,
      clearTransient = function() end,
      requestWaterfallDescent = function()
        error("push arbitration never requests a descent", 2)
      end,
    },
  })
  if overrides.foreground == true then
    options.scriptScheduler.foregroundEnvironmentId = function()
      return "env-1"
    end
    options.scriptScheduler.foregroundTrigger = function()
      return nil
    end
  end
  local session = FieldSession.new(options)
  return session,
    {
      claims = claims,
      attempts = attempts,
      discards = function()
        return discards
      end,
      stepped = function()
        return stepped
      end,
      entryId = BuiltinScripts.FIELD_MOVE_ENTRY_SCRIPT,
    }
end

function T.armed_boulder_step_claims_the_push_task()
  local session, spy = pushSession()
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(#spy.attempts, 1, "one push attempt per step")
  Assert.equal(spy.attempts[1].boulderActorId, "map:61:object:2")
  Assert.equal(spy.attempts[1].direction, "south")
  Assert.equal(spy.attempts[1].mapId, 61)
  Assert.equal(#spy.claims, 1, "admission claims the entry script")
  Assert.equal(spy.claims[1].scriptId, spy.entryId)
  Assert.equal(spy.claims[1].tick, 1)
  Assert.equal(spy.stepped(), 0, "the claimed attempt never also steps the player")
  Assert.equal(spy.discards(), 0, "claimed queues are never discarded")
  Assert.equal(session.tick, 1, "the claimed tick advances")
end

function T.blocked_claim_discards_and_bumps()
  local session, spy = pushSession({ claim = "blocked" })
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(#spy.claims, 1, "the claim is attempted")
  Assert.equal(spy.discards(), 1, "a blocked claim discards only its queue")
  Assert.equal(spy.stepped(), 1, "the attempt falls through to normal movement")
end

function T.disarmed_boulder_step_bumps_normally()
  local session, spy = pushSession({ port = "declined" })
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(#spy.attempts, 1, "the port is consulted")
  Assert.equal(#spy.claims, 0, "declined pushes claim nothing")
  Assert.equal(spy.stepped(), 1, "declined pushes bump normally")
end

function T.push_hook_yields_to_foreground_and_empty_tiles()
  local foregroundSession, foregroundSpy = pushSession({ foreground = true })
  foregroundSession:updateFixed({ pressedDirection = "south" })
  Assert.equal(#foregroundSpy.attempts, 0, "a foreground owner keeps the tick")
  local emptySession, emptySpy = pushSession({ boulder = false })
  emptySession:updateFixed({ pressedDirection = "south" })
  Assert.equal(#emptySpy.attempts, 0, "empty tiles never consult the port")
  Assert.equal(emptySpy.stepped(), 1, "ordinary steps proceed")
end

function T.push_port_requires_its_two_operations()
  local ok, err = pcall(FieldSession.new, baseOptions({ fieldMoves = {} }))
  Assert.isFalse(ok, "a partial push port must fail construction")
  Assert.notNil(tostring(err):find("tryStrengthPush"), "construction names the missing operation")
end

function T.disembark_port_requires_request_disembark()
  local ok, err = pcall(
    FieldSession.new,
    baseOptions({
      fieldMoves = {
        tryStrengthPush = function()
          return { kind = "busy" }
        end,
        discardPending = function() end,
        clearTransient = function() end,
        requestWaterfallDescent = function() end,
      },
    })
  )
  Assert.isFalse(ok, "a port without disembark planning must fail construction")
  Assert.notNil(tostring(err):find("requestDisembark"), "construction names the missing operation")
end

-- Disembark arbitration: a surfing step decision toward a walkable shore
-- queues one planned disembark and claims the entry script instead of
-- stepping; refusals fall through to normal movement.
local function disembarkSession(overrides)
  overrides = overrides or {}
  local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
  local claims = {}
  local requests = 0
  local descents = 0
  local discards = 0
  local modes = {}
  local player = defaultPlayer()
  player.motion = "idle"
  player.traversalMode = "surfing"
  player.setTraversalMode = function(_, mode)
    modes[#modes + 1] = mode
    player.traversalMode = mode
  end
  player.stepDecision = function(_)
    if overrides.decision == "step" then
      return { kind = "step" }
    end
    if overrides.decision == "waterfall" then
      return { kind = "field_action", action = "waterfall" }
    end
    return { kind = "disembark" }
  end
  local stepped = 0
  local ostensiblyUpdateFixed = player.updateFixed
  player.updateFixed = function(...)
    stepped = stepped + 1
    return ostensiblyUpdateFixed(...)
  end
  local avatar = {
    durable = overrides.avatar or "surfing",
    updateFixed = function() end,
    status = function(self)
      return { durableState = self.durable }
    end,
    durableState = function(self)
      return self.durable
    end,
    visualState = function(self)
      return self.durable
    end,
  }
  local options = baseOptions({
    player = player,
    playerAvatar = avatar,
    actors = {
      cameraTargetId = function()
        return nil
      end,
      step = function() end,
      getAt = function()
        return nil
      end,
    },
    scriptClient = {
      consume = function()
        return "blocked"
      end,
      startApplicationScript = function(_, scriptId, tick)
        claims[#claims + 1] = { scriptId = scriptId, tick = tick }
        if overrides.claim == "blocked" then
          return "blocked"
        end
        return "instance-1"
      end,
    },
    fieldMoves = {
      tryStrengthPush = function()
        return { kind = "not_here", reason = "strength_not_enabled" }
      end,
      discardPending = function()
        discards = discards + 1
      end,
      requestDisembark = function()
        requests = requests + 1
        if overrides.port == "declined" then
          return { kind = "not_here" }
        end
        return { kind = "accepted" }
      end,
      clearTransient = function() end,
      requestWaterfallDescent = function()
        descents = descents + 1
        return { kind = "accepted" }
      end,
    },
  })
  local session = FieldSession.new(options)
  return session,
    {
      claims = claims,
      requests = function()
        return requests
      end,
      descents = function()
        return descents
      end,
      discards = function()
        return discards
      end,
      stepped = function()
        return stepped
      end,
      modes = modes,
      avatar = avatar,
      entryId = BuiltinScripts.FIELD_MOVE_ENTRY_SCRIPT,
    }
end

function T.surfing_shore_step_claims_the_disembark_task()
  local session, spy = disembarkSession()
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(spy.requests(), 1, "one disembark request per step")
  Assert.equal(#spy.claims, 1, "admission claims the entry script")
  Assert.equal(spy.claims[1].scriptId, spy.entryId)
  Assert.equal(spy.stepped(), 0, "the claimed attempt never also steps the player")
  Assert.equal(spy.discards(), 0, "claimed queues are never discarded")
  Assert.equal(session.tick, 1, "the claimed tick advances")
end

-- Source Field_PlayerAvatar_TryWaterfallUp: only a south step toward a fall
-- by an already facing surfer starts the unannounced descent.
function T.surfing_south_step_into_a_fall_claims_the_descent()
  local session, spy = disembarkSession({ decision = "waterfall" })
  session.player.facing = "south"
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(spy.descents(), 1)
  Assert.equal(#spy.claims, 1, "admission claims the entry script")
  Assert.equal(spy.stepped(), 0, "the claimed attempt never also steps the player")
end

function T.fall_descent_waits_for_the_player_to_face_south()
  local session, spy = disembarkSession({ decision = "waterfall" })
  session.player.facing = "east"
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(spy.descents(), 0)
  local north, northSpy = disembarkSession({ decision = "waterfall" })
  north.player.facing = "north"
  north:updateFixed({ pressedDirection = "north" })
  Assert.equal(northSpy.descents(), 0, "north falls need the explicit move")
end

function T.declined_disembark_falls_through_to_normal_movement()
  local session, spy = disembarkSession({ port = "declined" })
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(spy.requests(), 1, "the port is consulted")
  Assert.equal(#spy.claims, 0, "declined disembarks claim nothing")
  Assert.equal(spy.stepped(), 1, "declined disembarks bump normally")
end

function T.ordinary_water_steps_never_consult_the_disembark_port()
  local session, spy = disembarkSession({ decision = "step" })
  session:updateFixed({ pressedDirection = "south" })
  Assert.equal(spy.requests(), 0, "ordinary steps never consult the port")
  Assert.equal(#spy.claims, 0, "ordinary steps claim nothing")
  Assert.equal(spy.stepped(), 1, "ordinary steps proceed")
end

function T.idle_ticks_sync_player_mode_from_the_avatar_durable()
  local session, spy = disembarkSession({ decision = "step" })
  spy.avatar.durableState = function(self)
    return self.durable
  end
  spy.avatar.status = function()
    error("fixed-tick traversal lookup must not build an avatar snapshot", 2)
  end
  session:updateFixed({})
  Assert.isTrue(#spy.modes >= 1, "idle ticks sync the traversal mode")
  Assert.equal(spy.modes[#spy.modes], "surfing", "a surfing avatar means surfing physics")
  spy.avatar.durable = "walking"
  session:updateFixed({})
  Assert.equal(spy.modes[#spy.modes], "walking", "a walking avatar means walking physics")
end

function T.surf_spawn_entry_requires_surfable_water()
  local session, _ = disembarkSession()
  session.currentMap.coordinateOrigin = { x = 0, z = 0 }
  session.currentMap.collision = {
    containsLocal = function()
      return true
    end,
    getLocal = function()
      return { blocked = false, behavior = 16 }
    end,
  }
  session.mapEntryController = {
    begin = function() end,
    scriptScheduler = {},
    autoAcknowledgePresentation = false,
    connectionArrivalPending = false,
    prePresentationResume = false,
  }
  session:beginMapEntry()
  session.currentMap.collision = {
    getLocal = function()
      return { blocked = false, behavior = 0 }
    end,
  }
  local err = Assert.throws(function()
    session:beginMapEntry()
  end)
  Assert.notNil(
    tostring(err):find("PLAYER_AVATAR_INVALID", 1, true),
    "a beached surfing avatar must fail entry validation"
  )
end

-- A contextual two-choice prompt routes the fixed-tick pointer snapshot
-- through the shared Yes/No host instead of leaking raw pointer events to
-- the script task, while world edges stay cleared for that tick.
function T.contextual_choice_routes_pointer_through_the_shared_choice_host()
  local presentation = { active = true, selectedIndex = 0, yesText = "YES", noText = "NO" }
  local raw = { { type = "pointer_down", pointerId = "touch", x = 10, y = 10 } }
  local translated = { { type = "focus", row = 0 }, { type = "confirm" } }
  local seenStatus, seenEvents, cleared = nil, nil, 0
  local host = {
    isModal = function()
      return false
    end,
    inputEvents = function()
      error("the live host lifetime must not translate borrowed choices", 2)
    end,
    inputEventsFor = function(_, status, events)
      seenStatus, seenEvents = status, events
      return translated
    end,
    clearBorrowedChoice = function()
      cleared = cleared + 1
    end,
  }
  local received
  local scheduler = {
    step = function(_, _, snapshot)
      received = snapshot
    end,
    playerInputLocked = function()
      return true
    end,
    playerInputOwned = function()
      return true
    end,
    foregroundEnvironmentId = function()
      return "foreground"
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local session = FieldSession.new(baseOptions({
    input = {
      snapshot = function()
        return {}
      end,
      uiSnapshot = function()
        return raw
      end,
      clearEdges = function() end,
    },
    scriptScheduler = scheduler,
    contextChoice = {
      isActive = function()
        return true
      end,
    },
    yesNoHost = host,
    contextChoicePresentation = function()
      return presentation
    end,
  }))
  session:updateFixed({ pressedAction = true, pressedCancel = true })
  Assert.equal(seenStatus, presentation, "the session translates the shared presentation record")
  Assert.equal(seenEvents, raw, "the host receives the raw fixed-tick snapshot")
  Assert.equal(received.uiEvents, translated, "the scheduler receives host-translated semantics")
  Assert.isNil(received.pressedAction, "world action stays cleared under a contextual choice")
  Assert.isNil(received.pressedCancel, "world cancel stays cleared under a contextual choice")
  Assert.equal(cleared, 0, "an active choice keeps its borrowed capture")
end

-- When no contextual choice owns the modal lane, the session drops any
-- borrowed gesture so a stale release cannot answer a later choice.
function T.inactive_contextual_choice_clears_borrowed_capture()
  local cleared = 0
  local host = {
    isModal = function()
      return false
    end,
    inputEvents = function()
      error("the live host must stay idle without a live choice", 2)
    end,
    inputEventsFor = function()
      error("an inactive choice must never translate pointer input", 2)
    end,
    clearBorrowedChoice = function()
      cleared = cleared + 1
    end,
  }
  local received
  local scheduler = {
    step = function(_, _, snapshot)
      received = snapshot
    end,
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
  }
  local session = FieldSession.new(baseOptions({
    scriptScheduler = scheduler,
    contextChoice = {
      isActive = function()
        return false
      end,
    },
    yesNoHost = host,
    contextChoicePresentation = function()
      return nil
    end,
  }))
  session:updateFixed({})
  Assert.equal(cleared, 1, "an inactive tick clears borrowed pointer capture")
  Assert.isNil(received.uiEvents, "no translated choice events reach the scheduler while idle")
end

-- An open but unpresentable choice (no screen topology) keeps the
-- pre-existing raw lane: draw shows nothing and keyboard answers flow
-- through untouched, exactly as before shared routing existed.
function T.unpresentable_contextual_choice_keeps_the_raw_lane()
  local raw = { { type = "navigate", direction = "down" } }
  local host = {
    isModal = function()
      return false
    end,
    inputEvents = function(_, events)
      return events
    end,
    inputEventsFor = function()
      error("an unpresentable choice must never translate pointer input", 2)
    end,
    clearBorrowedChoice = function() end,
  }
  local received
  local scheduler = {
    step = function(_, _, snapshot)
      received = snapshot
    end,
    playerInputLocked = function()
      return true
    end,
    playerInputOwned = function()
      return true
    end,
    foregroundEnvironmentId = function()
      return "foreground"
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local session = FieldSession.new(baseOptions({
    input = {
      snapshot = function()
        return {}
      end,
      uiSnapshot = function()
        return raw
      end,
      clearEdges = function() end,
    },
    scriptScheduler = scheduler,
    contextChoice = {
      isActive = function()
        return true
      end,
    },
    yesNoHost = host,
    contextChoicePresentation = function()
      return nil
    end,
  }))
  session:updateFixed({})
  Assert.equal(received.uiEvents, raw, "the scheduler receives the raw snapshot while unpresentable")
end

function T.choice_host_without_a_presentation_callback_is_rejected()
  local err = Assert.throws(function()
    FieldSession.new(baseOptions({
      contextChoice = {
        isActive = function()
          return false
        end,
      },
      yesNoHost = {
        isModal = function()
          return false
        end,
        inputEvents = function(_, events)
          return events
        end,
        inputEventsFor = function(_, _, events)
          return events
        end,
        clearBorrowedChoice = function() end,
      },
    }))
  end)
  Assert.notNil(tostring(err):find("contextChoicePresentation", 1, true), "the missing callback is named")
end

function T.battle_ownership_freezes_player_input_initiation()
  local started = 0
  local player = defaultPlayer()
  local baseUpdate = player.updateFixed
  player.updateFixed = function(self, input)
    started = started + 1
    return baseUpdate(self, input)
  end
  local session = FieldSession.new(baseOptions({ player = player }))
  Assert.isFalse(session:isBattleActive(), "sessions start outside battles")
  session:updateFixed({ pressedDirection = "north" })
  Assert.isTrue(started >= 1, "an idle field initiates movement from input")

  session:setBattleActive(true)
  Assert.isTrue(session:isBattleActive(), "the battle flag reports its owner")
  local held = started
  Assert.equal(player.facing, "south", "the fixture starts facing south")
  session:updateFixed({ pressedDirection = "north" })
  Assert.equal(started, held, "an owned battle never initiates movement from input")
  Assert.equal(player.facing, "south", "an owned battle never turns the player")
  Assert.equal(player.fieldX, 4, "an owned battle holds the player tile")
  Assert.equal(player.fieldZ, 13, "an owned battle holds the player tile")

  session:setBattleActive(false)
  Assert.isFalse(session:isBattleActive(), "returning clears the battle flag")
end

-- A step that completes its tile without being claimed by a coordinate
-- script, warp, zone change, or modal is reported exactly once with its
-- completion identity; turning, bumping, and idle ticks report nothing.
local function steppingPlayer()
  local player = defaultPlayer()
  player.collapseRenderInterpolation = function() end
  player.updateFixed = function(self, _)
    self.fieldX = self.fieldX + 1
    self.committedSourceCellKey = "cell:" .. tostring(self.fieldX)
    self.committedSourceSurfaceId = 0
    return true
  end
  return player
end

function T.committed_steps_are_reported_once_per_completion()
  local player = steppingPlayer()
  local session = FieldSession.new(baseOptions({ player = player }))
  Assert.isNil(session:takeCommittedStep(), "no step completes before movement")
  session:updateFixed({})
  local first = session:takeCommittedStep()
  Assert.notNil(first, "an unclaimed completed step is reported")
  Assert.equal(first.fieldX, 5, "the report carries the committed tile")
  Assert.isTrue(type(first.serial) == "number", "the report carries a completion identity")
  Assert.isNil(session:takeCommittedStep(), "the report is consume-once")
  session:updateFixed({})
  local second = session:takeCommittedStep()
  Assert.notNil(second, "a later committed movement is a new step")
  Assert.isTrue(second.serial ~= first.serial, "completions carry distinct identities")
end

function T.turning_reports_no_committed_step()
  local player = defaultPlayer()
  local session = FieldSession.new(baseOptions({ player = player }))
  session:updateFixed({ pressedDirection = "north" })
  Assert.isNil(session:takeCommittedStep(), "a turn-in-place is not a step")
  session:updateFixed({})
  Assert.isNil(session:takeCommittedStep(), "an idle tick is not a step")
end

-- A completed step claimed by a higher-priority coordinate script is
-- marked handled: it never surfaces as a delayed encounter.
function T.coordinate_claimed_steps_never_surface()
  local player = steppingPlayer()
  local intent = { mapId = 61, scriptId = "route.greeter" }
  local consumed = 0
  local session = FieldSession.new(baseOptions({
    player = player,
    eventResolver = {
      resolveCoordinate = function()
        return intent
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    scriptClient = {
      consume = function(_, received, _)
        consumed = consumed + 1
        Assert.isTrue(received == intent, "the arrival script owns the step")
        return "started"
      end,
    },
  }))
  session:updateFixed({})
  Assert.equal(consumed, 1, "the coordinate script claims the arrival")
  Assert.isNil(session:takeCommittedStep(), "the claimed step never surfaces")
end

-- The scoped presented foreground hold freezes player, actor, and camera
-- advancement while the launching script, overworld lifecycle, and audio
-- clocks keep their ticks. It never touches the ambient battle flag.
function T.foreground_hold_freezes_gameplay_but_not_script_polling()
  local schedulerSteps = 0
  local actorSteps = 0
  local player = steppingPlayer()
  local session = FieldSession.new(baseOptions({
    player = player,
    overworld = FieldOverworldLifecycle.new(),
    scriptScheduler = {
      step = function()
        schedulerSteps = schedulerSteps + 1
      end,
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
      autonomousActorsLocked = function()
        return false
      end,
      autonomousActorLocked = function()
        return false
      end,
    },
    actors = {
      cameraTargetId = function()
        return nil
      end,
      beginFixedStep = function() end,
      step = function()
        actorSteps = actorSteps + 1
      end,
    },
  }))
  Assert.isFalse(session:isForegroundHoldActive(), "sessions start without a foreground hold")
  session:setForegroundHold(true)
  Assert.isTrue(session:isForegroundHoldActive(), "the hold reports its owner")
  session:updateFixed({ pressedDirection = "east" })
  Assert.equal(schedulerSteps, 1, "script polling continues under the hold")
  Assert.equal(actorSteps, 0, "actors freeze under the hold")
  Assert.isNil(session:takeCommittedStep(), "no step completes under the hold")
  Assert.isFalse(session:isBattleActive(), "the hold never implies the ambient battle flag")
  session:setForegroundHold(false)
  Assert.isFalse(session:isForegroundHoldActive(), "releasing clears the hold")
  session:updateFixed({})
  Assert.equal(actorSteps, 1, "actors resume after the hold")
  Assert.notNil(session:takeCommittedStep(), "steps complete after the hold")
end

-- A battle hold starts from a real committed walking step: the rising hold
-- edge must settle player and camera interpolation exactly once at the
-- committed anchor, so every render alpha across a long freeze samples the
-- same tile and view. Releasing the hold must leave a fresh direction fully
-- usable for the walk back.
function T.battle_hold_keeps_the_committed_anchor_at_every_alpha()
  local FieldCamera = require("libs.hgss.src.field.FieldCamera")
  local profile = {
    projectionType = "orthographic",
    distanceTiles = 10,
    angleXRaw = 0,
    angleYRaw = 0,
    halfFovRadians = math.rad(45),
    fullVerticalFovRadians = math.rad(45),
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
  local map = {
    mapId = 61,
    cameraType = 4,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = {} } },
    updateAnimated = function() end,
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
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
  }
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 4,
    fieldZ = 13,
    surfaceId = 0,
    facing = "east",
    occupancy = function()
      return nil
    end,
  })
  local visual = FieldPlayerVisual.new({ player = player, spriteId = 0 })
  local camera = FieldCamera.new(profile, { initialTarget = { x = 4, y = 0, z = 13 } })
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    playerVisual = visual,
  }))
  local function pointEquals(a, b)
    return math.abs(a.x - b.x) <= 1e-9 and math.abs(a.y - b.y) <= 1e-9 and math.abs(a.z - b.z) <= 1e-9
  end
  local function snapshotView(view)
    local copy = {}
    for i = 1, 16 do
      copy[i] = view[i]
    end
    return copy
  end
  local function viewsEqual(a, b)
    for i = 1, 16 do
      if math.abs(a[i] - b[i]) > 1e-9 then
        return false
      end
    end
    return true
  end
  -- Commit one real east step, the encounter admission tick.
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 2, FieldPlayer.WALK_STEP_TICKS do
    session:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(player.fieldX, 5, "one east step commits before the hold")
  Assert.equal(player.fieldZ, 13, "the committed step holds its row")
  Assert.equal(player.motion, "idle", "admission starts from a settled avatar")
  local committed = session:takeCommittedStep()
  Assert.notNil(committed, "the commit tick reports its step")
  Assert.equal(committed.fieldX, 5, "the report carries the committed tile")
  local anchor = { x = player.worldX, y = player.worldY, z = player.worldZ }
  local heldTick = session.tick
  -- Freeze under battle ownership for many updates.
  session:setForegroundHold(true)
  for _ = 1, 30 do
    session:updateFixed({})
  end
  Assert.isTrue(session.tick > heldTick, "lifecycle clocks keep running under the hold")
  for _, alpha in ipairs({ 0, 0.25, 0.5, 0.75, 1 }) do
    local sampled = player:renderPosition(alpha)
    Assert.isTrue(
      pointEquals(sampled, anchor),
      "held render alpha " .. tostring(alpha) .. " stays on the committed anchor"
    )
    local seen = snapshotView(camera:view(alpha))
    Assert.isTrue(
      viewsEqual(seen, snapshotView(camera:view(1))),
      "held camera alpha " .. tostring(alpha) .. " keeps the committed view"
    )
  end
  Assert.equal(player.fieldX, 5, "the freeze never advances to the next tile")
  Assert.equal(player.fieldZ, 13, "the freeze never leaves the committed row")
  Assert.equal(player.motion, "idle", "the freeze never restarts the gait")
  Assert.equal(visual.pose, "idle", "the pose stays settled under the hold")
  Assert.equal(visual.poseTick, 0, "no pose tick runs while frozen")
  -- Releasing the hold returns a normal field: one fresh press walks on.
  session:setForegroundHold(false)
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(player.motion, "walking", "a fresh direction works after the hold")
  for _ = 2, FieldPlayer.WALK_STEP_TICKS do
    session:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(player.fieldX, 6, "the return walk commits its next tile")
  Assert.equal(player.motion, "idle", "the return walk settles")
end

-- Repeating the battle hold (and sampling render state between repeats)
-- must not push camera history, revise movement, or tick the pose clock:
-- only the false-to-true edge settles, and settling stays idempotent.
function T.repeated_battle_holds_never_resample_the_camera_or_pose()
  local FieldCamera = require("libs.hgss.src.field.FieldCamera")
  local profile = {
    projectionType = "orthographic",
    distanceTiles = 10,
    angleXRaw = 0,
    angleYRaw = 0,
    halfFovRadians = math.rad(45),
    fullVerticalFovRadians = math.rad(45),
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
  local map = {
    mapId = 61,
    cameraType = 4,
    coordinateOrigin = { x = 0, z = 0 },
    fieldData = { events = { warps = {} } },
    updateAnimated = function() end,
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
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
  }
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 4,
    fieldZ = 13,
    surfaceId = 0,
    facing = "east",
    occupancy = function()
      return nil
    end,
  })
  local visual = FieldPlayerVisual.new({ player = player, spriteId = 0 })
  local camera = FieldCamera.new(profile, { initialTarget = { x = 4, y = 0, z = 13 } })
  local session = FieldSession.new(baseOptions({
    currentMap = map,
    player = player,
    camera = camera,
    playerVisual = visual,
  }))
  local function pointEquals(a, b)
    return math.abs(a.x - b.x) <= 1e-9 and math.abs(a.y - b.y) <= 1e-9 and math.abs(a.z - b.z) <= 1e-9
  end
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 2, FieldPlayer.WALK_STEP_TICKS do
    session:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(player.fieldX, 5, "one east step commits before the hold")
  session:setForegroundHold(true)
  session:updateFixed({})
  local writes = camera.history.writes
  Assert.isTrue(
    pointEquals(player:renderPosition(0), player:renderPosition(1)),
    "the rising hold edge settles the player pair"
  )
  -- Repeat the hold with render sampling and polling between repeats.
  for _ = 1, 3 do
    session:setForegroundHold(true)
    for _ = 1, 5 do
      session:updateFixed({})
    end
    local _ = session:renderAlpha()
    local _ = camera:view(0.5)
    local _ = player:renderPosition(0.5)
  end
  Assert.equal(camera.history.writes, writes, "repeated holds push no camera history")
  Assert.equal(player.fieldX, 5, "repeated holds revise no movement")
  Assert.equal(player.fieldZ, 13, "repeated holds revise no row")
  Assert.equal(visual.poseTick, 0, "repeated holds tick no new pose")
  Assert.equal(visual.pose, "idle", "repeated holds keep the settled pose")
  Assert.isTrue(
    pointEquals(player:renderPosition(0), player:renderPosition(1)),
    "the settled pair survives repeated holds"
  )
  -- A release/re-hold cycle settles again without synthesizing movement.
  -- The release tick is ordinary world time and samples the camera once,
  -- so the history baseline moves there; only the re-hold edge and its
  -- frozen tick must record nothing further.
  session:setForegroundHold(false)
  session:updateFixed({})
  writes = camera.history.writes
  session:setForegroundHold(true)
  session:updateFixed({})
  Assert.equal(camera.history.writes, writes, "re-holding after release pushes no history")
  Assert.equal(player.fieldX, 5, "re-holding synthesizes no step")
  Assert.equal(player.motion, "idle", "re-holding keeps the avatar settled")
end

-- A battle hold freezes world simulation but keeps field-audio policy live:
-- every frozen tick still runs the audio update while actors stay still.
function T.foreground_hold_keeps_field_audio_live()
  local audioTicks = 0
  local actorSteps = 0
  local session = FieldSession.new(baseOptions({
    player = steppingPlayer(),
    audio = {
      updateField = function()
        audioTicks = audioTicks + 1
      end,
      play = function() end,
    },
    actors = {
      beginFixedStep = function() end,
      step = function()
        actorSteps = actorSteps + 1
      end,
    },
  }))
  session:setForegroundHold(true)
  for _ = 1, 5 do
    session:updateFixed({})
  end
  Assert.equal(audioTicks, 5, "field audio policy ticks on every frozen update")
  Assert.equal(actorSteps, 0, "actors stay frozen while audio runs")
  session:setForegroundHold(false)
end

-- A locked area preview covers the destination while the covered map entry
-- runs underneath it: the entry's own transition init, actor publication, and
-- load script advance through the ordinary scheduler path, while gameplay
-- (player steps, autonomous actors, menu arbitration) stays frozen. A fresh
-- action edge pressed while a covered load script still owns the field
-- reaches that script through the scheduler, never the preview skip.
function T.a_locked_preview_advances_the_covered_map_entry_without_gameplay()
  local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
  local transitionInputs = {}
  local transition = {
    phase = FieldTransition.PHASES.preview,
    locked = true,
    updateFixed = function(_, input)
      transitionInputs[#transitionInputs + 1] = input
      return false
    end,
    start = function()
      error("a locked preview never starts a second warp", 2)
    end,
  }
  local schedulerSteps = 0
  local schedulerInputs = {}
  local loadStarted = false
  local settled = false
  local scheduler = {
    step = function(_, _, snapshot)
      schedulerSteps = schedulerSteps + 1
      -- The session lends one scratch table every tick and the borrower
      -- must not retain it, so record the observed edge value immediately.
      schedulerInputs[#schedulerInputs + 1] = snapshot.pressedAction == true
    end,
    playerInputLocked = function()
      return false
    end,
    playerInputOwned = function()
      return false
    end,
    foregroundEnvironmentId = function()
      if loadStarted and not settled then
        return "cover-init"
      end
      return nil
    end,
    foregroundTrigger = function()
      return nil
    end,
  }
  local order = {}
  local currentLifecycle = nil
  local controller = {
    hasLifecycle = function(_, lifecycle)
      return lifecycle == "on_transition" or lifecycle == "on_load" or lifecycle == "on_resume"
    end,
    startLifecycle = function(_, lifecycle)
      order[#order + 1] = lifecycle
      currentLifecycle = lifecycle
      if lifecycle == "on_load" then
        loadStarted = true
      end
      return true
    end,
    isLifecycleSettled = function()
      return currentLifecycle ~= "on_load" or settled
    end,
  }
  local entered = 0
  local beginSteps = 0
  local actorSteps = 0
  local player = defaultPlayer()
  local playerSteps = 0
  local baseUpdate = player.updateFixed
  player.updateFixed = function(self, input)
    playerSteps = playerSteps + 1
    return baseUpdate(self, input)
  end
  player.collapseRenderInterpolation = function() end
  local host = applicationHostFake()
  local session = FieldSession.new(baseOptions({
    player = player,
    transition = transition,
    scriptScheduler = scheduler,
    initController = controller,
    applicationHost = host,
    actors = {
      cameraTargetId = function()
        return nil
      end,
      beginFixedStep = function()
        beginSteps = beginSteps + 1
      end,
      step = function()
        actorSteps = actorSteps + 1
      end,
    },
    enterMapActors = function()
      entered = entered + 1
    end,
  }))
  session:beginMapEntry()
  for _ = 1, 4 do
    session:updateFixed({})
  end
  Assert.equal(session.mapEntryController:currentStage(), "load_running", "the covered load stays unsettled")
  Assert.equal(entered, 1, "covered actor entry publishes exactly once")
  Assert.deepEqual(order, { "on_transition", "on_load" }, "covered lifecycles start in order")
  -- The covered load outlasts the opaque preview hold: forty fixed ticks
  -- pass with no readiness, no resume, and no gameplay of any kind.
  for tick = 1, 40 do
    if tick == 6 then
      session:updateFixed({ actionPressed = true })
    else
      session:updateFixed({})
    end
  end
  Assert.equal(session.mapEntryController:currentStage(), "load_running", "genuine settlement is awaited")
  Assert.isFalse(session:destinationWorldPresentable(), "an unsettled load is never presentable")
  Assert.equal(entered, 1, "actors never publish twice under the cover")
  Assert.equal(schedulerSteps, 40, "the scheduler polls exactly once per covered tick")
  Assert.equal(beginSteps, 40, "actor framing runs exactly once per covered tick")
  Assert.equal(actorSteps, 0, "autonomous actors freeze under the cover")
  Assert.equal(playerSteps, 0, "the player never steps under the cover")
  Assert.equal(player.fieldX, 4, "the player holds its tile under the cover")
  Assert.equal(player.fieldZ, 13, "the player holds its tile under the cover")
  Assert.deepEqual(host.openedTicks, {}, "the Start Menu never arbitrates under the cover")
  local pressedActionSeen = 0
  for _, pressed in ipairs(schedulerInputs) do
    if pressed then
      pressedActionSeen = pressedActionSeen + 1
    end
  end
  Assert.equal(pressedActionSeen, 1, "the covered script receives the fresh action exactly once")
  local previewInput = transitionInputs[4 + 6]
  local previewEdge = previewInput ~= nil and previewInput.actionPressed or nil
  Assert.isNil(previewEdge, "a covered script owns the fresh action edge, not the preview skip")
  -- The script answers on its own lane; only then does the entry settle.
  settled = true
  session:updateFixed({})
  Assert.isTrue(session:destinationWorldPresentable(), "settlement makes the destination presentable")
  Assert.equal(
    session.mapEntryController:currentStage(),
    "await_presentation",
    "settlement parks at presentation, never gameplay"
  )
  Assert.equal(entered, 1, "settlement publishes no second actor set")
  for _, lifecycle in ipairs(order) do
    Assert.isFalse(lifecycle == "on_resume", "gameplay resume never overtakes the covered reveal")
  end
  Assert.equal(session.tick, 45, "every covered tick advances the session clock exactly once")
end

-- A locked preview without entry scripts still completes the covered entry:
-- actor publication runs once under the opaque image and the destination
-- parks at presentation with no added delay and no gameplay resume.
function T.a_locked_preview_without_entry_scripts_still_reaches_presentation()
  local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
  local transition = {
    phase = FieldTransition.PHASES.preview,
    locked = true,
    updateFixed = function()
      return false
    end,
    start = function()
      error("a locked preview never starts a second warp", 2)
    end,
  }
  local schedulerSteps = 0
  local scheduler = {
    step = function()
      schedulerSteps = schedulerSteps + 1
    end,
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
  }
  local starts = {}
  local controller = {
    hasLifecycle = function()
      return false
    end,
    startLifecycle = function(_, lifecycle)
      starts[#starts + 1] = lifecycle
      return true
    end,
    isLifecycleSettled = function()
      return true
    end,
  }
  local entered = 0
  local player = defaultPlayer()
  player.collapseRenderInterpolation = function() end
  local session = FieldSession.new(baseOptions({
    player = player,
    transition = transition,
    scriptScheduler = scheduler,
    initController = controller,
    enterMapActors = function()
      entered = entered + 1
    end,
  }))
  session:beginMapEntry()
  for _ = 1, 6 do
    session:updateFixed({})
  end
  Assert.isTrue(session:destinationWorldPresentable(), "a scriptless covered entry becomes presentable")
  Assert.equal(
    session.mapEntryController:currentStage(),
    "await_presentation",
    "a scriptless covered entry parks at presentation"
  )
  Assert.equal(entered, 1, "covered actor entry publishes exactly once")
  Assert.deepEqual(starts, {}, "no lifecycle starts without entry scripts")
end

-- The session camera for a live script focus samples the focus's own
-- fractional world position on every fixed tick: mid-motion ticks pan
-- strictly between the committed endpoints while the script tile holds,
-- and the commit tick rests exactly on the published endpoint. The
-- session reuses its single target record instead of allocating per tick.
local function focusMap()
  return {
    mapId = 61,
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, fieldX, fieldZ)
        return fieldX >= 0 and fieldX < 32 and fieldZ >= 0 and fieldZ < 32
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
    mapSymbol = "test-map",
    scene = {},
    cameraType = 4,
    fieldData = { events = { objects = {}, background = {}, warps = {}, coordinates = {} } },
    release = function() end,
    updateAnimated = function() end,
  }
end

local function focusManager(map)
  local mgr = FieldActorManager.new({
    assets = {
      references = {},
      knows = function()
        return false
      end,
      acquire = function()
        error("focus sampling acquires no visual", 0)
      end,
      release = function() end,
      total = function()
        return 0
      end,
    },
    policy = { variableSprites = { first = 101, last = 117, variableBase = 0x4020 } },
  })
  mgr:enterMap(map, FieldEventState.new())
  return mgr
end

function T.focus_camera_target_tracks_fractional_world_between_commits()
  local map = focusMap()
  local mgr = focusManager(map)
  local id = mgr:createCameraTarget(10, 5)
  local recorded = {}
  local camera = {
    updateFixed = function(_, target)
      recorded[#recorded + 1] = { x = target.x, y = target.y, z = target.z, ref = target }
    end,
  }
  local session = FieldSession.new(baseOptions({ currentMap = map, actors = mgr, camera = camera }))
  session:updateFixed({})
  local rest = assert(recorded[1], "the live focus must feed the camera")
  mgr:beginScriptedAction(id, { action = "walk", direction = "east", distance = "near", speed = "normal" })
  mgr:advanceScriptedAction(id, 4, 8)
  session:updateFixed({})
  local mid = assert(recorded[2], "mid-motion motion must feed the camera")
  local midPosition = assert(mgr:getPosition(id), "the focus keeps its position mid-motion")
  Assert.equal(midPosition.fieldX, 10, "the script tile stays committed mid-motion")
  Assert.equal(midPosition.fieldZ, 5, "the script tile stays committed mid-motion")
  mgr:advanceScriptedAction(id, 8, 8)
  session:updateFixed({})
  local full = assert(recorded[3], "the full travel tick must feed the camera")
  local travel = full.x - rest.x
  Assert.isTrue(travel ~= 0, "an east walk must displace the camera target")
  local progress = (mid.x - rest.x) / travel
  Assert.isTrue(progress > 0 and progress < 1, "the camera target pans strictly between its endpoints mid-motion")
  Assert.isTrue(mid.ref == rest.ref, "the session reuses its camera target record")
  mgr:commitScriptedAction(id)
  session:updateFixed({})
  local settled = assert(recorded[4], "the commit tick must feed the camera")
  local committed = assert(mgr:getPosition(id), "the focus keeps its position after commit")
  Assert.equal(committed.fieldX, 11, "commit publishes the destination tile")
  Assert.equal(settled.x, full.x, "the camera rests on the committed endpoint")
  mgr:dispose()
end

function T.ordinary_camera_target_projects_its_committed_tile()
  local map = focusMap()
  local position = { fieldX = 2, fieldZ = 3, worldY = 0 }
  local actors = {
    beginFixedStep = function() end,
    step = function() end,
    cameraTargetId = function()
      return "map:61:object:0"
    end,
    getPosition = function()
      return position
    end,
  }
  local recorded = {}
  local camera = {
    updateFixed = function(_, target)
      recorded[#recorded + 1] = { x = target.x, y = target.y, z = target.z }
    end,
  }
  local session = FieldSession.new(baseOptions({ currentMap = map, actors = actors, camera = camera }))
  session:updateFixed({})
  local expected = FieldCoordinates.fieldToWorld(map, 2, 3, 0)
  Assert.deepEqual(
    recorded[1],
    { x = expected.x, y = expected.y, z = expected.z },
    "an ordinary target projects its committed tile"
  )
end

function T.absent_camera_target_sample_follows_the_player()
  local map = focusMap()
  local actors = {
    beginFixedStep = function() end,
    step = function() end,
    cameraTargetId = function()
      return "map:61:object:0"
    end,
    getPosition = function()
      return nil
    end,
  }
  local recorded = {}
  local camera = {
    updateFixed = function(_, target)
      recorded[#recorded + 1] = { x = target.x, y = target.y, z = target.z }
    end,
  }
  local player = defaultPlayer()
  player.worldX, player.worldY, player.worldZ = 1.25, 2.5, 3.75
  local session = FieldSession.new(baseOptions({ currentMap = map, actors = actors, camera = camera, player = player }))
  session:updateFixed({})
  Assert.deepEqual(recorded[1], { x = 1.25, y = 2.5, z = 3.75 }, "no sample falls back to the player")
end

function T.half_fractional_pair_is_rejected_not_projected()
  for _, position in ipairs({
    { fieldX = 2, fieldZ = 3, worldY = 0, worldX = 5 },
    { fieldX = 2, fieldZ = 3, worldY = 0, worldZ = 7 },
  }) do
    local map = focusMap()
    local actors = {
      beginFixedStep = function() end,
      step = function() end,
      cameraTargetId = function()
        return "map:61:object:0"
      end,
      getPosition = function()
        return position
      end,
    }
    local session =
      FieldSession.new(baseOptions({ currentMap = map, actors = actors, camera = { updateFixed = function() end } }))
    local ok = pcall(function()
      session:updateFixed({})
    end)
    Assert.isFalse(ok, "half a fractional world pair must fault, never silently project")
  end
end

-- A save that loads standing on tall grass must look like standing in it:
-- completing map entry emits the standing tile's terrain response once,
-- so the grass overlay covers the player exactly as a walked-in step
-- would. Idle ticks afterwards never re-emit.
function T.standing_grass_emits_its_overlay_once_map_entry_completes()
  local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
  local emitted = {}
  local standX, standZ = 4, 13
  local player = defaultPlayer()
  player.fieldX, player.fieldZ = standX, standZ
  local session = FieldSession.new(baseOptions({
    player = player,
    currentMap = {
      mapId = 61,
      coordinateOrigin = { x = 0, z = 0 },
      collision = {
        containsLocal = function()
          return true
        end,
        getLocal = function()
          return { behavior = MetatileBehavior.BEHAVIOR.TALL_GRASS }
        end,
      },
      fieldData = { events = { warps = {} } },
      updateAnimated = function() end,
    },
    terrainEffects = {
      updateFixed = function() end,
      emitAll = function(_, responses)
        emitted[#emitted + 1] = responses
      end,
    },
    initController = {
      hasLifecycle = function()
        return false
      end,
      startLifecycle = function()
        return false
      end,
    },
    autoAcknowledgePresentation = true,
  }))
  session:beginMapEntry()
  local guard = 0
  while session.mapEntryController:isActive() and guard < 20 do
    session:updateFixed({})
    guard = guard + 1
  end
  Assert.isFalse(session.mapEntryController:isActive(), "map entry completes")
  Assert.equal(#emitted, 1, "the standing tile emits its grass response exactly once")
  Assert.equal(#emitted[1], 1, "the standing tile resolves to one grass response")
  Assert.equal(emitted[1][1].kind, "tall_grass", "the standing tile response names its grass")
  Assert.equal(emitted[1][1].fieldX, standX, "the standing response anchors the player tile")
  Assert.equal(emitted[1][1].fieldZ, standZ, "the standing response anchors the player tile")
  session:updateFixed({})
  session:updateFixed({})
  Assert.equal(#emitted, 1, "idle ticks never re-emit the standing overlay")
end

-- The gym mechanism is the one owner asked about a completed step before the
-- coordinate event, warp and ordinary-step owners run: a claimed step finishes
-- the tick without ever being published as an ordinary step.
function T.a_gym_mechanism_claims_the_completed_step_before_ordinary_publication()
  local player = steppingPlayer()
  local claimed = {}
  local mechanism = {
    tryClaimCompletedStep = function(_, step)
      claimed[#claimed + 1] = step
      return #claimed == 1
    end,
    fuchsiaBumpCue = function()
      return { handled = false }
    end,
    noteViridianSlide = function()
    end,
  }
  local session = FieldSession.new(baseOptions({ player = player, gymMechanism = mechanism }))
  session:updateFixed({})
  Assert.equal(#claimed, 1, "the mechanism is asked once for the completed step")
  Assert.equal(claimed[1].fieldX, 5, "the claim carries the committed tile")
  Assert.equal(claimed[1].mapId, 61, "and the map it completed on")
  Assert.isNil(session:takeCommittedStep(), "a claimed step is never published as an ordinary step")
  session:updateFixed({})
  Assert.equal(#claimed, 2, "the next completed step is asked again")
  Assert.notNil(session:takeCommittedStep(), "an unclaimed step still publishes")
end

-- Trainer sight hangs off the session's one ordinary-input admission seam:
-- the registered Apricorn Box, Start Menu, foreground hold, absent world,
-- and a mid-transition tick all refuse sight exactly like they refuse the
-- player's own step.
function T.trainer_sight_admission_mirrors_ordinary_input_gates()
  local function idleSession()
    return FieldSession.new(baseOptions({}))
  end
  Assert.isTrue(idleSession():admitsTrainerSight(), "an idle field admits trainer sight")
  do
    local session = idleSession()
    session.kurtBoxHost = {
      isBrowseActive = function()
        return true
      end,
    }
    Assert.isFalse(session:admitsTrainerSight(), "the registered Apricorn Box refuses sight")
  end
  do
    local session = idleSession()
    local host = session.applicationHost
    host.isActive = function()
      return true
    end
    Assert.isFalse(session:admitsTrainerSight(), "the Start Menu refuses sight")
  end
  do
    local session = idleSession()
    session:setForegroundHold(true)
    Assert.isFalse(session:admitsTrainerSight(), "a foreground hold refuses sight")
  end
  do
    local session = idleSession()
    session.overworld = {
      isPresent = function()
        return false
      end,
      updateFixed = function() end,
    }
    Assert.isFalse(session:admitsTrainerSight(), "an absent world refuses sight")
  end
  do
    local session = idleSession()
    session.transition.phase = "out"
    Assert.isFalse(session:admitsTrainerSight(), "a mid-transition tick refuses sight")
  end
end

-- Retail input priority: an eligible on-frame map script keeps the tick even
-- when trainer sight is also eligible. Sight admission rides the session's
-- single ordinary-input arbiter immediately after a refused on-frame script,
-- never before it. A test that only covers an already-active foreground
-- script cannot catch this ordering bug.
function T.trainer_sight_yields_to_eligible_on_frame_script()
  local function idleSessionWithFrame(evaluateFrame)
    local session = FieldSession.new(baseOptions({
      initController = {
        startLifecycle = function()
          return false
        end,
        evaluateFrame = evaluateFrame,
      },
    }))
    return session
  end
  local onFrameCalls = 0
  local sightCalls = 0
  local session = idleSessionWithFrame(function()
    onFrameCalls = onFrameCalls + 1
    return true
  end)
  session:setTrainerSightClaim(function()
    sightCalls = sightCalls + 1
    return true
  end)
  local tickBefore = session.tick
  session:updateFixed({})
  Assert.equal(session.tick, tickBefore + 1, "the eligible on-frame script consumes the tick")
  Assert.equal(onFrameCalls, 1, "the on-frame table runs first")
  Assert.equal(sightCalls, 0, "sight never runs when the frame script takes the tick")
  -- Once the frame script refuses and sight stays eligible, sight claims
  -- the next eligible tick.
  local session2 = idleSessionWithFrame(function()
    return false
  end)
  local sightCalls2 = 0
  session2:setTrainerSightClaim(function()
    sightCalls2 = sightCalls2 + 1
    return true
  end)
  local tickBefore2 = session2.tick
  session2:updateFixed({})
  Assert.equal(session2.tick, tickBefore2 + 1, "sight consumes its eligible tick")
  Assert.equal(sightCalls2, 1, "sight claims the tick the frame script refused")
end

-- A mid-step player (walking or jumping, as a rider crossing a sight ray
-- at speed) is never sight-claimed before the movement update: the script
-- lock would freeze the in-flight step with locomotion still active, and
-- the trainer approach waits on that locomotion ending. The completed-step
-- claim owns the arrival tile instead, where the step has settled idle.
function T.trainer_sight_never_claims_a_mid_step_player_before_its_arrival()
  for _, motion in ipairs({ "walking", "jumping" }) do
    local player = defaultPlayer()
    player.motion = motion
    local session = FieldSession.new(baseOptions({ player = player }))
    local sightCalls = 0
    session:setTrainerSightClaim(function()
      sightCalls = sightCalls + 1
      return true
    end)
    session:updateFixed({})
    Assert.equal(sightCalls, 0, "sight does not claim while " .. motion .. " is in flight")
    player.motion = "idle"
    session:updateFixed({})
    Assert.equal(sightCalls, 1, "sight claims once the player settles " .. motion)
  end
end

-- Retail ordinary-input priority: trainer sight beats fresh lower-priority
-- edges (Start menu, registered item, incoming call) on the same tick.
-- Sight runs after active-owner gates and the settled boundary but before
-- fresh arbitration, so a trainer in a sight ray cannot be postponed by
-- opening the menu. Thrown sight claims propagate instead of masquerading
-- as a refused sighting.
function T.trainer_sight_beats_fresh_menu_edge()
  local opened = {}
  local host = applicationHostFake()
  function host:requestOpen(tick)
    opened[#opened + 1] = tick
    return true
  end
  local input = {
    snapshot = function()
      return { menuPressed = true }
    end,
    uiSnapshot = function()
      return {}
    end,
    clearEdges = function() end,
  }
  local session = FieldSession.new(baseOptions({ applicationHost = host, input = input }))
  local sightCalls = 0
  session:setTrainerSightClaim(function()
    sightCalls = sightCalls + 1
    return true
  end)
  local tickBefore = session.tick
  session:updateFixed({})
  Assert.equal(session.tick, tickBefore + 1, "the winning claim consumes the tick")
  Assert.equal(sightCalls, 1, "sight runs")
  Assert.equal(#opened, 0, "the fresh menu edge never opens when sight is eligible")
end

function T.trainer_sight_throw_propagates_without_partial_claim()
  local session = FieldSession.new(baseOptions({}))
  session:setTrainerSightClaim(function()
    error("sight boom", 0)
  end)
  local ok, err = pcall(function()
    session:updateFixed({})
  end)
  Assert.isFalse(ok, "a thrown sight claim is visible")
  Assert.isTrue(tostring(err):find("sight boom", 1, true) ~= nil, "the invariant failure propagates")
end

-- Retail FieldInput_Process checks trainer sight on the arrival frame, after
-- the avatar has moved onto the committed tile and before the step reaches
-- poison, repel, or random-encounter work. A step into a sight ray must
-- therefore be claimed by sight instead of being published for an encounter
-- roll on the arrival tile.
function T.trainer_sight_on_the_arrival_tile_claims_the_step_before_encounter_admission()
  local player = steppingPlayer()
  local sightTiles = {}
  local session = FieldSession.new(baseOptions({ player = player }))
  session:setTrainerSightClaim(function()
    sightTiles[#sightTiles + 1] = player.fieldX
    return player.fieldX == 5
  end)
  session:updateFixed({})
  Assert.equal(sightTiles[#sightTiles], 5, "sight is evaluated on the committed arrival tile")
  Assert.isNil(session:takeCommittedStep(), "the sight-claimed step never reaches encounter admission")
end

-- The Fuchsia verdict belongs to the on-foot blocked path only: bike and
-- surf bumps keep the generic thud without asking the mechanism, a ledge
-- bump never asks, and a warp-silent bump asks nothing (so it can start
-- no flash as a side effect).
local function bumpGatingSession(tiles, preparePlayer)
  local asked, played = {}, {}
  local mechanism = {
    tryClaimCompletedStep = function()
      return false
    end,
    fuchsiaBumpCue = function(_, fieldX, fieldZ)
      asked[#asked + 1] = { fieldX = fieldX, fieldZ = fieldZ }
      return { handled = true, sequence = "SEQ_SE_GS_TOUMEINAKABEHIT" }
    end,
    noteViridianSlide = function()
    end,
  }
  local session, player = movementSession({
    tiles = tiles,
    gymMechanism = mechanism,
    audio = {
      updateField = function() end,
      play = function(_, sequence)
        played[#played + 1] = sequence
      end,
      playFootstep = function(_, sequence)
        played[#played + 1] = "footstep:" .. sequence
      end,
    },
  })
  if preparePlayer ~= nil then
    preparePlayer(player)
  end
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  return asked, played
end

-- One gating matrix over the on-foot blocked path: only that path asks
-- the verdict, and only a handled verdict replaces the thud. Bike and
-- surf are distinct traversals of the same "walking only" gate, a ledge
-- bump never asks, and a warp-silent bump asks nothing (so it can start
-- no flash as a side effect).
function T.the_fuchsia_verdict_gates_only_the_on_foot_wall_thud()
  local blocked = { ["1:4"] = { blocked = true } }
  local scenarios = {
    {
      label = "bicycle",
      tiles = blocked,
      prepare = function(player)
        player:setCycling(true)
      end,
      asked = {},
      firstSound = "SEQ_SE_DP_WALL_HIT",
    },
    {
      label = "surf",
      tiles = blocked,
      prepare = function(player)
        player:setTraversalMode("surfing")
      end,
      asked = {},
      firstSound = "SEQ_SE_DP_WALL_HIT",
    },
    {
      label = "ledge",
      tiles = {
        ["1:4"] = { behavior = MetatileBehavior.BEHAVIOR.JUMP_EAST },
        ["2:4"] = { blocked = true },
      },
      asked = {},
      firstSound = "SEQ_SE_DP_WALL_HIT",
    },
    {
      label = "warp-silent",
      tiles = { ["1:4"] = { blocked = true, behavior = MetatileBehavior.BEHAVIOR.DOOR } },
      asked = {},
      silent = true,
    },
    {
      label = "on-foot wall",
      tiles = blocked,
      asked = { { fieldX = 1, fieldZ = 4 } },
      firstSound = "SEQ_SE_GS_TOUMEINAKABEHIT",
    },
  }
  for _, scenario in ipairs(scenarios) do
    local asked, played = bumpGatingSession(scenario.tiles, scenario.prepare)
    Assert.deepEqual(asked, scenario.asked, scenario.label .. " asks the verdict exactly as gated")
    if scenario.silent then
      for _, sequence in ipairs(played) do
        Assert.isTrue(
          sequence ~= "SEQ_SE_DP_WALL_HIT" and sequence ~= "SEQ_SE_GS_TOUMEINAKABEHIT",
          "a warp bump stays silent: " .. sequence
        )
      end
    else
      Assert.equal(played[1], scenario.firstSound, scenario.label .. " bump answers its gated sound")
    end
  end
end

-- A spin-slide's loop sound starts when its task starts on a slide tile and
-- stops when the task frees itself against a blocked direction.
function T.a_spin_slide_loop_sound_starts_and_stops_with_the_task()
  local played, stopped = {}, {}
  local session, player = movementSession({
    tiles = { ["1:4"] = { behavior = 64 }, ["2:4"] = { blocked = true } },
    audio = {
      updateField = function() end,
      play = function(_, sequence)
        played[#played + 1] = sequence
      end,
      playFootstep = function()
      end,
      stopSequenceWithFade = function(_, sequence, frames)
        stopped[#stopped + 1] = { sequence = sequence, frames = frames }
      end,
    },
  })
  session:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 1, 40 do
    session:updateFixed({})
    if #stopped > 0 then
      break
    end
  end
  Assert.equal(player.fieldX, 1, "the blocked slide direction freed the task on the slide tile")
  local started = false
  for _, sequence in ipairs(played) do
    if sequence == "SEQ_SE_DP_F209" then
      started = true
    end
  end
  Assert.isTrue(started, "the spin-slide loop starts with the task")
  Assert.isTrue(#stopped >= 1, "the loop stops when the task frees")
  Assert.equal(stopped[1].sequence, "SEQ_SE_DP_F209")
  Assert.equal(stopped[1].frames, 0)
  -- Walking off the slide tile ends the restart cycle.
  for _ = 1, 40 do
    session:updateFixed({ heldDirection = "west", pressedDirection = "west" })
    if player.fieldX == 0 and player.motion == "idle" then
      break
    end
  end
  Assert.equal(player.fieldX, 0, "the player walks off the slide tile")
end

return { tests = T }
