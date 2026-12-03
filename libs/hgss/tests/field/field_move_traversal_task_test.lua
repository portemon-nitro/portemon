-- FieldMoveRuntime traversal: surf/disembark/falls/climb plans run
-- segment-by-segment through the real world and player owners over small
-- explicit fixtures. Only the geography is synthetic.

local Assert = require("tests.support.Assert")
local BadgeSets = require("tests.support.BadgeSets")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")
local FieldMoveRuntime = require("libs.hgss.src.field.FieldMoveRuntime")
local FieldMoveWorld = require("game.hgss.src.field.FieldMoveWorld")
local FieldMoveTask = require("libs.hgss.src.script.tasks.FieldMoveTask")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldPlayerAvatarState = require("libs.hgss.src.actors.FieldPlayerAvatarState")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")

local T = {}

local function flatPlate(id, minX, minZ, maxX, maxZ, height)
  return {
    id = id,
    minX = minX,
    minZ = minZ,
    maxX = maxX,
    maxZ = maxZ,
    normal = { x = 0, y = 1, z = 0 },
    distance = height or 0,
    slopeClass = "flat",
  }
end

-- Structural port for the traversal runtime under test: names exactly the
-- exercised boundary so helper-built subjects resolve their methods.
---@class TraversalTaskRuntimePort
---@field queue fun(self: TraversalTaskRuntimePort, request: table<string, unknown>): table<string, unknown>
---@field takePending fun(self: TraversalTaskRuntimePort): table<string, unknown>
---@field plan fun(self: TraversalTaskRuntimePort, request: table<string, unknown>): table<string, unknown>
---@field advance fun(self: TraversalTaskRuntimePort, plan: table<string, unknown>): table<string, unknown>
---@field cancel fun(self: TraversalTaskRuntimePort, plan: table<string, unknown>)
---@field discardPending fun(self: TraversalTaskRuntimePort)
---@field isBusy fun(self: TraversalTaskRuntimePort): boolean
---@field requestDisembark fun(self: TraversalTaskRuntimePort): table<string, unknown>

local function rigMap(behaviorAt, plates)
  return {
    mapId = 61,
    mapSymbol = "test-water",
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    coordinateOrigin = { x = 0, z = 0 },
    scene = {},
    fieldData = {},
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
      end,
      getLocal = function(_, x, z)
        return { blocked = false, behavior = behaviorAt[x .. ":" .. z] }
      end,
    },
    terrain = TerrainSurface.new({ plates = plates }),
    terrainDependencyHash = "test-terrain",
    fieldRegion = {},
    cameraType = 0,
    release = function() end,
    updateAnimated = function() end,
  } --[[@as RuntimeFieldMap]]
end

local function cutinPresenter()
  local presenter = {
    starts = {},
    effects = {},
    cancelledEffects = {},
    manifest = {
      schema = FieldMoveCutInBannerAssetCache.SCHEMA,
      reference = {
        width = FieldMoveCutInBannerAssetCache.BANNER_WIDTH,
        height = FieldMoveCutInBannerAssetCache.BANNER_HEIGHT,
      },
      assets = {
        banner = {
          image = "assets/generated/field/cutin-banner/banner.png",
          width = FieldMoveCutInBannerAssetCache.BANNER_WIDTH,
          height = FieldMoveCutInBannerAssetCache.BANNER_HEIGHT,
        },
      },
      banner = "banner",
      paletteSlot = FieldMoveCutInBannerAssetCache.PALETTE_SLOT,
    },
    startCutIn = function(self, request)
      self.starts[#self.starts + 1] = request
    end,
    cutInDone = function()
      return true
    end,
    cancelCutIn = function() end,
    startFieldEffect = function(self, request)
      local id = #self.effects + 1
      self.effects[id] = request
      if not request.loop then
        request.onFinished()
      end
      return id
    end,
    cancelFieldEffect = function(self, id)
      self.cancelledEffects[#self.cancelledEffects + 1] = id
    end,
    setFieldEffectAnchorMode = function(self, id, anchorMode)
      assert(self.effects[id], "field effect anchor updates name an active request").anchorMode = anchorMode
    end,
    setFieldEffectFollowing = function(self, id, following)
      assert(self.effects[id], "field effect follow updates name an active request").followActor = following
    end,
    restoreFlyPlayer = function() end,
    startFollowerFlash = function() end,
    followerFlashDone = function()
      return true
    end,
    cancelFollowerFlash = function() end,
    startFollowerJump = function() end,
    followerJumpDone = function()
      return true
    end,
    cancelFollowerJump = function() end,
    startLanding = function() end,
    landingClimbStarted = function()
      return true
    end,
    landingDone = function()
      return true
    end,
    cancelLanding = function() end,
  }
  return presenter
end

local function avatarStates()
  local states = {}
  for _, name in ipairs({
    "walking",
    "cycling",
    "surfing",
    "watering",
    "fishing",
    "poketch",
    "saving",
    "heal",
    "ladder",
    "rocket",
    "rocket_heal",
    "pokeathlon",
    "apricorn_shake",
    "rocket_saving",
  }) do
    states[name] = 10
  end
  return states
end

local function rigAvatar(mode)
  local offsets = { x = 0, y = 0, z = 0 }
  return FieldPlayerAvatarState.new({
    capability = { id = "rig", gender = 0, states = avatarStates() },
    surfPresentation = {
      initialPlayerOffset = offsets,
      playerBaseOffset = offsets,
      attachmentBaseOffset = offsets,
      oscillator = { initialY = 0, minY = -1, maxY = 1, stepY = 0.5 },
      yawDegrees = { north = 0, south = 180, west = 90, east = 270 },
    },
    initialState = mode,
  })
end

local function setup(map, player, avatar)
  local events = FieldEventState.new()
  local knownMoves = {}
  local cutin = cutinPresenter()
  local playedEffects = {}
  local world = FieldMoveWorld.new({
    actors = {
      getActor = function()
        return nil
      end,
      actorsOf = function()
        return {}
      end,
      getPosition = function()
        return nil
      end,
      partnerId = function()
        return nil
      end,
      getCollisionAt = function()
        return nil
      end,
      beginScriptedAction = function() end,
      advanceScriptedAction = function() end,
      commitScriptedAction = function() end,
      cancelScriptedMovement = function() end,
      isScriptedMoving = function()
        return false
      end,
      removePresence = function()
        error("traversal runtime tests cover no presence removal", 2)
      end,
      syncEventStateChanges = function() end,
    },
    events = events,
    maps = {
      current = function()
        return { symbol = "test-water", id = 61, fieldUse = {} }
      end,
      runtimeMap = function()
        return map
      end,
    },
    player = {
      position = function()
        return { fieldX = player.fieldX, fieldZ = player.fieldZ, worldY = player.worldY }
      end,
      facing = function()
        return player.facing
      end,
      avatarMode = function()
        return "walking"
      end,
      beginScriptedAction = function(_, action, advancement)
        return player:beginScriptedAction(action, advancement)
      end,
      advanceScriptedAction = function(_, progress, duration)
        return player:advanceScriptedAction(progress, duration)
      end,
      commitScriptedAction = function()
        return player:commitScriptedAction()
      end,
      cancelScriptedMovement = function()
        return player:cancelScriptedMovement()
      end,
      isScriptedMoving = function()
        return player:isScriptedMoving()
      end,
      queueAvatarTransition = function(_, name)
        return avatar:queueTransition(name)
      end,
      applyAvatarTransitions = function()
        return avatar:applyTransitions()
      end,
      setSurfBobbing = function(_, active)
        return avatar:setSurfBobbing(active)
      end,
      beginSurfMount = function(_, mountPosition)
        return avatar:beginSurfMount(mountPosition)
      end,
      cancelSurfMount = function()
        return avatar:cancelSurfMount()
      end,
      beginSurfDismount = function(_, mountPosition)
        return avatar:beginSurfDismount(mountPosition)
      end,
      cancelSurfDismount = function()
        return avatar:cancelSurfDismount()
      end,
    },
    profile = { badges = BadgeSets.all() },
    party = {
      knowsMove = function(_, key)
        return knownMoves[key] == true
      end,
      leadSlot = function()
        return nil
      end,
      slotWithMove = function()
        return nil
      end,
      cheerFollower = function()
        error("no follower performs in the traversal runtime tests", 2)
      end,
      leadHasType = function()
        return false
      end,
    },
    cutin = cutin,
    followingMon = {
      recallToPlayer = function() end,
      recallToPlayerForTraversal = function()
        return {}
      end,
      restoreTraversalRecall = function() end,
      moveToPlayer = function()
        return false
      end,
      hideUntilNextStep = function() end,
    },
    audio = {
      play = function(_, sequence)
        playedEffects[#playedEffects + 1] = sequence
      end,
      processSoundplate = function() end,
    },
    weather = {
      change = function()
        error("traversal runtime tests cover no weather change", 2)
      end,
    },
    reactions = {
      dispatch = function()
        error("traversal runtime tests cover no reaction dispatch", 2)
      end,
    },
  })
  local runtime = FieldMoveRuntime.new({ policy = FieldMovePolicy, world = world }) --[[@as TraversalTaskRuntimePort]]
  return {
    world = world,
    runtime = runtime,
    player = player,
    avatar = avatar,
    map = map,
    knownMoves = knownMoves,
    cutin = cutin,
    playedEffects = playedEffects,
  }
end

local function shoreRig()
  local behaviorAt = {}
  for z = 4, 10 do
    for x = 0, 10 do
      behaviorAt[x .. ":" .. z] = 16
    end
  end
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 4, 0),
    flatPlate(1, 0, 4, 32, 32, -0.5),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 2, fieldZ = 3, surfaceId = 0, facing = "south" })
  local avatar = rigAvatar("walking")
  local context = {
    badges = BadgeSets.all(),
    mapSymbol = "test-water",
    mapId = 61,
    fieldUse = {},
    avatarMode = "walking",
    humanFollower = false,
    followingMon = false,
    rocketCostume = false,
    safari = false,
    palPark = false,
    surfEdge = true,
    facingWaterfall = false,
    facingWhirlpool = false,
    climbTile = false,
    headbuttTree = false,
    fishingWater = false,
    bikeHostileGround = false,
    bikeLocked = false,
    alphFlashSpot = false,
    alphEscapeRopeSpot = false,
  }
  local rig = setup(map, player, avatar)
  rig.context = context
  rig.behaviorAt = behaviorAt
  return rig
end

local function driveToDone(rig, plan)
  local active = plan
  for _ = 1, 600 do
    local outcome = rig.runtime:advance(active)
    if outcome.kind == "done" then
      return outcome
    end
    Assert.equal(outcome.kind, "running")
    rig.player:updateFixed({})
  end
  error("traversal plan did not settle", 2)
end

function T.surf_entry_advances_one_committed_segment_to_done()
  local rig = shoreRig()
  local queued = rig.runtime:queue({ move = "surf", slot = 0, context = rig.context })
  Assert.equal(queued.kind, "accepted")
  local request = rig.runtime:takePending()
  local plan = rig.runtime:plan(request)
  Assert.equal(plan.kind, "surf_enter")
  Assert.equal(plan.phase, "traverse")
  Assert.equal(plan.segmentIndex, 0)
  Assert.equal(plan.mapId, 61)
  Assert.equal(#plan.segments, 1)
  driveToDone(rig, plan)
  Assert.equal(rig.player.fieldX, 2)
  Assert.equal(rig.player.fieldZ, 4)
  Assert.equal(rig.player.surfaceId, 1)
  Assert.equal(rig.avatar:status().durableState, "surfing")
  Assert.isFalse(rig.runtime:isBusy())
end

function T.explicit_surf_without_context_plans_from_live_state()
  local rig = shoreRig()
  local request = { move = "surf", slot = 0 }
  local admitted = rig.runtime:queue(request)
  Assert.equal(admitted.kind, "accepted")
  local taken = rig.runtime:takePending()
  local plan = rig.runtime:plan(taken)
  Assert.equal(plan.kind, "surf_enter")
end

-- A policy double that faults loudly on consultation, paired with a
-- runtime constructed with only policy and world: reaching a live plan
-- or a live refusal proves the explicit path plans from world state
-- without consulting eligibility.
local function refusingPolicy(policyCalls)
  return {
    check = function(_, _)
      policyCalls.count = policyCalls.count + 1
      error("explicit script-origin requests never consult eligibility", 0)
    end,
  }
end

local function explicitTaskContext(runtime, tick)
  return {
    services = { fieldMoves = runtime },
    instance = { scriptId = "test-explicit-traversal", instanceId = "inst-explicit", locals = {} },
    tick = tick or 100,
    taskId = "task-explicit",
    semantics = RuntimeValues,
  }
end

-- Script-origin surf from a live shore enters the water through the world
-- even though the request carries no eligibility facts.
function T.explicit_surf_task_enters_from_live_water_without_policy()
  local rig = shoreRig()
  local policyCalls = { count = 0 }
  local runtime = FieldMoveRuntime.new({ policy = refusingPolicy(policyCalls), world = rig.world }) --[[@as TraversalTaskRuntimePort]]
  local state =
    FieldMoveTask.create({ source = "explicit", node = { move = "surf", slot = 0 } }, explicitTaskContext(runtime))
  Assert.isNil(FieldMoveTask.validate(state), "planned state stays serializable")
  Assert.notNil(state.plan, "live water plans instead of refusing")
  Assert.equal(state.plan.kind, "surf_enter", "the plan comes from live geometry")
  local guard = 0
  local result = nil
  while result == nil do
    guard = guard + 1
    Assert.isTrue(guard < 600, "the surf entry must settle")
    local outcome = FieldMoveTask.poll(state, explicitTaskContext(runtime, 100 + guard))
    if outcome.complete then
      result = outcome.result
    else
      rig.player:updateFixed({})
    end
  end
  Assert.equal(result.kind, "field_move_done", "the live plan executes to done")
  Assert.equal(result.move, "surf_enter", "the executed plan is the live water entry")
  Assert.equal(policyCalls.count, 0, "no eligibility check ran for the explicit request")
  Assert.equal(rig.player.fieldX, 2)
  Assert.equal(rig.player.fieldZ, 4)
  Assert.isFalse(runtime:isBusy(), "the settled task releases the runtime")
end

-- The same live shore has no falls: an explicit waterfall refuses from
-- the world's missing geometry while the faulting policy double proves
-- no eligibility verdict could have allowed it instead.
function T.explicit_waterfall_without_live_falls_refuses_without_policy()
  local rig = shoreRig()
  local policyCalls = { count = 0 }
  local runtime = FieldMoveRuntime.new({ policy = refusingPolicy(policyCalls), world = rig.world }) --[[@as TraversalTaskRuntimePort]]
  local ctx = explicitTaskContext(runtime)
  local state = FieldMoveTask.create({ source = "explicit", node = { move = "waterfall", slot = 1 } }, ctx)
  Assert.isNil(FieldMoveTask.validate(state), "refused state stays serializable")
  local outcome = FieldMoveTask.poll(state, ctx)
  Assert.isTrue(outcome.complete, "a geometry refusal settles at once")
  Assert.equal(outcome.result.kind, "field_move_refused")
  Assert.equal(outcome.result.decision.kind, "not_here", "refusal names the live geometry, never a cached verdict")
  Assert.equal(policyCalls.count, 0, "no eligibility check ran for the explicit request")
  Assert.isFalse(runtime:isBusy(), "refused explicit work holds nothing")
end

function T.disembark_round_trip_returns_to_walking()
  local rig = shoreRig()
  local queued = rig.runtime:queue({ move = "surf", slot = 0, context = rig.context })
  Assert.equal(queued.kind, "accepted")
  driveToDone(rig, rig.runtime:plan(rig.runtime:takePending()))
  rig.player:turn("north")
  rig.player:setTraversalMode("surfing")
  local requested = rig.runtime:requestDisembark()
  Assert.equal(requested.kind, "accepted")
  local taken = rig.runtime:takePending()
  local plan = rig.runtime:plan(taken)
  Assert.equal(plan.kind, "disembark")
  driveToDone(rig, plan)
  Assert.equal(rig.player.fieldX, 2)
  Assert.equal(rig.player.fieldZ, 3)
  Assert.equal(rig.avatar:status().durableState, "walking")
  Assert.isFalse(rig.runtime:isBusy())
end

function T.second_request_while_busy_is_denied_without_mutation()
  local rig = shoreRig()
  local queued = rig.runtime:queue({ move = "surf", slot = 0, context = rig.context })
  Assert.equal(queued.kind, "accepted")
  local busy = rig.runtime:requestDisembark()
  Assert.equal(busy.kind, "busy")
  rig.runtime:discardPending()
  Assert.isFalse(rig.runtime:isBusy())
end

function T.broken_route_fails_before_motion_and_releases()
  local rig = shoreRig()
  rig.behaviorAt["2:4"] = nil
  local queued = rig.runtime:queue({ move = "surf", slot = 0, context = rig.context })
  Assert.equal(queued.kind, "accepted", "admission checks the edge, not the full route")
  local plan = rig.runtime:plan(rig.runtime:takePending())
  Assert.equal(plan.kind, "not_here")
  Assert.isFalse(rig.player:isScriptedMoving())
  Assert.isFalse(rig.runtime:isBusy())
end

function T.cancel_mid_traversal_restores_the_committed_tile()
  local rig = shoreRig()
  local queued = rig.runtime:queue({ move = "surf", slot = 0, context = rig.context })
  Assert.equal(queued.kind, "accepted")
  local plan = rig.runtime:plan(rig.runtime:takePending())
  for _ = 1, 40 do
    Assert.equal(rig.runtime:advance(plan).kind, "running")
    if rig.player:isScriptedMoving() then
      break
    end
  end
  Assert.isTrue(rig.player:isScriptedMoving())
  for _ = 1, 20 do
    rig.player:updateFixed({})
    if rig.player.fieldX ~= 2 or rig.player.fieldZ ~= 3 then
      break
    end
  end
  Assert.equal(plan.segmentIndex, 0, "the traversal task has not observed its committed segment")
  Assert.isTrue(rig.player.fieldX ~= 2 or rig.player.fieldZ ~= 3, "the field tick commits the first water tile")
  rig.runtime:cancel(plan)
  Assert.equal(rig.player.motion, "idle")
  Assert.equal(rig.player.fieldX, plan.segments[1].fieldX)
  Assert.equal(rig.player.fieldZ, plan.segments[1].fieldZ)
  Assert.equal(rig.avatar:status().durableState, "surfing", "the mount precedes the hop and is never rolled back")
  Assert.isFalse(rig.runtime:isBusy())
end

-- Source Field_PlayerAvatar_TryWaterfallUp: a surfing step into a fall is an
-- unannounced descent when any party mon knows Waterfall; no badge applies.
local function fallRig()
  local map = rigMap({ ["5:3"] = 19, ["5:4"] = 16 }, {
    flatPlate(0, 0, 0, 32, 3, 4),
    flatPlate(1, 0, 3, 32, 32, 0),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 5, fieldZ = 2, surfaceId = 0, facing = "south" })
  player:setTraversalMode("surfing")
  return setup(map, player, rigAvatar("surfing"))
end

function T.surfing_fall_descent_needs_a_party_waterfall_user_and_runs_the_fall()
  local rig = fallRig()
  local declined = rig.runtime:requestWaterfallDescent()
  Assert.equal(declined.kind, "not_here", "no party mon knows Waterfall")
  Assert.isFalse(rig.runtime:isBusy())
  rig.knownMoves.WATERFALL = true
  Assert.equal(rig.runtime:requestWaterfallDescent().kind, "accepted")
  local plan = rig.runtime:plan(rig.runtime:takePending())
  Assert.equal(plan.kind, "waterfall")
  Assert.equal(plan.effect, "SEQ_SE_DP_FW463", "WaterfallEffect plays its sound on an unannounced descent")
  driveToDone(rig, plan)
  Assert.equal(rig.player.fieldZ, 4)
  Assert.deepEqual(rig.playedEffects, { "SEQ_SE_DP_FW463" }, "automatic descent only starts its effect sound")
  Assert.equal(rig.cutin.effects[1].move, "waterfall_splash")
  Assert.isTrue(rig.cutin.effects[2].loop, "the splash hands off to the looping waterfall model")
  Assert.isFalse(rig.runtime:isBusy())
end

function T.explicit_waterfall_waits_for_the_selected_mon_cut_in_before_traversal()
  local rig = fallRig()
  local plan = rig.runtime:plan({ move = "waterfall", slot = 2 })
  Assert.equal(plan.kind, "waterfall")
  Assert.equal(plan.slot, 2)
  driveToDone(rig, plan)
  Assert.equal(#rig.cutin.starts, 1, "explicit Waterfall runs the selected user's cut-in")
  Assert.equal(rig.cutin.starts[1].slot, 2)
  Assert.deepEqual(
    rig.playedEffects,
    { "SEQ_SE_DP_FW463", "SEQ_SE_DP_FW463" },
    "explicit use plays the cut-in follow-up and effect-start sound events"
  )
  Assert.equal(rig.cutin.effects[1].move, "waterfall_splash")
  Assert.isTrue(rig.cutin.effects[2].loop)
  Assert.equal(#rig.cutin.cancelledEffects, 2, "the settled waterfall releases both effect requests")
end

function T.whirlpool_waits_for_the_selected_mon_cut_in_and_preserves_both_sound_events()
  local map = rigMap({ ["5:3"] = 17, ["5:4"] = 16 }, {
    flatPlate(0, 0, 0, 32, 3, 4),
    flatPlate(1, 0, 3, 32, 32, 0),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 5, fieldZ = 2, surfaceId = 0, facing = "south" })
  player:setTraversalMode("surfing")
  local rig = setup(map, player, rigAvatar("surfing"))
  local plan = rig.runtime:plan({ move = "whirlpool", slot = 1 })
  Assert.equal(plan.kind, "whirlpool")
  driveToDone(rig, plan)
  Assert.equal(#rig.cutin.starts, 1, "Whirlpool runs the selected user's cut-in")
  Assert.equal(rig.cutin.starts[1].slot, 1)
  Assert.deepEqual(rig.playedEffects, { "SEQ_SE_DP_FW463", "SEQ_SE_DP_FW463" })
  Assert.equal(rig.cutin.effects[1].move, "whirlpool")
  Assert.isTrue(rig.cutin.effects[1].loop)
  Assert.equal(#rig.cutin.cancelledEffects, 1, "leaving the whirlpool retires its follower effect")
  Assert.equal(rig.player.fieldZ, 4)
end

function T.traversal_plans_pass_the_scheduler_task_gate()
  local rig = shoreRig()
  local queued = rig.runtime:queue({ move = "surf", slot = 0, context = rig.context })
  Assert.equal(queued.kind, "accepted")
  local state = FieldMoveTask.create({ source = "pending" }, { services = { fieldMoves = rig.runtime } })
  Assert.isNil(state.refused, "traversal plans must pass the task gate")
  local valid = FieldMoveTask.validate(state)
  Assert.isNil(valid, "traversal task state must validate")
end

return { tests = T }
