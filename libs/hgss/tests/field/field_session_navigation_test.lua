-- Tap navigation through the ordinary session arbiter: one request becomes
-- ordinary admitted edges, physical input and modal owners cancel it, and a
-- resolver-confirmed final approach produces exactly one Action. A real
-- FieldPlayer walks the fixture grid; collaborators stay minimal fakes.

local Assert = require("tests.support.Assert")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldSession = require("libs.hgss.src.field.FieldSession")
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
    scriptClient = { consume = function()
      return ScriptInteractionClient.RESULTS.blocked
    end },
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

function T.walk_request_completes_through_ordinary_ticks()
  local session, input = navigationSession()
  Assert.isTrue(session:requestNavigation({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  Assert.isNil(session:navigationMarker(), "a marker rides only pick targets that carry one")
  Assert.isTrue(ticksUntil(session, input, {}, 300), "the route must finish inside its budgets")
  Assert.equal(session.player.fieldX, 6)
  Assert.equal(session.player.fieldZ, 0)
  Assert.isFalse(session._navigation:isActive())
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

return { tests = T }
