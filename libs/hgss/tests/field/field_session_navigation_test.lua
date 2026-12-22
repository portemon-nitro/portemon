-- Tap navigation through the ordinary session arbiter: one request becomes
-- ordinary admitted edges, physical input and modal owners cancel it, and a
-- resolver-confirmed final approach produces exactly one Action. A real
-- FieldPlayer walks the fixture grid; collaborators stay minimal fakes.

local Assert = require("tests.support.Assert")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldSession = require("libs.hgss.src.field.FieldSession")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

local function flatPlate(id, height)
  return {
    id = id,
    minX = 0,
    minZ = 0,
    maxX = 32,
    maxZ = 32,
    normal = { x = 0, y = 1, z = 0 },
    distance = height,
    slopeClass = "flat",
  }
end

local function fixtureMap(blocked, warps)
  return {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function(_, x, z)
        return blocked ~= nil and blocked[x .. ":" .. z] or false
      end,
    },
    terrain = TerrainSurface.new({ plates = { flatPlate(0, 0) } }),
    fieldData = { events = { warps = warps or {}, coordinates = {} } },
    updateAnimated = function() end,
  }
end

local function inputFake()
  local state = { snapshot = {} }
  local fake = {}
  function fake:set(snapshot)
    state.snapshot = snapshot
  end
  function fake:snapshot()
    return state.snapshot
  end
  function fake:uiSnapshot()
    return {}
  end
  function fake:clearEdges() end
  function fake:clearUi() end
  function fake:beginUi() end
  return fake
end

local function applicationHostFake()
  return {
    isActive = function()
      return false
    end,
    phase = function()
      return "closed"
    end,
    updateFixed = function() end,
    requestOpen = function()
      return false
    end,
    takeReopen = function()
      return false
    end,
    activeUiInput = function()
      return nil
    end,
  }
end

---@param overrides table? session option overrides
---@return FieldSession, table input fake, table map
local function navigationSession(overrides)
  local map = fixtureMap()
  local input = inputFake()
  local options = {
    versionId = "heartgold",
    currentMap = map,
    player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 0, surfaceId = 0, occupancy = nil }),
    camera = { updateFixed = function() end },
    transition = {
      phase = "idle",
      locked = false,
      updateFixed = function() end,
      start = function()
        error("fixture transition must never start", 2)
      end,
    },
    actors = {
      beginFixedStep = function() end,
      step = function() end,
      takeCommittedSteps = function()
        return nil
      end,
      cameraTargetId = function()
        return nil
      end,
    },
    input = input,
    dialogue = {
      isModal = function()
        return false
      end,
      step = function() end,
    },
    scriptScheduler = {
      step = function() end,
      playerInputOwned = function()
        return false
      end,
      playerInputLocked = function()
        return false
      end,
      playerMovementLocked = function()
        return false
      end,
      foregroundTrigger = function()
        return nil
      end,
      foregroundEnvironmentId = function()
        return nil
      end,
      autonomousActorsLocked = function()
        return false
      end,
      autonomousActorLocked = function()
        return false
      end,
    },
    scriptClient = {
      consume = function()
        return ScriptInteractionClient.RESULTS.blocked
      end,
    },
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
    fieldEntranceIndicator = { updateFixed = function() end },
    eventResolver = {
      resolveCoordinate = function()
        return nil
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    eventState = {
      getVar = function()
        return 0
      end,
      setFlag = function() end,
      clearTempFieldEventData = function() end,
    },
    mapEntryController = {
      begin = function() end,
      isActive = function()
        return false
      end,
    },
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      options[key] = value
    end
  end
  return FieldSession.new(options), input, map
end

local function ticksUntil(session, input, idle, limit)
  for _ = 1, limit or 300 do
    input:set(idle)
    session:updateFixed()
    if not session._navigation:isActive() then
      return true
    end
  end
  return false
end

-- A sign readable from one stand tile: the fixture resolver mirrors the
-- production rule (face the sign from the tile next to it) without
-- needing background event data on the map.
---@param signX integer stand tile x the sign is read from
---@param signZ integer stand tile z the sign is read from
---@param signFacing string facing that reads the sign
local function signResolver(signX, signZ, signFacing)
  return {
    resolveCoordinate = function()
      return nil
    end,
    resolvePassiveSign = function(_, player)
      if player.fieldX == signX and player.fieldZ == signZ and player.facing == signFacing then
        return { kind = "background", background = { eventIndex = 3, type = 1, direction = 0 } }
      end
      return nil
    end,
  }
end

local function recordingClient(consumed)
  return {
    consume = function(_, intent)
      consumed[#consumed + 1] = intent
      return ScriptInteractionClient.RESULTS.blocked
    end,
  }
end

function T.walk_request_completes_through_ordinary_ticks()
  local session, input = navigationSession()
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  Assert.isNil(session:navigationMarker(), "a marker rides only pick targets that carry one")
  Assert.isTrue(ticksUntil(session, input, {}, 300), "the route must finish inside its budgets")
  Assert.equal(session.player.fieldX, 6)
  Assert.equal(session.player.fieldZ, 0)
  Assert.isFalse(session._navigation:isActive())
end

function T.navigation_ignores_a_sign_faced_on_departure()
  local consumed = {}
  local session, input = navigationSession({
    eventResolver = signResolver(6, 4, "north"),
    scriptClient = recordingClient(consumed),
  })
  session.player.fieldX, session.player.fieldZ = 6, 4
  session.player.facing = "north"
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  Assert.isTrue(ticksUntil(session, input, {}, 300), "tap-to-walk must not stop to read en route")
  Assert.equal(session.player.fieldX, 6)
  Assert.equal(session.player.fieldZ, 0)
  Assert.equal(#consumed, 0, "no sign is read while navigation drives")
end

function T.navigation_ignores_a_sign_faced_mid_route_when_turning_away()
  local consumed = {}
  local session, input = navigationSession({
    eventResolver = signResolver(6, 1, "east"),
    scriptClient = recordingClient(consumed),
  })
  session.player.fieldX, session.player.fieldZ = 4, 1
  session.player.facing = "east"
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 6, fieldZ = 3, surfaceId = 0 }))
  Assert.isTrue(ticksUntil(session, input, {}, 300), "a sign passed mid-route must not end the walk")
  Assert.equal(session.player.fieldX, 6)
  Assert.equal(session.player.fieldZ, 3)
  Assert.equal(#consumed, 0, "no sign is read while navigation drives")
end

function T.manual_walk_still_reads_a_faced_sign()
  local consumed = {}
  local session, input = navigationSession({
    eventResolver = signResolver(5, 1, "east"),
    scriptClient = recordingClient(consumed),
  })
  session.player.fieldX, session.player.fieldZ = 4, 1
  session.player.facing = "south"
  local read = false
  for _ = 1, 60 do
    input:set({ pressedDirection = "east" })
    session:updateFixed()
    for _, intent in ipairs(consumed) do
      if intent.kind == "background" then
        read = true
      end
    end
    if read then
      break
    end
  end
  Assert.isTrue(read, "a hand-steered walk into a faced sign still reads it")
  Assert.isFalse(session._navigation:isActive(), "manual input never starts a route")
end

function T.physical_direction_cancels_the_route_immediately()
  local session, input = navigationSession()
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  input:set({})
  session:updateFixed()
  Assert.isTrue(session._navigation:isActive(), "an admitted auto edge keeps the request alive")
  input:set({ pressedDirection = "south" })
  session:updateFixed()
  Assert.isFalse(session._navigation:isActive(), "a manual direction wins outright")
end

function T.held_direction_cancels_without_a_fresh_edge()
  local session, input = navigationSession()
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  input:set({ heldDirection = "east" })
  session:updateFixed()
  Assert.isFalse(session._navigation:isActive(), "held manual input cancels even with no fresh edge")
end

function T.modal_owner_cancels_the_route()
  local modal = false
  local session, input = navigationSession({
    dialogue = {
      isModal = function()
        return modal
      end,
      step = function() end,
    },
  })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  input:set({})
  session:updateFixed()
  Assert.isTrue(session._navigation:isActive())
  modal = true
  input:set({})
  session:updateFixed()
  Assert.isFalse(session._navigation:isActive(), "a modal owner retires the route with no resume")
end

function T.confirmed_approach_acts_exactly_once_through_the_action_branch()
  local consumed = {}
  local session, input = navigationSession({
    actors = {
      beginFixedStep = function() end,
      step = function() end,
      takeCommittedSteps = function()
        return nil
      end,
      cameraTargetId = function()
        return nil
      end,
      getById = function(_)
        return {
          numericState = function()
            return { fieldX = 7, fieldZ = 1, worldY = 0 }
          end,
        }
      end,
    },
    interactions = {
      resolve = function(_, snapshot)
        if snapshot.fieldX == 6 and snapshot.fieldZ == 1 and snapshot.facing == "east" then
          return { kind = "object", object = { actorId = "npc:1" } }
        end
        return nil
      end,
    },
    scriptClient = {
      consume = function(_, intent)
        consumed[#consumed + 1] = intent
        return ScriptInteractionClient.RESULTS.started
      end,
    },
  })
  session.player.fieldX = 4
  session.player.fieldZ = 1
  Assert.isTrue(session:requestNavigation({ kind = "actor", actorId = "npc:1", fieldX = 7, fieldZ = 1 }))
  Assert.isTrue(ticksUntil(session, input, {}, 300), "the interaction route must settle")
  Assert.equal(session.player.fieldX, 6, "the route stops on the confirmed stand")
  Assert.equal(session.player.fieldZ, 1)
  Assert.equal(#consumed, 1, "exactly one Action runs for the confirmed target")
  Assert.equal(consumed[1].object.actorId, "npc:1")
end

function T.wrong_identity_at_action_time_never_acts()
  local consumed = 0
  local session, input = navigationSession({
    actors = {
      beginFixedStep = function() end,
      step = function() end,
      takeCommittedSteps = function()
        return nil
      end,
      cameraTargetId = function()
        return nil
      end,
      getById = function(_)
        return {
          numericState = function()
            return { fieldX = 7, fieldZ = 1, worldY = 0 }
          end,
        }
      end,
    },
    interactions = {
      resolve = function()
        -- The actor left before the final tick: nothing confirms.
        return nil
      end,
    },
    scriptClient = {
      consume = function()
        consumed = consumed + 1
        return ScriptInteractionClient.RESULTS.started
      end,
    },
  })
  session.player.fieldX = 4
  session.player.fieldZ = 1
  Assert.isTrue(session:requestNavigation({ kind = "actor", actorId = "npc:1", fieldX = 7, fieldZ = 1 }))
  ticksUntil(session, input, {}, 300)
  Assert.equal(consumed, 0, "an unconfirmed target never fires the Action branch")
end

function T.unreachable_adjacent_tap_turns_the_player_toward_it()
  local map = fixtureMap({ ["5:1"] = true, ["4:1"] = true })
  local session, input = navigationSession({
    currentMap = map,
    player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 0, surfaceId = 0, occupancy = nil }),
  })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 5, fieldZ = 1, surfaceId = 0 }))
  Assert.isTrue(ticksUntil(session, input, {}, 300), "the unreachable tap route must settle")
  Assert.equal(session.player.fieldX, 5)
  Assert.equal(session.player.fieldZ, 0)
  Assert.equal(session.player.facing, "south", "the player faces the adjacent unreachable tapped tile")
end

-- An unreachable tap past a door wall walks to the door stand and warps:
-- the arrival tile's live input-path warp fires through the ordinary
-- facing-trigger path instead of failing the request.
function T.unreachable_tap_ending_at_a_door_warps_through_it()
  local started = {}
  local map = {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function(_, x, z)
        return x == 6
      end,
      getLocal = function(_, x, z)
        if x == 6 and z == 1 then
          return { behavior = MetatileBehavior.BEHAVIOR.DOOR }
        end
        return { behavior = 255 }
      end,
    },
    terrain = TerrainSurface.new({ plates = { flatPlate(0, 0) } }),
    fieldData = { events = { warps = { { x = 6, z = 1 } }, coordinates = {} } },
    updateAnimated = function() end,
  }
  local session, input = navigationSession({
    currentMap = map,
    player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 1, surfaceId = 0, occupancy = nil }),
    transition = {
      phase = "idle",
      locked = false,
      updateFixed = function() end,
      start = function(_, _, trigger, direction)
        started[#started + 1] = { trigger = trigger, direction = direction }
      end,
    },
  })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  for _ = 1, 300 do
    input:set({})
    session:updateFixed()
    if #started > 0 or not session._navigation:isActive() then
      break
    end
  end
  Assert.equal(#started, 1, "the arrival door warp executes through the facing-trigger path")
  Assert.equal(started[1].direction, "east")
  Assert.equal(started[1].trigger.warp.x, 6)
  Assert.equal(started[1].trigger.warp.z, 1)
  Assert.equal(session.player.fieldX, 5, "the walk stops on the door stand")
  Assert.equal(session.player.fieldZ, 1)
end

-- A door warp classifies as a moderate warp while the neighboring active
-- coordinate trigger only preserves exact raw taps; an assisted warp
-- request then routes to the legal entry and fires the original warp
-- through the ordinary facing-trigger path.
function T.assisted_warp_request_enters_its_selected_door()
  local started = {}
  local map = {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function(_, x, z)
        return x == 6
      end,
      getLocal = function(_, x, z)
        if x == 6 and z == 1 then
          return { behavior = MetatileBehavior.BEHAVIOR.DOOR }
        end
        return { behavior = 255 }
      end,
    },
    terrain = TerrainSurface.new({ plates = { flatPlate(0, 0) } }),
    fieldData = {
      events = {
        warps = { { x = 6, z = 1 } },
        coordinates = { { x = 7, z = 1, width = 1, height = 1, variableId = 7, requiredValue = 0 } },
      },
    },
    updateAnimated = function() end,
  }
  local session, input = navigationSession({
    currentMap = map,
    player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 1, surfaceId = 0, occupancy = nil }),
    transition = {
      phase = "idle",
      locked = false,
      updateFixed = function() end,
      start = function(_, _, trigger, direction)
        started[#started + 1] = { trigger = trigger, direction = direction }
      end,
    },
  })
  local warpClass = session:inspectNavigationTarget({ kind = "tile", fieldX = 6, fieldZ = 1, surfaceId = 0 })
  Assert.equal(warpClass.kind, "warp", "the door tile classifies as a warp")
  Assert.equal(warpClass.strength, "moderate", "door warps forgive moderately")
  Assert.equal(warpClass.identity.fieldX, 6)
  Assert.equal(warpClass.identity.fieldZ, 1)
  Assert.equal(warpClass.identity.entry, "input", "the door takes the input path")
  local neighborClass = session:inspectNavigationTarget({ kind = "tile", fieldX = 7, fieldZ = 1, surfaceId = 0 })
  Assert.equal(neighborClass.kind, "none", "an active scene trigger is ordinary traversable terrain")
  Assert.isTrue(
    session:requestNavigation({
      kind = "tile",
      fieldX = 6,
      fieldZ = 1,
      surfaceId = 0,
      assistance = { kind = "warp", identity = warpClass.identity, feedback = "entrance" },
    }),
    "the selected warp request is admitted"
  )
  for _ = 1, 300 do
    input:set({})
    session:updateFixed()
    if #started > 0 or not session._navigation:isActive() then
      break
    end
  end
  Assert.equal(#started, 1, "the selected warp fires exactly once through its legal entry")
  Assert.equal(started[1].direction, "east")
  Assert.equal(started[1].trigger.warp.x, 6)
  Assert.equal(started[1].trigger.warp.z, 1)
  Assert.equal(session.player.fieldX, 5, "the walk stops on the door stand")
  Assert.equal(session.player.fieldZ, 1)
  Assert.isFalse(session:takeNavigationFailure(), "the entered warp reports no failure")
end

-- A tap past an active script trigger walks into its zone rather than
-- detouring around it: the arrival tile's coordinate script fires through
-- the ordinary completed-step path and aborts the rest of the walk.
function T.navigation_steps_into_a_script_trigger_and_fires_it()
  local consumed = {}
  local blocked = {}
  for x = 0, 31 do
    blocked[x .. ":0"] = true
    blocked[x .. ":2"] = true
  end
  local map = {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function(_, x, z)
        return blocked[x .. ":" .. z] or false
      end,
    },
    terrain = TerrainSurface.new({ plates = { flatPlate(0, 0) } }),
    fieldData = {
      events = {
        warps = {},
        coordinates = {
          { x = 6, z = 1, width = 1, height = 1, variableId = 7, requiredValue = 0 },
        },
      },
    },
    updateAnimated = function() end,
  }
  local session, input = navigationSession({
    currentMap = map,
    player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 1, surfaceId = 0, occupancy = nil }),
    eventState = {
      getVar = function()
        return 0
      end,
      setFlag = function() end,
    },
    eventResolver = {
      resolveCoordinate = function(_, player)
        if player.fieldX == 6 and player.fieldZ == 1 then
          return { kind = "coordinate", mapId = 61 }
        end
        return nil
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    scriptClient = recordingClient(consumed),
  })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  Assert.isTrue(ticksUntil(session, input, {}, 300), "navigation must settle inside its budgets")
  Assert.equal(session.player.fieldX, 6, "navigation reaches the trigger zone instead of detouring around it")
  Assert.equal(session.player.fieldZ, 1)
  Assert.equal(#consumed, 1, "the arrival script activates")
  Assert.isFalse(session._navigation:isActive(), "the trigger scene aborts the remaining movement")
  Assert.isFalse(session:takeNavigationFailure(), "the trigger arrival reports no failure")
end

-- An active scene trigger never causes a detour: the direct route reaches
-- the trigger zone, activates the scene, and aborts there.
function T.navigation_does_not_detour_around_active_scene_triggers()
  local consumed = {}
  local map = fixtureMap()
  map.fieldData.events.coordinates = {
    { x = 5, z = 0, width = 1, height = 1, variableId = 7, requiredValue = 0 },
  }
  local session, input = navigationSession({
    currentMap = map,
    eventResolver = {
      resolveCoordinate = function(_, player)
        if player.fieldX == 5 and player.fieldZ == 0 then
          return { kind = "coordinate", mapId = map.mapId }
        end
        return nil
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    scriptClient = recordingClient(consumed),
  })
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  Assert.isTrue(ticksUntil(session, input, {}, 300), "the direct route settles inside its budgets")
  Assert.equal(session.player.fieldX, 5, "the route walks into the trigger zone instead of around it")
  Assert.equal(session.player.fieldZ, 0)
  Assert.equal(#consumed, 1, "the scene activates on the way")
  Assert.isFalse(session._navigation:isActive(), "the trigger scene aborts the remaining movement")
  Assert.isFalse(session:takeNavigationFailure(), "the scene arrival reports no failure")
end

function T.reset_and_dispose_clear_the_route()
  local session, input = navigationSession()
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  session:cancelPendingMenu()
  Assert.isFalse(session._navigation:isActive(), "reset/focus shares the cancel seam")
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  input:set({})
  session:updateFixed()
  session.mapEntryController = {
    begin = function() end,
    isActive = function()
      return false
    end,
  }
  session:beginMapEntry("full")
  Assert.isFalse(session._navigation:isActive(), "map entry clears the request")
end

function T.hidden_item_near_tap_classifies_without_moving_or_awarding()
  local flagWrites = 0
  local session = navigationSession({
    interactions = {
      resolve = function(_, snapshot)
        if snapshot.fieldX == 5 and snapshot.fieldZ == 0 and snapshot.facing == "east" then
          return {
            kind = "background",
            mapId = 61,
            targetFieldX = 6,
            targetFieldZ = 0,
            targetSurfaceId = 0,
            background = { eventIndex = 2, type = 1, direction = 0, hiddenItem = { flagId = 101 } },
          }
        end
        return nil
      end,
    },
    eventState = {
      getVar = function()
        return 0
      end,
      setFlag = function()
        flagWrites = flagWrites + 1
      end,
    },
  })
  Assert.isTrue(
    type(session.inspectNavigationTarget) == "function",
    "a read-only assisted classification query extends the session"
  )
  local classification = session:inspectNavigationTarget({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 })
  Assert.notNil(classification, "an uncollected hidden item classifies")
  Assert.equal(classification.kind, "interaction")
  Assert.equal(classification.strength, "moderate")
  Assert.notNil(classification.identity, "the classification carries the stable hidden identity")
  Assert.equal(session.player.fieldX, 4, "classification never moves the player")
  Assert.equal(session.player.fieldZ, 0)
  Assert.equal(flagWrites, 0, "classification never writes flags or awards items")
  session.interactions.resolve = function()
    return nil
  end
  local collected = session:inspectNavigationTarget({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 })
  Assert.notNil(collected)
  Assert.equal(collected.kind, "none", "a collected hidden item attracts no touch")
end

return { tests = T }
