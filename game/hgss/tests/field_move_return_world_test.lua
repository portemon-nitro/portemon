-- Return-warp adaptation over the borrowed maps service: Dig resolves
-- the recorded special spawn, Teleport resolves
-- the recorded heal spawn through the injected cited landing
-- destinations (unknown keys fail loudly, never a guess), warps start
-- exactly once with destination-local coordinates, completion and
-- failures surface through the service protocol, and nothing is owned.

local Errors = require("libs.errors.src.Errors")
local Assert = require("tests.support.Assert")
local FieldMoveWorld = require("game.hgss.src.field.FieldMoveWorld")
local FieldWarpSequence = require("libs.hgss.src.field.FieldWarpSequence")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

local T = {}

-- Structural service double for return warps: records starts with plain
-- data so assertions read recorded values, never live references.
---@class ReturnWarpsDouble
---@field origin table<string, integer>
---@field done boolean
---@field errorValue unknown
---@field started table<string, unknown>?
---@field placement fun(self: ReturnWarpsDouble, ref: unknown): { id: integer, originX: integer, originZ: integer }
---@field startWarp fun(self: ReturnWarpsDouble, target: table<string, unknown>)
---@field warpDone fun(self: ReturnWarpsDouble): boolean
---@field pendingError fun(self: ReturnWarpsDouble): unknown

local function warpsDouble()
  local calls = { start = 0 }
  local service = {
    started = nil,
    done = false,
    errorValue = nil,
    origin = { x = 600, z = 300 },
    placement = function(self, ref)
      if ref ~= "MAP_ROUTE_46" then
        Errors.raise("FIELD_MAP_UNKNOWN", "no runtime map for " .. tostring(ref), {})
      end
      return { id = 48, originX = self.origin.x, originZ = self.origin.z }
    end,
    beginFlyWarp = function(self)
      calls.fly = (calls.fly or 0) + 1
    end,
    beginTeleportWarp = function(self)
      calls.teleport = (calls.teleport or 0) + 1
    end,
    startWarp = function(self, target)
      calls.start = calls.start + 1
      self.started = target
    end,
    warpDone = function(self)
      return self.done
    end,
    pendingError = function(self)
      return self.errorValue
    end,
  } ---@type ReturnWarpsDouble
  return service, calls
end

local function worldWith(warps, spawns, travel, events)
  local function stub()
    return function() end
  end
  return FieldMoveWorld.new({
    actors = {
      getActor = stub(),
      actorsOf = stub(),
      getPosition = stub(),
      partnerId = function()
        return nil
      end,
      setFacing = stub(),
      getCollisionAt = stub(),
      beginScriptedAction = stub(),
      advanceScriptedAction = stub(),
      commitScriptedAction = stub(),
      cancelScriptedMovement = stub(),
      isScriptedMoving = stub(),
      removePresence = stub(),
      syncEventStateChanges = stub(),
    },
    events = events or { setFlag = stub(), isFlagSet = stub(), clearFlag = stub() },
    maps = {
      current = function()
        return { id = 176 }
      end,
      runtimeMap = function()
        return {}
      end,
    },
    player = {
      position = stub(),
      renderPositionInto = function(_, out)
        out.x, out.y, out.z = 0, 0, 0
        return out
      end,
      facing = stub(),
      avatarMode = function()
        return "walking"
      end,
      beginScriptedAction = stub(),
      advanceScriptedAction = stub(),
      commitScriptedAction = stub(),
      cancelScriptedMovement = stub(),
      isScriptedMoving = stub(),
      pauseTransitionAnimation = stub(),
      resumeTransitionAnimation = stub(),
      queueAvatarTransition = stub(),
      applyAvatarTransitions = stub(),
    },
    profile = { badges = {} },
    weather = { change = stub() },
    reactions = { dispatch = stub() },
    warps = warps,
    spawns = spawns,
    travel = travel,
  })
end

local function travelWith(special)
  return {
    lastHealSpawn = "SPAWN_NEW_BARK",
    specialSpawn = special,
  }
end

local function contextWith()
  return { mapId = 176 }
end

function T.plan_return_dig_resolves_the_recorded_special_spawn()
  local warps = warpsDouble()
  local world = worldWith(warps)
  local special = { map = "MAP_ROUTE_46", fieldX = 628, fieldZ = 329, warpId = -1, direction = "north" }
  local destination = world:planReturn("dig", contextWith(), travelWith(special))
  Assert.equal(destination.map, "MAP_ROUTE_46", "dig exits through the recorded map")
  Assert.equal(destination.fieldX, 628, "dig keeps destination-global record tiles")
  Assert.equal(destination.fieldZ, 329, "dig keeps destination-global record tiles")
  Assert.equal(destination.facing, "north", "dig arrives facing the recorded direction")
  Assert.isNil(destination.specialSpawnKey, "dig reads the special spawn and never rewrites it")
end

function T.plan_return_dig_without_a_special_spawn_reports_not_now()
  local warps = warpsDouble()
  local world = worldWith(warps)
  local decision = world:planReturn("dig", contextWith(), travelWith(nil))
  Assert.equal(decision.kind, "not_now", "dig with no recorded special spawn is not now, never a guess")
end

function T.plan_return_teleport_resolves_the_recorded_heal_spawn()
  local warps = warpsDouble()
  local spawns = {
    destinationFor = function(_, key)
      assert(key == "SPAWN_NEW_BARK", "resolution requests the recorded spawn")
      return { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397 }
    end,
    specialFor = function() end,
  }
  local world = worldWith(warps, spawns)
  local destination = world:planReturn("teleport", contextWith(), travelWith(nil))
  Assert.equal(destination.map, "MAP_NEW_BARK", "teleport exits through the recorded spawn map")
  Assert.equal(destination.fieldX, 695, "teleport keeps destination-global record tiles")
  Assert.equal(destination.fieldZ, 397, "teleport keeps destination-global record tiles")
  Assert.equal(destination.facing, "south", "teleport stamps the standard arrival facing")
end

function T.teleport_publishes_its_special_spawn_only_after_the_warp_commits()
  local warps = warpsDouble()
  local written = {}
  local spawns = {
    destinationFor = function()
      return { map = "MAP_ROUTE_46", fieldX = 628, fieldZ = 329 }
    end,
    specialFor = function(_, key)
      assert(key == "SPAWN_NEW_BARK", "the rewrite names the spawn teleport leaves for")
      return { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397, warpId = -1, direction = "south" }
    end,
  }
  local travel = {
    setSpecialSpawn = function(_, spawn)
      assert(warps.started ~= nil, "the rewrite follows the warp start")
      written[#written + 1] = spawn
    end,
  }
  local world = worldWith(warps, spawns, travel)
  local destination = world:planReturn("teleport", contextWith(), travelWith(nil))
  local plan = { kind = "teleport", destination = destination }
  world:beginReturnWarp(plan)
  Assert.equal(#written, 0, "a pending warp cannot publish the destination")
  world:settleWarp(plan)
  Assert.equal(#written, 1, "the special spawn is rewritten exactly once")
  Assert.equal(written[1].map, "MAP_NEW_BARK", "the rewritten record is the cited special spawn")
  Assert.equal(written[1].direction, "south", "special spawn records always face south")
end

function T.return_warp_keeps_the_follower_recall_lease_until_publication()
  local warps = warpsDouble()
  local restored = {}
  local world = worldWith(warps)
  world._followingMon = {
    restoreTraversalRecall = function(_, lease) restored[#restored + 1] = lease end,
  }
  local plan = {
    kind = "dig",
    destination = { map = "MAP_ROUTE_46", fieldX = 628, fieldZ = 329, facing = "south" },
    followerRecallLease = { id = "recall" },
  }

  world:beginReturnWarp(plan)
  Assert.notNil(plan.followerRecallLease, "submission leaves rollback ownership with the plan")
  warps.done = true
  Assert.isNil(world:returnWarpError(plan))
  world:settleWarp(plan)
  Assert.isNil(plan.followerRecallLease, "successful publication retires the rollback lease")
  world:cancelMotion(plan)
  Assert.equal(#restored, 0, "post-publication cleanup cannot restore the source follower")

  local failedWarps = warpsDouble()
  local failedRestores = {}
  local failedWorld = worldWith(failedWarps)
  failedWorld._followingMon = {
    restoreTraversalRecall = function(_, lease) failedRestores[#failedRestores + 1] = lease end,
  }
  local failedPlan = {
    kind = "dig",
    destination = { map = "MAP_ROUTE_46", fieldX = 628, fieldZ = 329, facing = "south" },
    followerRecallLease = { id = "failed-recall" },
  }
  failedWorld:beginReturnWarp(failedPlan)
  failedWarps.done = true
  failedWarps.errorValue = { kind = "destination_failed" }
  Assert.deepEqual(failedWorld:returnWarpError(failedPlan), failedWarps.errorValue)
  failedWorld:cancelMotion(failedPlan)
  Assert.equal(failedRestores[1].id, "failed-recall", "an unpublished swap restores its captured follower")
end

function T.failed_teleport_keeps_the_committed_spawn_and_avatar_mode()
  local warps = warpsDouble()
  local written, avatarTransitions = {}, {}
  local spawns = {
    destinationFor = function()
      return { map = "MAP_ROUTE_46", fieldX = 628, fieldZ = 329 }
    end,
    specialFor = function()
      return { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397, warpId = -1, direction = "south" }
    end,
  }
  local travel = {
    setSpecialSpawn = function(_, spawn)
      written[#written + 1] = spawn
    end,
  }
  local world = worldWith(warps, spawns, travel)
  world._player.avatarMode = function()
    return "surfing"
  end
  world._player.queueAvatarTransition = function(_, mode)
    avatarTransitions[#avatarTransitions + 1] = mode
  end
  local destination = world:planReturn("teleport", contextWith(), travelWith(nil))
  local plan = { kind = "teleport", destination = destination }
  world:beginReturnWarp(plan)
  warps.done = true
  warps.errorValue = { kind = "destination_failed" }
  Assert.deepEqual(world:returnWarpError(plan), warps.errorValue)
  world:cancelMotion(plan)
  Assert.equal(#written, 0, "an aborted warp leaves the committed special spawn untouched")
  Assert.deepEqual(avatarTransitions, { "walking", "surfing" }, "an aborted return restores its source avatar mode")
end

function T.synchronously_rejected_teleport_never_publishes_a_pending_warp_form()
  local warps, calls = warpsDouble()
  warps.startWarp = function()
    error("start rejected")
  end
  local spawns = {
    destinationFor = function()
      return { map = "MAP_ROUTE_46", fieldX = 628, fieldZ = 329 }
    end,
    specialFor = function()
      return { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397, warpId = -1, direction = "south" }
    end,
  }
  local travel = {
    setSpecialSpawn = function()
      error("failed warp published its spawn")
    end,
  }
  local world = worldWith(warps, spawns, travel)
  local destination = world:planReturn("teleport", contextWith(), travelWith(nil))
  local plan = { kind = "teleport", destination = destination }
  Assert.throws(function()
    world:beginReturnWarp(plan)
  end)
  Assert.isNil(calls.teleport, "a rejected start cannot leave a Teleport transition marker")
  Assert.isNil(plan.warpStarted, "a rejected start leaves the plan retryable")
  Assert.isNil(plan.specialSpawnPublished, "a rejected start leaves the durable destination untouched")
end

function T.teleport_marks_its_own_roamer_form_while_dig_stays_ordinary()
  local teleWarps, teleCalls = warpsDouble()
  local teleWorld = worldWith(teleWarps, {
    destinationFor = function()
      return {
        map = "MAP_ROUTE_46",
        fieldX = 628,
        fieldZ = 329,
        specialSpawnKey = "SPAWN_SAFARI",
      }
    end,
    specialFor = function()
      return { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397, warpId = -1, direction = "south" }
    end,
  }, { setSpecialSpawn = function() end })
  local teleDestination = teleWorld:planReturn("teleport", contextWith(), travelWith(nil))
  teleWorld:beginReturnWarp({ kind = "teleport", destination = teleDestination })
  Assert.equal(teleCalls.teleport, 1, "teleport marks its own transition form")
  Assert.isNil(teleCalls.fly, "teleport never marks the fly form")

  local flyWarps, flyCalls = warpsDouble()
  local flyWorld = worldWith(flyWarps, teleWorld._spawns, { setSpecialSpawn = function() end })
  local flyDestination = flyWorld:planFly("hg.flypoint.safari", {})
  flyWorld:beginReturnWarp({ kind = "fly", destination = flyDestination })
  Assert.equal(flyCalls.fly, 1, "Fly marks the source-specific transition form")
  Assert.isNil(flyCalls.teleport, "Fly never marks the Teleport form")
end

function T.successful_warp_settlement_clears_the_source_safari_session_flag()
  local cleared = {}
  local events = {
    setFlag = function() end,
    isFlagSet = function()
      return false
    end,
    clearFlag = function(_, flagId)
      cleared[#cleared + 1] = flagId
    end,
  }
  worldWith(nil, nil, nil, events):settleWarp({})
  Assert.deepEqual(
    cleared,
    { FieldScriptSymbols.flagsByName.FLAG_SYS_SAFARI },
    "settling a successful warp clears only the source Safari session flag"
  )
end

function T.plan_return_teleport_with_an_uncited_spawn_fails_loudly()
  local warps = warpsDouble()
  local spawns = {
    destinationFor = function(_, _)
      return nil
    end,
    specialFor = function() end,
  }
  local world = worldWith(warps, spawns)
  local ok, err = pcall(function()
    world:planReturn("teleport", contextWith(), travelWith(nil))
  end)
  Assert.isFalse(ok, "an uncited spawn must never warp somewhere convenient")
  Assert.notNil(tostring(err):find("SPAWN_NEW_BARK", 1, true), "the refusal names the spawn")
end

function T.plan_return_teleport_without_destinations_is_a_programming_error()
  local warps = warpsDouble()
  local world = worldWith(warps, nil)
  local ok = pcall(function()
    world:planReturn("teleport", contextWith(), travelWith(nil))
  end)
  Assert.isFalse(ok, "teleport without destinations must fail loudly, never guess")
end

function T.begin_starts_the_warp_exactly_once_with_local_coordinates()
  local warps = warpsDouble()
  local world = worldWith(warps)
  local special = { map = "MAP_ROUTE_46", fieldX = 628, fieldZ = 329, warpId = -1, direction = "south" }
  local destination = world:planReturn("dig", contextWith(), travelWith(special))
  local plan = { kind = "dig", destination = destination }
  world:beginReturnWarp(plan)
  local started = assert(warps.started, "the warp must start")
  Assert.equal(started.map, "MAP_ROUTE_46", "the warp targets the recorded map")
  Assert.equal(started.fieldX, 28, "the warp carries destination-local tiles")
  Assert.isTrue(plan.warpStarted, "the plan records its single start")
  local ok = pcall(function()
    world:beginReturnWarp(plan)
  end)
  Assert.isFalse(ok, "a second start must not silently re-warp")
  local restated = assert(warps.started, "the single start persists")
  Assert.isTrue(restated.map == "MAP_ROUTE_46", "no duplicate start reaches the service")
end

function T.done_and_error_read_the_service_protocol()
  local warps = warpsDouble()
  local world = worldWith(warps)
  local plan = { kind = "dig", destination = { map = "M", warp = 0, fieldX = 1, fieldZ = 2, facing = "south" } }
  Assert.isFalse(world:returnWarpDone(plan), "an unfinished warp is not done")
  Assert.isNil(world:returnWarpError(plan), "no error surfaces before completion")
  warps.done = true
  Assert.isTrue(world:returnWarpDone(plan), "a finished warp reports done")
  warps.errorValue = { kind = "stale" }
  Assert.deepEqual(world:returnWarpError(plan), { kind = "stale" }, "service failures surface verbatim")
end

function T.unresolvable_destination_refuses_with_the_service_code()
  local warps = warpsDouble()
  local world = worldWith(warps)
  local plan = {
    kind = "dig",
    destination = { map = "MAP_NOWHERE", warp = 0, fieldX = 1, fieldZ = 2, facing = "south" },
  }
  local ok, err = pcall(function()
    world:beginReturnWarp(plan)
  end)
  Assert.isFalse(ok, "an unresolvable destination must not start")
  Assert.isTrue(Errors.is(err), "resolution failure stays a structured error")
  ---@cast err Errors.Error
  Assert.equal(err.code, "SCRIPT_INVALID_REFERENCE", "unknown maps refuse with the service code")
  Assert.isFalse(plan.warpStarted == true, "a refused start marks nothing")
end

function T.unknown_moves_and_malformed_travel_fail_loudly()
  local warps = warpsDouble()
  local world = worldWith(warps)
  local ok = pcall(function()
    world:planReturn("cut", contextWith(), travelWith(nil))
  end)
  Assert.isFalse(ok, "return planning accepts only dig and teleport")
  local bad = pcall(function()
    world:planReturn("dig", contextWith(), {})
  end)
  Assert.isFalse(bad, "return planning requires a travel record")
end

-- Fly presentation doubles: the live camera for the landing zoom, the
-- script screen-fade owner for the warp covers, the lead cry, and the
-- cut-in/landing presenter for its admitted visual resources.
local function cameraDouble()
  local camera = { distance = 10, sets = {} }
  function camera:distanceTiles()
    return self.distance
  end
  function camera:setDistanceTiles(tiles)
    self.distance = tiles
    self.sets[#self.sets + 1] = tiles
  end
  return camera
end

local function screenDouble()
  local screen = { lease = 0, doneValue = false, cleared = {} }
  function screen:startFade(_)
    self.lease = self.lease + 1
    self.doneValue = false
    return self.lease
  end
  function screen:fadeDone()
    return self.doneValue
  end
  function screen:clearIfCurrent(lease)
    self.cleared[#self.cleared + 1] = lease
  end
  return screen
end

local function cryDouble()
  return {
    started = 0,
    doneValue = true,
    start = function(self, slot)
      self.started = self.started + 1
      self.slot = slot
    end,
    done = function(self)
      return self.doneValue
    end,
  }
end

local function cutinDouble()
  local cutin = {
    starts = {},
    landings = 0,
    bannerDoneValue = false,
    climbedValue = false,
    landingDoneValue = false,
    followerFlashDoneValue = true,
    followerJumpDoneValue = true,
    cancels = {},
  }
  function cutin:startCutIn(args)
    self.starts[#self.starts + 1] = args
  end
  function cutin:cutInDone()
    return self.bannerDoneValue
  end
  function cutin:takeFlyFadeLease()
    return nil
  end
  function cutin:cancelCutIn()
    self.cancels[#self.cancels + 1] = "cutin"
  end
  function cutin:startFollowerFlash()
    self.followerFlashDoneValue = false
  end
  function cutin:followerFlashDone()
    return self.followerFlashDoneValue
  end
  function cutin:cancelFollowerFlash()
    self.cancels[#self.cancels + 1] = "follower_flash"
  end
  function cutin:startFollowerJump(repeats)
    self.followerJumpRepeats = repeats
    self.followerJumpDoneValue = false
  end
  function cutin:followerJumpDone()
    return self.followerJumpDoneValue
  end
  function cutin:cancelFollowerJump()
    self.cancels[#self.cancels + 1] = "follower_jump"
  end
  function cutin:startLanding()
    self.landings = self.landings + 1
  end
  function cutin:landingClimbStarted()
    return self.climbedValue
  end
  function cutin:landingDone()
    return self.landingDoneValue
  end
  function cutin:cancelLanding()
    self.cancels[#self.cancels + 1] = "landing"
  end
  function cutin:startFieldEffect()
    return 1
  end
  function cutin:cancelFieldEffect() end
  function cutin:setFieldEffectAnchorMode() end
  function cutin:setFieldEffectFollowing() end
  function cutin:restoreFlyPlayer() end
  return cutin
end

local function flyWorldWith(overrides)
  overrides = overrides or {}
  local function stub()
    return function() end
  end
  local camera = cameraDouble()
  local screen = screenDouble()
  local cry = cryDouble()
  return FieldMoveWorld.new({
    actors = {
      getActor = stub(),
      actorsOf = stub(),
      getPosition = stub(),
      partnerId = function()
        return nil
      end,
      getCollisionAt = stub(),
      beginScriptedAction = stub(),
      advanceScriptedAction = stub(),
      commitScriptedAction = stub(),
      cancelScriptedMovement = stub(),
      isScriptedMoving = stub(),
      removePresence = stub(),
      syncEventStateChanges = stub(),
    },
    events = { setFlag = stub(), isFlagSet = stub() },
    maps = {
      current = function()
        return {}
      end,
      runtimeMap = function()
        return {}
      end,
    },
    player = {
      position = stub(),
      renderPositionInto = function(_, out)
        out.x, out.y, out.z = 0, 0, 0
        return out
      end,
      facing = stub(),
      avatarMode = function()
        return "walking"
      end,
      beginScriptedAction = stub(),
      advanceScriptedAction = stub(),
      commitScriptedAction = stub(),
      cancelScriptedMovement = stub(),
      isScriptedMoving = stub(),
      pauseTransitionAnimation = stub(),
      resumeTransitionAnimation = stub(),
      queueAvatarTransition = stub(),
      applyAvatarTransitions = stub(),
    },
    profile = { badges = {} },
    weather = { change = stub() },
    reactions = { dispatch = stub() },
    camera = function()
      return camera
    end,
    screen = screen,
    cry = cry,
    audio = overrides.audio,
    party = overrides.party or {
      knowsMove = stub(),
      leadSlot = function()
        return 0
      end,
      slotWithMove = function()
        return 0
      end,
      cheerFollower = stub(),
      leadHasType = function()
        return false
      end,
    },
    cutin = overrides.cutin,
    followingMon = overrides.followingMon or {
      isMovementSettled = function()
        return true
      end,
      isVisible = function()
        return true
      end,
      partnerActorId = function()
        return "partner"
      end,
      recallToPlayer = stub(),
    },
  }),
    camera,
    screen,
    cry
end

local function flyPlan(slot)
  return {
    kind = "fly",
    withFollowMon = true,
    sequence = FieldWarpSequence.new("fly", { withFollowMon = true }),
    slot = slot or 0,
  }
end

local function driveDeparture(world, plan, screen, limit)
  local bound = limit or 40
  if type(screen) == "number" then
    bound = screen
    screen = nil
  end
  for _ = 1, bound do
    local result = world:stepWarpDeparture(plan)
    if result ~= "running" then
      return result
    end
    if plan.withFollowMon and world._cutin ~= nil and world._cutin.followerJumpRepeats ~= nil then
      world._cutin.followerJumpDoneValue = true
    end
    -- The screen cover completes only after its fade starts: starting the
    -- cover resets the completion flag, so a flag set before the start
    -- never settles. Mark completion after each running tick so the cover
    -- started on that tick completes on the next one.
    if screen ~= nil then
      screen.doneValue = true
    end
  end
  error("fly departure never settled", 0)
end

function T.fly_departure_hands_the_semantic_request_to_its_presenter_before_the_white_cover()
  local cutin = cutinDouble()
  local party = {
    knowsMove = function()
      return true
    end,
    leadSlot = function()
      return 0
    end,
    slotWithMove = function()
      return 0
    end,
    leadHasType = function(_, typeKey)
      return typeKey == "flying"
    end,
    cheerFollower = function(_, typeKey)
      Assert.equal(typeKey, "flying", "Fly cheers only a Flying-type lead")
    end,
  }
  local world, _, screen, cry = flyWorldWith({ cutin = cutin, party = party })
  local plan = flyPlan(2)
  Assert.equal(world:stepWarpDeparture(plan), "running")
  Assert.equal(cry.started, 0, "the follower jump precedes the departure cry")
  Assert.equal(world:stepWarpDeparture(plan), "running")
  Assert.equal(cutin.followerJumpRepeats, 2, "a Flying-type lead performs the double jump")
  cutin.followerJumpDoneValue = true
  Assert.equal(world:stepWarpDeparture(plan), "running")
  Assert.equal(cry.started, 1, "the departure cries after the follower jump")
  Assert.equal(cry.slot, 2, "the cry names the plan slot")
  for _ = 1, 40 do
    if #cutin.starts > 0 then
      break
    end
    Assert.equal(world:stepWarpDeparture(plan), "running")
  end
  Assert.equal(#cutin.starts, 1, "the cry hands off to the cut-in presenter")
  Assert.equal(cutin.starts[1].slot, 2, "the cut-in names the departing slot")
  Assert.equal(cutin.starts[1].variant, "fly_with_follower", "the cut-in selects the follower Fly variant")
  Assert.equal(world:stepWarpDeparture(plan), "running", "an unfinished cut-in holds the departure")
  cutin.bannerDoneValue = true
  Assert.equal(world:stepWarpDeparture(plan), "running", "the finished cut-in starts the cover")
  screen.doneValue = true
  Assert.equal(driveDeparture(world, plan), "warp", "the covered screen releases the warp")
end

function T.fly_solo_departure_uses_the_ordinary_presenter_variant_without_a_cry()
  local cutin = cutinDouble()
  local world, _, _, cry = flyWorldWith({ cutin = cutin })
  local plan = { kind = "fly", sequence = FieldWarpSequence.new("fly"), slot = 2 }
  Assert.equal(world:stepWarpDeparture(plan), "running")
  Assert.equal(cry.started, 0, "the solo branch has no follower prelude cry")
  Assert.equal(#cutin.starts, 0, "the solo branch performs the player movement first")
  for _ = 1, 40 do
    if #cutin.starts > 0 then
      break
    end
    Assert.equal(world:stepWarpDeparture(plan), "running")
  end
  Assert.equal(#cutin.starts, 1, "the solo branch starts its cut-in immediately")
  Assert.equal(cutin.starts[1].variant, "fly", "the ordinary Fly cut-in has its own variant")
end

function T.fly_runs_the_source_south_walk_in_place_before_the_cut_in()
  local cutin = cutinDouble()
  local world = flyWorldWith({ cutin = cutin })
  local plan = flyPlan()
  local events = {}
  local progress = 0
  local duration = 0
  local moving = false
  world._player.pauseTransitionAnimation = function()
    events[#events + 1] = "pause"
  end
  world._player.resumeTransitionAnimation = function()
    events[#events + 1] = "resume"
  end
  world._player.beginScriptedAction = function(_, action)
    events[#events + 1] = "begin"
    Assert.deepEqual(action, { action = "walk_in_place", direction = "south", speed = "normal" })
    moving = true
  end
  world._player.advanceScriptedAction = function(_, nextProgress, actionDuration)
    progress, duration = nextProgress, actionDuration
    if progress >= duration then
      moving = false
    end
  end
  world._player.isScriptedMoving = function()
    return moving
  end
  world._player.commitScriptedAction = function()
    events[#events + 1] = "commit"
  end
  world:stepWarpDeparture(plan)
  world:stepWarpDeparture(plan)
  cutin.followerJumpDoneValue = true
  world:stepWarpDeparture(plan)
  for _ = 1, 40 do
    world:stepWarpDeparture(plan)
    if plan.sequence.step == "cutin" then
      break
    end
  end
  Assert.deepEqual(events, { "pause", "begin", "commit", "resume" })
  Assert.isTrue(progress >= duration, "Fly waits for the normal south-facing movement to settle")
end

function T.warp_field_move_fails_when_its_required_cut_in_presenter_is_missing()
  local world = flyWorldWith()
  local plan = {
    kind = "dig",
    withFollowMon = false,
    sequence = FieldWarpSequence.new("dig"),
  }
  local ok, failure = pcall(function()
    world:stepWarpDeparture(plan)
  end)
  Assert.isFalse(ok, "a field warp cannot silently skip its required cut-in")
  Assert.isTrue(tostring(failure):find("live presenter", 1, true) ~= nil, "the missing presenter is diagnosable")
end

function T.dig_recalls_the_follower_after_its_move_user_cut_in()
  local cutin = cutinDouble()
  local recalls = 0
  local restores = 0
  local lease = {}
  local world = flyWorldWith({
    cutin = cutin,
    followingMon = {
      recallToPlayerForTraversal = function()
        recalls = recalls + 1
        return lease
      end,
      restoreTraversalRecall = function(_, recalled)
        Assert.equal(recalled, lease)
        restores = restores + 1
      end,
    },
  })
  local plan = { kind = "dig", withFollowMon = false, sequence = FieldWarpSequence.new("dig"), slot = 0 }
  Assert.equal(world:stepWarpDeparture(plan), "running")
  Assert.equal(cutin.starts[1].slot, 0, "the solo Dig cut-in retains its selected user")
  Assert.equal(recalls, 0, "the follower stays until the cut-in completes")
  cutin.bannerDoneValue = true
  Assert.equal(world:stepWarpDeparture(plan), "running")
  Assert.equal(recalls, 1, "the cut-in completion starts the retail follower recall")
  Assert.equal(plan.followerRecallLease, lease, "the source placement remains rollback-owned before the warp")
  world:cancelMotion(plan)
  Assert.equal(restores, 1, "an aborted departure restores the recalled follower in the source map")
end

-- Source Task_FlyWarpArrive with Task_FlyLanding: the arrival hides the
-- player first, then the landing effect starts its camera dive while the
-- white cover clears (FlyLandingEffect_Start zooms and fades in from white
-- together). The landing never waits for the fade.
function T.fly_arrival_runs_the_landing_zoom_around_the_presenter()
  local cutin = cutinDouble()
  local world, camera, screen = flyWorldWith({ cutin = cutin })
  local plan = flyPlan()
  cutin.bannerDoneValue = true
  screen.doneValue = true
  Assert.equal(driveDeparture(world, plan, screen), "warp", "the departure reaches the warp")
  screen.doneValue = false
  Assert.equal(world:stepWarpArrival(plan), "running")
  Assert.equal(cutin.landings, 1, "the arrival hides the player and starts the landing at once")
  Assert.equal(world:stepWarpArrival(plan), "running", "the white cover clears under the running landing")
  Assert.isTrue(camera.distance < 10, "the landing dives the camera while fading in")
  Assert.equal(#screen.cleared, 0, "the unfinished cover stays until the fade completes")
  screen.doneValue = true
  Assert.equal(world:stepWarpArrival(plan), "running", "an unfinished landing holds the arrival")
  Assert.equal(#screen.cleared, 1, "the completed fade clears under the running landing")
  local dove = camera.distance
  cutin.climbedValue = true
  cutin.landingDoneValue = true
  for _ = 1, 40 do
    if world:stepWarpArrival(plan) == "done" then
      break
    end
  end
  Assert.isTrue(camera.distance > dove, "the climb eases the camera back")
  Assert.equal(camera.distance, 10, "the finished landing restores the captured distance")
  Assert.equal(cutin.landings, 1, "the landing starts exactly once")
end

function T.cancel_during_the_fly_cutin_releases_the_presenter_once()
  local cutin = cutinDouble()
  local world = flyWorldWith({ cutin = cutin })
  local plan = flyPlan()
  for _ = 1, 40 do
    world:stepWarpDeparture(plan)
    if cutin.followerJumpRepeats ~= nil then
      cutin.followerJumpDoneValue = true
    end
    if #cutin.starts > 0 then
      break
    end
  end
  Assert.equal(#cutin.starts, 1, "the actual Fly movement reaches its presentation owner")
  world:cancelMotion(plan)
  world:cancelMotion(plan)
  Assert.deepEqual(cutin.cancels, { "cutin" }, "cancellation releases the in-flight cut-in once")
end

function T.cancel_during_the_fly_landing_releases_the_presenter_and_zoom_once()
  local cutin = cutinDouble()
  local world, camera, screen = flyWorldWith({ cutin = cutin })
  local plan = flyPlan()
  cutin.bannerDoneValue = true
  screen.doneValue = true
  Assert.equal(driveDeparture(world, plan, screen), "warp")
  screen.doneValue = false
  world:stepWarpArrival(plan)
  screen.doneValue = true
  world:stepWarpArrival(plan)
  world:cancelMotion(plan)
  world:cancelMotion(plan)
  Assert.deepEqual(cutin.cancels, { "landing" }, "cancellation releases the in-flight landing once")
  Assert.equal(camera.distance, 10, "cancellation restores the captured camera distance")
end

-- The follower performs a menu Dig/Teleport only when its actor stands next
-- to the player and the used slot is the party lead (Task_FieldDig and
-- Task_FieldTeleport compare FollowMon_IsNextToPlayer with the lead index).
-- Anything else -- a non-lead user, a distant or absent follower, no party
-- port, or no slot -- takes the solo cut-in path.
local function performingWorldWith(overrides)
  overrides = overrides or {}
  local function stub()
    return function() end
  end
  local partnerPosition = overrides.partnerPosition
  local playerPosition = overrides.playerPosition or { fieldX = 10, fieldZ = 10, worldY = 0 }
  local leadSlot = overrides.leadSlot
  return FieldMoveWorld.new({
    actors = {
      getActor = stub(),
      actorsOf = stub(),
      getPosition = function(_, actorId)
        assert(actorId == "partner", "the follower check reads the partner actor")
        return partnerPosition
      end,
      getCollisionAt = stub(),
      beginScriptedAction = stub(),
      advanceScriptedAction = stub(),
      commitScriptedAction = stub(),
      cancelScriptedMovement = stub(),
      isScriptedMoving = stub(),
      removePresence = stub(),
      syncEventStateChanges = stub(),
      partnerId = function()
        return overrides.partnerAbsent and nil or "partner"
      end,
    },
    events = { setFlag = stub(), isFlagSet = stub() },
    maps = {
      current = function()
        return {}
      end,
      runtimeMap = function()
        return {}
      end,
    },
    player = {
      position = function()
        return playerPosition
      end,
      renderPositionInto = function(_, out)
        out.x, out.y, out.z = playerPosition.fieldX, playerPosition.worldY, playerPosition.fieldZ
        return out
      end,
      facing = stub(),
      avatarMode = function()
        return "walking"
      end,
      beginScriptedAction = stub(),
      advanceScriptedAction = stub(),
      commitScriptedAction = stub(),
      cancelScriptedMovement = stub(),
      isScriptedMoving = stub(),
      pauseTransitionAnimation = stub(),
      resumeTransitionAnimation = stub(),
      queueAvatarTransition = stub(),
      applyAvatarTransitions = stub(),
    },
    profile = { badges = {} },
    weather = { change = stub() },
    reactions = { dispatch = stub() },
    party = overrides.noParty and nil or {
      knowsMove = stub(),
      leadSlot = function()
        return leadSlot
      end,
      slotWithMove = function()
        return leadSlot
      end,
      cheerFollower = function(_, typeKey)
        local cheered = assert(overrides.cheered, "this world never cheers")
        cheered[#cheered + 1] = typeKey
      end,
      leadHasType = function()
        return false
      end,
    },
    followingMon = {
      isNextToPlayer = function()
        return overrides.followerVisible ~= false
          and not overrides.partnerAbsent
          and partnerPosition ~= nil
          and math.abs(partnerPosition.fieldX - playerPosition.fieldX)
            + math.abs(partnerPosition.fieldZ - playerPosition.fieldZ)
            == 1
      end,
    },
  })
end

function T.follower_performs_for_the_adjacent_lead_slot()
  local world = performingWorldWith({
    partnerPosition = { fieldX = 11, fieldZ = 10 },
    leadSlot = 2,
  })
  Assert.isTrue(world:isFollowerPerforming(2), "an adjacent follower using the lead performs")
end

function T.follower_sits_out_for_a_non_lead_slot()
  local world = performingWorldWith({
    partnerPosition = { fieldX = 11, fieldZ = 10 },
    leadSlot = 2,
  })
  Assert.isFalse(world:isFollowerPerforming(0), "an adjacent follower never performs another slot")
end

function T.follower_sits_out_when_distant_absent_or_portless()
  local distant = performingWorldWith({
    partnerPosition = { fieldX = 14, fieldZ = 10 },
    leadSlot = 0,
  })
  Assert.isFalse(distant:isFollowerPerforming(0), "a distant follower never performs")
  local absent = performingWorldWith({ partnerAbsent = true, leadSlot = 0 })
  Assert.isFalse(absent:isFollowerPerforming(0), "an absent follower never performs")
  local portless = performingWorldWith({
    noParty = true,
    partnerPosition = { fieldX = 11, fieldZ = 10 },
  })
  Assert.isFalse(portless:isFollowerPerforming(0), "no party port means no lead to compare")
  local slotless = performingWorldWith({
    partnerPosition = { fieldX = 11, fieldZ = 10 },
    leadSlot = 0,
  })
  Assert.isFalse(slotless:isFollowerPerforming(nil), "a missing slot never performs")
end

function T.hidden_adjacent_follower_does_not_perform()
  local world = performingWorldWith({
    partnerPosition = { fieldX = 11, fieldZ = 10 },
    leadSlot = 0,
    followerVisible = false,
  })
  Assert.isFalse(world:isFollowerPerforming(0), "a hidden follower cannot perform from an adjacent tile")
end

function T.uncommitted_traversal_restores_follower_leases_but_committed_traversal_keeps_them()
  local restored = {}
  local world = performingWorldWith({ partnerPosition = { fieldX = 11, fieldZ = 10 }, leadSlot = 0 })
  world._followingMon = {
    restoreCutsceneHide = function(_, lease)
      restored[#restored + 1] = lease
    end,
    restoreTraversalRecall = function(_, lease)
      restored[#restored + 1] = lease
    end,
  }
  local hideLease, recallLease = {}, {}
  world:cancelTraversalPrelude({
    kind = "rock_climb",
    segmentIndex = 0,
    presentationPhase = "done",
    followerHideLease = hideLease,
    followerRecallLease = recallLease,
  })
  Assert.deepEqual(restored, { hideLease, recallLease }, "precommit cancellation restores both follower transitions")

  world:cancelTraversalPrelude({
    kind = "rock_climb",
    segmentIndex = 1,
    presentationPhase = "done",
    followerHideLease = hideLease,
    followerRecallLease = recallLease,
  })
  Assert.deepEqual(restored, { hideLease, recallLease }, "a committed segment owns its follower aftermath")
end

-- A follower performing a native field move is cheered by the move's type:
-- the performance follows the plan (Dig, Teleport) or the slot (Surf,
-- Rock Climb, a prompted Surf by its first user); the player performing,
-- or a move without a cheering type, changes nothing.
function T.a_performing_follower_is_cheered_by_the_move_type()
  local cheered = {}
  local world = performingWorldWith({
    partnerPosition = { fieldX = 11, fieldZ = 10 },
    leadSlot = 0,
    cheered = cheered,
  })
  world:cheerPerformingFollower({ kind = "fly", move = "fly", slot = 0 })
  world:cheerPerformingFollower({ kind = "surf_enter", move = "surf" })
  world:cheerPerformingFollower({ kind = "rock_climb", move = "rock_climb", slot = 0 })
  world:cheerPerformingFollower({ kind = "dig", move = "dig", slot = 0, withFollowMon = true })
  world:cheerPerformingFollower({ kind = "teleport", move = "teleport", slot = 0, withFollowMon = false })
  world:cheerPerformingFollower({ kind = "fly", move = "fly", slot = 3 })
  world:cheerPerformingFollower({ kind = "escape_rope", move = "escape_rope" })
  world:cheerPerformingFollower({ kind = "waterfall", move = "waterfall", slot = 0 })
  Assert.deepEqual(cheered, { "water", "normal", "ground" })
end

function T.fly_performer_owns_its_single_flying_mood_increment()
  local cheered = {}
  local party = {
    knowsMove = function()
      return true
    end,
    leadSlot = function()
      return 0
    end,
    slotWithMove = function()
      return 0
    end,
    cheerFollower = function(_, typeKey)
      cheered[#cheered + 1] = typeKey
    end,
    leadHasType = function(_, typeKey)
      return typeKey == "flying"
    end,
  }
  local cutin = cutinDouble()
  local world = flyWorldWith({ cutin = cutin, party = party })
  local plan = flyPlan(0)
  world:stepWarpDeparture(plan)
  world:stepWarpDeparture(plan)
  world:cheerPerformingFollower(plan)
  Assert.deepEqual(cheered, { "flying" }, "Fly's follower task owns exactly one type reaction")
end

function T.departure_spin_mirrors_to_the_follower_without_extending_into_other_tasks()
  local faced = {}
  local warps = warpsDouble()
  local world = worldWith(warps)
  world._actors.setFacing = function(_, actorId, direction)
    faced[#faced + 1] = { actorId = actorId, direction = direction }
  end
  world._followingMon = {
    isVisible = function()
      return true
    end,
    partnerActorId = function()
      return "partner"
    end,
  }
  world._zoom = { set = function() end, step = function() end }
  world._screen = {
    startFade = function()
      return "fade"
    end,
  }
  local escape = {
    kind = "escape_rope",
    withFollowMon = true,
    sequence = FieldWarpSequence.new("escape_rope", { withFollowMon = true }),
  }
  world:stepWarpDeparture(escape)
  Assert.deepEqual(
    faced,
    { { actorId = "partner", direction = "south" } },
    "Escape Rope starts both source spin scripts"
  )

  faced = {}
  local dig = {
    kind = "dig",
    withFollowMon = true,
    sequence = FieldWarpSequence.new("dig", { withFollowMon = true }),
  }
  world:stepWarpDeparture(dig)
  Assert.deepEqual(faced, {}, "Dig's sink setup does not mirror the later synchronized spin")

  faced = {}
  local arrival = {
    kind = "teleport",
    withFollowMon = true,
    sequence = FieldWarpSequence.new("teleport", { withFollowMon = true }),
  }
  arrival.sequence.phase = "warp"
  world:stepWarpArrival(arrival)
  Assert.deepEqual(faced, {}, "destination arrival animates its own player only")
end

function T.party_knows_waterfall_reads_the_party_port()
  local knower = flyWorldWith({
    party = {
      knowsMove = function(_, move)
        assert(move == "WATERFALL", "the descent gates on waterfall knowledge")
        return true
      end,
      leadSlot = function()
        return 0
      end,
      slotWithMove = function() end,
      cheerFollower = function() end,
      leadHasType = function()
        return false
      end,
    },
  })
  Assert.isTrue(knower:partyKnowsWaterfall(), "a party with waterfall descends")
  local learner = flyWorldWith({
    party = {
      knowsMove = function()
        return false
      end,
      leadSlot = function()
        return 0
      end,
      slotWithMove = function() end,
      cheerFollower = function() end,
      leadHasType = function()
        return false
      end,
    },
  })
  Assert.isFalse(learner:partyKnowsWaterfall(), "a party without waterfall never auto-descends")
end

return { tests = T }
