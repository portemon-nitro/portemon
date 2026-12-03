-- FieldMoveRuntime: single pending/active admission, closed plan dispatch,
-- revision-qualified requests, and map-lifetime strength arming. Pure
-- coordination over injected policy/world; the world owns every physical
-- write. Queue admission decides eligibility before the application closes;
-- planning revalidates; commit happens exactly once through advance.

local Assert = require("tests.support.Assert")
local BadgeSets = require("tests.support.BadgeSets")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")
local FieldMoveRuntime = require("libs.hgss.src.field.FieldMoveRuntime")

local T = {}

-- Structural port for the runtime under test: names exactly the exercised
-- boundary so helper-built subjects resolve their methods.
---@class FieldMoveRuntimePort
---@field queue fun(self: FieldMoveRuntimePort, request: table<string, unknown>): table<string, unknown>
---@field takePending fun(self: FieldMoveRuntimePort): table<string, unknown>
---@field discardPending fun(self: FieldMoveRuntimePort)
---@field plan fun(self: FieldMoveRuntimePort, request: table<string, unknown>): table<string, unknown>
---@field advance fun(self: FieldMoveRuntimePort, plan: table<string, unknown>): table<string, unknown>
---@field cancel fun(self: FieldMoveRuntimePort, plan: table<string, unknown>)
---@field clearTransient fun(self: FieldMoveRuntimePort)
---@field dispose fun(self: FieldMoveRuntimePort)
---@field isBusy fun(self: FieldMoveRuntimePort): boolean
---@field tryStrengthPush fun(self: FieldMoveRuntimePort, snapshot: table<string, unknown>): table<string, unknown>

local function context(overrides)
  local base = {
    badges = BadgeSets.all(),
    unionOrColosseum = false,
    bikeAllowed = true,
    mapSymbol = "test-map",
    mapId = 61,
    avatarMode = "walking",
    humanFollower = false,
    followingMon = false,
    rocketCostume = false,
    safari = false,
    palPark = false,
    weatherId = 11,
    facingObstacle = "cut_tree",
    facingActor = {
      identity = "map:61:object:0",
      obstacleKind = "cut_tree",
      mapSymbol = "test-map",
      fieldX = 6,
      fieldZ = 3,
    },
    surfEdge = false,
    facingWaterfall = false,
    facingWhirlpool = false,
    climbTile = false,
    headbuttTree = false,
    fishingWater = false,
    bikeHostileGround = false,
    bikeLocked = false,
    alphFlashSpot = false,
    alphEscapeRopeSpot = false,
    fieldUse = {
      flyAllowed = false,
      teleportAllowed = false,
      escapeAllowed = false,
      alphFlashRoom = false,
      alphEscapeRopeRoom = false,
      icePathB2F = false,
      cave = true,
      unionOrColosseum = false,
      bikeAllowed = true,
    },
  }
  for key, value in pairs(overrides or {}) do
    base[key] = value
  end
  return base
end

local function worldDouble(overrides)
  local world = {
    plans = 0,
    advances = 0,
    cancels = 0,
    traversalPreludeCancels = 0,
    traversalModeCommits = 0,
    activatedStrength = 0,
    surfMusicStarts = 0,
    facingTarget = nil,
    planResult = nil,
    advanceResult = nil,
    captureContext = function(_)
      error("unexpected captureContext", 0)
    end,
    resolveFacingTarget = function(self)
      return self.facingTarget
    end,
    validateTarget = function(_)
      return nil
    end,
    validatePush = function(_)
      return nil
    end,
    removeObstacle = function(_) end,
    beginPush = function(_) end,
    advancePush = function(_)
      return true
    end,
    commitPush = function(_) end,
    cancelMotion = function(self)
      self.cancels = self.cancels + 1
    end,
    cancelTraversalPrelude = function(self)
      self.traversalPreludeCancels = self.traversalPreludeCancels + 1
    end,
    resolveTraversalCancellation = function(_, plan)
      return plan.segmentIndex > 0
    end,
    commitTraversalMode = function(self)
      self.traversalModeCommits = self.traversalModeCommits + 1
    end,
    beginSurfMusic = function(self)
      self.surfMusicStarts = self.surfMusicStarts + 1
    end,
    beginSurfMount = function(self)
      self.surfMountStarts = (self.surfMountStarts or 0) + 1
    end,
    strengthActive = false,
    isStrengthActive = function(self)
      return self.strengthActive
    end,
    activateStrength = function(self)
      self.activatedStrength = self.activatedStrength + 1
      self.strengthActive = true
      return true
    end,
    clearStrength = function(self)
      self.strengthActive = false
    end,
    applyFlash = function(_) end,
    planReturn = function()
      return { map = "test-return", fieldX = 2, fieldZ = 3 }
    end,
    isFollowerPerforming = function()
      return true
    end,
    isSurfFollowerPerforming = function()
      return false
    end,
    isTeleportFollowerPerforming = function(self, _, avatarMode)
      self.teleportAvatarMode = avatarMode
      return avatarMode ~= "cycling" and avatarMode ~= "surfing" and self:isFollowerPerforming()
    end,
    isFlyFollowerPerforming = function(self, _, avatarMode)
      self.flyAvatarMode = avatarMode
      return avatarMode ~= "cycling" and avatarMode ~= "surfing" and self:isFollowerPerforming()
    end,
    shouldRecallFlyFollower = function()
      return false
    end,
  }
  for key, value in pairs(overrides or {}) do
    world[key] = value
  end
  return world
end

local function open(world)
  return FieldMoveRuntime.new({ policy = FieldMovePolicy, world = world or worldDouble() }) --[[@as FieldMoveRuntimePort]]
end

function T.queue_accepts_an_eligible_cut_request()
  local runtime = open()
  local outcome = runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() })
  Assert.equal(outcome.kind, "accepted")
  Assert.isTrue(runtime:isBusy(), "an accepted queue holds the runtime")
end

function T.queue_refuses_without_badge_before_the_application_closes()
  local runtime = open()
  local poor = context({ badges = {} })
  local outcome = runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = poor })
  Assert.equal(outcome.kind, "need_badge", "admission decides eligibility, got " .. tostring(outcome.kind))
  Assert.isFalse(runtime:isBusy(), "a refused queue holds nothing")
end

function T.queue_rejects_a_second_request_without_mutation()
  local runtime = open()
  Assert.equal(runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() }).kind, "accepted")
  local pendingBefore = runtime:takePending()
  Assert.equal(pendingBefore.move, "cut")
  local outcome = runtime:queue({ move = "flash", slot = 1, partyRevision = 4, context = context() })
  Assert.equal(outcome.kind, "busy", "an active operation rejects newcomers")
end

function T.take_pending_asserts_when_nothing_is_queued()
  local runtime = open()
  local err = Assert.throws(function()
    runtime:takePending()
  end)
  Assert.notNil(tostring(err):find("pending"), "takePending names the missing queue")
end

function T.discard_pending_releases_an_unclaimed_queue()
  local runtime = open()
  runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() })
  runtime:discardPending()
  Assert.isFalse(runtime:isBusy(), "discard releases the runtime")
  local err = Assert.throws(function()
    runtime:takePending()
  end)
  Assert.notNil(err, "discarded queue cannot be taken")
end

function T.stale_facing_actor_fails_at_queue_time()
  local world = worldDouble()
  local resync = open(world)
  world.facingTarget = { actorId = "map:61:object:9", obstacleKind = "cut_tree", mapId = 61 }
  local outcome = resync:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() })
  Assert.equal(outcome.kind, "stale", "a moved actor fails before the application closes")
  Assert.isFalse(resync:isBusy(), "stale queue holds nothing")
end

function T.plan_builds_a_serializable_cut_plan()
  local runtime = open()
  local plan = runtime:plan({ move = "cut", slot = 0, partyRevision = 4, context = context() })
  Assert.equal(plan.kind, "cut")
  Assert.equal(plan.target.actorId, "map:61:object:0")
  Assert.isFalse(plan.committed, "fresh plans are uncommitted")
  Assert.isNil(plan.committedAt, "no function or pointer state crosses the plan")
end

function T.dig_without_travel_refuses_as_not_now()
  local runtime = open()
  local digContext = context()
  digContext.fieldUse.escapeAllowed = true
  local outcome = runtime:plan({ move = "dig", slot = 0, partyRevision = 4, context = digContext })
  Assert.equal(outcome.kind, "not_now", "dig without a travel record refuses instead of guessing")
end

function T.dig_and_teleport_keep_their_distinct_follower_performance_predicates()
  local world = worldDouble()
  local runtime = open(world)
  local travel = { lastHealSpawn = "SPAWN_NEW_BARK" }
  local digContext = context()
  digContext.fieldUse.escapeAllowed = true
  local dig = runtime:plan({ move = "dig", slot = 0, context = digContext, travel = travel })
  Assert.isTrue(dig.withFollowMon, "Dig uses the adjacent lead while cycling")

  local teleContext = context({ avatarMode = "cycling" })
  teleContext.fieldUse.teleportAllowed = true
  local cycling = runtime:plan({ move = "teleport", slot = 0, context = teleContext, travel = travel })
  Assert.isFalse(cycling.withFollowMon, "Teleport uses its cycling exclusion")
  Assert.equal(world.teleportAvatarMode, "cycling")

  teleContext = context({ avatarMode = "surfing" })
  teleContext.fieldUse.teleportAllowed = true
  local surfing = runtime:plan({ move = "teleport", slot = 0, context = teleContext, travel = travel })
  Assert.isFalse(surfing.withFollowMon, "Teleport uses its surfing exclusion")
  teleContext = context()
  teleContext.fieldUse.teleportAllowed = true
  local walking = runtime:plan({ move = "teleport", slot = 0, context = teleContext, travel = travel })
  Assert.isTrue(walking.withFollowMon, "a walking adjacent lead performs Teleport")
end

function T.teleport_resolves_through_the_real_world()
  local FieldMoveWorld = require("game.hgss.src.field.FieldMoveWorld")
  local function stub()
    return function() end
  end
  local world = FieldMoveWorld.new({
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
      facing = stub(),
      avatarMode = function()
        return "walking"
      end,
      beginScriptedAction = stub(),
      advanceScriptedAction = stub(),
      commitScriptedAction = stub(),
      cancelScriptedMovement = stub(),
      isScriptedMoving = stub(),
      queueAvatarTransition = stub(),
      applyAvatarTransitions = stub(),
    },
    profile = { badges = {} },
    weather = { change = stub() },
    reactions = { dispatch = stub() },
    spawns = {
      destinationFor = function(_, spawnKey)
        assert(spawnKey == "SPAWN_NEW_BARK", "resolution requests the recorded spawn")
        return { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397 }
      end,
      specialFor = function() end,
    },
  })
  local wired = open(world)
  local digContext = context()
  digContext.fieldUse.escapeAllowed = true
  digContext.fieldUse.teleportAllowed = true
  local planned = wired:plan({
    move = "teleport",
    slot = 0,
    partyRevision = 4,
    context = digContext,
    travel = { lastHealSpawn = "SPAWN_NEW_BARK" },
  })
  Assert.equal(planned.kind, "teleport", "the real world plans teleport from cited destinations")
end

function T.traversal_planning_delegates_geometry_to_the_world()
  local seen = {}
  local world = worldDouble({
    planTraversal = function(_, request, ctx)
      seen[#seen + 1] = { move = request.move, context = ctx }
      return { kind = "not_here" }
    end,
  })
  local runtime = open(world)
  local outcome = runtime:plan({ move = "surf", slot = 0, partyRevision = 4, context = context({ surfEdge = true }) })
  Assert.equal(outcome.kind, "not_here", "world refusals pass through")
  Assert.equal(seen[1].move, "surf")
  Assert.isFalse(runtime:isBusy(), "refused plans release the runtime")
end

function T.surf_plan_captures_the_source_performer_branch()
  local observed
  local world = worldDouble({
    planTraversal = function()
      return {
        kind = "surf_enter",
        segments = { { fieldX = 3, fieldZ = 4, worldY = 0 } },
        sourceIdentity = { mapId = 61 },
      }
    end,
    isSurfFollowerPerforming = function(_, slot, avatarMode)
      observed = { slot = slot, avatarMode = avatarMode }
      return false
    end,
  })
  local plan = open(world):plan({
    move = "surf",
    slot = 2,
    context = context({ avatarMode = "cycling", surfEdge = true }),
  })
  Assert.deepEqual(observed, { slot = 2, avatarMode = "cycling" }, "Surf resolves its own performer predicate")
  Assert.isFalse(plan.withFollowMon, "cycling uses the selected-mon cut-in")
end

function T.rock_climb_plan_preserves_its_resolved_performer_contract()
  local world = worldDouble({
    planTraversal = function()
      return {
        kind = "rock_climb",
        segments = { { fieldX = 3, fieldZ = 4, worldY = 0 } },
        sourceIdentity = { mapId = 61 },
        withFollowMon = true,
        firstAliveNormal = true,
      }
    end,
  })
  local plan = open(world):plan({
    move = "rock_climb",
    slot = 0,
    context = context({ climbTile = true }),
  })
  Assert.isTrue(plan.withFollowMon, "the runtime retains the world-resolved adjacent lead")
  Assert.isTrue(plan.firstAliveNormal, "the runtime retains the source mood and jump type")
  Assert.equal(plan.slot, 0)
end

function T.surf_waits_for_its_source_performer_prelude_before_the_mount_hop()
  local begins, preludeSteps, modeCommits = 0, 0, 0
  local world = worldDouble({
    planTraversal = function()
      return {
        kind = "surf_enter",
        segments = { { fieldX = 3, fieldZ = 4, worldY = 0 } },
        sourceIdentity = { mapId = 61 },
      }
    end,
    isSurfFollowerPerforming = function()
      return false
    end,
    cheerPerformingFollower = function() end,
    advanceSurfPrelude = function()
      preludeSteps = preludeSteps + 1
      return preludeSteps == 3
    end,
    cheerPerformingFollower = function() end,
    validateTraversalSegment = function()
      return nil
    end,
    beginTraversalSegment = function()
      begins = begins + 1
    end,
    commitTraversalMode = function()
      modeCommits = modeCommits + 1
    end,
    traversalMotionDone = function()
      return false
    end,
  })
  local runtime = open(world)
  local plan = runtime:plan({ move = "surf", slot = 0, context = context({ surfEdge = true }) })
  for _ = 1, 3 do
    Assert.equal(runtime:advance(plan).kind, "running")
    Assert.equal(begins, 0, "the mount hop cannot start before the performer finishes")
  end
  Assert.equal(world.surfMusicStarts, 1, "Surf BGM begins once before the performer prelude")
  Assert.equal(runtime:advance(plan).kind, "running")
  Assert.equal(preludeSteps, 3, "Surf polls the source presenter on fixed updates")
  Assert.equal(world.surfMountStarts, 1, "the stationary mount is staged while the walking sprite remains active")
  Assert.equal(modeCommits, 0, "the durable surfing state waits for the hop to settle")
  Assert.equal(begins, 1, "the mount hop starts after the source prelude completes")
end

function T.advance_commits_exactly_once_then_settles()
  local world = worldDouble()
  local runtime = open(world)
  runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() })
  local request = runtime:takePending()
  local plan = runtime:plan(request)
  local guard = 0
  local last = nil
  while guard < 50 do
    guard = guard + 1
    last = runtime:advance(plan)
    if last.kind ~= "running" then
      break
    end
  end
  last = assert(last, "the advance loop must settle")
  Assert.equal(last.kind, "done", "acknowledge then commit settles")
  Assert.isTrue(plan.committed, "commit ran once")
  Assert.isFalse(runtime:isBusy(), "done clears the active marker")
  local again = runtime:advance(plan)
  Assert.equal(again.kind, "done", "a settled plan never recommits")
end

function T.cancel_clears_active_and_releases_motion_once()
  local world = worldDouble()
  local runtime = open(world)
  runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() })
  local request = runtime:takePending()
  local plan = runtime:plan(request)
  runtime:cancel(plan)
  Assert.equal(world.cancels, 1, "cancel releases motion exactly once")
  Assert.isFalse(runtime:isBusy(), "cancel clears the active marker")
  runtime:cancel(plan)
  Assert.equal(world.cancels, 1, "cancel is idempotent")
end

function T.cancel_surf_releases_before_the_hop_and_commits_after_a_water_step()
  local world = worldDouble({
    planTraversal = function()
      return {
        kind = "surf_enter",
        segments = { { fieldX = 3, fieldZ = 4 } },
        sourceIdentity = { mapId = 61 },
      }
    end,
  })
  local runtime = open(world)
  local plan = runtime:plan({ move = "surf", slot = 0, context = context({ surfEdge = true }) })
  plan.surfMusicStarted = true
  runtime:cancel(plan)
  Assert.equal(world.traversalPreludeCancels, 1, "pre-hop cancellation releases staged Surf resources")
  Assert.equal(world.traversalModeCommits, 0, "pre-hop cancellation does not mount")

  plan = runtime:plan({ move = "surf", slot = 0, context = context({ surfEdge = true }) })
  plan.segmentIndex = 1
  plan.surfMusicStarted = true
  runtime:cancel(plan)
  Assert.equal(world.traversalPreludeCancels, 1, "a committed water tile cannot roll back its staged mount")
  Assert.equal(world.traversalModeCommits, 1, "cancellation after water entry promotes the Surf state")
end

function T.cancel_disembark_after_its_committed_shore_step_applies_the_walking_mode()
  local world = worldDouble({
    planTraversal = function()
      return {
        kind = "disembark",
        segments = { { fieldX = 3, fieldZ = 4 } },
        sourceIdentity = { mapId = 61 },
      }
    end,
  })
  local runtime = open(world)
  local plan = runtime:plan({ move = "disembark", context = context({ avatarMode = "surfing" }) })
  plan.segmentIndex = 1

  runtime:cancel(plan)

  Assert.equal(world.traversalModeCommits, 1, "a committed shore step settles the dismount")
  Assert.equal(world.traversalPreludeCancels, 0, "committed dismount presentation is not rolled back")
end

function T.strength_arming_is_map_lifetime_and_explicitly_cleared()
  local world = worldDouble()
  local runtime = open(world)
  runtime:queue({
    move = "strength",
    slot = 1,
    partyRevision = 4,
    context = context({
      facingObstacle = "strength_boulder",
      facingActor = {
        identity = "map:61:object:2",
        obstacleKind = "strength_boulder",
        mapSymbol = "test-map",
        fieldX = 4,
        fieldZ = 6,
      },
    }),
  })
  local plan = runtime:plan(runtime:takePending())
  Assert.equal(plan.kind, "enable_strength")
  local guard = 0
  while guard < 50 do
    guard = guard + 1
    if runtime:advance(plan).kind ~= "running" then
      break
    end
  end
  Assert.isTrue(plan.committed, "enablement commits")
  Assert.equal(world.activatedStrength, 1, "enablement commits through the world once")
  local pushAttempt = runtime:tryStrengthPush({ boulderActorId = "map:61:object:2", direction = "south", mapId = 61 })
  Assert.equal(pushAttempt.kind, "accepted", "an armed map accepts pushes")
  runtime:discardPending()
  local again = runtime:queue({
    move = "strength",
    slot = 1,
    partyRevision = 4,
    context = context({
      facingObstacle = "strength_boulder",
      facingActor = { identity = "map:61:object:2", obstacleKind = "strength_boulder" },
    }),
  })
  Assert.equal(again.kind, "already_active", "an armed map refuses to re-arm")
  Assert.isFalse(runtime:isBusy(), "the refusal holds nothing")
  runtime:clearTransient()
  local cold = runtime:tryStrengthPush({ boulderActorId = "map:61:object:2", direction = "south", mapId = 61 })
  Assert.equal(cold.kind, "not_here", "only an explicit reset disarms strength")
  local rearmed = runtime:queue({
    move = "strength",
    slot = 1,
    partyRevision = 4,
    context = context({
      facingObstacle = "strength_boulder",
      facingActor = { identity = "map:61:object:2", obstacleKind = "strength_boulder" },
    }),
  })
  Assert.equal(rearmed.kind, "accepted", "a cleared map arms again")
end

function T.strength_permission_is_the_world_flag_a_script_may_have_set()
  local world = worldDouble()
  local runtime = open(world)
  world.strengthActive = true
  local strength = {
    move = "strength",
    slot = 1,
    partyRevision = 4,
    context = context({
      facingObstacle = "strength_boulder",
      facingActor = { identity = "map:61:object:2", obstacleKind = "strength_boulder" },
    }),
  }
  Assert.equal(runtime:queue(strength).kind, "already_active", "the flag alone refuses a second enablement")
  local noBadge = context({
    badges = BadgeSets.empty(),
    facingObstacle = "strength_boulder",
    facingActor = { identity = "map:61:object:2", obstacleKind = "strength_boulder" },
  })
  Assert.equal(
    runtime:queue({ move = "strength", slot = 1, partyRevision = 4, context = noBadge }).kind,
    "need_badge",
    "party-menu eligibility precedes the already-active script response"
  )
  Assert.equal(
    runtime:tryStrengthPush({ boulderActorId = "map:61:object:2", direction = "south", mapId = 61 }).kind,
    "accepted",
    "the flag alone arms the push"
  )
  runtime:discardPending()
  runtime:clearTransient()
  Assert.isFalse(world.strengthActive, "the map-entry reset clears the flag through the world")
end

function T.unarmed_push_declines_without_queueing()
  local runtime = open()
  local outcome = runtime:tryStrengthPush({ boulderActorId = "map:61:object:2", direction = "south", mapId = 61 })
  Assert.equal(outcome.kind, "not_here", "disarmed pushes decline")
  Assert.isFalse(runtime:isBusy(), "declined pushes queue nothing")
end

function T.dispose_drops_a_pending_request_without_touching_the_world()
  local world = worldDouble()
  local runtime = open(world)
  Assert.equal(runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() }).kind, "accepted")
  runtime:dispose()
  Assert.isFalse(runtime:isBusy(), "disposal releases the pending request")
  Assert.equal(world.cancels, 0, "an unclaimed queue needs no physical cleanup")
  runtime:dispose()
  Assert.isFalse(runtime:isBusy(), "repeated disposal stays released")
end

function T.dispose_cancels_an_active_plan_exactly_once()
  local world = worldDouble()
  local runtime = open(world)
  Assert.equal(runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() }).kind, "accepted")
  local taken = runtime:takePending()
  local plan = runtime:plan(taken)
  Assert.equal(plan.kind, "cut", "setup must plan")
  Assert.isTrue(runtime:isBusy(), "the active plan holds the runtime")
  runtime:dispose()
  Assert.isFalse(runtime:isBusy(), "disposal releases the active plan")
  Assert.equal(world.cancels, 1, "disposal cleans physical work exactly once")
  runtime:dispose()
  Assert.equal(world.cancels, 1, "repeated disposal never repolls work")
  Assert.isFalse(runtime:isBusy(), "repeated disposal stays released")
end

function T.dispose_with_nothing_outstanding_is_a_no_op()
  local runtime = open()
  runtime:dispose()
  Assert.isFalse(runtime:isBusy(), "an idle disposal holds nothing")
end

-- A request without a context carries no eligibility facts, so admission
-- must not consult the policy at all: the double faults loudly if asked.
function T.surf_without_a_request_context_admits_without_eligibility_policy()
  local seen = {}
  local policy = {
    check = function(_, _)
      seen[#seen + 1] = true
      error("context-free requests never consult eligibility", 0)
    end,
  }
  local runtime = FieldMoveRuntime.new({ policy = policy, world = worldDouble() }) --[[@as FieldMoveRuntimePort]]
  local outcome = runtime:queue({ move = "surf", slot = 0 })
  Assert.equal(outcome.kind, "accepted", "script-origin admission skips gating, got " .. tostring(outcome.kind))
  Assert.isTrue(runtime:isBusy(), "an accepted queue holds the runtime")
  Assert.equal(#seen, 0, "admission consulted no policy")
  runtime:discardPending()
end

-- A faulted plan abandons the taken operation like a refused one: the
-- runtime releases instead of leaking busy, so the next admission can
-- proceed (a faulted Surf mount must not refuse every later Fly).
function T.faulted_plan_releases_the_taken_operation()
  local world = worldDouble({
    planTraversal = function(_)
      error({ code = "boom" }, 0)
    end,
  })
  local runtime = open(world)
  Assert.equal(runtime:queue({ move = "surf", slot = 0 }).kind, "accepted")
  local taken = runtime:takePending()
  local ok, err = pcall(runtime.plan, runtime, taken)
  Assert.isFalse(ok, "a faulted plan must raise")
  Assert.isFalse(runtime:isBusy(), "a faulted plan releases the runtime")
  Assert.equal(runtime:queue({ move = "cut", slot = 0, context = context() }).kind, "accepted")
  runtime:discardPending()
end

-- A blocked Strength validation abandons its synchronous pre-plan: the
-- validation runs after planning but before queueing, so a refusal must
-- release the registered plan instead of leaving it behind an idle gate.
function T.blocked_push_releases_its_synchronous_pre_plan()
  local world = worldDouble({
    strengthActive = true,
    validatePush = function(_)
      return { kind = "not_here" }
    end,
  })
  local runtime = open(world)
  local outcome = runtime:tryStrengthPush({ boulderActorId = "map:61:boulder:1", direction = "north", mapId = 61 })
  Assert.equal(outcome.kind, "not_here", "setup must refuse the push, got " .. tostring(outcome.kind))
  Assert.isFalse(runtime:isBusy(), "a refused pre-plan holds nothing")
  runtime:dispose()
  Assert.equal(world.cancels, 0, "an abandoned pre-plan needs no physical cleanup")
  Assert.isFalse(runtime:isBusy(), "disposal stays released")
end

-- Physical cleanup faults stay loud, but the markers still release: a
-- faulting cancel must never wedge the queue behind the original failure.
function T.faulted_cancel_releases_the_markers()
  local world = worldDouble({
    cancelMotion = function(_)
      error({ code = "boom" }, 0)
    end,
  })
  local runtime = open(world)
  Assert.equal(runtime:queue({ move = "cut", slot = 0, partyRevision = 4, context = context() }).kind, "accepted")
  local plan = runtime:plan(runtime:takePending())
  Assert.equal(plan.kind, "cut", "setup must plan")
  local ok, _ = pcall(runtime.cancel, runtime, plan)
  Assert.isFalse(ok, "a faulting cancel must raise")
  Assert.isFalse(runtime:isBusy(), "a faulted cancel releases the runtime")
  Assert.equal(runtime:queue({ move = "cut", slot = 0, context = context() }).kind, "accepted")
  runtime:discardPending()
end

return { tests = T }
