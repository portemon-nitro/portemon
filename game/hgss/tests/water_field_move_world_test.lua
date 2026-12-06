-- FieldMoveWorld traversal planning: terrain-valid contiguous water/climb
-- paths with real player motion, resolver, and avatar owners over small
-- explicit asymmetric fixtures. Only the geography is synthetic; every
-- collaborator but the terrain/collision grid is production code.

local Assert = require("tests.support.Assert")
local BadgeSets = require("tests.support.BadgeSets")
local FieldMoveWorld = require("game.hgss.src.field.FieldMoveWorld")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldPlayerAvatarState = require("libs.hgss.src.actors.FieldPlayerAvatarState")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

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

local function setup(map, player, avatar, extraPorts)
  local events = FieldEventState.new()
  local applied = { count = 0, names = {} }
  local actorActions = {}
  local sounds = {}
  local audioEvents = {}
  local ports = {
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
      beginScriptedAction = function(_, actorId, action)
        actorActions[#actorActions + 1] = { actorId = actorId, action = action }
      end,
      advanceScriptedAction = function() end,
      commitScriptedAction = function() end,
      cancelScriptedMovement = function() end,
      isScriptedMoving = function()
        return false
      end,
      removePresence = function()
        error("traversal world tests cover no presence removal", 2)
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
      renderPositionInto = function(_, out, alpha)
        return player:renderPositionInto(out, alpha)
      end,
      facing = function()
        return player.facing
      end,
      avatarMode = function()
        return avatar:status().durableState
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
        applied.names[#applied.names + 1] = name
        return avatar:queueTransition(name)
      end,
      applyAvatarTransitions = function()
        applied.count = applied.count + 1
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
    weather = {
      change = function()
        error("traversal world tests cover no weather change", 2)
      end,
    },
    reactions = {
      dispatch = function()
        error("traversal world tests cover no reaction dispatch", 2)
      end,
    },
    audio = {
      play = function(_, sequence)
        sounds[#sounds + 1] = sequence
      end,
      commitSurfMusic = function()
        audioEvents[#audioEvents + 1] = "music"
      end,
      processSoundplate = function()
        audioEvents[#audioEvents + 1] = "soundplate"
      end,
    },
  }
  for key, value in pairs(extraPorts or {}) do
    ports[key] = value
  end
  return {
    world = FieldMoveWorld.new(ports),
    applied = applied,
    events = events,
    actorActions = actorActions,
    sounds = sounds,
    audioEvents = audioEvents,
    player = player,
  }
end

local function climbPresentationPorts()
  local manifest = {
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
  }
  local cutin = { manifest = manifest, starts = {}, effects = {}, cancelled = {} }
  function cutin:startCutIn(request)
    self.starts[#self.starts + 1] = request
  end
  function cutin:cutInDone()
    return true
  end
  function cutin:cancelCutIn() end
  function cutin:startFollowerJump() end
  function cutin:followerJumpDone()
    return true
  end
  function cutin:cancelFollowerJump() end
  function cutin:startFollowerFlash() end
  function cutin:followerFlashDone()
    return true
  end
  function cutin:cancelFollowerFlash() end
  function cutin:startLanding() end
  function cutin:landingClimbStarted()
    return true
  end
  function cutin:landingDone()
    return true
  end
  function cutin:cancelLanding() end
  function cutin:startFieldEffect(request)
    local id = #self.effects + 1
    self.effects[id] = {
      move = request.move,
      loop = request.loop,
      onFinished = request.onFinished,
      rotation = request.rotationDegrees,
      anchor = request.anchorMode,
      axis = request.rotationAxis,
      offset = request.offset,
      actor = request.actor,
      follow = request.followActor,
    }
    return id
  end
  function cutin:cancelFieldEffect(id)
    self.cancelled[#self.cancelled + 1] = id
  end
  function cutin:setFieldEffectAnchorMode(id, mode)
    self.effects[id].anchor = mode
  end
  function cutin:setFieldEffectFollowing(id, following)
    self.effects[id].follow = following
  end
  function cutin:restoreFlyPlayer() end
  return cutin
end

local function shoreRig()
  local behaviorAt = {}
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 4, 0),
    flatPlate(1, 0, 4, 32, 32, -0.5),
  })
  for z = 4, 10 do
    for x = 0, 10 do
      behaviorAt[x .. ":" .. z] = 16
    end
  end
  local player = FieldPlayer.new({ currentMap = map, fieldX = 2, fieldZ = 3, surfaceId = 0, facing = "south" })
  local avatar = rigAvatar("walking")
  local rig = setup(map, player, avatar)
  rig.map = map
  rig.player = player
  rig.avatar = avatar
  return rig
end

function T.surf_entry_plans_one_validated_water_step()
  local rig = shoreRig()
  local plan = rig.world:planTraversal({ move = "surf" })
  Assert.equal(plan.kind, "surf_enter")
  Assert.equal(#plan.segments, 1)
  local segment = plan.segments[1]
  Assert.equal(segment.fieldX, 2)
  Assert.equal(segment.fieldZ, 4)
  Assert.equal(segment.surfaceId, 1)
  Assert.equal(segment.worldY, -0.5)
  Assert.equal(segment.direction, "south")
  Assert.equal(segment.mode, "surfing")
  Assert.equal(segment.behavior, 16)
  Assert.equal(plan.sourceIdentity.move, "surf")
  Assert.equal(plan.sourceIdentity.mapId, 61)
end

function T.surf_and_dismount_cancellation_settle_the_physically_committed_tile()
  local rig = shoreRig()
  local entry = rig.world:planTraversal({ move = "surf" })
  entry.segmentIndex = 0
  entry.motionActive = true
  rig.world:beginSurfMount(entry)
  rig.world:beginTraversalSegment(entry)
  while rig.player:isScriptedMoving() do
    rig.player:updateFixed({})
  end
  Assert.equal(entry.segmentIndex, 0, "the task has not observed its segment yet")
  Assert.equal(rig.player.fieldZ, entry.segments[1].fieldZ, "the player session committed the water tile")
  Assert.isTrue(rig.world:resolveTraversalCancellation(entry))
  rig.world:commitTraversalMode(entry)
  Assert.equal(rig.avatar:status().durableState, "surfing")

  rig.player:turn("north")
  local exit = rig.world:planTraversal({ move = "disembark" })
  exit.segmentIndex = 0
  exit.motionActive = true
  rig.world:beginTraversalSegment(exit)
  while rig.player:isScriptedMoving() do
    rig.player:updateFixed({})
  end
  Assert.equal(exit.segmentIndex, 0, "the dismount task has not observed its segment yet")
  Assert.equal(rig.player.fieldZ, exit.segments[1].fieldZ, "the player session committed the shore tile")
  Assert.isTrue(rig.world:resolveTraversalCancellation(exit))
  rig.world:commitTraversalMode(exit)
  Assert.equal(rig.avatar:status().durableState, "walking")
  Assert.equal(rig.avatar:status().visualState, "walking")
end

function T.climb_cancellation_recognizes_the_committed_first_hop_before_task_poll()
  local map = rigMap({ ["5:3"] = 76 }, {
    flatPlate(0, 0, 0, 32, 32, 0),
    flatPlate(1, 6, 3, 7, 4, 2),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "east" })
  local rig = setup(map, player, rigAvatar("walking"))
  local restored = 0
  local plan = rig.world:planTraversal({ move = "rock_climb" })
  plan.segmentIndex = 0
  plan.motionActive = true
  plan.followerHideLease = {}
  rig.world._followingMon = {
    restoreCutsceneHide = function()
      restored = restored + 1
    end,
  }

  rig.world:beginTraversalSegment(plan)
  while rig.player:isScriptedMoving() do
    rig.player:updateFixed({})
  end
  Assert.equal(plan.segmentIndex, 0, "the field task has not observed its first hop")
  Assert.isTrue(rig.world:resolveTraversalCancellation(plan))
  Assert.equal(plan.segmentIndex, 1, "the committed tile advances only observed progress")
  rig.world:cancelTraversalPrelude(plan)
  Assert.equal(restored, 0, "a committed climb does not restore the source follower placement")
  Assert.isFalse(plan.committed, "one committed hop does not commit the full climb")
end

function T.precommit_surf_abort_restores_the_mount_music_and_follower_hide()
  local rig = shoreRig()
  local restored = {}
  local lease = {}
  rig.world._followingMon = {
    restoreCutsceneHide = function(_, hideLease)
      restored[#restored + 1] = hideLease
    end,
  }
  rig.world._audio.cancelSurfMusic = function()
    rig.audioEvents[#rig.audioEvents + 1] = "cancel_music"
  end
  local plan = rig.world:planTraversal({ move = "surf" })
  plan.segmentIndex = 0
  rig.world:beginSurfMount(plan)
  plan.mountStaged = true
  plan.surfMusicStarted = true
  plan.followerHideLease = lease

  rig.world:cancelTraversalPrelude(plan)

  Assert.isNil(rig.avatar:presentationState().surf.mountPosition, "abort removes the staged mount")
  Assert.deepEqual(rig.audioEvents, { "cancel_music" }, "abort cancels staged Surf music")
  Assert.deepEqual(restored, { lease }, "abort restores the follower's captured hide state")
end

function T.surf_entry_refuses_without_surfable_facing_water()
  local rig = shoreRig()
  rig.player:turn("north")
  local plan = rig.world:planTraversal({ move = "surf" })
  Assert.equal(plan.kind, "not_here")
end

function T.disembark_plans_the_shore_step_and_flips_avatar_at_commit()
  local rig = shoreRig()
  rig.player:turn("south")
  rig.player:setTraversalMode("surfing")
  -- Walk the player onto water through the planned entry first so the
  -- disembark starts from a real swimming position.
  local entry = rig.world:planTraversal({ move = "surf" })
  Assert.equal(entry.kind, "surf_enter")
  rig.player:beginScriptedAction({
    action = "traverse",
    direction = "south",
    speed = "normal",
    mode = "surfing",
    surfaceId = entry.segments[1].surfaceId,
  })
  for _ = 1, 8 do
    rig.player:updateFixed({})
  end
  rig.player:commitScriptedAction()
  rig.world:beginSurfMount(entry)
  rig.world:commitTraversalMode(entry)
  Assert.equal(rig.avatar:status().durableState, "surfing")
  rig.player:turn("north")
  local plan = rig.world:planTraversal({ move = "disembark" })
  Assert.equal(plan.kind, "disembark")
  Assert.equal(#plan.segments, 1)
  Assert.equal(plan.segments[1].fieldZ, 3)
  Assert.equal(plan.segments[1].surfaceId, 0)
  rig.world:commitTraversalMode(plan)
  Assert.equal(rig.avatar:status().durableState, "walking")
  Assert.equal(rig.applied.count, 2)
end

-- Source Task_Waterfall: the avatar crosses exactly two tiles, however tall
-- the fall behavior runs, so the plan is one segment two tiles away.
function T.waterfall_plans_exactly_two_tiles_from_the_facing_fall()
  local behaviorAt = {}
  for z = 3, 5 do
    behaviorAt["5:" .. z] = 19
  end
  behaviorAt["5:6"] = 21
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 3, 4),
    flatPlate(1, 0, 3, 32, 6, 2),
    flatPlate(2, 0, 6, 32, 32, 0),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 5, fieldZ = 2, surfaceId = 0, facing = "south" })
  player:setTraversalMode("surfing")
  local rig = setup(map, player, rigAvatar("surfing"))
  local plan = rig.world:planTraversal({ move = "waterfall" })
  Assert.equal(plan.kind, "waterfall")
  Assert.equal(#plan.segments, 1)
  Assert.equal(plan.segments[1].fieldZ, 4)
  Assert.equal(plan.segments[1].worldY, 2)
  Assert.equal(plan.segments[1].surfaceId, 1)
  Assert.equal(plan.effect, "SEQ_SE_DP_FW463")
  local automatic = rig.world:planTraversal({ move = "waterfall", auto = true })
  Assert.equal(automatic.effect, "SEQ_SE_DP_FW463", "WaterfallEffect start plays its sound on automatic descent")
end

function T.waterfall_refuses_a_non_water_far_tile_before_motion()
  local behaviorAt = { ["5:3"] = 19 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 3, 4),
    flatPlate(1, 0, 3, 32, 32, 2),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 5, fieldZ = 2, surfaceId = 0, facing = "south" })
  player:setTraversalMode("surfing")
  local rig = setup(map, player, rigAvatar("surfing"))
  local plan = rig.world:planTraversal({ move = "waterfall" })
  Assert.equal(plan.kind, "not_here")
  Assert.isFalse(player:isScriptedMoving())
end

function T.waterfall_refuses_sideways_facing()
  local behaviorAt = { ["6:2"] = 19, ["7:2"] = 16 }
  local map = rigMap(behaviorAt, { flatPlate(0, 0, 0, 32, 32, 0) })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 5, fieldZ = 2, surfaceId = 0, facing = "east" })
  player:setTraversalMode("surfing")
  local rig = setup(map, player, rigAvatar("surfing"))
  Assert.equal(rig.world:planTraversal({ move = "waterfall" }).kind, "not_here")
end

-- Drive one planned waterfall through the real player and record each tick.
local function runWaterfall(rig, plan)
  local runtimePlan = { kind = plan.kind, mapId = 61, segments = plan.segments, segmentIndex = 0 }
  Assert.isNil(rig.world:validateTraversalSegment(runtimePlan))
  local player = rig.player
  local samples = { { y = player.worldY, z = player.worldZ } }
  rig.world:beginTraversalSegment(runtimePlan)
  while player:isScriptedMoving() do
    player:updateFixed({})
    samples[#samples + 1] =
      { y = player.worldY, z = player.worldZ, walking = player:presentationState().locomotionActive }
    Assert.isTrue(#samples <= 200, "the fall must settle")
  end
  rig.world:commitTraversalSegment(runtimePlan)
  return samples
end

function T.waterfall_rise_runs_96_updates_height_first_without_walk_animation()
  local behaviorAt = { ["5:4"] = 19, ["5:3"] = 16 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 4, 4),
    flatPlate(1, 0, 4, 32, 32, 0),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 5, fieldZ = 5, surfaceId = 1, facing = "north" })
  player:setTraversalMode("surfing")
  local rig = setup(map, player, rigAvatar("surfing"))
  local plan = rig.world:planTraversal({ move = "waterfall" })
  Assert.equal(plan.kind, "waterfall")
  local samples = runWaterfall(rig, plan)
  Assert.equal(#samples - 1, 96, "source cadence is 96 updates")
  local first, last = samples[1], samples[#samples]
  Assert.equal(player.fieldZ, 3)
  Assert.equal(player.surfaceId, 0)
  Assert.equal(last.y, 4)
  -- Updates 1-32 raise height only; ground travel starts afterwards.
  Assert.equal(samples[33].z, first.z, "no ground travel during the first 32 updates")
  Assert.near(samples[33].y, first.y + (last.y - first.y) / 2, 1e-9, "half the height after 32 updates")
  Assert.near(samples[65].y, last.y, 1e-9, "height settles at update 64")
  Assert.near(samples[65].z, first.z + (last.z - first.z) / 2, 1e-9, "half the ground after 64 updates")
  for index = 2, #samples do
    Assert.isFalse(samples[index].walking, "the fall plays no walk animation")
  end
end

function T.waterfall_descent_moves_ground_first()
  local behaviorAt = { ["5:3"] = 19, ["5:4"] = 16 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 3, 4),
    flatPlate(1, 0, 3, 32, 32, 0),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 5, fieldZ = 2, surfaceId = 0, facing = "south" })
  player:setTraversalMode("surfing")
  local rig = setup(map, player, rigAvatar("surfing"))
  local plan = rig.world:planTraversal({ move = "waterfall" })
  Assert.equal(plan.kind, "waterfall")
  local samples = runWaterfall(rig, plan)
  Assert.equal(#samples - 1, 96)
  local first, last = samples[1], samples[#samples]
  Assert.near(samples[65].z, last.z, 1e-9, "ground travel settles at update 64")
  Assert.near(samples[33].z, first.z + (last.z - first.z) / 2, 1e-9)
  Assert.equal(samples[33].y, first.y, "height holds for the first 32 updates")
  Assert.equal(player.fieldZ, 4)
end

function T.climb_matches_orientation_and_validates_the_landing()
  local behaviorAt = { ["5:3"] = 76 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 32, 0),
    flatPlate(1, 6, 3, 7, 4, 2),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "east" })
  local rig = setup(map, player, rigAvatar("walking"))
  local plan = rig.world:planTraversal({ move = "rock_climb" })
  Assert.equal(plan.kind, "rock_climb")
  Assert.equal(#plan.segments, 2)
  Assert.equal(plan.segments[2].fieldX, 6)
  Assert.equal(plan.segments[2].worldY, 2)
  Assert.equal(plan.segments[2].surfaceId, 1)
  Assert.equal(plan.segments[1].mode, "walking")
end

-- Count the fixed updates one planned segment takes through the real player.
local function segmentTicks(rig, plan, index)
  local runtimePlan = { kind = plan.kind, mapId = 61, segments = plan.segments, segmentIndex = index - 1 }
  Assert.isNil(rig.world:validateTraversalSegment(runtimePlan))
  rig.world:beginTraversalSegment(runtimePlan)
  local ticks = 0
  while rig.player:isScriptedMoving() do
    rig.player:updateFixed({})
    ticks = ticks + 1
    Assert.isTrue(ticks <= 200, "the segment must settle")
  end
  rig.world:commitTraversalSegment(runtimePlan)
  return ticks
end

function T.surf_mount_begins_bobbing_after_the_mount_hop()
  local rig = shoreRig()
  local entry = rig.world:planTraversal({ move = "surf" })
  rig.world:beginSurfMount(entry)
  local mounted = rig.avatar:presentationState()
  Assert.deepEqual(mounted.surf.mountPosition, { x = -13.5, y = -0.5, z = -11.5 })

  Assert.equal(segmentTicks(rig, entry, 1), 8)
  Assert.deepEqual(
    rig.avatar:presentationState().surf.mountPosition,
    mounted.surf.mountPosition,
    "the mount remains on the destination water tile while the player hops"
  )
  rig.world:commitTraversalMode(entry)
  Assert.isNil(rig.avatar:presentationState().surf.mountPosition, "a settled mount follows the player")
  rig.avatar:updateFixed()

  Assert.isTrue(rig.avatar:presentationState().surf.attachmentOffsetY ~= mounted.surf.attachmentOffsetY)
end

function T.surf_terminal_commits_staged_music_then_processes_the_soundplate()
  local rig = shoreRig()
  local entry = rig.world:planTraversal({ move = "surf" })
  entry.surfMusicStarted = true
  rig.world:commitTraversalMode(entry)
  Assert.deepEqual(
    rig.audioEvents,
    { "music", "soundplate" },
    "Surf applies music and source terminal soundplate policy"
  )
end

function T.disembark_stops_mount_bobbing_before_the_hop()
  local rig = shoreRig()
  local entry = rig.world:planTraversal({ move = "surf" })
  rig.world:beginSurfMount(entry)
  segmentTicks(rig, entry, 1)
  rig.world:commitTraversalMode(entry)
  rig.avatar:updateFixed()
  local bobbing = rig.avatar:presentationState().surf.attachmentOffsetY
  rig.player:turn("north")
  local exit = rig.world:planTraversal({ move = "disembark" })

  rig.world:beginTraversalSegment({ kind = exit.kind, segments = exit.segments, segmentIndex = 0 })
  rig.avatar:updateFixed()

  Assert.equal(rig.avatar:presentationState().surf.attachmentOffsetY, bobbing)
  Assert.equal(rig.avatar:status().visualState, "walking", "the dismount hop uses the walking sprite")
  Assert.deepEqual(
    rig.avatar:presentationState().surf.mountPosition,
    { x = -13.5, y = -0.5, z = -11.5 },
    "the dismount mount stays on its water tile"
  )
  exit.motionActive = true
  rig.world:cancelTraversalPrelude(exit)
  Assert.equal(rig.avatar:status().visualState, "surfing", "an aborted dismount restores the surf sprite")
  Assert.isTrue(rig.avatar:presentationState().surf.bobbing, "an aborted dismount restores bobbing")
end

-- Source Task_RockClimb: a near hop onto the wall, fast walks between wall
-- tiles, and a near hop off the top; the debris effect sounds once at start.
function T.climb_hops_on_and_off_the_wall_and_walks_fast_between()
  local behaviorAt = { ["5:3"] = 76, ["6:3"] = 76 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 32, 0),
    flatPlate(1, 7, 3, 8, 4, 2),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "east" })
  local rig = setup(map, player, rigAvatar("walking"))
  local plan = rig.world:planTraversal({ move = "rock_climb" })
  Assert.equal(plan.kind, "rock_climb")
  Assert.equal(plan.effect, "SEQ_SE_DP_UG_023")
  Assert.equal(#plan.segments, 3)
  Assert.equal(segmentTicks(rig, plan, 1), 8, "near fast hop onto the wall")
  Assert.equal(segmentTicks(rig, plan, 2), 4, "fast walk between wall tiles")
  Assert.equal(segmentTicks(rig, plan, 3), 8, "near fast hop onto the landing")
end

function T.climb_runs_selected_cut_in_then_owns_attachment_and_debris_until_terminal()
  local behaviorAt = { ["5:3"] = 76 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 32, 0),
    flatPlate(1, 6, 3, 7, 4, 2),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "east" })
  local cutin = climbPresentationPorts()
  local recalled = 0
  local rig = setup(map, player, rigAvatar("walking"), {
    cutin = cutin,
    party = {
      knowsMove = function()
        return true
      end,
      leadSlot = function()
        return 0
      end,
      slotWithMove = function()
        return 1
      end,
      cheerFollower = function()
        error("the selected nonlead does not perform", 2)
      end,
      leadHasType = function()
        return false
      end,
    },
    followingMon = {
      recallToPlayerForTraversal = function()
        recalled = recalled + 1
        return {}
      end,
      canHideUntilNextStep = function()
        return true
      end,
      hideUntilNextStep = function()
        error("the nonperforming follower is recalled", 2)
      end,
    },
  })
  local plan = rig.world:planTraversal({ move = "rock_climb", slot = 1 })
  Assert.equal(plan.kind, "rock_climb")
  Assert.isFalse(plan.withFollowMon)
  Assert.isFalse(rig.world:advanceTraversalPrelude(plan), "the selected mon's ordinary cut-in blocks climb start")
  Assert.equal(cutin.starts[1].slot, 1)
  Assert.isTrue(rig.world:advanceTraversalPrelude(plan))
  Assert.equal(recalled, 1)
  Assert.equal(cutin.effects[1].move, "rock_climb_attachment")
  Assert.isTrue(cutin.effects[1].loop)
  Assert.equal(cutin.effects[1].rotation, 90)
  Assert.equal(cutin.effects[1].anchor, "front")
  Assert.isFalse(cutin.effects[1].follow, "the attachment starts fixed one tile ahead of the player")
  Assert.equal(cutin.effects[2].move, "rock_debris")
  Assert.deepEqual(cutin.effects[2].offset, { x = 0, y = 2, z = 1 })
  Assert.isFalse(cutin.effects[2].follow, "debris keeps its spawn point while its clip advances")
  Assert.isTrue(#plan.segments > 1, "the fixture has an intermediate climb hop")
  plan.segmentIndex = 0
  rig.world:commitTraversalSegment(plan)
  Assert.isTrue(cutin.effects[1].follow, "the attachment follows after the first hop")
  plan.segmentIndex = #plan.segments - 1
  rig.world:beginTraversalSegment(plan)
  Assert.isFalse(cutin.effects[1].follow, "the attachment freezes when the terminal hop begins")
  Assert.deepEqual(cutin.cancelled, { 2 }, "debris retires at terminal-hop admission")
  local effectCount = #cutin.effects
  for _ = 1, 10 do
    rig.world:updateTraversalEffects(plan, false)
  end
  Assert.equal(#cutin.effects, effectCount, "the final hop cannot restart the retired debris emitter")
  rig.world:updateTraversalEffects(plan, true)
  Assert.deepEqual(cutin.cancelled, { 2, 1 }, "the terminal hop retires the fixed attachment")
end

-- Source Task_Whirlpool: one slowest-walk step per tile through the swirl.
function T.whirlpool_steps_at_the_slowest_walk_and_sounds_once()
  local behaviorAt = { ["5:3"] = 17, ["6:3"] = 17, ["7:3"] = 16 }
  local map = rigMap(behaviorAt, { flatPlate(0, 0, 0, 32, 32, 0) })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "east" })
  player:setTraversalMode("surfing")
  local rig = setup(map, player, rigAvatar("surfing"))
  local plan = rig.world:planTraversal({ move = "whirlpool" })
  Assert.equal(plan.kind, "whirlpool")
  Assert.equal(plan.effect, "SEQ_SE_DP_FW463")
  Assert.equal(#plan.segments, 3)
  for index = 1, 3 do
    Assert.equal(segmentTicks(rig, plan, index), 32)
  end
end

-- Source Task_Surf / Task_StopSurfing: the BGM state double-steps past its
-- wait (SURF_STATE_START_BGM runs state++ twice), so the mount follows the
-- performer prelude immediately and hops only after one 11-update wait;
-- dismounting is the hop alone.
function T.surf_mount_waits_then_hops_and_dismount_only_hops()
  local rig = shoreRig()
  local entry = rig.world:planTraversal({ move = "surf" })
  Assert.isNil(entry.preTicks, "the skipped source wait stages no pre-mount delay")
  Assert.equal(entry.postTicks, 11)
  Assert.isNil(entry.effect)
  rig.world:beginSurfMount(entry)
  Assert.equal(rig.avatar:durableState(), "walking")
  Assert.isTrue(rig.avatar:presentationState().surf.active)
  Assert.equal(segmentTicks(rig, entry, 1), 8)
  rig.world:commitTraversalMode(entry)
  rig.player:setTraversalMode("surfing")
  rig.player:turn("north")
  local exit = rig.world:planTraversal({ move = "disembark" })
  Assert.equal(exit.kind, "disembark")
  Assert.isNil(exit.preTicks)
  Assert.equal(segmentTicks(rig, exit, 1), 8)
end

-- Source Task_Surf with the party lead: START_ANIM jumps, PLAY_CRY cries on
-- the next update, and WAIT_CRY hides the follower once the cry finishes
-- while the jump still runs in the background. The hide parks the follower
-- on the player tile first (the source hide walks it to the player, then
-- hides it with the mount hop still ahead), so the hop commit drains the
-- trail instead of walking -- and revealing -- it.
function T.surf_performer_staggers_cry_and_parks_hidden_on_the_player()
  local rig = shoreRig()
  local jumps, cheers = {}, {}
  local jumpDoneValue, jumpCancelled = false, false
  local cryStarts, cryDoneValue = {}, false
  local parked, hides = {}, 0
  local lease = {}
  rig.world._cutin = {
    startCutIn = function()
      error("the performer takes no cut-in", 2)
    end,
    cutInDone = function()
      return true
    end,
    cancelCutIn = function() end,
    startFollowerJump = function(_, repeats)
      jumps[#jumps + 1] = repeats
    end,
    followerJumpDone = function()
      return jumpDoneValue
    end,
    cancelFollowerJump = function()
      jumpCancelled = true
    end,
  }
  rig.world._cry = {
    start = function(_, slot)
      cryStarts[#cryStarts + 1] = slot
    end,
    done = function()
      return cryDoneValue
    end,
  }
  rig.world._party = {
    leadHasType = function(_, typeKey)
      return typeKey == "water"
    end,
    cheerFollower = function(_, typeKey)
      cheers[#cheers + 1] = typeKey
    end,
  }
  rig.world._followingMon = {
    moveToPlayer = function(_, directionRaw)
      parked[#parked + 1] = directionRaw
      return true
    end,
    canHideUntilNextStep = function()
      return true
    end,
    hideUntilNextStep = function()
      hides = hides + 1
      return lease
    end,
  }
  local plan = {
    kind = "surf_enter",
    slot = 0,
    withFollowMon = true,
    segments = { { direction = "south", fieldX = 2, fieldZ = 4 } },
  }
  Assert.isFalse(rig.world:advanceSurfPrelude(plan), "the jump opens the performer prelude")
  Assert.deepEqual(jumps, { 2 }, "a Water-type lead performs the source double jump")
  Assert.deepEqual(cheers, { "water" }, "the performer earns its source mood point")
  Assert.deepEqual(cryStarts, {}, "the cry waits for the next source update")
  Assert.isFalse(rig.world:advanceSurfPrelude(plan), "the cry follows the jump")
  Assert.deepEqual(cryStarts, { 0 }, "the cry names the selected party slot")
  cryDoneValue = true
  Assert.isTrue(rig.world:advanceSurfPrelude(plan), "the finished cry hides without waiting for the jump")
  Assert.deepEqual(parked, { 1 }, "the follower parks on the south-facing player first")
  Assert.equal(hides, 1, "the parked follower hides until the surf hop commits")
  Assert.isFalse(jumpCancelled, "an unfinished jump keeps running behind the hide")
end

-- A follower-less mount still completes its prelude: without an installed,
-- permitted follower there is no hide lease to stage, and cancellation
-- stays a no-op instead of restoring a placement that never moved.
function T.surf_performer_without_hideable_follower_skips_the_hide_lease()
  local rig = shoreRig()
  local jumpDoneValue, cryDoneValue = false, false
  local parked, hides = {}, 0
  rig.world._cutin = {
    startCutIn = function()
      error("the performer takes no cut-in", 2)
    end,
    cutInDone = function()
      return true
    end,
    cancelCutIn = function() end,
    startFollowerJump = function() end,
    followerJumpDone = function()
      return jumpDoneValue
    end,
    cancelFollowerJump = function() end,
  }
  rig.world._cry = {
    start = function() end,
    done = function()
      return cryDoneValue
    end,
  }
  rig.world._party = {
    leadHasType = function()
      return true
    end,
    cheerFollower = function() end,
  }
  rig.world._followingMon = {
    moveToPlayer = function(_, directionRaw)
      parked[#parked + 1] = directionRaw
      return true
    end,
    canHideUntilNextStep = function()
      return false
    end,
    hideUntilNextStep = function()
      hides = hides + 1
      error("a follower-less mount stages no hide", 2)
    end,
  }
  local plan = {
    kind = "surf_enter",
    slot = 0,
    withFollowMon = true,
    segments = { { direction = "south", fieldX = 2, fieldZ = 4 } },
  }
  Assert.isFalse(rig.world:advanceSurfPrelude(plan), "the jump opens the performer prelude")
  Assert.isFalse(rig.world:advanceSurfPrelude(plan), "the cry follows the jump")
  cryDoneValue = true
  Assert.isTrue(rig.world:advanceSurfPrelude(plan), "the finished cry completes without a follower")
  Assert.isNil(plan.followerHideLease, "no hideable follower stages no hide lease")
  Assert.equal(hides, 0, "a follower-less mount hides nothing")
end

-- Source Task_RockClimb with the party lead ends its cry wait the same way:
-- the follower hides parked on the player, never in place beside the wall.
function T.rock_climb_performer_parks_hidden_on_the_player()
  local map = rigMap({}, { flatPlate(0, 0, 0, 32, 32, 0) })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "east" })
  local parked, hides = {}, 0
  local lease = {}
  local effects = 0
  local rig = setup(map, player, rigAvatar("walking"), {
    cutin = {
      startCutIn = function()
        error("the performer takes no cut-in", 2)
      end,
      cutInDone = function()
        return true
      end,
      cancelCutIn = function() end,
      startFollowerJump = function() end,
      followerJumpDone = function()
        return true
      end,
      cancelFollowerJump = function() end,
      startFollowerFlash = function() end,
      followerFlashDone = function()
        return true
      end,
      cancelFollowerFlash = function() end,
      startLanding = function() end,
      landingClimbStarted = function()
        return false
      end,
      landingDone = function()
        return true
      end,
      cancelLanding = function() end,
      restoreFlyPlayer = function() end,
      startFieldEffect = function()
        effects = effects + 1
        return effects
      end,
      cancelFieldEffect = function() end,
      setFieldEffectAnchorMode = function() end,
      setFieldEffectFollowing = function() end,
    },
    cry = {
      start = function() end,
      done = function()
        return true
      end,
    },
    followingMon = {
      moveToPlayer = function(_, directionRaw)
        parked[#parked + 1] = directionRaw
        return true
      end,
      canHideUntilNextStep = function()
        return true
      end,
      hideUntilNextStep = function()
        hides = hides + 1
        return lease
      end,
      recallToPlayerForTraversal = function()
        error("the performer hides instead of recalling", 2)
      end,
    },
  })
  local plan = {
    kind = "rock_climb",
    slot = 0,
    withFollowMon = true,
    firstAliveNormal = true,
    segments = { { direction = "east", fieldX = 5, fieldZ = 3 } },
  }
  Assert.isFalse(rig.world:advanceTraversalPrelude(plan), "the performer jump opens the climb")
  Assert.isFalse(rig.world:advanceTraversalPrelude(plan), "the cry follows the finished jump")
  Assert.isTrue(rig.world:advanceTraversalPrelude(plan), "the finished cry starts the climb effects")
  Assert.deepEqual(parked, { 3 }, "the follower parks on the east-facing player first")
  Assert.equal(hides, 1, "the parked follower hides until the first hop commits")
end

function T.climb_descends_to_a_lower_landing()
  -- Descending a climb wall from the top: the wall at (5,3) rides the
  -- upper plate at height 2 while the landing at (4,3) is the base
  -- ground at height 0.
  local behaviorAt = { ["5:3"] = 76 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 32, 32, 0),
    flatPlate(1, 5, 3, 7, 4, 2),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 6, fieldZ = 3, surfaceId = 1, facing = "west" })
  local rig = setup(map, player, rigAvatar("walking"))
  local plan = rig.world:planTraversal({ move = "rock_climb" })
  Assert.equal(plan.kind, "rock_climb")
  Assert.equal(#plan.segments, 2)
  Assert.equal(plan.segments[2].fieldX, 4)
  Assert.equal(plan.segments[2].worldY, 0)
end

function T.climb_traverses_a_wall_face_with_no_walkable_plate()
  -- A vertical wall face may have collision behavior but no walkable plate
  -- covering its center (a hole between ramp plates, as in Mt Mortar's
  -- climb faces). The climb keeps the previous surface at its height
  -- through the hole instead of refusing.
  local behaviorAt = { ["5:3"] = 76, ["6:3"] = 76 }
  local map = rigMap(behaviorAt, {
    flatPlate(0, 0, 0, 6, 32, 0),
    flatPlate(1, 7, 3, 8, 4, 2),
  })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "east" })
  local rig = setup(map, player, rigAvatar("walking"))
  local plan = rig.world:planTraversal({ move = "rock_climb" })
  Assert.equal(plan.kind, "rock_climb")
  Assert.equal(#plan.segments, 3)
  Assert.equal(plan.segments[2].fieldX, 6)
  Assert.equal(plan.segments[2].surfaceId, 0)
  Assert.equal(plan.segments[2].worldY, 0)
  Assert.equal(plan.segments[3].fieldX, 7)
  Assert.equal(plan.segments[3].worldY, 2)
  Assert.equal(segmentTicks(rig, plan, 1), 8)
  Assert.equal(segmentTicks(rig, plan, 2), 4)
  Assert.equal(segmentTicks(rig, plan, 3), 8)
end

function T.climb_refuses_mismatched_orientation()
  local behaviorAt = { ["4:2"] = 75 }
  local map = rigMap(behaviorAt, { flatPlate(0, 0, 0, 32, 32, 0) })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 3, surfaceId = 0, facing = "north" })
  local rig = setup(map, player, rigAvatar("walking"))
  -- An east/west wall never admits a northward climb.
  behaviorAt["4:2"] = 76
  local plan = rig.world:planTraversal({ move = "rock_climb" })
  Assert.equal(plan.kind, "not_here")
end

function T.unreadable_tiles_refuse_as_unprepared_connections()
  local rig = shoreRig()
  rig.map.collision.containsLocal = function(_, _, z)
    return z <= 3
  end
  local plan = rig.world:planTraversal({ move = "surf" })
  Assert.equal(plan.kind, "not_here")
  Assert.equal(plan.reason, "connection_unprepared")
end

function T.segment_validation_rechecks_map_identity_and_occupancy()
  local rig = shoreRig()
  local plan = rig.world:planTraversal({ move = "surf" })
  Assert.equal(plan.kind, "surf_enter")
  local runtimePlan = {
    kind = "surf_enter",
    mapId = 61,
    segments = plan.segments,
    segmentIndex = 0,
  }
  Assert.isNil(rig.world:validateTraversalSegment(runtimePlan))
end

-- Source Task_PushBoulder: the boulder walks one slow tile while the player
-- walks on the spot facing it (no tile move), with the push effect at start.
function T.push_walks_the_boulder_while_the_real_player_stays_on_its_tile()
  local map = rigMap({}, { flatPlate(0, 0, 0, 32, 32, 0) })
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 4, surfaceId = 0, facing = "south" })
  local rig = setup(map, player, rigAvatar("walking"))
  local plan = {
    kind = "push_strength",
    mapId = 61,
    target = { actorId = "map:61:object:2", obstacleKind = "strength_boulder", mapId = 61 },
    direction = "south",
    phase = "begin",
    committed = false,
  }
  rig.world:beginPush(plan)
  Assert.equal(#rig.actorActions, 1)
  Assert.equal(rig.actorActions[1].action.action, "walk")
  Assert.equal(rig.actorActions[1].action.speed, "slow")
  Assert.deepEqual(rig.sounds, { "SEQ_SE_DP_UG_023" })
  Assert.isTrue(player:isScriptedMoving(), "the player animates")
  local startZ = player.worldZ
  for _ = 1, 40 do
    if rig.world:advancePush(plan) then
      break
    end
    Assert.equal(player.worldZ, startZ, "the player never leaves its tile while pushing")
  end
  rig.world:commitPush(plan)
  Assert.equal(player.fieldX, 4)
  Assert.equal(player.fieldZ, 4)
  Assert.isFalse(player:isScriptedMoving())
end

return { tests = T }
