-- Production-composed ladder transition presentation: the real world-swap
-- coordinator, transition, player, avatar state, and player visual agree on
-- the ladder sprite and climb clip through both vertical directions, the
-- profile-8 preview arrival, and a failed destination abort.

local Assert = require("tests.support.Assert")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldPlayerAvatarState = require("libs.hgss.src.actors.FieldPlayerAvatarState")
local FieldPlayerVisual = require("libs.hgss.src.actors.FieldPlayerVisual")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldTransitionProfile = require("libs.hgss.src.transition.FieldTransitionProfile")
local FieldRuntimeFixture = require("tests.support.FieldRuntimeFixture")
local FieldWorldSwapCoordinator = require("game.hgss.src.field.FieldWorldSwapCoordinator")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

local WALKING_SPRITE = 1000
local LADDER_SPRITE = 1009
local VISUAL_STATES = {
  walking = WALKING_SPRITE,
  cycling = 1001,
  surfing = 1002,
  watering = 1003,
  fishing = 1004,
  poketch = 1005,
  saving = 1006,
  heal = 1007,
  ladder = LADDER_SPRITE,
  rocket = 1010,
  rocket_heal = 1011,
  pokeathlon = 1012,
  apricorn_shake = 1013,
  rocket_saving = 1014,
}

local function surfPresentation()
  local offsets = { x = 0, y = 0, z = 0 }
  return {
    initialPlayerOffset = offsets,
    playerBaseOffset = offsets,
    attachmentBaseOffset = offsets,
    oscillator = { initialY = 0, minY = -1, maxY = 1, stepY = 0.5 },
    yawDegrees = { north = 0, south = 180, west = 90, east = 270 },
  }
end

local function avatarState()
  return FieldPlayerAvatarState.new({
    capability = { id = "hero", gender = 0, states = VISUAL_STATES },
    surfPresentation = surfPresentation(),
    initialState = "walking",
  })
end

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
    },
  })
end

local function runtimeMap(mapId, environment)
  return {
    mapId = mapId,
    mapSymbol = "MAP_TEST_" .. mapId,
    mapSection = "test",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    coordinateOrigin = { x = 0, z = 0 },
    scene = {},
    fieldData = {
      events = { objects = {}, background = {}, warps = {}, coordinates = {} },
      transitionEnvironment = environment or "building",
      fieldUse = { bikeAllowed = true },
    },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
      end,
      getLocal = function()
        return { blocked = false, behavior = 0 }
      end,
    },
    terrain = terrain(),
    terrainDependencyHash = "test-terrain",
    fieldRegion = {},
    cameraType = 0,
    mapProps = {},
    release = function() end,
    updateAnimated = function() end,
  }
end

local function cameraProfile()
  return {
    projectionType = "perspective",
    distanceTiles = 10,
    angleXRaw = 0,
    angleYRaw = 0,
    halfFovRadians = 0.5,
    fullVerticalFovRadians = 1.0,
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
end

local function makeRig(options)
  local sourceMap = runtimeMap(61, options.sourceEnvironment)
  local destinationMap = runtimeMap(60, "building")
  local avatar = avatarState()
  local player = FieldPlayer.new({
    currentMap = sourceMap,
    fieldX = 6,
    fieldZ = options.sourceZ or 16,
    surfaceId = 0,
    facing = options.sourceFacing,
  })
  local visual = FieldPlayerVisual.new({
    player = player,
    spriteId = avatar:currentSpriteId(),
    playerAvatar = avatar,
  })
  local manifest = { previewByMapId = {} }
  if options.preview then
    manifest.previewByMapId[destinationMap.mapId] = {
      [0] = "preview.60.0",
      [1] = "preview.60.1",
      [2] = "preview.60.2",
      [3] = "preview.60.3",
    }
  end
  local warpCalls = 0
  local runtime
  runtime = {
    overworld = {
      phase = function()
        return "present"
      end,
    },
    screenFade = {
      isOpaque = function()
        return false
      end,
    },
    transition = { fadeAlpha = 0, coveredSwap = false },
    mapLoader = {
      requestWarp = function()
        warpCalls = warpCalls + 1
        if options.failRequestWarp and warpCalls > 1 then
          error("destination warp unavailable", 0)
        end
        return true
      end,
    },
    audio = {
      beginWarp = function() end,
      play = function() end,
      stop = function() end,
      enterMap = function() end,
      syncTraversalMusic = function() end,
    },
    scriptHosts = {},
    cameraProfiles = { [0] = cameraProfile() },
    configureCameraProjection = function() end,
    playerAvatar = avatar,
    playerVisual = visual,
    player = player,
    runtimeMap = sourceMap,
    session = {
      beginMapEntry = function() end,
    },
    zoneController = {},
    fieldTerrainEffectController = {
      clear = function() end,
    },
    fieldReflections = {
      clear = function() end,
    },
    scripts = {
      onMapSwap = function() end,
    },
    resetEncounterStepCounters = function() end,
    residency = {
      prepareTransition = function()
        return {}
      end,
      commitTransition = function() end,
      discardTransition = function() end,
    },
    fieldEntryManifest = manifest,
    localClock = {
      nowLocal = function()
        return { hour = 12 }
      end,
    },
    mapNameBanner = nil,
    followingMon = nil,
    followingMonTransition = nil,
    fieldTravel = nil,
  }
  runtime.applyAvatarTransitions = FieldRuntime.applyAvatarTransitions
  function runtime:_playerOccupantAt()
    return nil
  end
  function runtime:publishRoamerTransition() end
  FieldRuntimeFixture.withSwapPresentationNoops(runtime)

  local coordinator = FieldWorldSwapCoordinator.new(runtime)
  local transition = coordinator:createTransition(runtime, function()
    return nil
  end, function()
    return nil
  end, function()
    return {
      destinationMap = destinationMap,
      destinationWarp = { x = 6, z = 16 },
      fieldX = 6,
      fieldZ = 16,
      surfaceId = 0,
      worldY = 0,
      suppression = {},
    }
  end)
  runtime.transition = transition
  transition.player = player
  return {
    runtime = runtime,
    transition = transition,
    avatar = avatar,
    sourceMap = sourceMap,
    destinationMap = destinationMap,
    sourcePlayer = player,
  }
end

local function startLadder(rig, profile)
  rig.transition:start(rig.sourceMap, {
    kind = profile == FieldTransitionProfile.LADDER and "directional" or "generic",
    warp = { index = 0, x = 6, z = 15, destinationMapId = 60, destinationWarpId = 0 },
    transition = FieldTransitionProfile.fixed(profile),
  }, rig.runtime.player.facing)
end

local function drive(rig, onTick)
  local transition = rig.transition
  local ticks = 0
  while transition.phase ~= "idle" and transition.phase ~= "error" and ticks < 800 do
    ticks = ticks + 1
    local runtime = rig.runtime
    local locomotionAtTickStart = runtime.player:presentationState().locomotionActive
    local playerAdvanced = transition:updateFixed()
    if transition.locked or transition.completed then
      if playerAdvanced or rig.avatar:visualState() == "ladder" then
        runtime.playerVisual:updateFixed(locomotionAtTickStart)
      end
    end
    transition:updateSourceFrame()
    if onTick ~= nil then
      onTick(ticks)
    end
  end
  return ticks
end

local function near(actual, expected, label)
  Assert.near(actual, expected, 1e-9, label)
end

local function transitionPreviewStage(rig, stage)
  local status = rig.transition:presentationStatus()
  return status.preview ~= nil and status.preview.stage == stage
end

function T.ladder_up_plays_the_ladder_clip_and_arrives_from_below_the_floor()
  local rig = makeRig({ sourceFacing = "south", sourceZ = 15 })
  local startY, startZ = rig.sourcePlayer.worldY, rig.sourcePlayer.worldZ
  startLadder(rig, FieldTransitionProfile.LADDER)

  Assert.equal(rig.avatar:visualState(), "ladder", "the source exit switches the avatar to its ladder state")
  Assert.equal(rig.runtime.playerVisual.spriteId, LADDER_SPRITE, "the player visual shows the ladder graphic")

  local transition = rig.transition
  local sourceMotionDone = false
  local sawSwap = false
  local destinationMidY = nil
  local restoredAt = nil
  drive(rig, function(ticks)
    local runtime = rig.runtime
    local player = runtime.player
    if not sourceMotionDone and runtime.transition.phase == "load_destination" then
      near(player.worldY, startY + 0.5, "the south-facing ladder exit rises half a tile")
      near(player.worldZ, startZ - 1.5, "the south-facing ladder exit shifts one and a half tiles north")
      sourceMotionDone = true
    end
    if not sawSwap and player ~= rig.sourcePlayer then
      sawSwap = true
      near(player.worldY, -2, "the destination placement starts two tiles below the anchor")
      Assert.equal(player.facing, "north", "the destination placement faces north")
      Assert.equal(rig.avatar:visualState(), "ladder", "the destination keeps the ladder state")
      Assert.equal(runtime.playerVisual.spriteId, LADDER_SPRITE, "the destination keeps the ladder graphic")
      Assert.equal(runtime.playerVisual:status().pose, "walk", "the ladder clip runs during the vertical return")
    end
    if sawSwap and destinationMidY == nil and transition.phase == "fade_in" then
      if player.worldY > -2 and player.worldY < 0 then
        destinationMidY = player.worldY
      end
    end
    if sawSwap and restoredAt == nil and rig.avatar:visualState() == "walking" then
      restoredAt = {
        ticks = ticks,
        motion = player.motion,
        facing = player.facing,
        spriteId = runtime.playerVisual.spriteId,
        worldY = player.worldY,
      }
    end
  end)

  Assert.equal(rig.transition.phase, "idle", "the ladder ascent completes")
  Assert.isTrue(sourceMotionDone, "the source ladder motion completed before the fade")
  Assert.isTrue(sawSwap, "the destination was committed")
  Assert.notNil(destinationMidY, "the destination rises continuously from below the floor")
  Assert.isTrue(destinationMidY > -2 and destinationMidY < 0, "the vertical return interpolates before the anchor")
  Assert.notNil(restoredAt, "the arrival restores the walking avatar")
  Assert.equal(restoredAt.spriteId, WALKING_SPRITE, "the restored avatar shows the walking graphic")
  Assert.equal(restoredAt.motion, "walking", "walking is restored before the destination step-off")
  near(restoredAt.worldY, 0, "the step-off begins at the destination anchor height")
  local player = rig.runtime.player
  Assert.equal(player.fieldX, 6)
  Assert.equal(player.fieldZ, 15, "the ascent steps north off the ladder anchor")
  Assert.equal(player.facing, "north")
  Assert.equal(player.motion, "idle")
  Assert.equal(rig.avatar:visualState(), "walking")
  Assert.equal(rig.runtime.playerVisual.spriteId, WALKING_SPRITE)
end

function T.ladder_down_plays_the_ladder_clip_and_arrives_from_above_the_floor()
  local rig = makeRig({ sourceFacing = "south", sourceZ = 16 })
  local startY = rig.sourcePlayer.worldY
  startLadder(rig, FieldTransitionProfile.LADDER_DOWN)

  Assert.equal(rig.avatar:visualState(), "ladder", "the source descent switches to the ladder avatar")
  Assert.equal(rig.runtime.playerVisual.spriteId, LADDER_SPRITE)
  Assert.equal(rig.runtime.player.facing, "north", "the source descent faces north before sinking")

  local transition = rig.transition
  local sourceMotionDone = false
  local sawSwap = false
  local destinationMidY = nil
  local restoredAt = nil
  drive(rig, function()
    local runtime = rig.runtime
    local player = runtime.player
    if not sourceMotionDone and runtime.transition.phase == "load_destination" then
      near(player.worldY, startY - 2, "the ladder descent sinks two tiles before the fade")
      sourceMotionDone = true
    end
    if not sawSwap and player ~= rig.sourcePlayer then
      sawSwap = true
      near(player.worldY, 2, "the destination placement starts two tiles above the anchor")
      Assert.equal(player.facing, "north", "the descending placement faces north before the return")
      Assert.equal(rig.avatar:visualState(), "ladder")
      Assert.equal(runtime.playerVisual.spriteId, LADDER_SPRITE)
      Assert.equal(runtime.playerVisual:status().pose, "walk")
    end
    if sawSwap and destinationMidY == nil and transition.phase == "fade_in" then
      if player.worldY > 0 and player.worldY < 2 then
        destinationMidY = player.worldY
      end
    end
    if sawSwap and restoredAt == nil and rig.avatar:visualState() == "walking" then
      restoredAt = {
        motion = player.motion,
        facing = player.facing,
        spriteId = runtime.playerVisual.spriteId,
        worldY = player.worldY,
      }
    end
  end)

  Assert.isTrue(sourceMotionDone, "the source descent motion completed before the fade")
  Assert.isTrue(sawSwap)
  Assert.notNil(destinationMidY, "the destination descends continuously from above the floor")
  Assert.isTrue(destinationMidY > 0 and destinationMidY < 2)
  Assert.notNil(restoredAt)
  Assert.equal(restoredAt.spriteId, WALKING_SPRITE)
  Assert.equal(restoredAt.motion, "walking")
  Assert.equal(restoredAt.facing, "south", "the step-off turns south")
  near(restoredAt.worldY, 0)
  local player = rig.runtime.player
  Assert.equal(player.fieldX, 6)
  Assert.equal(player.fieldZ, 17, "the descent steps south off the ladder anchor")
  Assert.equal(player.facing, "south")
  Assert.equal(player.motion, "idle")
  Assert.equal(rig.avatar:visualState(), "walking")
end

function T.ladder_down_preview_keeps_the_ladder_clip_through_its_vertical_descent_and_restores_walking()
  local rig = makeRig({ sourceFacing = "south", sourceZ = 16, sourceEnvironment = "outdoors", preview = true })
  startLadder(rig, FieldTransitionProfile.LADDER_DOWN)

  local transition = rig.transition
  local sawSwap = false
  local sawPreview = false
  local sawLadderDescent = false
  local sawWalk = false
  local previewWorldY = nil
  drive(rig, function()
    local runtime = rig.runtime
    local player = runtime.player
    if not sawSwap and player ~= rig.sourcePlayer then
      sawSwap = true
      near(player.worldY, 2, "the preview destination starts above the floor")
      Assert.equal(player.facing, "north", "the preview placement faces north before the descent")
      Assert.equal(rig.avatar:visualState(), "ladder")
      Assert.equal(runtime.playerVisual.spriteId, LADDER_SPRITE)
    end
    if transitionPreviewStage(rig, "blend_out") then
      sawPreview = true
      if previewWorldY == nil then
        previewWorldY = player.worldY
      end
      if player.motion == "transition" then
        sawLadderDescent = true
        Assert.equal(rig.avatar:visualState(), "ladder", "the preview descent keeps the ladder avatar")
        Assert.equal(runtime.playerVisual.spriteId, LADDER_SPRITE, "the preview descent keeps the ladder graphic")
      end
    end
    if sawPreview and not sawWalk and rig.avatar:visualState() == "walking" then
      sawWalk = true
      Assert.equal(runtime.playerVisual.spriteId, WALKING_SPRITE)
      Assert.equal(player.facing, "south", "the preview arrival turns south once")
      near(player.worldY, 0, "the preview descent reaches the floor anchor")
    end
  end)

  Assert.equal(rig.transition.phase, "idle")
  Assert.isTrue(sawSwap)
  Assert.isTrue(sawPreview)
  Assert.isTrue(sawLadderDescent, "the preview descent runs through the ladder motion")
  Assert.isTrue(sawWalk)
  near(previewWorldY, 2, "the preview descent begins at the placed offset")
  local player = rig.runtime.player
  Assert.equal(player.fieldZ, 16, "the preview arrival does not take the generic destination step")
  Assert.equal(player.facing, "south")
  Assert.equal(rig.avatar:visualState(), "walking")
end

function T.ladder_up_preview_replaces_the_enter_routine_without_leaving_the_ladder_avatar_or_floor_offset()
  local rig = makeRig({ sourceFacing = "north", sourceZ = 15, sourceEnvironment = "outdoors", preview = true })
  local transition = rig.transition
  startLadder(rig, FieldTransitionProfile.LADDER)
  local sawPreview = false
  local sawCommit = false
  drive(rig, function()
    local status = transition:presentationStatus()
    if status.preview ~= nil then
      sawPreview = true
    end
    if not sawCommit and rig.runtime.player ~= rig.sourcePlayer then
      sawCommit = true
      near(rig.runtime.player.worldY, 0, "the ladder-up preview collapses onto the floor anchor")
    end
  end)
  Assert.equal(transition.phase, "idle")
  Assert.isTrue(sawCommit)
  Assert.isTrue(sawPreview)
  Assert.equal(rig.runtime.player.fieldZ, 16, "the preview arrival takes no generic destination step")
  Assert.equal(rig.runtime.player.facing, "north")
  Assert.equal(rig.avatar:visualState(), "walking", "the preview completion restores walking from the ladder state")
  Assert.equal(rig.runtime.playerVisual.spriteId, WALKING_SPRITE)
  near(rig.runtime.player.worldY, 0, "the ladder-up preview stays on the floor anchor")
end

function T.aborted_ladder_destination_restores_the_durable_avatar()
  local rig = makeRig({ sourceFacing = "north", sourceZ = 16, failRequestWarp = true })
  startLadder(rig, FieldTransitionProfile.LADDER)
  Assert.equal(rig.avatar:visualState(), "ladder", "the exit already changed the live avatar")
  drive(rig)

  Assert.notNil(rig.transition.error, "the destination request failure aborts the transition")
  Assert.equal(rig.transition.phase, "idle")
  Assert.equal(rig.avatar:visualState(), "walking", "the aborted transition restores the durable avatar state")
  Assert.equal(rig.runtime.playerVisual.spriteId, WALKING_SPRITE, "the aborted transition restores the walking graphic")
end

return { tests = T }
