-- FieldActorManager tests freeze the object-actor lifecycle: flag visibility,
-- surface resolution, the occupancy index, idempotent map entry, and balanced
-- visual acquire/release.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local IceBlocks = require("libs.hgss.src.field.IceBlocks")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldObjectSave = require("libs.hgss.src.save.FieldObjectSave")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldRegion = require("libs.hgss.src.world.FieldRegion")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")

local T = {}

local POLICY = {
  variableSprites = { first = 101, last = 117, variableBase = 0x4020 },
}

---@class FieldActorManagerTest.Assets
---@field references table<integer, integer>
---@field knows fun(self: FieldActorManagerTest.Assets, spriteId: integer): boolean
---@field acquire fun(self: FieldActorManagerTest.Assets, spriteId: integer): table
---@field release fun(self: FieldActorManagerTest.Assets, spriteId: integer)
---@field total fun(self: FieldActorManagerTest.Assets): integer
local function throwsCode(code, fn)
  local err = Assert.throws(fn)
  Assert.isTrue(Errors.is(err), "expected a structured error, got " .. tostring(err))
  Assert.equal(err.code, code, "expected " .. code .. ", got " .. Errors.format(err))
  return err
end

-- Plate 0 is the ground; plate 1 is stacked four units above it on x >= 8, so
-- surface selection and same-x/z different-surface occupancy are testable.
-- Plate 2 duplicates plate 0's height over x 20..24 to force an exact tie.
local function terrain()
  return TerrainSurface.new({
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
      {
        id = 1,
        minX = 8,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 4,
        slopeClass = "flat",
      },
      {
        id = 2,
        minX = 20,
        minZ = 0,
        maxX = 24,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
end

local function object(overrides)
  local event = {
    index = 0,
    objectEventId = 0,
    spriteId = 99,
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
    x = 2,
    z = 3,
    y = 0,
  } --[[@as table<string, unknown>]]
  for key, value in pairs(overrides or {}) do
    rawset(event, key, value)
  end
  return event --[[@as FieldActorEvent]]
end

local function rawObjectEventY(runtimeTileY)
  return runtimeTileY * 16 * 4096
end

local function runtimeMap(objects, mapId)
  local map = {
    mapId = mapId or 61,
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 40 and z >= 0 and z < 32
      end,
    },
    terrain = terrain(),
    mapSymbol = "test-map",
    sceneRuntime = nil,
    scene = {},
    terrainDependencyHash = "test-terrain",
    fieldRegion = {},
    cameraType = 4,
    fieldData = { events = { objects = objects, background = {}, warps = {}, coordinates = {} } },
    release = function() end,
    updateAnimated = function() end,
  } --[[@as RuntimeFieldMap]]
  return map
end

local function sourceRegionMap(objects, surfaceIdBase, sourceTerrain)
  local map = runtimeMap(objects)
  local region = FieldRegion.new(map.collision, sourceTerrain, {}, "0:0", surfaceIdBase)
  map.collision = region.collision
  map.terrain = region.terrain
  map.fieldRegion = region
  return map
end

local function flatPlate(id, minX, maxX, distance)
  return {
    id = id,
    minX = minX,
    minZ = 0,
    maxX = maxX,
    maxZ = 32,
    normal = { x = 0, y = 1, z = 0 },
    distance = distance,
    slopeClass = "flat",
  }
end

-- Stands in for FieldActorAssetProvider: same acquire/release/knows contract,
-- with a reference tally so leaks are visible to the tests.
local function fakeAssets(known)
  local assets = {
    references = {},
    knows = function(_, spriteId)
      return known[spriteId] == true
    end,
    acquire = function(self, spriteId)
      self.references[spriteId] = (self.references[spriteId] or 0) + 1
      return { spriteId = spriteId, visual = FieldActorFixture.visual(spriteId) }
    end,
    release = function(self, spriteId)
      local count = self.references[spriteId] or 0
      assert(count > 0, "unbalanced release of spriteId " .. spriteId)
      self.references[spriteId] = count - 1
    end,
    total = function(self)
      local sum = 0
      for _, count in pairs(self.references) do
        sum = sum + count
      end
      return sum
    end,
  } --[[@as FieldActorManagerTest.Assets]]
  return assets
end

local function manager(objects, opts)
  opts = opts or {}
  local assets = opts.assets or fakeAssets({ [99] = true, [34] = true, [29] = true, [0] = true })
  local eventState = opts.eventState or FieldEventState.new()
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY, autonomyRng = opts.autonomyRng })
  local map = opts.map or runtimeMap(objects)
  mgr:enterMap(map, eventState, opts.restoredObjects)
  return mgr, eventState, assets, map
end

local function capturedUpperSnapshot()
  local objects = { object({ x = 9, z = 3 }) }
  local map = sourceRegionMap(objects, 0, terrain())
  local mgr = manager(objects, { map = map })
  mgr:setPosition("map:61:object:0", { fieldX = 9, fieldZ = 3, worldY = 4 })

  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  mgr:dispose()
  return assert(validated)
end

local function candidate(fieldX, fieldZ, surfaceId)
  return { fieldX = fieldX, fieldZ = fieldZ, surfaceId = surfaceId }
end

local function getAt(mgr, mapId, fieldX, fieldZ, surfaceId)
  return mgr:getAt(mapId, candidate(fieldX, fieldZ, surfaceId))
end

local function forceAutonomy(mgr, direction, onStep)
  mgr.autonomy = {
    rng = {},
    profiles = {},
    states = {},
    isOrdinary = function()
      return true
    end,
    detach = function() end,
    applyPendingMovementType = function() end,
    state = function(_, actorId)
      return {
        movementType = assert(mgr:getById(actorId)).movementType,
        profile = { kind = "wander" },
      }
    end,
    step = function(_, actorId, capability)
      if onStep then
        onStep(capability)
      end
      capability:walk(actorId, direction)
    end,
  }
end

local function deterministicRng(values)
  local index = 0
  return {
    nextInt = function(_, maximum)
      index = index + 1
      local value = assert(values[index], "deterministic autonomy roll is missing")
      Assert.isTrue(value >= 0 and value < maximum, "deterministic autonomy roll must fit its bound")
      return value
    end,
  }
end

local function stableCandidate(fieldX, fieldZ, surfaceId, cellKey, sourceSurfaceId)
  return {
    fieldX = fieldX,
    fieldZ = fieldZ,
    surfaceId = surfaceId,
    cellKey = cellKey,
    sourceSurfaceId = sourceSurfaceId,
  }
end

function T.visible_objects_become_actors_and_flagged_ones_do_not()
  local eventState = FieldEventState.new({ flags = { [413] = true } })
  local mgr = manager({
    object({ objectEventId = 0, eventFlag = 401 }),
    object({ objectEventId = 1, spriteId = 34, eventFlag = 413, x = 4 }),
  }, { eventState = eventState })
  Assert.notNil(mgr:getById("map:61:object:0"))
  Assert.isNil(mgr:getById("map:61:object:1"))
  Assert.equal(#mgr:drawRecords(), 1)
end

function T.legacy_empty_object_bucket_keeps_source_actor_initialization()
  local mgr = manager({ object({}) }, { restoredObjects = {} })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor:getFieldPosition().fieldX, 2)
  Assert.equal(actor:getFieldPosition().fieldZ, 3)
  Assert.equal(actor.movementType, "stationary")
  mgr:dispose()
end

function T.restored_effective_movement_type_is_applied_to_the_actor()
  local actorId = "map:61:object:0"
  local mgr = manager({ object({ movementType = "stationary" }) }, {
    restoredObjects = {
      schema = "g4-field-objects-v1",
      rng = { state = 7, calls = 0 },
      actors = {
        [actorId] = {
          actorId = actorId,
          mapId = 61,
          objectEventId = 0,
          sourceMovementType = "stationary",
          movementType = "wander_north_south",
          fieldX = 2,
          fieldZ = 3,
          facing = "south",
          managerOrder = 0,
          controller = { kind = "wander", timer = 4 },
        },
      },
    },
  })
  local actor = assert(mgr:getById(actorId))
  Assert.equal(actor.movementType, "wander_north_south")
  Assert.equal(mgr.autonomy:state(actorId).movementType, "wander_north_south")
  mgr:dispose()
end

function T.nonresident_restore_is_explicit_and_not_replayed_on_reentry()
  local map = runtimeMap({ object({ x = 2, z = 3 }) })
  map.coverage = {
    containsGlobal = function(_, fieldX)
      return fieldX < 10
    end,
  }
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local actorId = "map:61:object:0"
  local snapshot = {
    schema = "g4-field-objects-v1",
    rng = { state = 7, calls = 0 },
    actors = {
      [actorId] = {
        actorId = actorId,
        mapId = 61,
        objectEventId = 0,
        sourceMovementType = "stationary",
        movementType = "wander_north_south",
        fieldX = 34,
        fieldZ = 3,
        facing = "north",
        managerOrder = 0,
        controller = { kind = "wander", timer = 0 },
      },
    },
  }
  local mgr = FieldActorManager.new({ assets = fakeAssets({ [99] = true }), policy = POLICY })
  local eventState = FieldEventState.new()

  mgr:enterMap(map, eventState, snapshot)
  local actor = assert(mgr:getById(actorId))
  Assert.equal(actor:getFieldPosition().fieldX, 34)
  Assert.equal(actor.facing, "north")
  Assert.equal(actor.movementType, "wander_north_south")
  Assert.isFalse(actor:isResident())
  Assert.isNil(actor:getSurfaceId())
  local initialRngCalls = mgr.autonomy:captureRng().calls
  local stepped, stepError = pcall(function()
    mgr:step(1)
    mgr:step(2)
  end)
  Assert.isTrue(stepped, tostring(stepError))
  Assert.equal(mgr.autonomy:captureRng().calls, initialRngCalls, "a nonresident actor must not advance autonomy")
  Assert.isTrue(mgr:isPausable(actorId), "a nonresident actor must not start an autonomous action")
  Assert.isFalse(actor:isResident())
  Assert.isNil(actor:getSurfaceId())
  Assert.equal(#mgr:drawRecords(), 0, "a nonresident actor must remain outside the physical projection")
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  Assert.isNil(captured.actors[actorId].cellKey)
  mgr.autonomy.rng:nextInt(100)

  mgr:leaveMap(map.mapId)
  mgr:enterMap(map, eventState)
  actor = assert(mgr:getById(actorId))
  Assert.equal(actor:getFieldPosition().fieldX, 2)
  Assert.equal(actor.movementType, "stationary")
  Assert.equal(mgr.autonomy:captureRng().calls, 1)
  mgr:dispose()
end

function T.deferred_movement_type_capture_keeps_effective_profile_and_pending_type_distinct()
  local actorId = "map:61:object:0"
  local map = runtimeMap({ object({ movementType = "wander_north_south", xRange = -1, yRange = -1 }) })
  map.terrain:plate(0).cellKey = "0:0"
  map.terrain:plate(0).sourceSurfaceId = 0
  local mgr = manager(map.fieldData.events.objects, { map = map })
  local actor = assert(mgr:getById(actorId))
  mgr:step(1)
  Assert.isFalse(mgr:isPausable(actorId))

  mgr:setMovementType(actorId, "look_north")
  local record = mgr:captureObjects().actors[actorId]
  Assert.equal(record.movementType, "wander_north_south")
  Assert.equal(record.controller.kind, "wander")
  Assert.equal(record.controller.pendingMovementType, "look_north")
  Assert.equal(actor.movementType, "wander_north_south")
  mgr:dispose()
end

function T.preempting_autonomy_applies_deferred_movement_type_before_scripted_action()
  local actorId = "map:61:object:0"
  local mgr = manager({ object({ movementType = "wander_north_south", xRange = -1, yRange = -1 }) })
  for tick = 1, 32 do
    mgr:step(tick)
    if not mgr:isPausable(actorId) then
      break
    end
  end
  Assert.isFalse(mgr:isPausable(actorId))

  mgr:setMovementType(actorId, "look_north")
  mgr:beginScriptedAction(actorId, { action = "walk", direction = "east", speed = "normal" })
  mgr:advanceScriptedAction(actorId, 8, 8)
  mgr:commitScriptedAction(actorId)

  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  local record = captured.actors[actorId]
  Assert.equal(record.movementType, "look_north")
  Assert.isNil(record.controller.pendingMovementType)
  Assert.equal(assert(mgr:getById(actorId)).movementType, "look_north")
  mgr:dispose()
end

function T.follower_presentation_offset_is_visible_for_one_fixed_tick_without_moving_actor()
  local actorId = "map:61:object:0"
  local mgr = manager({ object({ x = 2, z = 3 }) })
  local actor = assert(mgr:getById(actorId))
  local committedPosition = actor:getFieldPosition()
  local committedWorld = actor:getWorldPosition()

  mgr:beginScriptedAction(actorId, {
    action = "presentation_offset",
    x = 1 / 16,
    y = 0,
    z = 0,
    ticks = 1,
  })
  Assert.equal(actor:getPresentationOffset().x, 0, "beginning the action does not apply presentation eagerly")
  mgr:advanceScriptedAction(actorId, 0, 1)
  Assert.equal(actor:getPresentationOffset().x, 0.0625, "progress zero exposes the first fixed-tick interval")
  Assert.deepEqual(actor:getFieldPosition(), committedPosition, "presentation does not change committed field tiles")
  Assert.deepEqual(actor:getWorldPosition(), committedWorld, "presentation does not change committed world position")

  mgr:advanceScriptedAction(actorId, 1, 1)
  mgr:commitScriptedAction(actorId)
  Assert.deepEqual(actor:getPresentationOffset(), { x = 0, y = 0, z = 0 }, "completion clears the render offset")
  Assert.deepEqual(actor:getFieldPosition(), committedPosition, "completion leaves committed field tiles unchanged")
  Assert.deepEqual(actor:getWorldPosition(), committedWorld, "completion leaves committed world position unchanged")
  mgr:dispose()
end

function T.failed_autonomy_attachment_rolls_back_actor_indexes_and_occupancy()
  local assets = fakeAssets({ [99] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  local map = runtimeMap({ object({ movementType = "not_a_movement_type" }) })
  Assert.throws(function()
    mgr:enterMap(map, FieldEventState.new())
  end)
  Assert.equal(#mgr:actorsOf(map.mapId), 0)
  Assert.equal(mgr:visualRevision(), 0)
  Assert.equal(assets:total(), 0)
  mgr:dispose()
end
function T.fixed_facing_movement_type_is_applied_on_the_field_tick()
  local mgr = manager({ object({ movementType = "look_north", facingDirection = "south" }) })
  local actor = assert(mgr:getById("map:61:object:0"))

  mgr:step(1)

  Assert.equal(actor.facing, "north")
  Assert.equal(actor:getFieldPosition().fieldX, 2)
  Assert.equal(actor:getFieldPosition().fieldZ, 3)
  mgr:dispose()
end

-- Logical actors survive outside the resident physical window, then reconcile
-- into draw/occupancy when the same logical zone admits their cell.
function T.logical_actors_survive_and_reconcile_physical_residency()
  local map = runtimeMap({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 34, z = 3 }),
  })
  map.collision.containsLocal = function(_, fieldX, fieldZ)
    return fieldX >= 0 and fieldX < 64 and fieldZ >= 0 and fieldZ < 32
  end
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local nearResident = true
  local farResident = false
  map.coverage = {
    containsGlobal = function(_, fieldX, fieldZ)
      if fieldZ < 0 or fieldZ >= 32 then
        return false
      end
      return (fieldX < 32 and nearResident) or (fieldX >= 32 and farResident)
    end,
  }
  local mgr = manager(map.fieldData.events.objects, { map = map })
  local initialRevision = mgr:visualRevision()
  local nearId = "map:61:object:0"
  local farId = "map:61:object:1"
  local nearActor = assert(mgr:getById(nearId))
  local farActor = assert(mgr:getById(farId), "logical actors must not be culled by 3x3 residency")
  nearActor:setFacing("west")
  Assert.notNil(getAt(mgr, 61, 2, 3, nearActor:getSurfaceId()))
  Assert.isNil(getAt(mgr, 61, 34, 3, 0))
  Assert.equal(#mgr:drawRecords(), 1, "only resident actors enter the draw projection")

  nearResident = false
  farResident = true
  mgr:reconcilePhysicalWorld()

  Assert.equal(mgr:getById(nearId), nearActor, "departing residency must preserve actor identity")
  Assert.equal(mgr:getById(farId), farActor, "entering residency must preserve actor identity")
  Assert.equal(nearActor.facing, "west", "departing residency must preserve mutable actor state")
  Assert.isNil(getAt(mgr, 61, 2, 3, nearActor:getSurfaceId()))
  Assert.equal(getAt(mgr, 61, 34, 3, farActor:getSurfaceId()), farActor)
  Assert.equal(#mgr:drawRecords(), 1, "only the newly resident actor enters the draw projection")
  Assert.equal(mgr:visualRevision(), initialRevision)
  mgr:dispose()
end

function T.physical_projection_keeps_centered_world_coordinates()
  local mgr = manager({ object({ x = 2, z = 3 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  local before = {
    worldX = actor:getWorldPosition().x,
    worldY = actor:getWorldPosition().y,
    worldZ = actor:getWorldPosition().z,
  }

  mgr:reconcilePhysicalWorld()

  Assert.equal(actor:getWorldPosition().x, before.worldX)
  Assert.equal(actor:getWorldPosition().y, before.worldY)
  Assert.equal(actor:getWorldPosition().z, before.worldZ)
  Assert.equal(actor:getWorldPosition().x, -13.5)
  Assert.equal(actor:getWorldPosition().y, 0)
  Assert.equal(actor:getWorldPosition().z, -12.5)
  Assert.equal(assert(getAt(mgr, 61, 2, 3, actor:getSurfaceId())), actor)
  local record = mgr:drawRecords()[1]
  Assert.equal(record.world.x, -13.5)
  Assert.equal(record.world.y, 0)
  Assert.equal(record.world.z, -12.5)
  mgr:dispose()
end

function T.actor_resolves_position_surface_and_world_anchor()
  local mgr = manager({ object({ x = 9, z = 3 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor:getFieldPosition().fieldX, 9)
  Assert.equal(actor:getFieldPosition().fieldZ, 3)
  -- Both plates cover x=9; the raw event Y hint selects the lower one.
  Assert.equal(actor:getSurfaceId(), 0)
  Assert.equal(actor:getWorldPosition().y, 0)
end

function T.raw_event_y_hint_selects_the_stacked_surface()
  local mgr = manager({ object({ x = 9, z = 3, y = rawObjectEventY(4) }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor:getSurfaceId(), 1)
  Assert.equal(actor:getWorldPosition().y, 4)
  Assert.equal(actor.sourceEvent.y, rawObjectEventY(4))
  Assert.isTrue(actor:getWorldPosition().y ~= actor.sourceEvent.y)
  mgr:dispose()

  local halfHeightMap = runtimeMap({ object({ x = 9, z = 3, y = 32768 }) })
  halfHeightMap.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 8,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 8,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0.5,
        slopeClass = "flat",
      },
      {
        id = 2,
        minX = 8,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 4,
        slopeClass = "flat",
      },
    },
  })
  local halfHeightMgr = manager(halfHeightMap.fieldData.events.objects, { map = halfHeightMap })
  local halfHeightActor = assert(halfHeightMgr:getById("map:61:object:0"))
  Assert.equal(halfHeightActor:getSurfaceId(), 1)
  Assert.equal(halfHeightActor:getWorldPosition().y, 0.5)
  halfHeightMgr:dispose()
end

function T.saved_actor_round_trip_uses_the_captured_source_surface()
  local objects = { object({ x = 9, z = 3 }) }
  local sourceMap = sourceRegionMap(objects, 0, terrain())
  local mgr = manager(objects, { map = sourceMap })
  local actor = assert(mgr:getById("map:61:object:0"))

  Assert.equal(actor:getSurfaceId(), 0)
  Assert.equal(actor.cellKey, "0:0")
  Assert.equal(actor:getSourceSurfaceId(), 0)
  mgr:setPosition(actor.actorId, { fieldX = 9, fieldZ = 3, worldY = 4 })
  Assert.equal(actor:getSurfaceId(), 1)
  Assert.equal(actor:getSourceSurfaceId(), 1)
  Assert.equal(actor:getWorldPosition().y, 4)

  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  local record = assert(validated).actors[actor.actorId]
  Assert.equal(record.cellKey, "0:0")
  Assert.equal(record.sourceSurfaceId, 1)
  mgr:dispose()

  local restoredObjects = { object({ x = 9, z = 3 }) }
  local restoredMap = sourceRegionMap(restoredObjects, 10, terrain())
  local restoredMgr = manager(restoredObjects, { map = restoredMap, restoredObjects = validated })
  local restored = assert(restoredMgr:getById(actor.actorId))

  Assert.equal(restored.cellKey, "0:0")
  Assert.equal(restored:getSourceSurfaceId(), 1)
  Assert.equal(restored:getSurfaceId(), 11, "restore must reconstruct the current composite surface id")
  Assert.equal(restored:getWorldPosition().y, 4)
  Assert.equal(restored.sourceEvent.y, object({}).y)
  Assert.equal(restoredMgr:getAt(61, stableCandidate(9, 3, 11, "0:0", 1)), restored)
  Assert.isNil(restoredMgr:getAt(61, stableCandidate(9, 3, 10, "0:0", 0)))
  restoredMgr:dispose()
end

function T.missing_saved_source_surface_fails_before_y_fallback()
  local snapshot = capturedUpperSnapshot()
  local record = snapshot.actors["map:61:object:0"]
  record.fieldX = 21
  record.fieldZ = 3

  local objects = { object({ x = 9, z = 3 }) }
  local map = sourceRegionMap(
    objects,
    10,
    TerrainSurface.new({
      plates = {
        flatPlate(0, 0, 32, 0),
        flatPlate(2, 20, 24, 0),
      },
    })
  )
  local assets = fakeAssets({ [99] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })

  throwsCode("ACTOR_SURFACE_MISSING", function()
    mgr:enterMap(map, FieldEventState.new(), snapshot)
  end)
  Assert.isNil(mgr.maps[61], "a failed restore must not publish its entry")
  Assert.isNil(mgr.currentMapId, "a failed restore must not publish an active map")
  Assert.equal(#mgr:drawRecords(), 0, "a failed restore must not publish draw records")
  Assert.equal(assets:total(), 0, "a failed restore must release staged visuals")
  mgr:dispose()
end

function T.saved_source_surface_must_cover_the_saved_tile()
  local snapshot = capturedUpperSnapshot()
  local record = snapshot.actors["map:61:object:0"]
  record.fieldX = 35
  record.fieldZ = 3

  local objects = { object({ x = 9, z = 3 }) }
  local map = sourceRegionMap(
    objects,
    10,
    TerrainSurface.new({
      plates = {
        flatPlate(0, 0, 40, 0),
        flatPlate(1, 8, 20, 4),
        flatPlate(2, 32, 40, 0),
      },
    })
  )
  local assets = fakeAssets({ [99] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })

  throwsCode("ACTOR_SURFACE_MISSING", function()
    mgr:enterMap(map, FieldEventState.new(), snapshot)
  end)
  Assert.isNil(mgr.maps[61], "a non-covering restore must not publish its entry")
  Assert.equal(#mgr:drawRecords(), 0, "a non-covering restore must not publish draw records")
  Assert.equal(assets:total(), 0, "a non-covering restore must release staged visuals")
  mgr:dispose()
end

function T.identity_less_saved_actor_restore_keeps_the_source_y_selector()
  local objects = { object({ x = 9, z = 3, y = rawObjectEventY(4) }) }
  local map = runtimeMap(objects)
  local mgr = manager(objects, { map = map })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor:getSurfaceId(), 1)
  Assert.equal(actor:getWorldPosition().y, 4)

  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  Assert.isNil(assert(validated).actors[actor.actorId].cellKey)
  mgr:dispose()

  local restoredMap = runtimeMap({ object({ x = 9, z = 3, y = rawObjectEventY(4) }) })
  local restoredMgr = manager(restoredMap.fieldData.events.objects, {
    map = restoredMap,
    restoredObjects = validated,
  })
  local restored = assert(restoredMgr:getById(actor.actorId))
  Assert.isNil(restored.cellKey)
  Assert.isNil(restored:getSourceSurfaceId())
  Assert.equal(restored:getSurfaceId(), 1)
  Assert.equal(restored:getWorldPosition().y, 4)
  Assert.equal(restored.sourceEvent.y, rawObjectEventY(4))
  restoredMgr:dispose()
end

function T.reprojection_uses_the_raw_event_y_hint_when_the_surface_is_stale()
  local mgr = manager({ object({ x = 9, z = 3, y = rawObjectEventY(4) }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  actor:numericState().surfaceId = 99

  mgr:reconcilePhysicalWorld()

  Assert.equal(actor:getSurfaceId(), 1)
  Assert.equal(actor:getWorldPosition().y, 4)
  mgr:dispose()
end

-- A resident tile with no terrain plate keeps the event's own height and
-- carries no surface, as the retail height lookup does when no plate exists.
function T.actor_on_an_uncovered_tile_keeps_its_event_height_without_a_surface()
  local mgr, _, _, map = manager({ object({ x = 35, z = 3, y = rawObjectEventY(2) }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  local expected = FieldCoordinates.fieldToWorld(map, 35, 3, 2)
  Assert.isTrue(actor:isResident(), "the uncovered tile is inside permission coverage")
  Assert.isNil(actor:getSurfaceId(), "no plate means no surface")
  Assert.equal(actor:getWorldPosition().y, 2, "the event height is kept")
  Assert.equal(actor:getWorldPosition().x, expected.x, "the world position still follows the tile")
  Assert.equal(actor:getWorldPosition().z, expected.z, "the world position still follows the tile")
  mgr:dispose()
end

function T.uncovered_actor_survives_reprojection_and_stepping()
  local mgr = manager({ object({ x = 35, z = 3, y = rawObjectEventY(2) }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  mgr:reconcilePhysicalWorld()
  mgr:step(1)
  Assert.isNil(actor:getSurfaceId())
  Assert.equal(actor:getWorldPosition().y, 2)
  mgr:dispose()
end

function T.incomplete_source_surface_identity_is_fatal()
  local map = runtimeMap({ object({}) })
  map.terrain:plate(0).sourceSurfaceId = 0
  local err = Assert.throws(function()
    manager(map.fieldData.events.objects, { map = map })
  end)
  Assert.isTrue(
    type(err) == "string" and string.find(err, "source surface identity is incomplete", 1, true) ~= nil,
    "incomplete source identity must not be synthesized"
  )
end

function T.equally_near_surfaces_are_ambiguous_rather_than_guessed()
  throwsCode("ACTOR_SURFACE_AMBIGUOUS", function()
    manager({ object({ x = 21, z = 3 }) })
  end)
end

function T.unexpected_surface_resolution_errors_propagate_unchanged()
  -- Out-of-coverage is not an actor-surface condition: the coordinate failure
  -- must reach the caller as itself, not as ACTOR_SURFACE_MISSING.
  throwsCode("FIELD_COORDINATES_OUT_OF_COVERAGE", function()
    manager({ object({ x = 50, z = 3 }) })
  end)
end

function T.duplicate_object_event_ids_are_rejected()
  throwsCode("ACTOR_DUPLICATE_ID", function()
    manager({ object({ objectEventId = 0 }), object({ objectEventId = 0, x = 4 }) })
  end)
end

-- Pinned HGSS source spawns every flag-clear object event onto its declared
-- cell with no co-location check (MapObject_CreateFromInitArgs), and its tile
-- lookup answers the first object in manager order
-- (MapObjectManager_GetFirstObjectWithXAndZ). Co-spawned solid actors
-- therefore share the cell, with the earliest source event as the
-- deterministic winner for collision and interaction; both remain live.
function T.two_solid_source_actors_on_one_cell_share_it_with_a_deterministic_winner()
  local mgr, eventState = manager({
    object({ objectEventId = 0, eventFlag = 401 }),
    object({ objectEventId = 1, spriteId = 34 }),
  })
  local first = assert(mgr:getById("map:61:object:0"))
  local second = assert(mgr:getById("map:61:object:1"))
  Assert.equal(mgr:getAt(61, candidate(2, 3, 0)), first)
  Assert.equal(mgr:getCollisionAt(61, candidate(2, 3, 0)), first)
  local held = {}
  for _, actor in ipairs(mgr:actorsOf(61)) do
    held[actor.actorId] = true
  end
  Assert.isTrue(held["map:61:object:0"] and held["map:61:object:1"], "both co-spawned actors stay live")
  -- Removing the winner promotes the surviving twin without touching its cell.
  eventState:setFlag(401)
  mgr:step(1)
  Assert.isNil(mgr:getById("map:61:object:0"))
  Assert.equal(mgr:getAt(61, candidate(2, 3, 0)), second)
  Assert.equal(mgr:getCollisionAt(61, candidate(2, 3, 0)), second)
  mgr:dispose()
end

function T.destroying_a_non_solid_actor_keeps_the_solid_occupant()
  local mgr, eventState, assets = manager({
    object({ objectEventId = 0, eventFlag = 401 }),
    object({ objectEventId = 1, eventFlag = 402, solid = false }),
  })
  -- The non-solid actor shares the cell but never occupies it.
  Assert.notNil(mgr:getById("map:61:object:1"))
  Assert.equal(assert(getAt(mgr, 61, 2, 3, 0)).actorId, "map:61:object:0")
  eventState:setFlag(402)
  mgr:step(1)
  Assert.isNil(mgr:getById("map:61:object:1"))
  Assert.equal(assert(getAt(mgr, 61, 2, 3, 0), "the solid occupant survived").actorId, "map:61:object:0")
  Assert.notNil(getAt(mgr, 61, 2, 3, 0))
  Assert.equal(assets:total(), 1)
end

function T.failed_public_move_preserves_the_existing_occupant()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  })
  local occupant = assert(mgr:getById("map:61:object:1"))
  throwsCode("ACTOR_OCCUPANCY_CONFLICT", function()
    mgr:setPosition("map:61:object:0", { fieldX = 8, fieldZ = 3 })
  end)
  Assert.equal(mgr:getAt(61, candidate(8, 3, occupant:getSurfaceId())), occupant)
  Assert.equal(mgr:getCollisionAt(61, candidate(8, 3, occupant:getSurfaceId())), occupant)
  mgr:dispose()
end

function T.uncompiled_sprite_is_fatal()
  throwsCode("ACTOR_VISUAL_MISSING", function()
    manager({ object({ spriteId = 148 }) })
  end)
end

-- Each live actor owns one stable numeric storage slot on its map's store,
-- and hot manager reads must resolve that authoritative cdata record rather
-- than a mirrored Lua field that could drift out of sync.
function T.hot_actor_reads_resolve_the_authoritative_numeric_record_not_a_mirrored_lua_field()
  local mgr = manager({ object({}) })
  local actor = assert(mgr:getById("map:61:object:0"))
  assert(actor:numericSlot(), "an actor must own a stable numeric storage slot")
  actor:numericState().fieldX = 77
  local position = assert(mgr:getPosition("map:61:object:0"))
  Assert.equal(position.fieldX, 77, "manager reads must resolve the authoritative cdata record, not a stale mirror")
  mgr:dispose()
end

-- A construction failure after numeric-slot allocation must release the slot
-- exactly once, leaving unrelated live actors' storage untouched and the
-- freed slot available for reuse -- mirroring the existing visual rollback.
function T.failed_reconstruction_releases_its_numeric_slot_without_disturbing_the_rest_of_the_map()
  local eventState = FieldEventState.new({ flags = { [402] = true } })
  local mgr, _, assets = manager({
    object({ objectEventId = 0, eventFlag = 401 }),
    object({ objectEventId = 1, eventFlag = 402, facingDirection = "northwest" }),
  }, { eventState = eventState })
  local survivor = assert(mgr:getById("map:61:object:0"))
  local survivorSlot = assert(survivor:numericSlot(), "a live actor must own a stable numeric storage slot")

  eventState:clearFlag(402)
  throwsCode("ACTOR_FACING_INVALID", function()
    mgr:step(1)
  end)

  Assert.isNil(mgr:getById("map:61:object:1"), "the failed construction must not publish an actor")
  Assert.equal(survivor:numericSlot(), survivorSlot, "an unrelated actor's numeric slot must be untouched")
  Assert.notNil(getAt(mgr, 61, 2, 3, 0), "the surviving actor's occupancy must be untouched")
  Assert.equal(assets:total(), 1, "the failed construction must return its visual like the enter-map path does")
  mgr:dispose()
end

-- Removing an actor releases its numeric slot, and the actor created later on
-- the same map entry must observe freshly initialized state rather than the
-- previous occupant's visibility, position, or presence values.
function T.a_recreated_actor_observes_clean_state_after_slot_release()
  local eventState = FieldEventState.new()
  local mgr = manager({ object({ eventFlag = 401 }) }, { eventState = eventState })
  local first = assert(mgr:getById("map:61:object:0"))
  assert(first:numericSlot(), "a live actor must own a stable numeric storage slot")
  mgr:hide("map:61:object:0")
  mgr:setPosition("map:61:object:0", { fieldX = 9, fieldZ = 3 })

  eventState:setFlag(401)
  mgr:step(1)
  Assert.isNil(mgr:getById("map:61:object:0"), "setting the flag must destroy the actor and release its slot")

  eventState:clearFlag(401)
  mgr:step(2)
  local second = assert(mgr:getById("map:61:object:0"))
  assert(second:numericSlot(), "a recreated actor must own a stable numeric storage slot")
  Assert.isTrue(mgr:isVisible("map:61:object:0"), "a reacquired slot must not leak the previous visibility")
  local position = assert(mgr:getPosition("map:61:object:0"))
  Assert.equal(position.fieldX, 2, "a reacquired slot must not leak the previous field position")
  Assert.equal(position.fieldZ, 3, "a reacquired slot must not leak the previous field position")
  Assert.notNil(getAt(mgr, 61, 2, 3, 0), "the recreated actor must reclaim its source occupancy")
  mgr:dispose()
end

-- While a field script foreground owns the field, flag writes do not touch
-- live map objects (retail SetFlag/ClearFlag only record state); they wait
-- for the next map entry to reconcile presence from the current flags.
function T.deferred_presence_sync_holds_flag_changes_until_a_forced_reconcile()
  local deferred = true
  local eventState = FieldEventState.new({ flags = { [401] = true } })
  local assets = fakeAssets({ [99] = true })
  local mgr = FieldActorManager.new({
    assets = assets,
    policy = POLICY,
    presenceSyncDeferred = function()
      return deferred
    end,
  })
  local map = runtimeMap({ object({ eventFlag = 401 }) })
  mgr:enterMap(map, eventState)
  Assert.isNil(mgr:getById("map:61:object:0"))

  eventState:clearFlag(401)
  deferred = false
  mgr:syncEventStateChanges()
  Assert.isNil(mgr:getById("map:61:object:0"), "a script flag write waits for map entry even after the script ends")
  mgr:syncEventStateChanges(true)
  Assert.notNil(mgr:getById("map:61:object:0"), "the forced map-entry reconcile materializes the actor")

  deferred = true
  eventState:setFlag(401)
  deferred = false
  mgr:syncEventStateChanges()
  Assert.notNil(mgr:getById("map:61:object:0"), "a script flag set leaves the live actor in place")
  mgr:syncEventStateChanges(true)
  Assert.isNil(mgr:getById("map:61:object:0"), "the forced map-entry reconcile retires the actor")

  eventState:clearFlag(401)
  mgr:syncEventStateChanges()
  Assert.notNil(mgr:getById("map:61:object:0"), "a non-script flag change still applies on the normal sync")
end

function T.begin_fixed_step_captures_current_map_actors_without_advancing_them()
  local mgr = manager({
    object({ eventFlag = 401 }),
    object({ index = 1, objectEventId = 1, x = 8, z = 8, eventFlag = 402 }),
  })

  local function advance(actorId)
    local actor = assert(mgr:getById(actorId))
    local start = actor:getWorldPosition()
    actor:beginAction({
      action = "walk",
      direction = "east",
      distance = "near",
      speed = "normal",
      start = {
        fieldX = actor:getFieldPosition().fieldX,
        fieldZ = actor:getFieldPosition().fieldZ,
        worldX = start.x,
        worldY = start.y,
        worldZ = start.z,
        surfaceId = 0,
        resident = true,
      },
      dest = {
        fieldX = actor:getFieldPosition().fieldX + 1,
        fieldZ = actor:getFieldPosition().fieldZ,
        worldX = start.x + 1,
        worldY = start.y,
        worldZ = start.z,
        surfaceId = 0,
        resident = true,
      },
      durationTicks = 8,
    }, "script")
    actor:advanceAction(2, 8)
    return actor
  end

  local first = advance("map:61:object:0")
  local second = advance("map:61:object:1")
  local firstPoseTick, secondPoseTick = first:getPoseTick(), second:getPoseTick()
  mgr:beginFixedStep()

  for _, actor in ipairs({ first, second }) do
    local previous, current = actor:renderPosition(0), actor:renderPosition(1)
    Assert.equal(previous.x, current.x, "the baseline pass captures each actor's current X")
    Assert.equal(previous.y, current.y, "the baseline pass captures each actor's current Y")
    Assert.equal(previous.z, current.z, "the baseline pass captures each actor's current Z")
  end
  Assert.equal(first:getPoseTick(), firstPoseTick, "baseline capture does not advance the first actor's pose")
  Assert.equal(second:getPoseTick(), secondPoseTick, "baseline capture does not advance the second actor's pose")
  mgr:dispose()
end

function T.enter_map_replacement_switches_fixed_and_draw_traversal()
  local firstObjects = { object({ objectEventId = 0 }), object({ objectEventId = 1, x = 4 }) }
  local mgr, eventState = manager(firstObjects, { map = runtimeMap(firstObjects, 17) })
  mgr.autonomy.isOrdinary = function()
    return false
  end

  local trace = {}
  local function traceActors(mapId)
    for _, actor in ipairs(mgr.maps[mapId].store:orderedActors()) do
      local actorId = actor.actorId
      local advance = actor.advancePresentationTick
      actor.advancePresentationTick = function(self, ...)
        trace[#trace + 1] = actorId
        return advance(self, ...)
      end
    end
  end
  traceActors(17)

  mgr:beginFixedStep()
  mgr:step(1)
  Assert.deepEqual(trace, { "map:17:object:0", "map:17:object:1" })
  local firstRecords = mgr:drawRecords()
  Assert.equal(firstRecords[1].actorId, "map:17:object:0")
  Assert.equal(firstRecords[2].actorId, "map:17:object:1")

  local secondObjects = { object({ objectEventId = 0 }), object({ objectEventId = 1, x = 4 }) }
  mgr:enterMap(runtimeMap(secondObjects, 29), eventState)
  traceActors(29)
  trace = {}
  mgr:beginFixedStep()
  mgr:step(2)

  Assert.isNil(mgr.maps[17], "publishing the destination retires the previous entry")
  Assert.equal(mgr.currentMapId, 29)
  Assert.deepEqual(trace, { "map:29:object:0", "map:29:object:1" })
  local secondRecords = mgr:drawRecords()
  Assert.equal(#secondRecords, 2)
  Assert.equal(secondRecords[1].actorId, "map:29:object:0")
  Assert.equal(secondRecords[2].actorId, "map:29:object:1")
  mgr:dispose()
end

function T.leaving_current_map_clears_fixed_step_and_retained_draw_records()
  local mgr = manager({ object({}) })
  Assert.notNil(mgr:activeMap(), "the actor manager exposes its current live map identity")
  local actor = assert(mgr:getById("map:61:object:0"))
  local advances = 0
  local advance = actor.advancePresentationTick
  actor.advancePresentationTick = function(self, ...)
    advances = advances + 1
    return advance(self, ...)
  end
  local records = mgr:drawRecords()
  Assert.equal(#records, 1)

  mgr:leaveMap(61)
  Assert.isNil(mgr:activeMap(), "leaving clears the active map identity before its resources retire")
  mgr:beginFixedStep()
  mgr:step(1)

  Assert.equal(advances, 0, "retired actors do not advance after leave")
  Assert.isTrue(mgr:drawRecords() == records, "the retained record array remains reusable")
  Assert.equal(#records, 0, "leaving the current map removes stale draw records")
  mgr:dispose()
end

function T.manager_fixed_and_draw_traversal_use_the_store_order_view()
  local mgr, eventState = manager({
    object({ objectEventId = 0, eventFlag = 401 }),
    object({ objectEventId = 1, eventFlag = 402, x = 4 }),
  })
  local store = mgr.maps[61].store
  local actors = store:orderedActors()
  local view = store:orderedActorsView()
  Assert.isTrue(view == store:orderedActorsView())
  Assert.isTrue(view[1] == actors[1] and view[2] == actors[2], "the borrowed order contains the same actors")
  actors[1] = actors[2]
  Assert.isFalse(store:orderedActors()[1] == actors[1], "orderedActors remains an independent snapshot")

  mgr:beginFixedStep()
  local records = mgr:drawRecords()
  Assert.equal(#records, 2)
  Assert.equal(records[1].actorId, "map:61:object:0")
  Assert.equal(records[2].actorId, "map:61:object:1")

  eventState:setFlag(401)
  mgr:step(1)
  Assert.equal(store:actorCount(), 1)
  Assert.isTrue(store:orderedActorsView()[1] == store:getActor("map:61:object:1"))
  Assert.equal(#mgr:drawRecords(), 1)
  mgr:dispose()
end

function T.autonomy_reuses_capability_callbacks_and_current_player_facts()
  local mgr = manager({
    object({ objectEventId = 0, movementType = "look_north" }),
    object({ objectEventId = 1, movementType = "look_north", x = 4 }),
  })
  local originalAutonomy = mgr.autonomy
  local observations = {}
  mgr.autonomy = {
    isOrdinary = function()
      return true
    end,
    step = function(_, actorId, capability)
      observations[#observations + 1] = {
        actorId = actorId,
        capability = capability,
        setFacing = capability.setFacing,
        walk = capability.walk,
        patternStep = capability.patternStep,
        player = capability.player,
        playerX = capability.player and capability.player.fieldX or nil,
      }
      capability:setFacing(actorId, actorId:match("object:(%d+)$") == "0" and "north" or "east")
    end,
  } --[[@as FieldActorAutonomy]]

  local firstPlayer = { fieldX = 3, fieldZ = 5, positionYBand = 1 }
  mgr:step(1, { player = firstPlayer })
  local secondPlayer = { fieldX = 8, fieldZ = 9, positionYBand = -1 }
  mgr:step(2, { player = secondPlayer })
  mgr:step(3)

  Assert.equal(#observations, 6)
  local first = observations[1]
  for _, observation in ipairs(observations) do
    Assert.isTrue(observation.capability == first.capability, "the manager reuses one autonomy capability")
    Assert.isTrue(observation.setFacing == first.setFacing)
    Assert.isTrue(observation.walk == first.walk)
    Assert.isTrue(observation.patternStep == first.patternStep)
  end
  Assert.isTrue(observations[1].player == observations[2].player)
  Assert.isTrue(observations[1].player == observations[3].player, "player facts use retained manager storage")
  Assert.equal(observations[1].playerX, 3)
  Assert.equal(observations[2].playerX, 3)
  Assert.equal(observations[3].playerX, 8)
  Assert.equal(observations[4].playerX, 8)
  Assert.isNil(observations[5].player, "a context-free tick clears the player binding")
  Assert.isNil(observations[6].player)
  Assert.equal(firstPlayer.positionYBand, 1, "manager scratch never mutates caller facts")
  Assert.equal(mgr:getById("map:61:object:0").facing, "north")
  Assert.equal(mgr:getById("map:61:object:1").facing, "east")
  mgr.autonomy = originalAutonomy
  mgr:dispose()
end

function T.autonomy_failure_propagates_and_ends_the_tick()
  local mgr = manager({ object({ movementType = "look_north" }) })
  mgr.autonomy.step = function()
    error("autonomy probe failure", 0)
  end

  local err = Assert.throws(function()
    mgr:step(1)
  end)
  Assert.equal(err, "autonomy probe failure", "the original autonomy failure propagates")
  mgr:dispose()
end

function T.draw_records_fill_presentation_scratch_and_keep_snapshot_api_independent()
  local mgr = manager({ object({}) })
  local actor = assert(mgr:getById("map:61:object:0"))
  local firstSnapshot = actor:presentationState()
  local secondSnapshot = actor:presentationState()
  Assert.isFalse(firstSnapshot == secondSnapshot, "presentationState remains an allocating snapshot")
  firstSnapshot.gesturePose = "caller mutation"

  local scratch = { gesturePose = "stale", gestureTick = 99, gestureOffsetY = 17 }
  Assert.isTrue(actor:presentationStateInto(scratch) == scratch)
  Assert.isNil(scratch.gesturePose)
  Assert.isNil(scratch.gestureTick)
  Assert.equal(scratch.gestureOffsetY, 0)
  Assert.isNil(secondSnapshot.gesturePose, "snapshot mutation does not reach the actor")

  local record = mgr:drawRecords()[1]
  local records = mgr:drawRecords()
  Assert.isTrue(records[1] == record, "draw record identity stays retained")
  Assert.isNil(record.gesturePose)
  Assert.isNil(record.gestureTick)
  Assert.equal(record.world.y, actor:getWorldPosition().y)
  mgr:dispose()
end

function T.failed_actor_construction_releases_the_acquired_visual()
  -- The facing is validated inside FieldObjectActor.new, after the visual was
  -- acquired: the failed construction must return the visual to the provider.
  local assets = fakeAssets({ [99] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  throwsCode("ACTOR_FACING_INVALID", function()
    mgr:enterMap(runtimeMap({ object({ facingDirection = "northwest" }) }), FieldEventState.new())
  end)
  Assert.equal(assets:total(), 0)
end

function T.variable_sprite_resolves_to_the_hero_graphic_by_default()
  local mgr, _, assets = manager({ object({ spriteId = 101 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor.spriteId, 0)
  Assert.equal(assets.references[0], 1)
end

function T.variable_sprite_resolves_through_the_event_state_var()
  local eventState = FieldEventState.new({ vars = { [0x4020] = 34 } })
  local mgr, _, assets = manager({ object({ spriteId = 101 }) }, { eventState = eventState })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor.spriteId, 34)
  Assert.equal(actor.sourceEvent.spriteId, 101)
  Assert.equal(assets.references[34], 1)
end

function T.variable_sprite_re_resolves_at_each_object_creation()
  local eventState = FieldEventState.new({ flags = { [401] = true } })
  local mgr, _, assets = manager({ object({ spriteId = 101, eventFlag = 401 }) }, { eventState = eventState })
  Assert.isNil(mgr:getById("map:61:object:0"))
  eventState:setVar(0x4020, 34)
  eventState:clearFlag(401)
  mgr:step(1)
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.notNil(actor)
  Assert.equal(actor.spriteId, 34)
  Assert.equal(assets.references[34], 1)
end

function T.visual_sprite_requirements_are_distinct_and_revisioned()
  local mgr, eventState = manager({
    object({ objectEventId = 0, eventFlag = 401 }),
    object({ objectEventId = 1, spriteId = 99, x = 4 }),
    object({ objectEventId = 2, spriteId = 34, x = 6 }),
  })
  local initialRevision = mgr:visualRevision()
  local spriteIds = {}
  mgr:collectSpriteIds(spriteIds)
  Assert.isTrue(spriteIds[99])
  Assert.isTrue(spriteIds[34])

  mgr:step(1)
  Assert.equal(mgr:visualRevision(), initialRevision, "pose changes do not change visual requirements")

  eventState:setFlag(401)
  mgr:step(2)
  Assert.equal(mgr:visualRevision(), initialRevision + 1, "destroying an actor changes visual requirements")
  spriteIds = {}
  mgr:collectSpriteIds(spriteIds)
  Assert.isTrue(spriteIds[99], "a shared sprite remains required")
  Assert.isTrue(spriteIds[34])
end

function T.published_flag_actor_creation_and_destruction_invalidate_revision()
  local eventState = FieldEventState.new({ flags = { [401] = true } })
  local mgr = manager({ object({ eventFlag = 401 }) }, { eventState = eventState })
  local initialRevision = mgr:visualRevision()

  eventState:clearFlag(401)
  mgr:step(1)
  Assert.equal(mgr:visualRevision(), initialRevision + 1)

  eventState:setFlag(401)
  mgr:step(2)
  Assert.equal(mgr:visualRevision(), initialRevision + 2)
  mgr:dispose()
end

function T.occupancy_is_keyed_by_map_cell_and_surface()
  local mgr = manager({ object({ x = 9, z = 3 }) })
  Assert.notNil(getAt(mgr, 61, 9, 3, 0))
  Assert.isNil(getAt(mgr, 61, 9, 3, 1))
  Assert.isNil(getAt(mgr, 61, 8, 3, 0))
  Assert.isNil(getAt(mgr, 60, 9, 3, 0))
  Assert.equal(assert(getAt(mgr, 61, 9, 3, 0)).actorId, "map:61:object:0")
end

function T.resident_actor_iteration_includes_the_owning_map()
  local mgr, _, _, map = manager({ object({ x = 9, z = 3 }) })
  local observed = {}
  mgr:forEachResidentActor(function(actor, runtimeMap)
    observed[#observed + 1] = { actor = actor, runtimeMap = runtimeMap }
  end)
  Assert.equal(#observed, 1)
  Assert.equal(observed[1].actor.actorId, "map:61:object:0")
  Assert.equal(observed[1].runtimeMap, map)
  mgr:dispose()
end

function T.ice_block_push_lookup_resolves_the_adjacent_surface()
  local map = runtimeMap({ object({ x = 4, z = 5, spriteId = IceBlocks.SPRITE_ID }) })
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 4,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local mgr = manager({ object({ x = 4, z = 5, spriteId = IceBlocks.SPRITE_ID }) }, {
    map = map,
    assets = fakeAssets({ [99] = true, [34] = true, [29] = true, [0] = true, [IceBlocks.SPRITE_ID] = true }),
  })
  local actorId = IceBlocks.facingBlock(mgr, map, {
    fieldX = 3,
    fieldZ = 5,
    surfaceId = 0,
    worldY = 0,
    facing = "east",
  })
  Assert.equal(actorId, "map:61:object:0", "the neighboring plate's occupancy is queried")
  mgr:dispose()
end

function T.sliding_ice_block_detects_a_merge_on_the_next_surface()
  local events = {
    object({ x = 3, z = 5, spriteId = IceBlocks.SPRITE_ID }),
    object({ index = 1, objectEventId = 1, x = 4, z = 5, spriteId = IceBlocks.SPRITE_ID }),
  }
  local map = runtimeMap(events)
  map.collision = {
    containsLocal = function(_, x, z)
      return x >= 0 and x < 40 and z >= 0 and z < 32
    end,
    isBlockedLocal = function()
      return false
    end,
    getLocal = function()
      return { blocked = false, behavior = 32 }
    end,
  }
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 4,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local mgr = manager(events, {
    map = map,
    assets = fakeAssets({ [99] = true, [34] = true, [29] = true, [0] = true, [IceBlocks.SPRITE_ID] = true }),
  })
  local check = IceBlocks.slideCheck(mgr, map, { fieldX = 0, fieldZ = 0 }, "map:61:object:0", "east")
  Assert.isTrue(check.occupied, "the block on the neighboring terrain plate occupies the destination")
  Assert.equal(check.occupantBlock, "map:61:object:1", "the push resolves the merge target")
  Assert.isFalse(check.wall, "coplanar adjacent terrain does not become a wall")
  mgr:dispose()
end

function T.sliding_ice_block_does_not_merge_with_an_object_on_an_unrelated_elevation()
  local events = {
    object({ x = 3, z = 5, spriteId = IceBlocks.SPRITE_ID }),
    object({ index = 1, objectEventId = 1, x = 4, z = 5, spriteId = IceBlocks.SPRITE_ID }),
  }
  local map = runtimeMap(events)
  map.collision = {
    containsLocal = function(_, x, z)
      return x >= 0 and x < 40 and z >= 0 and z < 32
    end,
    isBlockedLocal = function()
      return false
    end,
    getLocal = function()
      return { blocked = false, behavior = 32 }
    end,
  }
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 4,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 4,
        slopeClass = "flat",
      },
    },
  })
  local mgr = manager(events, {
    map = map,
    assets = fakeAssets({ [99] = true, [34] = true, [29] = true, [0] = true, [IceBlocks.SPRITE_ID] = true }),
  })
  local check = IceBlocks.slideCheck(mgr, map, { fieldX = 0, fieldZ = 0 }, "map:61:object:0", "east")
  Assert.isFalse(check.occupied, "an actor on a higher surface is outside the block's collision band")
  Assert.isNil(check.occupantBlock)
  Assert.isTrue(check.wall, "the height change still stops the slide")
  mgr:dispose()
end

function T.recentered_surface_ids_do_not_change_actor_occupancy()
  local map = runtimeMap({ object({ x = 2, z = 3 }) })
  map.terrain = TerrainSurface.new({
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
        cellKey = "0:0",
        sourceSurfaceId = 12,
      },
      {
        id = 7,
        minX = 0,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 1,
        slopeClass = "flat",
        cellKey = "0:0",
        sourceSurfaceId = 12,
      },
    },
  })
  local projectedSurfaceId = 0
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "0:0" and sourceSurfaceId == 12 then
        return projectedSurfaceId
      end
      return nil
    end,
  }

  local mgr = manager(map.fieldData.events.objects, { map = map })
  local actor = assert(mgr:getById("map:61:object:0"))
  projectedSurfaceId = 7
  mgr:reconcilePhysicalWorld()

  local currentCandidate = {
    fieldX = 2,
    fieldZ = 3,
    surfaceId = 7,
    cellKey = "0:0",
    sourceSurfaceId = 12,
  }
  local oldCandidate = {
    fieldX = 2,
    fieldZ = 3,
    surfaceId = 0,
    cellKey = "0:0",
    sourceSurfaceId = 12,
  }
  Assert.equal(mgr:getAt(61, currentCandidate), actor, "current composite IDs must not replace source identity")
  Assert.equal(mgr:getAt(61, oldCandidate), actor, "old composite IDs must not change source occupancy")
  mgr:dispose()
end

function T.stacked_source_surfaces_keep_same_coordinates_distinct()
  local map = runtimeMap({
    object({ objectEventId = 0, x = 9, z = 3, y = 0 }),
    object({ objectEventId = 1, x = 9, z = 3, y = rawObjectEventY(4), spriteId = 34 }),
  })
  map.terrain = TerrainSurface.new({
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
        cellKey = "0:0",
        sourceSurfaceId = 20,
      },
      {
        id = 1,
        minX = 0,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 4,
        slopeClass = "flat",
        cellKey = "0:0",
        sourceSurfaceId = 21,
      },
    },
  })

  local sameSourceMap = runtimeMap({
    object({ objectEventId = 0, x = 9, z = 3, y = 0 }),
    object({ objectEventId = 1, x = 9, z = 3, y = rawObjectEventY(4), spriteId = 34 }),
  })
  sameSourceMap.terrain = TerrainSurface.new({
    plates = {
      map.terrain:plate(0),
      {
        id = 1,
        minX = 0,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 4,
        slopeClass = "flat",
        cellKey = "0:0",
        sourceSurfaceId = 20,
      },
    },
  })
  -- The same source surface under both plates is one occupancy cell: retail
  -- spawns both events, and the earliest source event wins deterministically.
  local sameMgr = manager(sameSourceMap.fieldData.events.objects, { map = sameSourceMap })
  local sameLower = assert(sameMgr:getById("map:61:object:0"))
  local sameUpper = assert(sameMgr:getById("map:61:object:1"))
  local sameCandidate = {
    fieldX = 9,
    fieldZ = 3,
    surfaceId = sameLower:getSurfaceId(),
    cellKey = "0:0",
    sourceSurfaceId = 20,
  }
  Assert.equal(sameMgr:getAt(61, sameCandidate), sameLower)
  Assert.equal(sameMgr:getCollisionAt(61, sameCandidate), sameLower)
  Assert.notNil(sameUpper, "the later co-spawned actor stays live")
  sameMgr:dispose()

  local mgr = manager(map.fieldData.events.objects, { map = map })
  local lower = assert(mgr:getById("map:61:object:0"))
  local upper = assert(mgr:getById("map:61:object:1"))
  local lowerCandidate = {
    fieldX = 9,
    fieldZ = 3,
    surfaceId = 1,
    cellKey = "0:0",
    sourceSurfaceId = 20,
  }
  local upperCandidate = {
    fieldX = 9,
    fieldZ = 3,
    surfaceId = 0,
    cellKey = "0:0",
    sourceSurfaceId = 21,
  }

  Assert.equal(mgr:getAt(61, lowerCandidate), lower)
  Assert.equal(mgr:getAt(61, upperCandidate), upper)
  mgr:dispose()
end

function T.preflight_probe_uses_event_rules_without_publishing_actors()
  local eventState = FieldEventState.new({ flags = { [401] = true } })
  local mgr, _, assets, source = manager({}, { eventState = eventState })
  local destination = runtimeMap({
    object({ objectEventId = 0, eventFlag = 401 }),
    object({ objectEventId = 1, solid = false }),
    object({ objectEventId = 2, x = 9, y = rawObjectEventY(4) }),
  }, 62)
  local revision = mgr:visualRevision()

  Assert.isNil(mgr:probeAt(destination, eventState, candidate(2, 3, 0)), "flagged and non-solid events do not occupy")
  Assert.isNil(mgr:probeAt(destination, eventState, candidate(9, 3, 0)), "a different surface does not occupy")
  local occupant = assert(mgr:probeAt(destination, eventState, candidate(9, 3, 1)))
  Assert.equal(occupant.objectEventId, 2)
  Assert.isNil(mgr.maps[62], "preflight must not publish a destination map")
  Assert.equal(mgr.currentMapId, source.mapId)
  Assert.equal(assets:total(), 0, "preflight must not acquire visuals")
  Assert.equal(mgr:visualRevision(), revision)
  mgr:dispose()
end

-- Both collision and interaction callers need semantic identity from a
-- probe, not just the numeric ids: the source event (for its scriptId) and
-- the resolved sprite id (using the same variable-sprite policy activation
-- uses), without ever acquiring a visual definition.
function T.probe_result_carries_source_event_and_resolved_sprite_identity()
  local eventState = FieldEventState.new()
  local mgr, _, assets = manager({}, { eventState = eventState })
  local destinationEvent = object({ objectEventId = 7, x = 9, z = 3, spriteId = 101 })
  local destination = runtimeMap({ destinationEvent }, 62)
  eventState:setVar(0x4020, 34)
  local revision = mgr:visualRevision()

  local occupant = assert(mgr:probeAt(destination, eventState, candidate(9, 3, 0)))
  Assert.equal(occupant.objectEventId, 7)
  Assert.equal(occupant.sourceEvent, destinationEvent, "the probe result must expose the source event")
  Assert.equal(occupant.spriteId, 34, "the probe result must resolve a variable sprite from the supplied event state")
  Assert.isNil(mgr.maps[62], "probing must not publish a destination map")
  Assert.equal(assets:total(), 0, "probing must not acquire a visual definition")
  Assert.equal(mgr:visualRevision(), revision)
  mgr:dispose()
end

-- Source data may declare co-located solid events (retail spawns both); the
-- preflight probe answers the first source-order match, the same actor
-- activation would claim as the deterministic occupancy winner.
function T.preflight_probe_answers_the_first_of_two_solid_events_on_one_surface()
  local mgr, _, _, source = manager({})
  local destination = runtimeMap({
    object({ objectEventId = 0 }),
    object({ objectEventId = 1, spriteId = 34 }),
  }, 62)
  local occupant = assert(mgr:probeAt(destination, FieldEventState.new(), candidate(2, 3, 0)))
  Assert.equal(occupant.objectEventId, 0)
  Assert.equal(occupant.actorId, "map:62:object:0")
  Assert.equal(mgr.currentMapId, source.mapId)
  Assert.isNil(mgr.maps[62])
  mgr:dispose()
end

function T.setting_a_flag_removes_draw_and_occupancy_on_one_tick()
  local mgr, eventState, assets = manager({ object({ eventFlag = 401 }) })
  Assert.equal(assets:total(), 1)
  eventState:setFlag(401)
  -- Nothing changes until the manager's fixed-tick boundary.
  Assert.notNil(mgr:getById("map:61:object:0"))
  mgr:step(1)
  Assert.isNil(mgr:getById("map:61:object:0"))
  Assert.equal(#mgr:drawRecords(), 0)
  Assert.isNil(getAt(mgr, 61, 2, 3, 0))
  Assert.equal(assets:total(), 0)
end

function T.clearing_a_flag_restores_the_actor_at_its_source_state()
  local eventState = FieldEventState.new({ flags = { [401] = true } })
  local mgr, _, assets = manager({ object({ eventFlag = 401, facingDirection = "west" }) }, { eventState = eventState })
  Assert.isNil(mgr:getById("map:61:object:0"))
  eventState:clearFlag(401)
  mgr:step(1)
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.notNil(actor)
  Assert.equal(actor.facing, "west")
  Assert.notNil(getAt(mgr, 61, 2, 3, 0))
  Assert.equal(assets:total(), 1)
end

function T.hiding_an_actor_drops_its_facing_override()
  local mgr, eventState = manager({ object({ eventFlag = 401 }) })
  mgr:getById("map:61:object:0"):pushFacingOverride({ owner = "test", facing = "north" })
  eventState:setFlag(401)
  mgr:step(1)
  eventState:clearFlag(401)
  mgr:step(2)
  Assert.equal(mgr:getById("map:61:object:0").facing, "south")
end

function T.entering_the_same_map_twice_is_idempotent()
  local mgr, eventState, assets, map = manager({ object({}) })
  local initialRevision = mgr:visualRevision()
  mgr:enterMap(map, eventState)
  Assert.equal(#mgr:drawRecords(), 1)
  Assert.equal(assets:total(), 1)
  Assert.equal(mgr:visualRevision(), initialRevision)
end

function T.publishing_an_empty_map_does_not_change_revision()
  local assets = fakeAssets({ [99] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  local eventState = FieldEventState.new()
  Assert.equal(mgr:visualRevision(), 0)

  mgr:enterMap(runtimeMap({}, 61), eventState)

  Assert.equal(mgr:visualRevision(), 0)
  mgr:dispose()
end

-- enterMap is the sole production activation seam: it must stage the
-- destination entry completely, and bind its event state, while the
-- previous active entry remains untouched, retiring the previous entry only
-- after the destination publication succeeds.
function T.enter_map_replacement_preserves_the_previous_entry_until_destination_construction_succeeds()
  local mgr, eventState, assets = manager({ object({}) })
  local failingReplacement = runtimeMap({ object({ facingDirection = "northwest" }) }, 61)

  throwsCode("ACTOR_FACING_INVALID", function()
    mgr:enterMap(failingReplacement, eventState)
  end)

  Assert.notNil(
    mgr:getById("map:61:object:0"),
    "a failed destination construction must not destroy the previous active entry"
  )
  Assert.equal(mgr.currentMapId, 61)
  Assert.equal(assets:total(), 1, "only the previous entry's visual remains referenced")
  mgr:dispose()
end

function T.enter_map_replacement_preserves_the_previous_entry_on_a_bind_failure()
  local mgr, _, assets = manager({ object({}) })
  local replacement = runtimeMap({ object({ objectEventId = 5, spriteId = 34 }) }, 61)
  local failingState = {
    isFlagSet = function()
      return false
    end,
    subscribe = function()
      error("event subscription failed", 0)
    end,
  }
  ---@cast failingState FieldEventState

  local ok, err = pcall(function()
    mgr:enterMap(replacement, failingState)
  end)
  Assert.isFalse(ok)
  Assert.equal(err, "event subscription failed")
  Assert.notNil(mgr:getById("map:61:object:0"), "a bind failure must not destroy the previous active entry")
  Assert.equal(mgr.currentMapId, 61)
  Assert.equal(assets:total(), 1, "the failed replacement's staged visual must not remain referenced")
  mgr:dispose()
end

function T.enter_map_replaces_the_same_map_id_without_losing_the_new_entry()
  local mgr, eventState, assets, source = manager({ object({}) })
  local replacement = runtimeMap({ object({ objectEventId = 5, spriteId = 34 }) }, source.mapId)

  mgr:enterMap(replacement, eventState)

  Assert.notNil(mgr:getById("map:61:object:5"), "the replacement entry must be published")
  Assert.isNil(mgr:getById("map:61:object:0"), "the previous entry is retired only after the replacement publishes")
  Assert.equal(mgr.maps[source.mapId].runtimeMap, replacement)
  Assert.equal(mgr.currentMapId, source.mapId)
  Assert.equal(assets:total(), 1)
  mgr:dispose()
end

function T.published_facade_follows_replace_then_leave_without_retired_actors()
  local assets = fakeAssets({ [99] = true, [34] = true })
  local eventState = FieldEventState.new()
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  mgr:enterMap(runtimeMap({ object({ objectEventId = 0, x = 2, z = 3 }) }, 61), eventState)
  Assert.equal(mgr.currentMapId, 61)
  Assert.notNil(mgr:getById("map:61:object:0"))

  mgr:enterMap(runtimeMap({ object({ objectEventId = 5, spriteId = 34, x = 4, z = 3 }) }, 61), eventState)
  Assert.notNil(mgr:getById("map:61:object:5"), "the replacement entry must be published")
  Assert.isNil(mgr:getById("map:61:object:0"), "the replaced entry must retire once the replacement publishes")
  Assert.equal(#mgr:actorsOf(61), 1)
  Assert.equal(assert(getAt(mgr, 61, 4, 3, 0)).actorId, "map:61:object:5")
  Assert.isNil(getAt(mgr, 61, 2, 3, 0))
  Assert.equal(mgr.currentMapId, 61)

  mgr:enterMap(runtimeMap({ object({ objectEventId = 7, spriteId = 34, x = 6, z = 3 }) }, 60), eventState)
  Assert.isNil(mgr.maps[61], "entering a destination retires the previous active entry")
  Assert.equal(#mgr:actorsOf(61), 0)
  Assert.isNil(mgr:getById("map:61:object:5"))
  Assert.isNil(getAt(mgr, 61, 4, 3, 0))
  Assert.isNil(mgr:getCollisionAt(61, candidate(4, 3, 0)))
  Assert.notNil(mgr:getById("map:60:object:7"))
  Assert.equal(mgr.currentMapId, 60)
  Assert.equal(assets:total(), 1, "only the active entry's visual remains referenced")

  mgr:leaveMap(60)
  Assert.equal(#mgr:actorsOf(60), 0)
  Assert.isNil(mgr:getById("map:60:object:7"))
  Assert.isNil(getAt(mgr, 60, 6, 3, 0))
  Assert.isNil(mgr:getCollisionAt(60, candidate(6, 3, 0)))
  Assert.equal(assets:total(), 0, "leaving the active map releases every visual")
  mgr:dispose()
end

-- A runtime map without the compiled object collection is a malformed
-- record, never an empty map: enterMap fails and rolls the entry back, the
-- same shape as a mid-construction actor failure.
function T.enter_map_without_object_collection_fails_and_rolls_back()
  local mgr = FieldActorManager.new({ assets = fakeAssets({ [99] = true }), policy = POLICY })
  local err = Assert.throws(function()
    mgr:enterMap(runtimeMap(nil), FieldEventState.new())
  end)
  Assert.isTrue(
    tostring(err):find("compiled object collection", 1, true) ~= nil,
    "the failure names the missing collection"
  )
  Assert.isNil(mgr.maps[61], "no partial map entry remains")
  Assert.equal(#mgr:drawRecords(), 0)
  mgr:dispose()
end

function T.leaving_a_map_releases_every_visual()
  local mgr, _, assets = manager({ object({}), object({ objectEventId = 1, spriteId = 34, x = 4 }) })
  local initialRevision = mgr:visualRevision()
  mgr:leaveMap(61)
  Assert.equal(assets:total(), 0)
  Assert.isNil(mgr:getById("map:61:object:0"))
  Assert.isNil(getAt(mgr, 61, 2, 3, 0))
  Assert.equal(mgr:visualRevision(), initialRevision + 1)
end

function T.repeated_map_round_trips_do_not_leak_actors_or_visuals()
  local mgr, eventState, assets, map = manager({ object({}) })
  for _ = 1, 3 do
    mgr:leaveMap(61)
    mgr:enterMap(map, eventState)
  end
  Assert.equal(#mgr:drawRecords(), 1)
  Assert.equal(assets:total(), 1)
  mgr:dispose()
  Assert.equal(assets:total(), 0)
end

-- One live actor world at a time: entering a destination retires the source
-- entry and releases its visuals once the destination is published.
function T.entering_a_destination_retires_the_previous_active_entry()
  local assets = fakeAssets({ [99] = true, [34] = true })
  local eventState = FieldEventState.new()
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  mgr:enterMap(runtimeMap({ object({}) }, 61), eventState)
  mgr:enterMap(runtimeMap({ object({ spriteId = 34 }) }, 60), eventState)

  Assert.isNil(getAt(mgr, 61, 2, 3, 0), "the source entry is retired by the destination activation")
  Assert.isNil(mgr.maps[61])
  Assert.notNil(getAt(mgr, 60, 2, 3, 0))
  Assert.equal(mgr.currentMapId, 60)
  Assert.equal(assets:total(), 1, "only the active entry's visual remains referenced")
  mgr:dispose()
end

-- A real FieldPlayer whose occupancy predicate reads this manager's index,
-- integrating the terrain resolver and the move.
local function playerOn(mgr, map, fieldX, fieldZ, surfaceId)
  map.collision.isBlockedLocal = function()
    return false
  end
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = fieldX,
    fieldZ = fieldZ,
    surfaceId = surfaceId,
    facing = "south",
    occupancy = function(moveCandidate)
      local occupant = mgr:getAt(map.mapId, moveCandidate)
      return occupant and occupant.actorId or nil
    end,
  })
  return p
end

-- Script integration: the actor world resolves numeric map-object indexes
-- through the manager's current map, and scripted show/hide reach the draw
-- records.
function T.script_actor_world_resolves_map_indexes_and_visibility()
  local ScriptActorWorld = require("libs.hgss.src.script.ScriptActorWorld")
  local mgr = manager({
    object({ objectEventId = 2, x = 4, z = 5 }),
    object({ objectEventId = 241, x = 7, z = 8 }),
    object({ objectEventId = 253, x = 9, z = 9 }),
  })
  local player = {
    position = function()
      return { fieldX = 0, fieldZ = 0, worldY = 0 }
    end,
    facing = function()
      return "south"
    end,
    gender = function()
      return 0
    end,
    name = function()
      return "Gold"
    end,
  }
  local world = ScriptActorWorld.new(mgr --[[@as ScriptActorManager]], player)
  Assert.equal(world:actorIdForMapIndex(2), "map:61:object:2")
  Assert.isNil(world:actorIdForMapIndex(99))
  Assert.equal(world:cameraTargetId(), "map:61:object:241")
  Assert.equal(world:partnerId(), "map:61:object:253")
  world:hide("map:61:object:2")
  local records = mgr:drawRecords()
  for _, record in ipairs(records) do
    if record.actorId == "map:61:object:2" then
      Assert.isFalse(record.visible, "hide_object reaches the draw records")
    else
      Assert.isTrue(record.visible)
    end
  end
  world:show("map:61:object:2")
  for _, record in ipairs(mgr:drawRecords()) do
    if record.actorId == "map:61:object:2" then
      Assert.isTrue(record.visible, "show_object restores draw visibility")
    end
  end
end

-- Scripted set_position onto another solid actor's cell is a conflict, never
-- a silent occupancy overwrite, for every caller that does not identify
-- itself as script-driven (autonomous walk-AI/player-vs-object movement, and
-- the default when no options are given).
function T.script_set_position_cannot_overwrite_occupancy()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3 }),
  })
  local _ = mgr:getById("map:61:object:1")
  throwsCode("ACTOR_OCCUPANCY_CONFLICT", function()
    mgr:setPosition("map:61:object:0", { fieldX = 8, fieldZ = 3 })
  end)
  Assert.equal(assert(getAt(mgr, 61, 8, 3, 0), "the occupant entry survived the conflict").actorId, "map:61:object:1")
  Assert.equal(assert(getAt(mgr, 61, 2, 3, 0), "the mover kept its old cell").actorId, "map:61:object:0")
end

-- Pinned HGSS source performs no inter-object collision check while a
-- script's ApplyMovement repositions an actor, so a script-driven setPosition
-- (options.scripted) may land on another solid actor's cell without raising;
-- the mover simply takes over the occupancy slot.
function T.scripted_set_position_may_overwrite_occupancy()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3 }),
  })
  mgr:setPosition("map:61:object:0", { fieldX = 8, fieldZ = 3 }, { scripted = true })
  Assert.equal(assert(getAt(mgr, 61, 8, 3, 0), "the mover now occupies the shared cell").actorId, "map:61:object:0")
  Assert.isNil(getAt(mgr, 61, 2, 3, 0), "the mover's old cell is vacated")
end

-- A coordinate-conversion failure must leave the actor in its old cell with
-- its old position: the whole destination (coordinates, surface, occupancy)
-- is validated before any mutation.
function T.script_set_position_conversion_failure_keeps_occupancy()
  local mgr = manager({ object({ objectEventId = 0, x = 2, z = 3 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  throwsCode("FIELD_COORDINATES_OUT_OF_COVERAGE", function()
    mgr:setPosition("map:61:object:0", { fieldX = 100, fieldZ = 3 })
  end)
  Assert.equal(actor:getFieldPosition().fieldX, 2, "the actor keeps its old position")
  Assert.equal(assert(getAt(mgr, 61, 2, 3, 0), "the mover kept its old cell").actorId, "map:61:object:0")
end

-- A destination inside the permission coverage but without terrain keeps the
-- actor's height, drops its surface and occupancy, and a later move back onto
-- covered terrain restores both.
function T.script_set_position_onto_an_uncovered_tile_keeps_height_and_drops_the_surface()
  local mgr = manager({ object({ objectEventId = 0, x = 2, z = 3 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  mgr:setPosition("map:61:object:0", { fieldX = 35, fieldZ = 3 })
  Assert.equal(actor:getFieldPosition().fieldX, 35)
  Assert.isNil(actor:getSurfaceId(), "no plate means no surface")
  Assert.equal(actor:getWorldPosition().y, 0, "the actor keeps its height")
  Assert.isNil(getAt(mgr, 61, 2, 3, 0), "the old cell is vacated")
  mgr:setPosition("map:61:object:0", { fieldX = 3, fieldZ = 3 })
  Assert.equal(actor:getSurfaceId(), 0, "covered terrain restores the surface")
  Assert.equal(assert(getAt(mgr, 61, 3, 3, 0), "occupancy follows the restored surface").actorId, "map:61:object:0")
  mgr:dispose()
end

-- A move onto a different terrain plate updates the surface used by occupancy
-- and interaction: an explicit worldY selects the stacked plate, and the
-- occupancy index rekeys on that surface.
function T.script_set_position_across_surfaces_rekeys_occupancy()
  local mgr = manager({ object({ objectEventId = 0, x = 2, z = 3 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor:getSurfaceId(), 0)
  mgr:setPosition("map:61:object:0", { fieldX = 9, fieldZ = 3, worldY = 4 })
  Assert.equal(actor:getSurfaceId(), 1, "the destination surface follows the resolved plate")
  Assert.equal(actor:getWorldPosition().y, 4)
  Assert.equal(assert(getAt(mgr, 61, 9, 3, 1), "occupancy rekeys on the new surface").actorId, "map:61:object:0")
  Assert.isNil(getAt(mgr, 61, 9, 3, 0), "no occupancy on the old surface at the destination")
  Assert.isNil(getAt(mgr, 61, 2, 3, 0), "the old cell is vacated")
end

-- Without an explicit worldY the actor stays on its current surface when it
-- covers the destination: scripted movement keeps the actor on its plate.
function T.script_set_position_without_world_y_stays_on_the_current_surface()
  local mgr = manager({ object({ objectEventId = 0, x = 2, z = 3 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  mgr:setPosition("map:61:object:0", { fieldX = 9, fieldZ = 3 })
  Assert.equal(actor:getSurfaceId(), 0, "the current surface covers the destination and is preserved")
  Assert.equal(actor:getWorldPosition().y, 0)
  Assert.equal(assert(getAt(mgr, 61, 9, 3, 0)).actorId, "map:61:object:0")
end

function T.script_set_position_preserves_logical_identity_until_destination_resides()
  local map = runtimeMap({ object({ objectEventId = 0, x = 2, z = 3 }) })
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
        cellKey = "0:0",
        sourceSurfaceId = 0,
      },
    },
  })
  local resident = false
  map.coverage = {
    containsGlobal = function(_, fieldX)
      return fieldX < 32 or resident
    end,
  }
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if (cellKey == "0:0" or cellKey == "1:0") and sourceSurfaceId == 0 then
        return 0
      end
      return nil
    end,
  }
  local mgr = manager(map.fieldData.events.objects, { map = map })
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor.cellKey, "0:0")
  Assert.equal(actor:getSourceSurfaceId(), 0)

  local candidatesAt = map.terrain.candidatesAt
  map.terrain.candidatesAt = function()
    error("nonresident actor movement must not resolve terrain")
  end
  mgr:setPosition(actor.actorId, { fieldX = 34, fieldZ = 3 })
  map.terrain.candidatesAt = candidatesAt

  Assert.equal(actor:getFieldPosition().fieldX, 34)
  Assert.equal(actor:getFieldPosition().fieldZ, 3)
  Assert.equal(actor.cellKey, "1:0", "scripted movement updates the logical cell identity")
  Assert.isNil(actor:getSourceSurfaceId(), "a nonresident actor must not retain an old cell's surface slot")
  Assert.isFalse(actor:isResident())
  Assert.isNil(mgr:getAt(61, stableCandidate(34, 3, 0, "1:0", 0)), "a nonresident actor never enters guessed occupancy")
  Assert.equal(#mgr:drawRecords(), 0, "a nonresident actor is absent from the physical draw projection")

  resident = true
  mgr:reconcilePhysicalWorld()

  Assert.isTrue(actor:isResident())
  Assert.equal(actor.cellKey, "1:0")
  Assert.equal(actor:getSourceSurfaceId(), 0)
  Assert.equal(assert(mgr:getAt(61, stableCandidate(34, 3, 0, "1:0", 0))), actor)
  Assert.equal(#mgr:drawRecords(), 1)
  mgr:dispose()
end

-- Hidden actors stay solid for collision and report hidden snapshots: the
-- two views never contradict.
function T.hidden_actors_report_hidden_snapshots_and_stay_solid()
  local ScriptActorWorld = require("libs.hgss.src.script.ScriptActorWorld")
  local mgr = manager({ object({ objectEventId = 0, x = 2, z = 3 }) })
  local player = {
    position = function()
      return { fieldX = 0, fieldZ = 0, worldY = 0 }
    end,
    facing = function()
      return "south"
    end,
    gender = function()
      return 0
    end,
    name = function()
      return "Gold"
    end,
  }
  local world = ScriptActorWorld.new(mgr --[[@as ScriptActorManager]], player)
  mgr:hide("map:61:object:0")
  Assert.isFalse(mgr:getById("map:61:object:0"):isVisible())
  Assert.notNil(getAt(mgr, 61, 2, 3, 0), "hidden actors remain solid for collision")
  Assert.equal(world:snapshot("map:61:object:0").visible, false, "hide_object reflects in snapshots")
  world:show("map:61:object:0")
  Assert.equal(world:snapshot("map:61:object:0").visible, true, "show_object restores snapshot visibility")
end

-- Retail ShowPerson creates the object from its source event; HidePerson
-- deletes it. A flagged event is created regardless of its flag, and showing
-- a live object is idempotent.
function T.materialize_object_recreates_a_removed_actor_from_its_source_event()
  local mgr = manager(
    { object({ objectEventId = 0, x = 2, z = 3 }), object({ objectEventId = 1, x = 4, eventFlag = 401 }) },
    { eventState = FieldEventState.new({ flags = { [401] = true } }) }
  )
  local actorId = "map:61:object:0"
  Assert.isNil(mgr:getById("map:61:object:1"), "the flagged object starts absent")
  mgr:removePresence(actorId, false)
  Assert.isNil(mgr:getById(actorId), "the removed actor is gone")
  Assert.isNil(mgr:actorIdForMapIndex(0), "the removed object no longer resolves by index")
  Assert.equal(mgr:materializeObject(0), actorId, "materialize reports the object's actor id")
  local actor = assert(mgr:getById(actorId), "the actor is recreated")
  Assert.isTrue(actor:isVisible())
  Assert.equal(actor:getFieldPosition().fieldX, 2, "the actor returns to its source tile")
  Assert.notNil(getAt(mgr, 61, 2, 3, 0), "the recreated actor is solid again")
  Assert.equal(mgr:materializeObject(0), actorId, "materializing a live object is idempotent")
  Assert.equal(mgr:getById(actorId), actor, "idempotent materialize keeps the live actor")
  mgr:hide(actorId)
  mgr:materializeObject(0)
  Assert.isTrue(mgr:getById(actorId):isVisible(), "materialize reveals a hidden live actor")
  Assert.equal(mgr:materializeObject(1), "map:61:object:1", "an object whose flag is set can still be created")
  Assert.isFalse(pcall(mgr.materializeObject, mgr, 99), "an undeclared object index faults")
  mgr:dispose()
end

function T.script_hidden_actors_stay_in_the_save_snapshot()
  -- Scripted visibility is transient: the save record carries no visibility
  -- field, and spawn state recomputes from event flags on load. A hidden
  -- actor whose durable flag is still clear belongs in the save; only a set
  -- removal flag omits a source actor.
  local actorId = "map:61:object:0"
  local mgr = manager({ object({}) })
  mgr:hide(actorId)
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  local record = captured.actors[actorId]
  Assert.notNil(record, "a script-hidden actor with a clear flag stays in the save snapshot")
  Assert.isNil(record.visible, "visibility itself never enters the save record")
  mgr:dispose()
end

function T.restore_skips_records_whose_source_flag_was_set_after_the_save()
  -- A map header can retire a taken actor on entry by setting its removal
  -- flag after a save captured it while still live: the event is then
  -- legitimately absent, so restore must skip the overtaken record rather
  -- than demand the actor, while other actors restore normally.
  local objects = { object({ eventFlag = 401 }), object({ objectEventId = 1, eventFlag = 402, x = 4 }) }
  local mgr = manager(objects)
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  mgr:dispose()

  local flagged = FieldEventState.new({ flags = { [401] = true } })
  local reloaded = manager(objects, { eventState = flagged, restoredObjects = validated })
  Assert.isNil(reloaded:getById("map:61:object:0"), "the flagged event stays absent")
  local kept = assert(reloaded:getById("map:61:object:1"), "unflagged actors still restore")
  Assert.equal(kept:getFieldPosition().fieldX, 4)
  reloaded:dispose()
end

function T.restore_still_demands_records_without_a_source_event()
  -- A record for an object event the map no longer declares is genuinely
  -- stale: skipping it would hide corruption, so restore must still fail.
  local mgr = manager({ object({ eventFlag = 401 }) })
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  mgr:dispose()

  local actors = assert(assert(validated).actors)
  local record = assert(actors["map:61:object:0"])
  actors["map:61:object:0"] = nil
  record.actorId = "map:61:object:9"
  record.objectEventId = 9
  actors["map:61:object:9"] = record
  throwsCode("SCRIPT_ACTOR_NOT_FOUND", function()
    manager({ object({ eventFlag = 401 }) }, { restoredObjects = validated })
  end)
end

function T.scripted_reposition_autonomous_reservation_and_destroy_keep_stable_cells_transactional()
  local map = runtimeMap({
    object({ objectEventId = 0, eventFlag = 401, movementType = "wander_around", x = 31, xRange = 2, yRange = -1 }),
  })
  map.terrain = TerrainSurface.new({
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
        cellKey = "0:0",
        sourceSurfaceId = 12,
      },
      {
        id = 1,
        minX = 32,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
        cellKey = "1:0",
        sourceSurfaceId = 13,
      },
    },
  })
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "0:0" and sourceSurfaceId == 12 then
        return 0
      elseif cellKey == "1:0" and sourceSurfaceId == 13 then
        return 1
      end
      return nil
    end,
  }
  local eventState = FieldEventState.new()
  local mgr = manager(map.fieldData.events.objects, { eventState = eventState, map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))

  Assert.equal(actor:getFieldPosition().fieldX, 31)
  Assert.equal(actor.cellKey, "0:0")
  Assert.equal(actor:getSourceSurfaceId(), 12)
  Assert.equal(assert(mgr:getAt(61, stableCandidate(31, 3, 0, "0:0", 12))), actor)

  mgr:beginScriptedAction(actorId, { action = "walk", direction = "east", speed = "normal" })
  mgr:advanceScriptedAction(actorId, 8, 8)
  mgr:commitScriptedAction(actorId)

  Assert.equal(actor:getFieldPosition().fieldX, 32)
  Assert.equal(actor.cellKey, "1:0", "scripted commit must publish the destination source cell")
  Assert.equal(actor:getSourceSurfaceId(), 13)
  Assert.isNil(mgr:getAt(61, stableCandidate(31, 3, 0, "0:0", 12)))
  Assert.equal(assert(mgr:getAt(61, stableCandidate(32, 3, 1, "1:0", 13))), actor)

  forceAutonomy(mgr, "east")
  mgr:step(1)
  Assert.equal(
    actor:getFieldPosition().fieldX,
    32,
    "an autonomous step keeps the scripted committed cell until completion"
  )
  Assert.isFalse(mgr:isPausable(actorId))
  Assert.equal(
    mgr:getCollisionAt(61, stableCandidate(33, 3, 1, "1:0", 13)),
    actor,
    "the autonomous destination must be reserved"
  )

  for tick = 2, 9 do
    mgr:step(tick)
  end

  Assert.equal(actor:getFieldPosition().fieldX, 33)
  Assert.equal(actor.cellKey, "1:0")
  Assert.equal(actor:getSourceSurfaceId(), 13)
  Assert.isNil(mgr:getAt(61, stableCandidate(32, 3, 1, "1:0", 13)))
  Assert.equal(assert(mgr:getAt(61, stableCandidate(33, 3, 1, "1:0", 13))), actor)

  eventState:setFlag(401)
  mgr:step(10)

  Assert.isNil(mgr:getById(actorId), "destroying an actor cancels its active autonomous action")
  Assert.isTrue(mgr:isPausable(actorId), "destroying an actor clears its autonomous action")
  Assert.isNil(
    mgr:getCollisionAt(61, stableCandidate(33, 3, 1, "1:0", 13)),
    "destroying an actor clears its destination reservation"
  )
  Assert.isNil(
    mgr:getAt(61, stableCandidate(31, 3, 0, "0:0", 12)),
    "destroying an actor leaves its scripted departure cell free"
  )
  Assert.isNil(
    mgr:getAt(61, stableCandidate(32, 3, 1, "1:0", 13)),
    "destroying an actor leaves its autonomous departure cell free"
  )
  Assert.isNil(mgr:getAt(61, stableCandidate(33, 3, 1, "1:0", 13)), "destroying an actor vacates its committed cell")
  Assert.throws(function()
    mgr.autonomy:state(actorId)
  end)
  mgr:dispose()
end

function T.autonomous_step_accepts_a_nonresident_physical_probe_and_reprojects()
  local objects = {
    object({ movementType = "wander_around", x = 31, z = 3, xRange = -1, yRange = -1 }),
  }
  local map = runtimeMap(objects)
  map.terrain = TerrainSurface.new({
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
        cellKey = "0:0",
        sourceSurfaceId = 12,
      },
    },
  })
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "0:0" and sourceSurfaceId == 12 then
        return 0
      elseif cellKey == "1:0" and sourceSurfaceId == 13 then
        return 0
      end
      return nil
    end,
  }
  map.coverage = {
    containsGlobal = function(_, fieldX)
      return fieldX < 32
    end,
  }
  map.probePhysicalCell = function(_, fieldX, fieldZ, from)
    Assert.equal(fieldX, 32)
    Assert.equal(fieldZ, 3)
    Assert.equal(from.currentCellKey, "0:0")
    Assert.equal(from.currentSourceSurfaceId, 12)
    return {
      cellKey = "1:0",
      sourceSurfaceId = 13,
      worldY = 0,
      surfaceId = nil,
      collision = { blocked = false },
    }
  end

  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  forceAutonomy(mgr, "east")
  mgr:step(1)

  local motion = assert(actor:scriptedMotionState(), "a stable nonresident probe must begin an action")
  Assert.equal(motion.destFieldX, 32)
  Assert.equal(motion.destFieldZ, 3)
  Assert.isFalse(motion.destResident)
  Assert.isNil(motion.destSurfaceId)
  Assert.equal(motion.destCellKey, "1:0")
  Assert.equal(motion.destSourceSurfaceId, 13)

  mgr:step(2)
  mgr:step(3)
  Assert.equal(assert(actor:scriptedMotionState()).progressTicks, 2)

  map.coordinateOrigin = { x = 32, z = 0 }
  map.terrain = TerrainSurface.new({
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
        cellKey = "1:0",
        sourceSurfaceId = 13,
      },
    },
  })
  map.coverage = {
    containsGlobal = function(_, fieldX)
      return fieldX >= 32
    end,
  }
  mgr:reconcilePhysicalWorld()

  local rebased = assert(actor:scriptedMotionState())
  Assert.equal(rebased.progressTicks, 2, "reprojection must preserve in-flight progress")
  Assert.isTrue(rebased.destResident)
  Assert.equal(rebased.destSurfaceId, 0)
  for tick = 4, 9 do
    mgr:step(tick)
  end
  Assert.isTrue(mgr:isPausable(actorId))
  Assert.equal(actor:getFieldPosition().fieldX, 32)
  Assert.equal(actor.cellKey, "1:0")
  Assert.equal(actor:getSourceSurfaceId(), 13)
  Assert.isTrue(actor:isResident())
  mgr:dispose()
end

function T.scripted_walk_uses_nonresident_probe_without_autonomous_collision_policy()
  local objects = { object({ x = 31, z = 3 }) }
  local map = runtimeMap(objects)
  map.terrain = TerrainSurface.new({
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
        cellKey = "0:0",
        sourceSurfaceId = 12,
      },
    },
  })
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "0:0" and sourceSurfaceId == 12 then
        return 0
      end
      return nil
    end,
  }
  map.coverage = {
    containsGlobal = function(_, fieldX)
      return fieldX < 32
    end,
  }
  map.probePhysicalCell = function(_, fieldX, fieldZ)
    Assert.equal(fieldX, 32)
    Assert.equal(fieldZ, 3)
    return {
      cellKey = "1:0",
      sourceSurfaceId = 13,
      worldY = 0,
      surfaceId = nil,
      collision = { blocked = true },
    }
  end

  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  mgr:beginScriptedAction(actorId, { action = "walk", direction = "east", speed = "normal" })

  local motion = assert(actor:scriptedMotionState(), "scripted source movement keeps its own collision policy")
  Assert.equal(motion.destFieldX, 32)
  Assert.equal(motion.destFieldZ, 3)
  Assert.isNil(motion.destSurfaceId)
  Assert.equal(motion.destCellKey, "1:0")
  Assert.equal(motion.destSourceSurfaceId, 13)
  mgr:dispose()
end

-- One committed autonomous step publishes the object's destination facts
-- exactly once, so the composition can spawn that object's own source terrain
-- responses at its own tile.
function T.autonomous_wander_settles_and_publishes_its_step()
  local mgr = manager(
    { object({ movementType = "wander_around", xRange = -1, yRange = -1 }) },
    { autonomyRng = deterministicRng({ 3, 0 }) }
  )
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  Assert.isNil(mgr:takeCommittedSteps(), "map entry commits no step")
  mgr:step(1)
  Assert.equal(actor.pose, "walk")
  Assert.isFalse(mgr:isPausable(actorId))
  for tick = 2, 8 do
    mgr:step(tick)
    Assert.equal(actor.pose, "walk", "a wandering actor walks while its autonomous action is active")
    Assert.isFalse(mgr:isPausable(actorId))
    Assert.isNil(mgr:takeCommittedSteps(), "an in-flight walk publishes nothing")
  end

  mgr:step(9)
  local position = actor:getFieldPosition()
  Assert.equal(position.fieldX, 3)
  Assert.equal(position.fieldZ, 3)
  Assert.isTrue(mgr:isPausable(actorId))
  Assert.equal(actor.pose, "idle", "a completed wandering step settles before its wait")
  Assert.equal(actor:getPoseTick(), 0, "settling restores the idle pose-clock baseline")

  local steps = assert(mgr:takeCommittedSteps(), "the settled step publishes its destination facts")
  Assert.equal(#steps, 1, "one committed step publishes one record")
  local step = steps[1]
  Assert.equal(step.actorId, actorId)
  Assert.equal(step.mapId, 61)
  Assert.equal(step.fieldX, position.fieldX, "the record carries the committed destination")
  Assert.equal(step.fieldZ, position.fieldZ, "the record carries the committed destination")
  Assert.equal(step.facing, actor.facing, "the record carries the object's committed facing")
  Assert.equal(step.worldY, actor:getWorldPosition().y, "the record carries its world height")
  Assert.equal(step.visible, true)
  Assert.equal(step.large, false, "an ordinary map object never disturbs the tile behind")
  Assert.isNil(mgr:takeCommittedSteps(), "the publication is consumed exactly once")

  mgr:step(10)
  mgr:step(11)
  Assert.isTrue(mgr:isPausable(actorId))
  Assert.equal(actor.pose, "idle", "the actor remains idle throughout its controller wait")
  mgr:dispose()
end

-- A scripted object walk commits through the same publication as an
-- autonomous step, so script-driven objects rustle their own grass too. A
-- walk-in-place never occupies a new tile, and a step a departing map never
-- published must not survive it.
function T.scripted_walk_publishes_its_committed_step()
  local mgr = manager({ object({ movementType = "stationary" }) })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))

  mgr:beginScriptedAction(actorId, { action = "walk_in_place", direction = "east", speed = "normal" })
  mgr:advanceScriptedAction(actorId, 8, 8)
  mgr:commitScriptedAction(actorId)
  Assert.isNil(mgr:takeCommittedSteps(), "a hold that keeps its tile publishes no step")

  mgr:setFacing(actorId, "east")
  mgr:beginScriptedAction(actorId, { action = "walk", direction = "east", speed = "normal" })
  mgr:advanceScriptedAction(actorId, 8, 8)
  mgr:commitScriptedAction(actorId)
  local position = actor:getFieldPosition()
  local steps = assert(mgr:takeCommittedSteps(), "the committed scripted step is observable")
  Assert.equal(#steps, 1)
  Assert.equal(steps[1].actorId, actorId)
  Assert.equal(steps[1].fieldX, position.fieldX, "the record carries the committed destination")
  Assert.equal(steps[1].fieldZ, position.fieldZ, "the record carries the committed destination")
  Assert.equal(steps[1].facing, "east")
  Assert.equal(steps[1].visible, true)
  Assert.isNil(mgr:takeCommittedSteps(), "the publication is consumed exactly once")

  mgr:beginScriptedAction(actorId, { action = "walk", direction = "east", speed = "normal" })
  mgr:advanceScriptedAction(actorId, 8, 8)
  mgr:commitScriptedAction(actorId)
  mgr:leaveMap(61)
  Assert.isNil(mgr:takeCommittedSteps(), "a departed map publishes none of its undrained steps")
  mgr:dispose()
end

function T.autonomous_pattern_continues_without_an_idle_boundary()
  local mgr = manager({
    object({
      movementType = "walk_north_east_west_south",
      facingDirection = "north",
      xRange = -1,
      yRange = -1,
    }),
  })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  mgr:step(1)
  for tick = 2, 8 do
    mgr:step(tick)
  end
  mgr:step(9)
  Assert.equal(actor:getFieldPosition().fieldX, 2)
  Assert.equal(actor:getFieldPosition().fieldZ, 2)
  Assert.equal(actor.pose, "idle", "a continuous step settles to the visual idle presentation at commit")
  Assert.isTrue(mgr:isPausable(actorId))

  mgr:step(10)
  Assert.equal(actor.pose, "walk", "a successful successor starts a new active presentation")
  Assert.isFalse(mgr:isPausable(actorId))
  Assert.equal(mgr:getCollisionAt(61, candidate(3, 2, actor:getSurfaceId())), actor)
  mgr:dispose()
end

function T.autonomous_pattern_holds_a_blocked_continuation()
  local mgr = manager({
    object({
      objectEventId = 0,
      movementType = "walk_north_east_west_south",
      facingDirection = "north",
      xRange = -1,
      yRange = -1,
    }),
    object({ objectEventId = 1, x = 3, z = 2 }),
    object({ objectEventId = 2, x = 1, z = 2 }),
  })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  mgr:step(1)
  for tick = 2, 8 do
    mgr:step(tick)
  end
  mgr:step(9)
  Assert.equal(actor:getFieldPosition().fieldX, 2)
  Assert.equal(actor:getFieldPosition().fieldZ, 2)
  Assert.equal(actor.pose, "idle")
  Assert.isTrue(mgr:isPausable(actorId))

  mgr:step(10)
  Assert.equal(actor:getFieldPosition().fieldX, 2, "a blocked successor leaves the actor on its committed tile")
  Assert.equal(actor:getFieldPosition().fieldZ, 2, "a blocked successor leaves the actor on its committed tile")
  Assert.equal(actor:currentAction(), "walk_in_place")
  Assert.isFalse(mgr:isPausable(actorId))
  Assert.notNil(
    mgr:getAt(61, candidate(3, 2, actor:getSurfaceId())),
    "the blocking actor remains the committed occupant"
  )
  mgr:dispose()
end

function T.autonomous_pattern_holds_a_blocked_direction_for_a_normal_step()
  local mgr = manager({
    object({
      objectEventId = 0,
      movementType = "walk_east_south_west_north",
      facingDirection = "east",
      xRange = 2,
      yRange = 2,
      x = 2,
      z = 2,
    }),
    object({ objectEventId = 1, x = 3, z = 2 }),
    object({ objectEventId = 2, x = 2, z = 3 }),
    object({ objectEventId = 3, x = 1, z = 2 }),
    object({ objectEventId = 4, x = 2, z = 1 }),
  })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  local initial = actor:getFieldPosition()
  local initialWorld = actor:getWorldPosition()

  mgr:step(1)

  Assert.equal(actor.facing, "east", "the blocked pattern direction remains the selected facing")
  Assert.equal(actor:currentAction(), "walk_in_place", "a blocked pattern direction owns locomotion")
  Assert.isFalse(mgr:isPausable(actorId), "the in-place action owns the actor for its movement interval")
  Assert.equal(mgr.autonomy:state(actorId).sequenceIndex, 2, "starting the held step advances the pattern once")
  Assert.equal(actor:getFieldPosition().fieldX, initial.fieldX)
  Assert.equal(actor:getFieldPosition().fieldZ, initial.fieldZ)
  Assert.near(actor:getWorldPosition().x, initialWorld.x, 1e-9)
  Assert.near(actor:getWorldPosition().y, initialWorld.y, 1e-9)
  Assert.near(actor:getWorldPosition().z, initialWorld.z, 1e-9)
  Assert.equal(mgr:getAt(61, candidate(initial.fieldX, initial.fieldZ, actor:getSurfaceId())), actor)

  for tick = 2, MovementCalibration.SPEED_TICKS.normal do
    mgr:step(tick)
    Assert.equal(actor:currentAction(), "walk_in_place", "the held direction lasts the normal movement interval")
    Assert.equal(actor.facing, "east", "the actor does not churn through fallback directions")
    Assert.equal(actor:getFieldPosition().fieldX, initial.fieldX)
    Assert.equal(actor:getFieldPosition().fieldZ, initial.fieldZ)
  end

  mgr:step(MovementCalibration.SPEED_TICKS.normal + 1)
  Assert.isNil(actor:currentAction(), "the held walk settles after one normal movement interval")
  Assert.isTrue(mgr:isPausable(actorId))
  Assert.equal(actor:getFieldPosition().fieldX, initial.fieldX)
  Assert.equal(actor:getFieldPosition().fieldZ, initial.fieldZ)
  Assert.equal(mgr:getAt(61, candidate(initial.fieldX, initial.fieldZ, actor:getSurfaceId())), actor)
  mgr:dispose()
end

function T.autonomous_pattern_probes_when_current_surface_has_no_source_id()
  local objects = {
    object({
      objectEventId = 0,
      movementType = "walk_east_south_west_north",
      facingDirection = "east",
      xRange = 2,
      yRange = 2,
      x = 2,
      z = 2,
    }),
  }
  local map = runtimeMap(objects)
  local probeCalled = false
  map.probePhysicalCell = function(_, fieldX, fieldZ, context)
    probeCalled = true
    Assert.equal(fieldX, 3)
    Assert.equal(fieldZ, 2)
    Assert.equal(context.currentCellKey, "0:0")
    Assert.isNil(context.currentSourceSurfaceId)
    return nil
  end
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  Assert.isNil(actor:getSourceSurfaceId())

  mgr:step(1)

  Assert.isTrue(probeCalled, "autonomous movement preserves the physical probe for legacy local surfaces")
  Assert.equal(actor:currentAction(), "walk_in_place")
  mgr:dispose()
end

function T.autonomous_pattern_walks_via_an_unblocked_local_probe()
  local objects = {
    object({
      objectEventId = 0,
      movementType = "walk_east_south_west_north",
      facingDirection = "east",
      xRange = 2,
      yRange = 2,
      x = 2,
      z = 2,
    }),
  }
  local map = runtimeMap(objects)
  map.probePhysicalCell = function()
    return {
      surfaceId = 0,
      cellKey = nil,
      sourceSurfaceId = nil,
      worldY = 0,
      collision = { blocked = false },
    }
  end
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  Assert.isNil(actor:getSourceSurfaceId())

  mgr:step(1)

  Assert.equal(
    actor:currentAction(),
    "walk",
    "a local (non-physically-partitioned) probe with no stable identity still permits real movement"
  )
  mgr:dispose()
end

function T.autonomous_pattern_treats_collision_only_probe_as_blocked()
  local objects = {
    object({
      objectEventId = 0,
      movementType = "walk_east_south_west_north",
      facingDirection = "east",
      xRange = 2,
      yRange = 2,
      x = 2,
      z = 2,
    }),
  }
  local map = runtimeMap(objects)
  map.probePhysicalCell = function()
    return { collision = { blocked = true } }
  end
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))

  mgr:step(1)

  Assert.equal(actor:currentAction(), "walk_in_place", "a collision-only probe result is a blocked direction")
  mgr:dispose()
end

function T.autonomous_pattern_rejects_malformed_unblocked_probe()
  local objects = {
    object({
      objectEventId = 0,
      movementType = "walk_east_south_west_north",
      facingDirection = "east",
      xRange = 2,
      yRange = 2,
      x = 2,
      z = 2,
    }),
  }
  local map = runtimeMap(objects)
  map.probePhysicalCell = function()
    return { collision = { blocked = false } }
  end
  local mgr = manager(objects, { map = map })

  local err = Assert.throws(function()
    mgr:step(1)
  end)

  Assert.isTrue(
    tostring(err):match("physical probe world height is missing$") ~= nil,
    "malformed unblocked probe data remains a loud invariant failure"
  )
  mgr:dispose()
end

function T.blocked_pattern_hold_round_trips_and_reprojects_without_a_reservation()
  local objects = {
    object({
      objectEventId = 0,
      movementType = "walk_east_south_west_north",
      facingDirection = "east",
      xRange = 2,
      yRange = 2,
      x = 2,
      z = 2,
    }),
    object({ objectEventId = 1, x = 3, z = 2 }),
    object({ objectEventId = 2, x = 2, z = 3 }),
    object({ objectEventId = 3, x = 1, z = 2 }),
    object({ objectEventId = 4, x = 2, z = 1 }),
  }
  local map = runtimeMap(objects)
  map.terrain:plate(0).cellKey = "0:0"
  map.terrain:plate(0).sourceSurfaceId = 0
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "0:0" and sourceSurfaceId == 0 then
        return 0
      end
      return nil
    end,
  }
  map.coverage = {
    containsGlobal = function()
      return true
    end,
  }
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  mgr:step(1)
  mgr:step(2)

  local captured = mgr:captureObjects()
  local record = assert(captured.actors[actorId])
  Assert.equal(captured.schema, "g4-field-objects-v1")
  Assert.equal(record.action.kind, "walk", "the runtime action uses the existing save spelling")
  Assert.equal(record.action.start.fieldX, record.action.destination.fieldX)
  Assert.equal(record.action.start.fieldZ, record.action.destination.fieldZ)
  Assert.equal(record.action.progressTicks, 1)
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  mgr:dispose()

  map.coverage = {
    containsGlobal = function()
      return true
    end,
  }
  mgr = manager(objects, { map = map, restoredObjects = assert(validated) })
  actor = assert(mgr:getById(actorId))
  Assert.equal(actor:currentAction(), "walk_in_place")
  Assert.equal(assert(actor:scriptedMotionState()).progressTicks, 1)
  mgr:step(3)
  Assert.equal(assert(actor:scriptedMotionState()).progressTicks, 2, "restore resumes at the saved action progress")

  map.coverage = {
    containsGlobal = function()
      return false
    end,
  }
  mgr:reconcilePhysicalWorld()
  Assert.equal(actor:currentAction(), "walk_in_place", "losing coverage preserves the in-place action")
  Assert.equal(assert(actor:scriptedMotionState()).progressTicks, 2)
  Assert.isFalse(actor:isResident())
  Assert.isNil(mgr:getAt(61, candidate(2, 2, actor:getSurfaceId())))

  map.coverage = {
    containsGlobal = function()
      return true
    end,
  }
  mgr:reconcilePhysicalWorld()
  Assert.equal(actor:currentAction(), "walk_in_place", "regaining coverage preserves the in-place action")
  Assert.equal(assert(actor:scriptedMotionState()).progressTicks, 2)
  Assert.isTrue(actor:isResident())
  Assert.equal(mgr:getAt(61, candidate(2, 2, actor:getSurfaceId())), actor)

  mgr:beginScriptedAction(actorId, { action = "delay", ticks = 8 })
  Assert.equal(actor:currentAction(), "delay", "scripted ownership cancels the reservationless autonomous hold")
  Assert.isTrue(mgr:isPausable(actorId))
  mgr:dispose()
end

function T.destroying_actor_during_blocked_pattern_hold_needs_no_reservation()
  local eventState = FieldEventState.new()
  local mgr = manager({
    object({
      objectEventId = 0,
      eventFlag = 401,
      movementType = "walk_east_south_west_north",
      facingDirection = "east",
      xRange = 2,
      yRange = 2,
      x = 2,
      z = 2,
    }),
    object({ objectEventId = 1, x = 3, z = 2 }),
    object({ objectEventId = 2, x = 2, z = 3 }),
    object({ objectEventId = 3, x = 1, z = 2 }),
    object({ objectEventId = 4, x = 2, z = 1 }),
  }, { eventState = eventState })
  local actorId = "map:61:object:0"
  mgr:step(1)
  Assert.equal(assert(mgr:getById(actorId)):currentAction(), "walk_in_place")
  eventState:setFlag(401)
  mgr:step(2)
  Assert.isNil(mgr:getById(actorId), "destroying the actor cancels the reservationless hold")
  mgr:dispose()
end

function T.destroying_a_carried_actor_clears_only_its_presentation_state()
  local eventState = FieldEventState.new()
  local mgr = manager({
    object({
      objectEventId = 0,
      eventFlag = 401,
      movementType = "walk_north_east_west_south",
      facingDirection = "north",
      xRange = -1,
      yRange = -1,
    }),
    object({ objectEventId = 1, x = 10, z = 3 }),
  }, { eventState = eventState })
  local carriedActorId = "map:61:object:0"
  local otherActorId = "map:61:object:1"
  local carriedActor = assert(mgr:getById(carriedActorId))
  local otherActor = assert(mgr:getById(otherActorId))

  mgr:step(1)
  for tick = 2, 9 do
    mgr:step(tick)
  end
  Assert.equal(carriedActor.pose, "idle")
  Assert.isTrue(mgr:isPausable(carriedActorId))

  eventState:setFlag(401)
  mgr:step(10)

  Assert.isNil(mgr:getById(carriedActorId))
  Assert.isTrue(mgr:isPausable(carriedActorId))
  Assert.isTrue(not (function()
    for _, record in ipairs(mgr:drawRecords()) do
      if record.actorId == carriedActorId then
        return true
      end
    end
    return false
  end)())
  Assert.equal(assert(mgr:getById(otherActorId)), otherActor)
  Assert.equal(otherActor.pose, "idle")
  mgr:dispose()
end

function T.player_cannot_step_into_a_visible_solid_actor_cell()
  local mgr, _, _, map = manager({ object({ objectEventId = 0, x = 9, z = 3 }) })
  local p = playerOn(mgr, map, 9, 2, 0)
  p:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(p.facing, "south")
  Assert.equal(p.fieldZ, 2)
  Assert.equal(p.motion, "idle")
end

function T.hiding_the_actor_opens_the_cell_for_the_player()
  local mgr, eventState, _, map = manager({ object({ objectEventId = 0, x = 9, z = 3, eventFlag = 401 }) })
  local p = playerOn(mgr, map, 9, 2, 0)
  eventState:setFlag(401)
  mgr:step(1)
  p:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(p.motion, "walking")
  for _ = 2, 8 do
    p:updateFixed({ heldDirection = "south" })
  end
  Assert.equal(p.fieldZ, 3)
  Assert.isNil(getAt(mgr, 61, 9, 3, 0))
end

function T.an_actor_on_the_lower_surface_does_not_block_the_stacked_cell()
  -- The actor sits on plate 0 at (9,3); the player approaches on plate 1
  -- (four units higher), so the resolved destination surface is 1 and the
  -- step must succeed even though x/z match.
  local mgr, _, _, map = manager({ object({ objectEventId = 0, x = 9, z = 3 }) })
  local p = playerOn(mgr, map, 9, 2, 1)
  p:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(p.motion, "walking")
  for _ = 2, 8 do
    p:updateFixed({ heldDirection = "south" })
  end
  Assert.equal(p.fieldZ, 3)
  Assert.equal(p.surfaceId, 1)
  Assert.notNil(getAt(mgr, 61, 9, 3, 0))
end

function T.idle_pose_clock_stays_stable_for_visible_actors()
  local mgr, eventState = manager({ object({ eventFlag = 401 }) })
  mgr:step(1)
  mgr:step(2)
  Assert.equal(mgr:getById("map:61:object:0"):getPoseTick(), 0)
  eventState:setFlag(401)
  mgr:step(3)
  eventState:clearFlag(401)
  -- A rematerialized actor starts a fresh stable idle presentation.
  mgr:step(4)
  Assert.equal(mgr:getById("map:61:object:0"):getPoseTick(), 0)
end

function T.autonomous_range_uses_signed_source_origin_bounds()
  local function attempts(overrides, direction, reposition)
    local mgr = manager({ object(overrides) })
    local actor = assert(mgr:getById("map:61:object:0"))
    if reposition then
      reposition(mgr)
    end
    local count = 0
    forceAutonomy(mgr, direction, function()
      count = count + 1
    end)
    mgr:step(1)
    local action = not mgr:isPausable(actor.actorId)
    mgr:dispose()
    return count, action
  end

  local _, xZeroAccepted = attempts({ movementType = "wander_around", xRange = 0, yRange = -1 }, "east")
  Assert.isFalse(xZeroAccepted, "zero X range must keep the actor at its source X")

  local _, zZeroAccepted = attempts({ movementType = "wander_around", xRange = -1, yRange = 0 }, "south")
  Assert.isFalse(zZeroAccepted, "zero Z range must keep the actor at its source Z")

  local _, boundaryAccepted = attempts({ movementType = "wander_around", xRange = 1, yRange = -1 }, "east")
  Assert.isTrue(boundaryAccepted, "a positive range includes its exact source-origin boundary")

  local _, pastBoundaryAccepted = attempts(
    { movementType = "wander_around", xRange = 1, yRange = -1 },
    "east",
    function(mgr)
      mgr:setPosition("map:61:object:0", { fieldX = 3, fieldZ = 3 })
    end
  )
  Assert.isFalse(pastBoundaryAccepted, "a positive range rejects the tile past its boundary")

  Assert.throws(function()
    attempts({ movementType = "wander_around", xRange = -2, yRange = -1 }, "east")
  end)
  Assert.throws(function()
    attempts({ movementType = "wander_around", xRange = -1, yRange = -2 }, "south")
  end)
end

function T.autonomy_capability_uses_truncated_source_y_bands()
  local mgr = manager({ object({ movementType = "look_north" }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  actor:numericState().worldY = 1.25
  local player = { fieldX = 4, fieldZ = 4, worldY = -0.75, surfaceId = 999 }
  local observed
  forceAutonomy(mgr, "north", function(capability)
    observed = capability
  end)

  mgr:step(1, { player = player })

  Assert.equal(observed.positionYBand, 2, "positive normalized Y uses truncation toward zero")
  Assert.equal(observed.player.positionYBand, -1, "negative normalized Y uses truncation toward zero")
  Assert.isNil(player.positionYBand, "deriving the band must not mutate caller-owned player facts")
  mgr:dispose()
end

function T.draw_records_are_presentation_neutral()
  local mgr = manager({ object({}) })
  local record = mgr:drawRecords()[1]
  Assert.equal(record.actorId, "map:61:object:0")
  Assert.equal(record.spriteId, 99)
  Assert.equal(record.facing, "south")
  Assert.equal(record.pose, "idle")
  Assert.isTrue(record.visible)
  Assert.equal(record.world.y, 0)
end

function T.draw_records_reuse_live_slots_and_clear_stale_tail()
  local mgr, eventState = manager({
    object({ objectEventId = 0 }),
    object({ objectEventId = 1, eventFlag = 401, spriteId = 34, x = 4 }),
  })
  local records = mgr:drawRecords()
  local first = records[1]
  local second = records[2]

  eventState:setFlag(401)
  mgr:step(1)
  local fewer = mgr:drawRecords()

  Assert.isTrue(fewer == records, "the record array is reusable")
  Assert.isTrue(fewer[1] == first, "a live actor keeps its record slot")
  Assert.isNil(fewer[2], "removed actors do not remain in the reused tail")
  Assert.equal(fewer[1].actorId, "map:61:object:0")
  Assert.equal(fewer[1].world.x, mgr:getById("map:61:object:0"):getWorldPosition().x)
  Assert.isTrue(second ~= fewer[1], "distinct actors do not share a record")

  mgr:setPosition("map:61:object:0", { fieldX = 4, fieldZ = 3 })
  local moved = mgr:drawRecords()
  Assert.isTrue(moved[1] == first)
  Assert.equal(
    moved[1].world.x,
    mgr:getById("map:61:object:0"):getWorldPosition().x,
    "reused records receive current actor values"
  )
end

function T.dispose_unsubscribes_from_the_event_state()
  local mgr, eventState = manager({ object({ eventFlag = 401 }) })
  mgr:dispose()
  eventState:setFlag(401)
  mgr:step(1)
  Assert.equal(#mgr:drawRecords(), 0)
end

function T.dispose_releases_every_published_map()
  local mgr, _, assets = manager({ object({ objectEventId = 0 }) })
  mgr:enterMap(runtimeMap({ object({ objectEventId = 1, spriteId = 34 }) }, 62), FieldEventState.new())
  mgr:enterMap(runtimeMap({ object({ objectEventId = 2, spriteId = 29 }) }, 63), FieldEventState.new())

  mgr:dispose()

  Assert.equal(assets:total(), 0, "disposing multiple maps releases every actor visual")
  Assert.isNil(next(mgr.maps), "disposing multiple maps removes every published map")
end

function T.scripted_overlap_vacate_reveals_prior_occupant()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  })
  local actorA = assert(mgr:getById("map:61:object:0"))
  local actorB = assert(mgr:getById("map:61:object:1"))
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorB:getSurfaceId() }
  if actorB.cellKey then
    keyB.cellKey = actorB.cellKey
    keyB.sourceSurfaceId = actorB:getSourceSurfaceId()
  end
  Assert.equal(mgr:getAt(61, keyB), actorB)
  Assert.equal(mgr:getCollisionAt(61, keyB), actorB)

  mgr:setPosition("map:61:object:0", { fieldX = 8, fieldZ = 3 }, { scripted = true })
  Assert.equal(mgr:getAt(61, keyB), actorA, "scripted overlap makes the mover the visible occupant")
  Assert.equal(mgr:getCollisionAt(61, keyB), actorA)
  Assert.notNil(mgr:getAt(61, keyB))
  Assert.equal(actorA:getFieldPosition().fieldX, 8)
  Assert.equal(actorB:getFieldPosition().fieldX, 8)

  mgr:setPosition("map:61:object:0", { fieldX = 2, fieldZ = 3 }, { scripted = true })
  local revealed = mgr:getAt(61, keyB)
  Assert.equal(revealed, actorB, "vacating the top must reveal the displaced solid actor")
  Assert.equal(mgr:getCollisionAt(61, keyB), actorB)
  Assert.isTrue(actorB:isResident())
  Assert.isTrue(actorB:isSolid())
  Assert.equal(actorB:getFieldPosition().fieldX, 8)
  Assert.equal(actorB:getFieldPosition().fieldZ, 3)
  Assert.equal(actorA:getFieldPosition().fieldX, 2)
  Assert.isNil(mgr:getAt(61, candidate(2, 3, actorA:getSurfaceId())) == actorB and actorB or nil)
  Assert.equal(mgr:getAt(61, candidate(2, 3, actorA:getSurfaceId())), actorA)
  mgr:dispose()
end

function T.revealed_occupant_blocks_autonomous_reservation()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
    object({ objectEventId = 2, x = 8, z = 4, movementType = "wander_around", xRange = -1, yRange = -1 }),
  })
  local actorA = assert(mgr:getById("map:61:object:0"))
  local actorB = assert(mgr:getById("map:61:object:1"))
  local actorC = assert(mgr:getById("map:61:object:2"))
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorB:getSurfaceId() }
  if actorB.cellKey then
    keyB.cellKey = actorB.cellKey
    keyB.sourceSurfaceId = actorB:getSourceSurfaceId()
  end

  mgr:setPosition(actorA.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  Assert.equal(mgr:getAt(61, keyB), actorA)
  mgr:setPosition(actorA.actorId, { fieldX = 2, fieldZ = 3 }, { scripted = true })
  Assert.equal(mgr:getAt(61, keyB), actorB, "B must be restored before autonomy probes the tile")
  Assert.equal(mgr:getCollisionAt(61, keyB), actorB)

  forceAutonomy(mgr, "north")
  mgr:step(1)
  Assert.isTrue(mgr:isPausable(actorC.actorId), "autonomous walk into the revealed occupant must not reserve")
  Assert.equal(mgr:getCollisionAt(61, keyB), actorB, "revealed occupant must remain collidable")
  Assert.notNil(mgr:getAt(61, keyB))
  for _, actor in ipairs(mgr:actorsOf(61)) do
    if actor.actorId ~= actorC.actorId then
      Assert.isTrue(mgr:isPausable(actor.actorId), "no other actor should have been reserved")
    end
  end
  mgr:dispose()
end

function T.destroy_buried_keeps_top()
  local eventState = FieldEventState.new()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3, eventFlag = 401 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34, eventFlag = 402 }),
  }, { eventState = eventState })
  local actorA = assert(mgr:getById("map:61:object:0"))
  local actorB = assert(mgr:getById("map:61:object:1"))
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorB:getSurfaceId() }
  if actorB.cellKey then
    keyB.cellKey = actorB.cellKey
    keyB.sourceSurfaceId = actorB:getSourceSurfaceId()
  end
  mgr:setPosition(actorA.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  Assert.equal(mgr:getAt(61, keyB), actorA)
  eventState:setFlag(402)
  mgr:step(1)
  Assert.isNil(mgr:getById(actorB.actorId))
  Assert.equal(mgr:getAt(61, keyB), actorA, "destroying a buried occupant must leave the top occupant indexed")
  Assert.equal(mgr:getCollisionAt(61, keyB), actorA)
  mgr:dispose()
end

function T.destroy_top_reveals_next()
  local eventState = FieldEventState.new()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3, eventFlag = 401 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34, eventFlag = 402 }),
  }, { eventState = eventState })
  local actorA = assert(mgr:getById("map:61:object:0"))
  local actorB = assert(mgr:getById("map:61:object:1"))
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorB:getSurfaceId() }
  if actorB.cellKey then
    keyB.cellKey = actorB.cellKey
    keyB.sourceSurfaceId = actorB:getSourceSurfaceId()
  end
  mgr:setPosition(actorA.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  Assert.equal(mgr:getAt(61, keyB), actorA)
  eventState:setFlag(401)
  mgr:step(1)
  Assert.isNil(mgr:getById(actorA.actorId))
  Assert.equal(mgr:getAt(61, keyB), actorB, "destroying the top must reveal the next occupant")
  Assert.equal(mgr:getCollisionAt(61, keyB), actorB)
  mgr:dispose()
end

function T.same_key_publication_is_idempotent()
  local mgr = manager({ object({ objectEventId = 0, x = 2, z = 3 }) })
  local actor = assert(mgr:getById("map:61:object:0"))
  local key = { fieldX = 2, fieldZ = 3, surfaceId = actor:getSurfaceId() }
  if actor.cellKey then
    key.cellKey = actor.cellKey
    key.sourceSurfaceId = actor:getSourceSurfaceId()
  end
  Assert.equal(mgr:getAt(61, key), actor)
  mgr:setPosition(actor.actorId, { fieldX = 2, fieldZ = 3 }, { scripted = true })
  Assert.equal(mgr:getAt(61, key), actor, "publishing to the same key must not duplicate the actor")
  mgr:setPosition(actor.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  mgr:setPosition(actor.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  local key2 = { fieldX = 8, fieldZ = 3, surfaceId = actor:getSurfaceId() }
  if actor.cellKey then
    key2.cellKey = actor.cellKey
    key2.sourceSurfaceId = actor:getSourceSurfaceId()
  end
  Assert.equal(mgr:getAt(61, key2), actor)
  Assert.isNil(mgr:getAt(61, key))
  mgr:dispose()
end

function T.overlapping_winner_is_first_in_creation_order_regardless_of_publication_order()
  -- First direction: earlier-ordered A moves onto B's cell.
  local mgr1 = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  })
  local actorA1 = assert(mgr1:getById("map:61:object:0"))
  local actorB1 = assert(mgr1:getById("map:61:object:1"))
  mgr1:setPosition(actorA1.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  local keyB1 = { fieldX = 8, fieldZ = 3, surfaceId = actorA1:getSurfaceId() }
  if actorA1.cellKey then
    keyB1.cellKey = actorA1.cellKey
    keyB1.sourceSurfaceId = actorA1:getSourceSurfaceId()
  end
  Assert.equal(mgr1:getAt(61, keyB1), actorA1, "first publication order must still select earliest actor")
  Assert.equal(mgr1:getCollisionAt(61, keyB1), actorA1)
  Assert.notNil(mgr1:getById(actorA1.actorId))
  Assert.notNil(mgr1:getById(actorB1.actorId))
  Assert.equal(actorA1:getFieldPosition().fieldX, 8)
  Assert.equal(actorB1:getFieldPosition().fieldX, 8)
  mgr1:dispose()

  -- Second direction: later-ordered B moves onto A's cell — earliest actor still wins.
  local mgr2 = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  })
  local actorA2 = assert(mgr2:getById("map:61:object:0"))
  local actorB2 = assert(mgr2:getById("map:61:object:1"))
  mgr2:setPosition(actorB2.actorId, { fieldX = 2, fieldZ = 3 }, { scripted = true })
  local keyA2 = { fieldX = 2, fieldZ = 3, surfaceId = actorA2:getSurfaceId() }
  if actorA2.cellKey then
    keyA2.cellKey = actorA2.cellKey
    keyA2.sourceSurfaceId = actorA2:getSourceSurfaceId()
  end
  Assert.equal(mgr2:getAt(61, keyA2), actorA2, "reverse publication order must still select earliest actor")
  Assert.equal(mgr2:getCollisionAt(61, keyA2), actorA2)
  Assert.notNil(mgr2:getById(actorA2.actorId))
  Assert.notNil(mgr2:getById(actorB2.actorId))
  Assert.equal(actorA2:getFieldPosition().fieldX, 2)
  Assert.equal(actorB2:getFieldPosition().fieldX, 2)
  mgr2:dispose()
end

function T.reconcile_preserves_stable_overlap_winner()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  })
  local actorA = assert(mgr:getById("map:61:object:0"))
  local actorB = assert(mgr:getById("map:61:object:1"))
  mgr:setPosition(actorA.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorA:getSurfaceId() }
  if actorA.cellKey then
    keyB.cellKey = actorA.cellKey
    keyB.sourceSurfaceId = actorA:getSourceSurfaceId()
  end
  local winnerBefore = assert(mgr:getAt(61, keyB))
  Assert.equal(winnerBefore.actorId, actorA.actorId, "live winner is earliest actor before rebuild")
  mgr:reconcilePhysicalWorld()
  local reconciledTop = mgr:getAt(61, keyB)
  Assert.notNil(reconciledTop, "reconcile must retain the overlapping bucket")
  assert(reconciledTop ~= nil)
  Assert.notNil(mgr:getById(actorA.actorId))
  Assert.notNil(mgr:getById(actorB.actorId))
  Assert.notNil(getAt(mgr, 61, 8, 3, actorA:getSurfaceId()))
  Assert.equal(reconciledTop.actorId, actorA.actorId, "reconcile must preserve stable earliest-actor winner")
  local collisionTop = mgr:getCollisionAt(61, keyB)
  assert(collisionTop ~= nil)
  Assert.equal(collisionTop.actorId, actorA.actorId)
  mgr:dispose()
end

function T.restore_preserves_stable_overlap_winner()
  local objects = {
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  }
  local map = runtimeMap(objects)
  local eventState = FieldEventState.new()
  local assets = fakeAssets({ [99] = true, [34] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  mgr:enterMap(map, eventState)
  local actorA = assert(mgr:getById("map:61:object:0"))
  assert(mgr:getById("map:61:object:1"))
  mgr:setPosition(actorA.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorA:getSurfaceId() }
  if actorA.cellKey then
    keyB.cellKey = actorA.cellKey
    keyB.sourceSurfaceId = actorA:getSourceSurfaceId()
  end
  local winnerBefore = assert(mgr:getAt(61, keyB))
  Assert.equal(winnerBefore.actorId, actorA.actorId)
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  mgr:dispose()

  local restoredMap = runtimeMap({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  })
  local restoredMgr = FieldActorManager.new({ assets = fakeAssets({ [99] = true, [34] = true }), policy = POLICY })
  restoredMgr:enterMap(restoredMap, FieldEventState.new(), validated)
  local restoredA = assert(restoredMgr:getById("map:61:object:0"))
  local restoredB = assert(restoredMgr:getById("map:61:object:1"))
  local restoredKey = { fieldX = 8, fieldZ = 3, surfaceId = restoredA:getSurfaceId() }
  if restoredA.cellKey then
    restoredKey.cellKey = restoredA.cellKey
    restoredKey.sourceSurfaceId = restoredA:getSourceSurfaceId()
  end
  Assert.notNil(restoredMgr:getById(restoredA.actorId))
  Assert.notNil(restoredMgr:getById(restoredB.actorId))
  local restoredTop = assert(restoredMgr:getAt(61, restoredKey), "restore must retain the overlapping bucket")
  Assert.equal(restoredTop.actorId, restoredA.actorId, "restore must preserve stable earliest-actor winner")
  Assert.equal(restoredMgr:getCollisionAt(61, restoredKey).actorId, restoredA.actorId)
  Assert.notNil(restoredMgr:getAt(61, restoredKey))
  restoredMgr:dispose()
end

function T.flag_recreation_follows_first_free_slot_priority()
  local objects = {
    object({ objectEventId = 0, x = 2, z = 3, eventFlag = 401, spriteId = 99 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
    object({ objectEventId = 2, x = 10, z = 3, spriteId = 29, eventFlag = 402 }),
  }
  local eventState = FieldEventState.new({ flags = { [402] = true } })
  local mgr = manager(objects, { eventState = eventState })
  local actorA = assert(mgr:getById("map:61:object:0"))
  local actorB = assert(mgr:getById("map:61:object:1"))
  Assert.isNil(mgr:getById("map:61:object:2"))
  eventState:setFlag(401)
  mgr:step(1)
  Assert.isNil(mgr:getById("map:61:object:0"))
  eventState:clearFlag(401)
  mgr:step(2)
  actorA = assert(mgr:getById("map:61:object:0"))
  actorB = assert(mgr:getById("map:61:object:1"))
  local actors = mgr:actorsOf(61)
  Assert.equal(actors[1].actorId, actorB.actorId)
  Assert.equal(actors[2].actorId, actorA.actorId)
  mgr:setPosition(actorA.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorA:getSurfaceId() }
  if actorA.cellKey then
    keyB.cellKey = actorA.cellKey
    keyB.sourceSurfaceId = actorA:getSourceSurfaceId()
  end
  Assert.equal(mgr:getAt(61, keyB).actorId, actorA.actorId, "recreated A must win despite dense order placing B first")
  Assert.equal(mgr:getCollisionAt(61, keyB).actorId, actorA.actorId)
  mgr:setPosition(actorA.actorId, { fieldX = 2, fieldZ = 3 }, { scripted = true })
  eventState:setFlag(401)
  mgr:step(3)
  Assert.isNil(mgr:getById("map:61:object:0"))
  eventState:clearFlag(402)
  mgr:step(4)
  local actorC = assert(mgr:getById("map:61:object:2"))
  eventState:clearFlag(401)
  mgr:step(5)
  actorA = assert(mgr:getById("map:61:object:0"))
  mgr:setPosition(actorA.actorId, { fieldX = 10, fieldZ = 3 }, { scripted = true })
  local keyC = { fieldX = 10, fieldZ = 3, surfaceId = actorA:getSurfaceId() }
  if actorA.cellKey then
    keyC.cellKey = actorA.cellKey
    keyC.sourceSurfaceId = actorA:getSourceSurfaceId()
  end
  Assert.equal(mgr:getAt(61, keyC).actorId, actorC.actorId, "C must win after claiming the freed low slot before A")
  Assert.equal(mgr:getCollisionAt(61, keyC).actorId, actorC.actorId)
  Assert.notNil(mgr:getById(actorA.actorId))
  Assert.notNil(mgr:getById(actorC.actorId))
  mgr:dispose()
end

function T.reconcile_preserves_manager_slot_winner_after_flag_recreation()
  local objects = {
    object({ objectEventId = 0, x = 2, z = 3, eventFlag = 401, spriteId = 99 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
    object({ objectEventId = 2, x = 10, z = 3, spriteId = 29, eventFlag = 402 }),
  }
  local eventState = FieldEventState.new({ flags = { [402] = true } })
  local mgr = manager(objects, { eventState = eventState })
  eventState:setFlag(401)
  mgr:step(1)
  eventState:clearFlag(401)
  mgr:step(2)
  local actorA = assert(mgr:getById("map:61:object:0"))
  local actorB = assert(mgr:getById("map:61:object:1"))
  mgr:setPosition(actorA.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  local keyB = { fieldX = 8, fieldZ = 3, surfaceId = actorA:getSurfaceId() }
  if actorA.cellKey then
    keyB.cellKey = actorA.cellKey
    keyB.sourceSurfaceId = actorA:getSourceSurfaceId()
  end
  Assert.equal(mgr:getAt(61, keyB).actorId, actorA.actorId)
  local actors = mgr:actorsOf(61)
  Assert.equal(actors[1].actorId, actorB.actorId)
  mgr:reconcilePhysicalWorld()
  Assert.equal(
    mgr:getAt(61, keyB).actorId,
    actorA.actorId,
    "reconcile must preserve manager-slot winner despite dense order mismatch"
  )
  Assert.equal(mgr:getCollisionAt(61, keyB).actorId, actorA.actorId)
  mgr:setPosition(actorA.actorId, { fieldX = 2, fieldZ = 3 }, { scripted = true })
  eventState:setFlag(401)
  mgr:step(3)
  eventState:clearFlag(402)
  mgr:step(4)
  local actorC = assert(mgr:getById("map:61:object:2"))
  eventState:clearFlag(401)
  mgr:step(5)
  actorA = assert(mgr:getById("map:61:object:0"))
  mgr:setPosition(actorA.actorId, { fieldX = 10, fieldZ = 3 }, { scripted = true })
  local keyC = { fieldX = 10, fieldZ = 3, surfaceId = actorA:getSurfaceId() }
  if actorA.cellKey then
    keyC.cellKey = actorA.cellKey
    keyC.sourceSurfaceId = actorA:getSourceSurfaceId()
  end
  Assert.equal(mgr:getAt(61, keyC).actorId, actorC.actorId)
  mgr:reconcilePhysicalWorld()
  Assert.equal(mgr:getAt(61, keyC).actorId, actorC.actorId, "reconcile must preserve C winning after slot reuse")
  Assert.equal(mgr:getCollisionAt(61, keyC).actorId, actorC.actorId)
  mgr:dispose()
end

function T.save_restore_compacts_holes_but_preserves_active_lookup_order()
  local objects = {
    object({ objectEventId = 0, x = 2, z = 3, spriteId = 99 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34, eventFlag = 401 }),
    object({ objectEventId = 2, x = 10, z = 3, spriteId = 29 }),
  }
  local eventState = FieldEventState.new()
  local assets = fakeAssets({ [99] = true, [34] = true, [29] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  local map = runtimeMap(objects)
  mgr:enterMap(map, eventState)
  Assert.notNil(mgr:getById("map:61:object:0"))
  Assert.notNil(mgr:getById("map:61:object:1"))
  Assert.notNil(mgr:getById("map:61:object:2"))
  eventState:setFlag(401)
  mgr:step(1)
  Assert.isNil(mgr:getById("map:61:object:1"))
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  local validatedRecord = assert(validated)
  local actors = assert(validatedRecord.actors)
  local actorZero = assert(actors["map:61:object:0"])
  local actorTwo = assert(actors["map:61:object:2"])
  local actorOne = actors["map:61:object:1"]
  Assert.equal(actorZero.managerOrder, 0)
  Assert.equal(actorTwo.managerOrder, 1)
  Assert.isNil(actorOne)
  Assert.isNil(captured.actors["map:61:object:0"].managerSlots)
  local restoredEventState = FieldEventState.new({ flags = { [401] = true } })
  local restoredAssets = fakeAssets({ [99] = true, [34] = true, [29] = true })
  local restoredMgr = FieldActorManager.new({ assets = restoredAssets, policy = POLICY })
  local restoredMap = runtimeMap(objects)
  restoredMgr:enterMap(restoredMap, restoredEventState, validated)
  Assert.notNil(restoredMgr:getById("map:61:object:0"))
  Assert.isNil(restoredMgr:getById("map:61:object:1"))
  Assert.notNil(restoredMgr:getById("map:61:object:2"))
  restoredEventState:clearFlag(401)
  restoredMgr:step(1)
  local actorB = assert(restoredMgr:getById("map:61:object:1"))
  local actorC = assert(restoredMgr:getById("map:61:object:2"))
  restoredMgr:setPosition(actorB.actorId, { fieldX = 10, fieldZ = 3 }, { scripted = true })
  local keyC = { fieldX = 10, fieldZ = 3, surfaceId = actorB:getSurfaceId() }
  if actorB.cellKey then
    keyC.cellKey = actorB.cellKey
    keyC.sourceSurfaceId = actorB:getSourceSurfaceId()
  end
  Assert.equal(
    restoredMgr:getAt(61, keyC).actorId,
    actorC.actorId,
    "C must win after restore compaction gives B the highest slot"
  )
  Assert.equal(restoredMgr:getCollisionAt(61, keyC).actorId, actorC.actorId)
  mgr:dispose()
  restoredMgr:dispose()
end

-- A coverage recenter moves the physical frame without touching logical
-- tiles: the in-flight autonomous walk keeps its progress, its destination
-- reservation is carried into the replacement occupancy, its current world
-- position is rebased at unchanged progress, and the walk commits normally.
function T.reconciled_active_autonomous_walk_keeps_its_reservation_and_commits()
  local mgr, _, _, map = manager({ object({ movementType = "wander_around", xRange = -1, yRange = -1 }) })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  forceAutonomy(mgr, "east")
  mgr:step(1)
  Assert.isFalse(mgr:isPausable(actorId), "the forced walk must start an autonomous action")
  mgr:step(2)
  mgr:step(3)
  local motion = assert(actor:scriptedMotionState(), "the walk must still be active before the rebase")
  Assert.equal(motion.progressTicks, 2, "the rebase must observe a nonterminal progress tick")

  map.coordinateOrigin = { x = -8, z = 0 }
  mgr:reconcilePhysicalWorld()

  Assert.isFalse(mgr:isPausable(actorId), "the rebase must not cancel the in-flight walk")
  Assert.equal(actor:getFieldPosition().fieldX, 2, "the rebase must preserve the logical departure tile")
  Assert.equal(actor:getFieldPosition().fieldZ, 3, "the rebase must preserve the logical departure tile")
  local rebased = assert(actor:scriptedMotionState(), "the walk must stay active across the rebase")
  Assert.equal(rebased.progressTicks, 2, "the rebase must not advance or reset action progress")
  Assert.equal(
    mgr:getCollisionAt(61, candidate(3, 3, actor:getSurfaceId())),
    actor,
    "the rebase must carry the destination reservation into the replacement occupancy"
  )
  Assert.equal(actor:getWorldPosition().x, -5.25, "the current world position must be rebased at unchanged progress")
  Assert.equal(actor:getWorldPosition().z, -12.5, "the current world position must be rebased at unchanged progress")

  for tick = 4, 9 do
    mgr:step(tick)
  end
  Assert.isTrue(mgr:isPausable(actorId), "the rebased walk must complete")
  Assert.equal(actor:getFieldPosition().fieldX, 3, "completion must commit the original logical destination")
  Assert.equal(actor:getFieldPosition().fieldZ, 3, "completion must commit the original logical destination")
  Assert.equal(assert(getAt(mgr, 61, 3, 3, actor:getSurfaceId())), actor)
  Assert.isNil(getAt(mgr, 61, 2, 3, actor:getSurfaceId()))
  mgr:dispose()
end

-- Teardown after a rebase must see the rebuilt reservation: removing a
-- mid-walk actor through its event flag clears the action, the reservation,
-- the occupancy, and the visual exactly once.
function T.reconciled_active_autonomous_walk_tears_down_cleanly_on_flag_removal()
  local eventState = FieldEventState.new()
  local mgr, _, assets, map = manager(
    { object({ eventFlag = 401, movementType = "wander_around", xRange = -1, yRange = -1 }) },
    { eventState = eventState }
  )
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  local surfaceId = actor:getSurfaceId()
  forceAutonomy(mgr, "east")
  mgr:step(1)
  mgr:step(2)
  mgr:step(3)
  Assert.isFalse(mgr:isPausable(actorId), "the forced walk must still be active before the rebase")

  map.coordinateOrigin = { x = -8, z = 0 }
  mgr:reconcilePhysicalWorld()

  eventState:setFlag(401)
  mgr:step(4)

  Assert.isNil(mgr:getById(actorId), "flag removal must destroy the rebased actor")
  Assert.isTrue(mgr:isPausable(actorId), "teardown must clear the rebased autonomous action")
  Assert.isNil(
    mgr:getCollisionAt(61, candidate(3, 3, surfaceId)),
    "teardown must release the rebuilt destination reservation"
  )
  Assert.isNil(getAt(mgr, 61, 2, 3, surfaceId), "teardown must vacate the departure cell")
  Assert.equal(assets:total(), 0, "teardown must release the visual exactly once")
  mgr:step(5)
  mgr:dispose()
end

-- Repeated rebases at an unchanged projection preserve logical identity,
-- progress, presentation clocks, and the single destination reservation.
function T.reconciled_active_walk_is_idempotent_across_repeated_rebases()
  local mgr, _, _, map = manager({ object({ movementType = "wander_around", xRange = -1, yRange = -1 }) })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  forceAutonomy(mgr, "east")
  mgr:step(1)
  mgr:step(2)
  mgr:step(3)
  local motion = assert(actor:scriptedMotionState(), "the walk must still be active before the rebase")
  Assert.equal(motion.progressTicks, 2, "the rebase must observe a nonterminal progress tick")
  local destFieldX, destFieldZ = motion.destFieldX, motion.destFieldZ
  local poseBefore, poseTickBefore = actor.pose, actor:getPoseTick()
  local presentationBefore = actor:presentationState()

  map.coordinateOrigin = { x = -8, z = 0 }
  mgr:reconcilePhysicalWorld()
  local worldXAfterFirst, worldZAfterFirst = actor:getWorldPosition().x, actor:getWorldPosition().z
  assert(actor:scriptedMotionState(), "the walk must stay active across the first rebase")

  mgr:reconcilePhysicalWorld()

  local rebased = assert(actor:scriptedMotionState(), "a repeated rebase must keep the walk active")
  Assert.equal(rebased.progressTicks, 2, "a repeated rebase must not advance or reset progress")
  Assert.equal(rebased.destFieldX, destFieldX, "a repeated rebase must preserve the logical destination")
  Assert.equal(rebased.destFieldZ, destFieldZ, "a repeated rebase must preserve the logical destination")
  Assert.equal(actor:getWorldPosition().x, worldXAfterFirst, "a repeated rebase must not drift the world position")
  Assert.equal(actor:getWorldPosition().z, worldZAfterFirst, "a repeated rebase must not drift the world position")
  Assert.equal(actor.pose, poseBefore, "reprojection must not advance the pose clock")
  Assert.equal(actor:getPoseTick(), poseTickBefore, "reprojection must not advance the pose clock")
  local presentationAfter = actor:presentationState()
  Assert.equal(presentationAfter.gesturePose, presentationBefore.gesturePose, "reprojection must not touch gestures")
  Assert.equal(presentationAfter.gestureTick, presentationBefore.gestureTick, "reprojection must not touch gestures")
  Assert.equal(
    presentationAfter.gestureOffsetY,
    presentationBefore.gestureOffsetY,
    "reprojection must not touch gestures"
  )
  Assert.equal(
    mgr:getCollisionAt(61, candidate(3, 3, actor:getSurfaceId())),
    actor,
    "repeated rebases must keep the single rebuilt destination reservation"
  )

  for tick = 4, 9 do
    mgr:step(tick)
  end
  Assert.isTrue(mgr:isPausable(actorId), "the rebased walk must complete")
  Assert.equal(actor:getFieldPosition().fieldX, 3, "completion must commit the original logical destination")
  Assert.equal(actor:getFieldPosition().fieldZ, 3, "completion must commit the original logical destination")
  mgr:dispose()
end

-- A rebase that moves the actor and its destination outside coverage keeps
-- the logical transaction without committed occupancy, and restoring
-- coverage brings the same transaction back into the physical frame.
function T.reconciled_active_walk_survives_losing_and_regaining_coverage()
  local objects = { object({ movementType = "wander_around", xRange = -1, yRange = -1 }) }
  local map = runtimeMap(objects)
  map.coverage = {
    containsGlobal = function(_, fieldX, fieldZ)
      return fieldX < 10 and fieldZ < 10
    end,
  }
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  local surfaceId = actor:getSurfaceId()
  forceAutonomy(mgr, "east")
  mgr:step(1)
  mgr:step(2)
  mgr:step(3)
  local motion = assert(actor:scriptedMotionState(), "the walk must still be active before the rebase")
  Assert.equal(motion.progressTicks, 2, "the rebase must observe a nonterminal progress tick")
  local destFieldX, destFieldZ = motion.destFieldX, motion.destFieldZ

  map.coverage = {
    containsGlobal = function()
      return false
    end,
  }
  mgr:reconcilePhysicalWorld()

  Assert.isFalse(actor:isResident(), "the rebase must follow the new resident bit")
  local rebased = assert(actor:scriptedMotionState(), "the walk must stay active outside coverage")
  Assert.equal(rebased.progressTicks, 2, "the rebase must not advance or reset progress")
  Assert.equal(rebased.destFieldX, destFieldX, "the rebase must preserve the logical destination")
  Assert.equal(rebased.destFieldZ, destFieldZ, "the rebase must preserve the logical destination")
  Assert.isFalse(rebased.destResident, "the rebase must clear the destination resident bit")
  Assert.isNil(getAt(mgr, 61, 2, 3, surfaceId), "a nonresident actor must leave no committed occupancy")
  Assert.equal(
    mgr:getCollisionAt(61, candidate(3, 3, surfaceId)),
    actor,
    "the destination reservation must survive with stable identity"
  )

  map.coverage = {
    containsGlobal = function(_, fieldX, fieldZ)
      return fieldX < 10 and fieldZ < 10
    end,
  }
  mgr:reconcilePhysicalWorld()

  Assert.isTrue(actor:isResident(), "regained coverage must restore residency")
  local reresolved = assert(actor:scriptedMotionState(), "the walk must stay active across the second rebase")
  Assert.equal(reresolved.progressTicks, 2, "the second rebase must not advance or reset progress")
  Assert.equal(reresolved.destFieldX, destFieldX, "the second rebase must preserve the logical destination")
  Assert.equal(reresolved.destFieldZ, destFieldZ, "the second rebase must preserve the logical destination")
  Assert.isTrue(reresolved.destResident, "regained coverage must restore the destination resident bit")
  Assert.equal(getAt(mgr, 61, 2, 3, surfaceId), actor, "regained coverage must restore committed occupancy")
  Assert.equal(
    mgr:getCollisionAt(61, candidate(3, 3, surfaceId)),
    actor,
    "the destination reservation must resolve in the restored frame"
  )

  for tick = 4, 9 do
    mgr:step(tick)
  end
  Assert.isTrue(mgr:isPausable(actorId), "the rebased walk must complete")
  Assert.equal(actor:getFieldPosition().fieldX, 3, "completion must commit the original logical destination")
  Assert.equal(actor:getFieldPosition().fieldZ, 3, "completion must commit the original logical destination")
  Assert.equal(assert(getAt(mgr, 61, 3, 3, actor:getSurfaceId())), actor)
  mgr:dispose()
end

function T.remove_presence_destroys_presence_collision_and_presentation_together()
  local objects = {
    object({ objectEventId = 0, spriteId = 86, eventFlag = 100, x = 6, z = 3 }),
    object({ objectEventId = 1, spriteId = 99, eventFlag = 0, x = 12, z = 10 }),
  }
  local mgr, eventState = manager(objects, {
    assets = fakeAssets({ [86] = true, [99] = true, [34] = true, [29] = true, [0] = true }),
  })
  local treeId = "map:61:object:0"
  Assert.notNil(mgr:getById(treeId), "setup tree must be live")
  mgr:removePresence(treeId, false)
  Assert.isNil(mgr:getById(treeId), "removal drops presence")
  Assert.isNil(mgr:getCollisionAt(61, candidate(6, 3, 0)), "removal drops collision with presence")
  Assert.isFalse(eventState:isFlagSet(100), "transient removal touches no flag")
  Assert.notNil(mgr:getById("map:61:object:1"), "unrelated actors survive removal")
  local captured = mgr:captureObjects()
  Assert.isNil(captured.removed, "unrecorded removal persists nothing")
  mgr:dispose()
end

function T.remove_presence_on_a_missing_actor_raises_without_side_effects()
  local objects = { object({ objectEventId = 0, spriteId = 86, eventFlag = 100, x = 6, z = 3 }) }
  local mgr = manager(objects, {
    assets = fakeAssets({ [86] = true, [99] = true, [34] = true, [29] = true, [0] = true }),
  })
  local err = Assert.throws(function()
    mgr:removePresence("map:61:object:9", false)
  end)
  Assert.isTrue(Errors.is(err), "expected a structured error")
  Assert.notNil(mgr:getById("map:61:object:0"), "failed removal touches nothing live")
  mgr:dispose()
end

function T.recorded_removal_survives_capture_and_reentry_until_reset()
  local objects = {
    object({ objectEventId = 0, spriteId = 86, eventFlag = 0, x = 6, z = 3 }),
    object({ objectEventId = 1, spriteId = 99, eventFlag = 0, x = 12, z = 10 }),
  }
  local eventState = FieldEventState.new()
  local mgr = manager(objects, {
    eventState = eventState,
    assets = fakeAssets({ [86] = true, [99] = true, [34] = true, [29] = true, [0] = true }),
  })
  mgr:removePresence("map:61:object:0", true)
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  Assert.deepEqual(assert(validated).removed, { { mapId = 61, objectEventId = 0 } })
  local map = runtimeMap(objects)
  local fresh = FieldActorManager.new({
    assets = fakeAssets({ [86] = true, [99] = true, [34] = true, [29] = true, [0] = true }),
    policy = POLICY,
  })
  fresh:enterMap(map, eventState, assert(validated))
  Assert.isNil(fresh:getById("map:61:object:0"), "re-entry honors the recorded removal")
  Assert.notNil(fresh:getById("map:61:object:1"), "re-entry keeps unremoved actors")
  local reset = FieldObjectSave.clearRemovedForMap(assert(validated), 61)
  local rebuilt = FieldActorManager.new({
    assets = fakeAssets({ [86] = true, [99] = true, [34] = true, [29] = true, [0] = true }),
    policy = POLICY,
  })
  rebuilt:enterMap(map, eventState, reset)
  Assert.notNil(rebuilt:getById("map:61:object:0"), "a reset map follows source construction")
  mgr:dispose()
  fresh:dispose()
  rebuilt:dispose()
end

-- A scripted jump, a trajectory segment and a direct placement from the same
-- committed state sample the same destination terrain: field and world
-- centers, surface identity and residency must agree across movement paths.
function T.scripted_jump_and_direct_placement_agree_on_stacked_destination_anchors()
  local function onUpperPlate()
    local mgr = manager({ object({ objectEventId = 0, x = 9, z = 3 }) })
    mgr:setPosition("map:61:object:0", { fieldX = 9, fieldZ = 3, worldY = 4 })
    local actor = assert(mgr:getById("map:61:object:0"))
    Assert.equal(actor:getSurfaceId(), 1, "the actor starts on the stacked plate")
    return mgr, actor
  end

  local jumpMgr = onUpperPlate()
  jumpMgr:beginScriptedAction(
    "map:61:object:0",
    { action = "jump", direction = "west", distance = "near", speed = "fast" }
  )
  local jump = assert(assert(jumpMgr:getById("map:61:object:0")):scriptedMotionState(), "the jump must be active")
  Assert.equal(
    jump.durationTicks,
    MovementCalibration.actionTicks({ action = "jump", direction = "west", distance = "near", speed = "fast" }),
    "jump motion keeps its calibrated timing"
  )

  local trajectoryMgr = onUpperPlate()
  trajectoryMgr:beginScriptedAction("map:61:object:0", {
    action = "trajectory_segment",
    deltaX = -1,
    deltaZ = 0,
    surfaceBandDelta = 0,
    ticks = 8,
  })
  local trajectory = assert(
    assert(trajectoryMgr:getById("map:61:object:0")):scriptedMotionState(),
    "the trajectory segment must be active"
  )

  local placeMgr, placed = onUpperPlate()
  placeMgr:setPosition("map:61:object:0", { fieldX = 8, fieldZ = 3 })
  local placedWorld = placed:getWorldPosition()

  for _, motion in ipairs({ jump, trajectory }) do
    Assert.equal(motion.destFieldX, 8, "all paths land on the same field tile")
    Assert.equal(motion.destFieldZ, 3, "all paths land on the same field tile")
    Assert.equal(motion.destWorldX, placedWorld.x, "all paths share the world center")
    Assert.equal(motion.destWorldY, placedWorld.y, "all paths share the world center")
    Assert.equal(motion.destWorldZ, placedWorld.z, "all paths share the world center")
    Assert.equal(motion.destSurfaceId, placed:getSurfaceId(), "all paths agree on the plate")
    Assert.equal(motion.destCellKey, placed.cellKey, "all paths agree on the cell identity")
    Assert.equal(motion.destSourceSurfaceId, placed:getSourceSurfaceId(), "all paths agree on the source surface")
    Assert.equal(motion.destResident, placed:isResident(), "all paths agree on residency")
  end
  Assert.isTrue(placed:isResident(), "the shared destination is resident")
  jumpMgr:dispose()
  trajectoryMgr:dispose()
  placeMgr:dispose()
end

-- A scripted trajectory that cannot resolve terrain fails atomically: the
-- actor keeps its numeric state and occupancy cell, no reservation leaks,
-- and the explicit scripted overlap path still works afterwards.
function T.failed_scripted_trajectory_leaves_no_partial_occupancy()
  local mgr = manager({
    object({ objectEventId = 0, x = 2, z = 3 }),
    object({ objectEventId = 1, x = 8, z = 3, spriteId = 34 }),
  })
  local actor = assert(mgr:getById("map:61:object:0"))
  throwsCode("FIELD_COORDINATES_OUT_OF_COVERAGE", function()
    mgr:beginScriptedAction(actor.actorId, {
      action = "trajectory_segment",
      deltaX = 100,
      deltaZ = 0,
      surfaceBandDelta = 0,
      ticks = 8,
    })
  end)
  Assert.equal(actor:getFieldPosition().fieldX, 2, "the actor keeps its old position")
  Assert.equal(actor:getFieldPosition().fieldZ, 3, "the actor keeps its old position")
  Assert.isNil(actor:currentAction(), "no action started from the failed resolution")
  Assert.equal(assert(getAt(mgr, 61, 2, 3, 0), "the actor kept its old cell").actorId, actor.actorId)
  Assert.isTrue(mgr:isPausable(actor.actorId), "no reservation leaked from the failed resolution")
  mgr:setPosition(actor.actorId, { fieldX = 8, fieldZ = 3 }, { scripted = true })
  Assert.equal(actor:getFieldPosition().fieldX, 8, "the scripted overlap path still works afterwards")
  mgr:dispose()
end

-- Retained neighbors: the surrounding resident maps keep frozen actor entries
-- so their visuals are admitted before the player crosses into them.
local function retainedPair()
  local assets = fakeAssets({ [99] = true, [34] = true })
  local eventState = FieldEventState.new()
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  local current = runtimeMap({ object({}) }, 61)
  local neighbor = runtimeMap({ object({ spriteId = 34 }) }, 62)
  mgr:enterMap(current, eventState)
  return mgr, assets, current, neighbor
end

function T.retained_neighbors_are_drawn_and_collidable_but_never_stepped()
  local mgr, assets, current, neighbor = retainedPair()
  local revision = mgr:visualRevision()
  mgr:retainMaps({ current, neighbor })
  Assert.isNil(mgr.maps[62], "retaining only records membership")
  Assert.isTrue(mgr:admitRetainedMap(), "one neighbor entry is admitted")
  Assert.isFalse(mgr:admitRetainedMap(), "nothing is left to admit")
  Assert.isTrue(mgr:holdsMap(62))
  Assert.isFalse(mgr:holdsMap(63))
  local held = {}
  for _, actor in ipairs(mgr:heldActors()) do
    held[#held + 1] = actor.actorId
  end
  Assert.deepEqual(held, { "map:61:object:0", "map:62:object:0" }, "held actors span every held map in order")
  Assert.equal(mgr.currentMapId, 61, "admission never changes the active map")
  Assert.isTrue(mgr:visualRevision() > revision, "a new neighbor changes the visual requirements")
  Assert.equal(assets:total(), 2)

  local neighborActor = assert(mgr:getById("map:62:object:0"))
  local advances = 0
  local advance = neighborActor.advancePresentationTick
  neighborActor.advancePresentationTick = function(self, ...)
    advances = advances + 1
    return advance(self, ...)
  end
  mgr:beginFixedStep()
  mgr:step(1)
  Assert.equal(advances, 0, "neighbor actors stay frozen")

  local ids = {}
  for _, record in ipairs(mgr:drawRecords()) do
    ids[#ids + 1] = record.actorId
  end
  Assert.deepEqual(ids, { "map:61:object:0", "map:62:object:0" }, "neighbors draw in map order")
  Assert.equal(getAt(mgr, 62, 2, 3, 0), neighborActor, "neighbor actors stay collidable")
  mgr:dispose()
  Assert.equal(assets:total(), 0)
end

-- Alternate headers that share one physical matrix (the park and its
-- contest variant) compose over the identical coverage and logical
-- origin as the active map. Admitting such a view would draw the other
-- header's actors over the active map, where neither collision nor
-- interaction for the active map can ever reach them. A genuine
-- neighbor on the same coverage at a different logical origin still
-- admits normally.
function T.a_coincident_retained_view_is_never_admitted()
  local mgr, assets, current, neighbor = retainedPair()
  local sharedCoverage = {
    containsGlobal = function()
      return true
    end,
  }
  current.coverage = sharedCoverage
  current.logicalMap = { coordinateOrigin = { x = 0, z = 0 } }
  neighbor.coverage = sharedCoverage
  neighbor.logicalMap = { coordinateOrigin = { x = 0, z = 0 } }
  local genuine = runtimeMap({ object({ spriteId = 34 }) }, 63)
  genuine.coverage = sharedCoverage
  genuine.logicalMap = { coordinateOrigin = { x = 32, z = 0 } }
  mgr:retainMaps({ current, neighbor, genuine })
  Assert.isTrue(mgr:admitRetainedMap(), "the genuine neighbor admits")
  Assert.isFalse(mgr:holdsMap(62), "the coincident alternate header stays unadmitted")
  Assert.isTrue(mgr:holdsMap(63), "the genuine neighbor holds its entry")
  Assert.isFalse(mgr:admitRetainedMap(), "nothing else admits on later polls")
  Assert.isFalse(mgr:holdsMap(62), "the coincident view never admits")
  local ids = {}
  for _, record in ipairs(mgr:drawRecords()) do
    ids[#ids + 1] = record.actorId
  end
  Assert.deepEqual(ids, { "map:61:object:0", "map:63:object:0" }, "only active and genuine neighbor actors draw")
  mgr:dispose()
  Assert.equal(assets:total(), 0)
end

function T.entering_a_retained_neighbor_reuses_its_entry_and_keeps_the_source()
  local mgr, assets, current, neighbor = retainedPair()
  local eventState = mgr.eventState
  mgr:retainMaps({ current, neighbor })
  mgr:admitRetainedMap()
  local neighborActor = assert(mgr:getById("map:62:object:0"))
  local sourceActor = assert(mgr:getById("map:61:object:0"))
  local revision = mgr:visualRevision()

  mgr:enterMap(neighbor, eventState)
  Assert.equal(mgr.currentMapId, 62)
  Assert.equal(mgr:getById("map:62:object:0"), neighborActor, "the held entry is activated, not rebuilt")
  Assert.equal(mgr:getById("map:61:object:0"), sourceActor, "a retained source stays held")
  Assert.equal(mgr:visualRevision(), revision, "a connection changes no visual requirement")
  Assert.equal(assets:total(), 2)

  mgr:retainMaps({ neighbor })
  Assert.isNil(mgr.maps[61], "a map that leaves the retained set is retired")
  Assert.equal(assets:total(), 1)
  mgr:dispose()
end

function T.destination_outside_the_retained_set_retires_every_other_entry()
  local mgr, assets, current, neighbor = retainedPair()
  local eventState = mgr.eventState
  mgr:retainMaps({ current, neighbor })
  mgr:admitRetainedMap()
  local warpTarget = runtimeMap({ object({}) }, 70)
  mgr:retainMaps({ warpTarget })
  Assert.isNil(mgr.maps[62], "a stale neighbor retires at once")
  Assert.notNil(mgr.maps[61], "the active map stays until its replacement enters")
  mgr:enterMap(warpTarget, eventState)
  Assert.isNil(mgr.maps[61])
  Assert.equal(assets:total(), 1)
  mgr:dispose()
end

-- A warp, Fly, or Teleport back onto the active map enters a fresh view of
-- the same map whose actors share identities with the active entry. A failed
-- replacement leaves the active actors and their autonomy untouched; a
-- successful one retires the superseded entry so the replacement owns every
-- actor exactly once.
function T.reentering_a_fresh_view_of_the_active_map_replaces_its_entry()
  local mgr, eventState, assets, current = manager({ object({}) })
  local stale = assert(mgr:getById("map:61:object:0"))
  local failing =
    runtimeMap({ object({}), object({ index = 1, objectEventId = 1, facingDirection = "northwest" }) }, 61)
  throwsCode("ACTOR_FACING_INVALID", function()
    mgr:enterMap(failing, eventState)
  end)
  Assert.isTrue(mgr:getById("map:61:object:0") == stale, "a failed replacement keeps the active actor")
  Assert.notNil(mgr.autonomy:state("map:61:object:0"), "a failed replacement returns the active autonomy")
  local fresh = runtimeMap({ object({}) }, 61)
  mgr:enterMap(fresh, eventState)
  Assert.equal(mgr.currentMapId, 61)
  Assert.isTrue(mgr.maps[61].runtimeMap == fresh, "the fresh view owns the map entry")
  Assert.isTrue(mgr.maps[61].runtimeMap ~= current, "the superseded view retired")
  local actor = assert(mgr:getById("map:61:object:0"), "the fresh entry rebuilds the map's actors")
  Assert.isTrue(actor ~= stale, "the replacement actor is newly built")
  Assert.notNil(mgr.autonomy:state("map:61:object:0"), "retiring the superseded entry keeps the new autonomy")
  Assert.equal(assets:total(), 1, "the superseded entry released its visual")
  mgr:dispose()
end

-- A failed same-map replacement must not damage the live entry: removal
-- overrides stage before suspension and commit only with the replacement,
-- so a malformed snapshot, a bad RNG record, or a population failure all
-- leave the active actors, their autonomy, and the recorded removals
-- usable.
function T.failed_same_map_replacement_keeps_the_live_entry_untouched()
  local objects = {
    object({ movementType = "wander_north_south" }),
    object({ index = 1, objectEventId = 1 }),
  }
  local removal = { mapId = 61, objectEventId = 1 }
  local mgr, eventState = manager(objects, { restoredObjects = { removed = { removal } } })
  Assert.isNil(mgr:getById("map:61:object:1"), "the recorded removal skips construction")
  local stale = assert(mgr:getById("map:61:object:0"))
  local fresh = runtimeMap(objects, 61)

  local malformedOk = pcall(function()
    mgr:enterMap(fresh, eventState, { removed = { "malformed" } })
  end)
  Assert.isFalse(malformedOk, "a malformed removal snapshot fails the replacement")
  Assert.isTrue(mgr:getById("map:61:object:0") == stale, "a malformed snapshot keeps the active actor")
  Assert.notNil(mgr.autonomy:state("map:61:object:0"), "a malformed snapshot keeps the active autonomy")
  Assert.isTrue(mgr.removedOverrides["61:1"] == true, "a malformed snapshot keeps the recorded removal")

  local badRngOk = pcall(function()
    mgr:enterMap(fresh, eventState, { removed = { removal }, rng = "bogus" })
  end)
  Assert.isFalse(badRngOk, "a malformed RNG snapshot fails the replacement")
  Assert.isTrue(mgr:getById("map:61:object:0") == stale, "a bad RNG record keeps the active actor")
  Assert.notNil(mgr.autonomy:state("map:61:object:0"), "a bad RNG record keeps the active autonomy")
  Assert.isTrue(mgr.removedOverrides["61:1"] == true, "a bad RNG record keeps the recorded removal")

  local otherRemoval = { mapId = 61, objectEventId = 0 }
  local failingObjects = {
    object({ movementType = "wander_north_south" }),
    object({ index = 1, objectEventId = 1 }),
    object({ index = 2, objectEventId = 2, facingDirection = "northwest" }),
  }
  local failing = runtimeMap(failingObjects, 61)
  throwsCode("ACTOR_FACING_INVALID", function()
    mgr:enterMap(failing, eventState, { removed = { otherRemoval } })
  end)
  Assert.isTrue(mgr:getById("map:61:object:0") == stale, "a failed population keeps the active actor")
  Assert.notNil(mgr.autonomy:state("map:61:object:0"), "a failed population keeps the active autonomy")
  Assert.isTrue(mgr.removedOverrides["61:1"] == true, "a failed population keeps the recorded removal")
  Assert.isNil(mgr.removedOverrides["61:0"], "a failed population stages no override")

  mgr:enterMap(runtimeMap(objects, 61), eventState, { removed = { removal } })
  Assert.isNil(mgr:getById("map:61:object:1"), "the recorded removal survives the failed attempts")
  Assert.notNil(mgr.autonomy:state("map:61:object:0"), "the replacement attaches its autonomy")
  mgr:dispose()
end

function T.a_recomposed_view_of_a_held_neighbor_rebuilds_it_on_admission()
  local mgr, assets, current, neighbor = retainedPair()
  mgr:retainMaps({ current, neighbor })
  mgr:admitRetainedMap()
  local recomposed = runtimeMap({ object({ spriteId = 34 }) }, 62)
  mgr:retainMaps({ current, recomposed })
  Assert.isNil(mgr.maps[62], "an entry built on a superseded view retires")
  Assert.isTrue(mgr:admitRetainedMap())
  Assert.isTrue(mgr.maps[62].runtimeMap == recomposed)
  Assert.equal(assets:total(), 2)
  mgr:dispose()
end

function T.save_capture_covers_only_the_active_map()
  local mgr, _, current, neighbor = retainedPair()
  mgr:retainMaps({ current, neighbor })
  mgr:admitRetainedMap()
  local captured = mgr:captureObjects()
  Assert.notNil(captured.actors["map:61:object:0"])
  Assert.isNil(captured.actors["map:62:object:0"], "frozen neighbors are rebuilt from source, never saved")
  mgr:dispose()
end

-- Only the active map simulates, so an action frozen mid-walk on a kept
-- neighbor must never hold a movement pause open.
function T.a_frozen_neighbor_action_never_blocks_pausing()
  local objects = { object({ movementType = "wander_around", xRange = -1, yRange = -1 }) }
  local mgr, eventState, _, source = manager(objects, { autonomyRng = deterministicRng({ 3, 0 }) })
  local actorId = "map:61:object:0"
  mgr:step(1)
  Assert.isFalse(mgr:isPausable(actorId), "the active map's walking actor is not pausable")
  Assert.isFalse(mgr:allPausable())

  local neighbor = runtimeMap({}, 62)
  mgr:retainMaps({ source, neighbor })
  mgr:admitRetainedMap()
  mgr:enterMap(neighbor, eventState)
  Assert.notNil(mgr.maps[61], "the walking actor's map is kept as a frozen neighbor")
  Assert.isTrue(mgr:isPausable(actorId), "a frozen action cannot hold a pause")
  Assert.isTrue(mgr:allPausable())
  mgr:dispose()
end

-- Two stacked plates split at x=32 with stable source identities, mirroring
-- the composed physical window production serves to cross-cell wanderers.
local function splitCellTerrain()
  return TerrainSurface.new({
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
        cellKey = "0:0",
        sourceSurfaceId = 12,
      },
      {
        id = 1,
        minX = 32,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
        cellKey = "1:0",
        sourceSurfaceId = 13,
      },
    },
  })
end

local function splitCellRegion()
  return {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "0:0" and sourceSurfaceId == 12 then
        return 0
      elseif cellKey == "1:0" and sourceSurfaceId == 13 then
        return 1
      end
      return nil
    end,
  }
end

-- Mimics FieldCoverage.probe across 32-tile cell boundaries: destinations in
-- the actor's own cell resolve through the committed composite surface, while
-- cross-cell destinations resolve source identity without one.
local function boundaryProbe()
  return function(_, fieldX, fieldZ, from)
    Assert.equal(fieldZ, 3)
    local sameCell = math.floor(from.fromFieldX / 32) == math.floor(fieldX / 32)
    if sameCell then
      return {
        cellKey = "1:0",
        sourceSurfaceId = 13,
        surfaceId = 1,
        worldY = 0,
        collision = { blocked = false },
      }
    end
    return {
      cellKey = "1:0",
      sourceSurfaceId = 13,
      surfaceId = nil,
      worldY = 0,
      collision = { blocked = false },
    }
  end
end

-- A coverage probe can land an autonomous step on a resident cell that sheet
-- carries source identity without a composite surface. The landing must still
-- join the occupancy index, or the next autonomous commit faults on its
-- missing departure occupancy.
function T.autonomous_cross_cell_probe_landing_keeps_departure_occupancy()
  local objects = {
    object({ movementType = "wander_around", x = 31, z = 3, xRange = 2, yRange = -1 }),
  }
  local map = runtimeMap(objects)
  map.terrain = splitCellTerrain()
  map.fieldRegion = splitCellRegion()
  map.probePhysicalCell = boundaryProbe()
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  forceAutonomy(mgr, "east")

  for tick = 1, 9 do
    mgr:step(tick)
  end
  Assert.equal(actor:getFieldPosition().fieldX, 32)
  Assert.isNil(actor:getSurfaceId(), "a cross-cell probe landing carries no composite surface")
  Assert.equal(actor.cellKey, "1:0")
  Assert.equal(actor:getSourceSurfaceId(), 13)
  Assert.equal(
    assert(mgr:getAt(61, {
      fieldX = 32,
      fieldZ = 3,
      surfaceId = nil,
      cellKey = "1:0",
      sourceSurfaceId = 13,
    })),
    actor,
    "a source-identified landing must occupy its cell"
  )

  for tick = 10, 18 do
    mgr:step(tick)
  end
  Assert.equal(actor:getFieldPosition().fieldX, 33)
  Assert.equal(actor:getSurfaceId(), 1)
  Assert.equal(assert(mgr:getAt(61, stableCandidate(33, 3, 1, "1:0", 13))), actor)
  Assert.isNil(
    mgr:getAt(61, {
      fieldX = 32,
      fieldZ = 3,
      surfaceId = nil,
      cellKey = "1:0",
      sourceSurfaceId = 13,
    }),
    "committing the next step must vacate its source-identified departure cell"
  )

  mgr:removePresence(actorId, false)
  Assert.isNil(mgr:getAt(61, stableCandidate(33, 3, 1, "1:0", 13)), "destroying an actor vacates its committed cell")
  mgr:dispose()
end

-- A destination tile with no occupancy identity at all (an uncovered hole)
-- cannot be reserved: the autonomous step waits out the tick instead of
-- faulting on the unkeyable destination.
function T.autonomous_step_onto_identity_less_tile_waits()
  local objects = {
    object({ movementType = "wander_around", x = 3, z = 3, xRange = 2, yRange = -1 }),
  }
  local map = runtimeMap(objects)
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 6,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  forceAutonomy(mgr, "east")

  for tick = 1, 9 do
    mgr:step(tick)
  end
  Assert.equal(actor:getFieldPosition().fieldX, 3, "an unreservable destination must hold the actor in place")
  Assert.isTrue(mgr:isPausable(actorId), "a waited-out step must not hold an autonomous action")
  mgr:dispose()
end

-- An actor spawned over an uncovered hole carries no occupancy identity. Its
-- first step onto covered ground must commit cleanly: no departure identity
-- means nothing to release, and the covered destination joins the index.
function T.autonomous_departure_without_identity_commits_cleanly()
  local objects = {
    object({ movementType = "wander_around", x = 5, z = 3, xRange = 2, yRange = -1 }),
  }
  local map = runtimeMap(objects)
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 6,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  Assert.isNil(actor:getSurfaceId(), "an uncovered spawn carries no surface")
  forceAutonomy(mgr, "east")

  for tick = 1, 9 do
    mgr:step(tick)
  end
  Assert.equal(actor:getFieldPosition().fieldX, 6)
  Assert.equal(actor:getSurfaceId(), 1)
  Assert.equal(assert(mgr:getAt(61, candidate(6, 3, 1))), actor)
  mgr:dispose()
end

-- Saving mid-step must never crash on an actor without a physical identity.
-- A pattern actor holding in place over an uncovered hole has an active
-- walk-in-place with no cell identity; the save drops that transient step
-- and keeps the committed tile.
function T.save_during_identity_less_walk_in_place_drops_the_transient_step()
  local objects = {
    object({
      movementType = "walk_north_south_east_west",
      x = 5,
      z = 3,
      xRange = 2,
      yRange = 2,
    }),
  }
  local map = runtimeMap(objects)
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 6,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  Assert.isNil(actor:getSurfaceId(), "an uncovered spawn carries no surface")
  mgr:step(1)
  Assert.isFalse(mgr:isPausable(actorId), "a pattern actor holds an in-flight walk-in-place while identity-less")
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  local record = assert(captured.actors[actorId])
  Assert.isNil(record.action, "an identity-less in-flight step is transient and unsaved")
  Assert.equal(record.fieldX, 5)
  Assert.equal(record.fieldZ, 3)
  Assert.isNil(record.cellKey)
  mgr:dispose()
end

-- A wander step departing an uncovered hole carries no start identity but a
-- real destination. Saving mid-flight must drop the transient step instead
-- of faulting on the missing departure identity, and the committed tile
-- restores cleanly.
function T.save_during_identity_less_departure_drops_the_transient_step()
  local objects = {
    object({ movementType = "wander_around", x = 5, z = 3, xRange = 2, yRange = -1 }),
  }
  local map = runtimeMap(objects)
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 6,
        minZ = 0,
        maxX = 64,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  forceAutonomy(mgr, "east")
  mgr.autonomy.capture = function()
    return { kind = "wander", timer = 0 }
  end
  mgr.autonomy.captureRng = function()
    return { state = 7, calls = 0 }
  end
  mgr:step(1)
  Assert.isFalse(mgr:isPausable(actorId), "the east departure holds an in-flight autonomous action")
  local captured = mgr:captureObjects()
  local validated, validationErr = FieldObjectSave.validate(captured)
  Assert.notNil(validated, tostring(validationErr))
  local record = assert(captured.actors[actorId])
  Assert.isNil(record.action, "a departure without start identity is transient and unsaved")
  Assert.equal(record.fieldX, 5)
  mgr:dispose()
end

-- Repositioning a source-identified actor onto its own cell must neither fault
-- on its own occupancy nor drop its claim.
function T.repositioning_a_source_identified_actor_onto_its_own_cell_is_stable()
  local objects = {
    object({ movementType = "wander_around", x = 31, z = 3, xRange = 2, yRange = -1 }),
  }
  local map = runtimeMap(objects)
  map.terrain = splitCellTerrain()
  map.fieldRegion = splitCellRegion()
  map.probePhysicalCell = boundaryProbe()
  local mgr = manager(objects, { map = map })
  local actorId = "map:61:object:0"
  local actor = assert(mgr:getById(actorId))
  forceAutonomy(mgr, "east")

  for tick = 1, 9 do
    mgr:step(tick)
  end
  Assert.isNil(actor:getSurfaceId(), "a cross-cell probe landing carries no composite surface")

  mgr:setPosition(actorId, { fieldX = 32, fieldZ = 3 })
  Assert.equal(actor:getFieldPosition().fieldX, 32)
  Assert.equal(
    assert(mgr:getAt(61, stableCandidate(32, 3, 1, "1:0", 13))),
    actor,
    "repositioning onto the committed cell must keep the actor claimed"
  )
  mgr:dispose()
end

-- The Day Care's two reserved yard objects: an install replaces any existing
-- object of the same reserved id, the semantic sprite stays the caller's
-- following-mon record while the presentation visual is the resolved one, the
-- reserved objects are never captured as source objects, and an ordinary solid
-- actor keeps its own capture and occupancy behavior.
function T.reserved_day_care_objects_replace_without_capturing()
  local objects = { object({ objectEventId = 0, x = 2, z = 3, eventFlag = 0 }) }
  local assets = fakeAssets({ [99] = true, [20153] = true, [20154] = true })
  local mgr = manager(objects, { assets = assets })
  local descriptor = { visualId = 20153, size = 4, objectParam = 1024 }
  local first = assert(mgr:installReservedObject({
    mapId = 61,
    numericId = 250,
    sprite = descriptor,
    visualId = 20153,
    fieldX = 5,
    fieldZ = 5,
    facing = "south",
    movementType = "look_north_south_east",
  }))
  Assert.equal(first, "map:61:object:250")
  local actor = assert(mgr:getById(first))
  Assert.equal(actor.spriteId, descriptor, "the semantic sprite is the caller's following-mon record")
  Assert.equal(actor.visualId, 20153, "the presentation visual is the descriptor's own id")
  Assert.equal(actor:isSolid(), false, "a yard object never blocks")
  Assert.deepEqual(actor:getFieldPosition(), { fieldX = 5, fieldZ = 5 })
  Assert.equal(actor.facing, "south", "source direction 1 is south")

  local replaced = assert(mgr:installReservedObject({
    mapId = 61,
    numericId = 250,
    sprite = descriptor,
    visualId = 20154,
    fieldX = 5,
    fieldZ = 5,
    facing = "south",
    movementType = "look_north_south_east",
  }))
  Assert.equal(replaced, first, "the replacement keeps the reserved identity")
  local live = {}
  for _, entry in ipairs(mgr:actorsOf(61)) do
    if entry.objectEventId == 250 then
      live[#live + 1] = entry
    end
  end
  Assert.equal(#live, 1, "repeating the install never duplicates the yard object")
  Assert.equal(assets:total(), 2, "the replacement released the previous visual exactly once")

  local captured = mgr:captureObjects()
  for actorId in pairs(captured.actors or {}) do
    Assert.isTrue(actorId ~= first, "derived yard objects are never captured as source objects")
  end
  Assert.notNil(captured.actors["map:61:object:0"], "an ordinary source actor still captures")

  Assert.equal(mgr:clearReservedObject(250), first)
  Assert.isNil(mgr:getById(first))
  Assert.isNil(mgr:clearReservedObject(250), "clearing an absent yard object is a no-op")
  mgr:dispose()
end

function T.reserved_day_care_objects_reject_unknown_ids()
  local objects = { object({ objectEventId = 0, x = 2, z = 3 }) }
  local mgr = manager(objects)
  throwsCode("ACTOR_PARTNER_ID_INVALID", function()
    mgr:installReservedObject({
      mapId = 61,
      numericId = 3,
      sprite = { visualId = 20153 },
      visualId = 20153,
      fieldX = 5,
      fieldZ = 5,
      facing = "south",
      movementType = "look_north_south_east",
    })
  end)
  Assert.throws(function()
    mgr:clearReservedObject(3)
  end, "an ordinary object id is not a reserved yard object")
  mgr:dispose()
end

-- Source object-event defaults written before a map's objects exist
-- (Field_SetEventDefaultMovement/Field_SetEventDefaultDirection): the write is
-- staged on the entering map view, applied when the field creates the object,
-- rejected for an identity that view does not declare, cleared with the entry,
-- and never persisted.
function T.staged_object_event_defaults_apply_when_the_entry_creates_the_object()
  local activeObjects = { object({ objectEventId = 0 }) }
  local enteringObjects = { object({ objectEventId = 0 }), object({ objectEventId = 1, x = 4, z = 5 }) }
  local mgr = manager(activeObjects)
  local entering = runtimeMap(enteringObjects, 62)
  local eventState = FieldEventState.new()

  mgr:beginEntry(entering)
  Assert.isTrue(
    mgr:setEventDefaultMovementType(1, "wander_around"),
    "the entering map declares the object, so its default movement stages"
  )
  Assert.isTrue(mgr:setEventDefaultFacing(1, "east"), "the entering map declares the object, so its facing stages")
  Assert.isFalse(
    mgr:setEventDefaultMovementType(5, "wander_around"),
    "an object the entering map does not declare stages nothing"
  )
  Assert.isFalse(mgr:setEventDefaultFacing(5, "east"), "an undeclared object stages no facing")

  mgr:enterMap(entering, eventState, nil)
  local actor = assert(mgr:getById("map:62:object:1"), "the entry creates the declared object")
  Assert.equal(actor.movementType, "wander_around", "the created object takes the staged default movement")
  Assert.equal(mgr:getFacing("map:62:object:1"), "east", "the created object takes the staged default facing")
  local untouched = assert(mgr:getById("map:62:object:0"))
  Assert.equal(untouched.movementType, "stationary", "an object without a staged default keeps its source movement")
  Assert.equal(mgr:getFacing("map:62:object:0"), "south", "an object without a staged default keeps its source facing")
  Assert.equal(
    assert(enteringObjects[2]).movementType,
    "stationary",
    "the shared generated map record is never mutated"
  )

  local captured = mgr:captureObjects()
  Assert.isNil(captured.eventDefaults, "staged defaults never reach the persisted snapshot")
  Assert.isNil(FieldObjectSave.validate(captured).eventDefaults, "the validated snapshot carries no defaults")

  mgr:leaveMap(62)
  Assert.isNil(mgr.eventDefaults[entering], "retiring the map entry clears its staged defaults")
  mgr:dispose()
end

-- A continuity script resumed across its own warp names a destination
-- object before the entry's actors stage publishes it (the destination
-- on-transition lifecycle still waits for that foreground): addressing a
-- declared destination index admits the announced entry on first use,
-- while undeclared indexes admit nothing. Map-local indexes collide
-- across maps, so the entering view is authoritative before any lookup:
-- an overlapping index resolves to the destination actor, and an index
-- only the previous map declares resolves nowhere instead of answering
-- for the unrelated previous-map object.
function T.addressing_an_entering_map_object_admits_its_entry_on_first_use()
  local mgr = manager({ object({ objectEventId = 0 }), object({ objectEventId = 7, x = 6, z = 6 }) })
  local entering = runtimeMap({ object({ objectEventId = 0 }), object({ objectEventId = 1, x = 4, z = 5 }) }, 62)
  mgr:beginEntry(entering)
  Assert.isNil(mgr:actorIdForMapIndex(9), "an undeclared entering index resolves nowhere")
  Assert.isNil(mgr:actorIdForMapIndex(7), "a previous-map-only index cannot resolve through the entering map")
  Assert.equal(mgr.currentMapId, 61, "an undeclared index admits no entry")
  Assert.equal(
    mgr:actorIdForMapIndex(0),
    "map:62:object:0",
    "an overlapping index resolves to the destination actor, never the previous map's"
  )
  Assert.equal(mgr.currentMapId, 62, "first addressed use publishes the entering entry")
  Assert.notNil(mgr:getById("map:62:object:0"), "the admitted entry owns the addressed actor")
  Assert.equal(mgr:actorIdForMapIndex(1), "map:62:object:1", "the other declared entering object resolves")
  mgr:dispose()
end

-- The live-object path stays exactly as it was: a live actor's movement and
-- facing change at once and stage nothing.
function T.live_object_writes_stage_no_defaults()
  local objects = { object({ objectEventId = 0 }) }
  local mgr = manager(objects)
  local entering = runtimeMap(objects, 61)
  mgr:beginEntry(entering)
  mgr:setMovementType("map:61:object:0", "wander_around")
  mgr:setFacing("map:61:object:0", "west")
  local actor = assert(mgr:getById("map:61:object:0"))
  Assert.equal(actor.movementType, "wander_around", "the live actor takes the movement at once")
  Assert.equal(mgr:getFacing("map:61:object:0"), "west", "the live actor takes the facing at once")
  Assert.isNil(mgr.eventDefaults[entering], "a live-object write stages no object-event default")
  mgr:dispose()
end

return { tests = T }
