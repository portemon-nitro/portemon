-- Concrete field-move queue, plan, and phase owner behind the scheduler
-- task. At most one pending or active operation exists: queue admits
-- menu-origin requests after deciding eligibility, takePending transfers the
-- single copy to the task exactly once, plan builds the closed executable
-- plan union, advance steps acknowledgement then commits once, and cancel
-- releases motion plus the active marker idempotently. Strength permission is
-- the world's FLAG_STRENGTH_ACTIVE, cleared only by an explicit reset. Pure
-- domain module: no love dependency.

local FieldMoveRuntime = {}
FieldMoveRuntime.__index = FieldMoveRuntime

---@class FieldMoveRuntime
---@field private _policy table<string, unknown>
---@field private _world table<string, unknown>
---@field private _pending table<string, unknown>?
---@field private _activeRequest table<string, unknown>?
---@field private _activePlan table<string, unknown>?
---@field new fun(opts: { policy: table<string, unknown>, world: table<string, unknown> }): FieldMoveRuntime
---@field isBusy fun(self: FieldMoveRuntime): boolean
---@field queue fun(self: FieldMoveRuntime, request: table<string, unknown>): table<string, unknown>
---@field takePending fun(self: FieldMoveRuntime): table<string, unknown>
---@field discardPending fun(self: FieldMoveRuntime)
---@field plan fun(self: FieldMoveRuntime, request: table<string, unknown>): table<string, unknown>
---@field advance fun(self: FieldMoveRuntime, plan: table<string, unknown>): table<string, unknown>
---@field cancel fun(self: FieldMoveRuntime, plan: table<string, unknown>)
---@field clearTransient fun(self: FieldMoveRuntime)
---@field dispose fun(self: FieldMoveRuntime)
---@field requestDisembark fun(self: FieldMoveRuntime): table<string, unknown>
---@field requestWaterfallDescent fun(self: FieldMoveRuntime): table<string, unknown>
---@field tryStrengthPush fun(self: FieldMoveRuntime, snapshot: table<string, unknown>): table<string, unknown>
---@field confirmFlyDestination fun(self: FieldMoveRuntime, plan: table<string, unknown>, terminal: table<string, unknown>, livePartyRevision: integer?): table<string, unknown>

local Errors = require("libs.errors.src.Errors")
local FieldWarpSequence = require("libs.hgss.src.field.FieldWarpSequence")

-- Bounded native field-use acknowledgement before a committed effect, in
-- fixed ticks on the existing cadence. This is an intentional project
-- presentation beat, not original cinematic parity.
FieldMoveRuntime.ACKNOWLEDGE_TICKS = 8

local CUT = "cut"
local ENABLE_STRENGTH = "enable_strength"
local PUSH_STRENGTH = "push_strength"
local FLASH = "flash"
local DIG = "dig"
local TELEPORT = "teleport"
local ESCAPE_ROPE = "escape_rope"
local SURF_ENTER = "surf_enter"
local DISEMBARK = "disembark"
local WATERFALL = "waterfall"
local WHIRLPOOL = "whirlpool"
local ROCK_CLIMB = "rock_climb"

local POLICY_MOVES = {
  cut = true,
  fly = true,
  surf = true,
  strength = true,
  flash = true,
  rock_smash = true,
  waterfall = true,
  whirlpool = true,
  rock_climb = true,
  dig = true,
  teleport = true,
  headbutt = true,
  sweet_scent = true,
  chatter = true,
}

-- Rock Smash, Headbutt, and Sweet Scent run their own scripts after this
-- queue vets eligibility: the retail menu scripts (cues, effect, aftermath)
-- and the runtime Sweet Scent script own the whole move, consuming
-- FieldMoveAftermath, FieldMoveCue, and SweetScentTask. The plan path below
-- reports them as script-owned instead of executing them here.
-- Chatter eligibility is fully implemented and matches FieldMove_CheckChatter
-- (the policy always answers ok), while field use stays feature_unavailable
-- chatter_recording_deferred until a voice-recording application owner exists.
local EXPLICIT_DEFERRED = {
  chatter = "chatter_recording_deferred",
}

-- Moves whose execution lives in scripts, not in runtime plans. Queue still
-- vets their eligibility; plan only names the script owner. Sweet Scent
-- weather refusal stays in execution (SweetScentTask, per honey_sweet_scent.c),
-- never in the eligibility policy.
local SCRIPT_OWNED = {
  rock_smash = "rock_smash_script_owned",
  headbutt = "headbutt_script_owned",
  sweet_scent = "sweet_scent_script_owned",
}

local TRAVERSAL_MOVES = {
  surf = true,
  disembark = true,
  waterfall = true,
  whirlpool = true,
  rock_climb = true,
}

local TRAVERSAL_PLANS = {
  [SURF_ENTER] = true,
  [DISEMBARK] = true,
  [WATERFALL] = true,
  [WHIRLPOOL] = true,
  [ROCK_CLIMB] = true,
}

local function isRecord(value)
  return type(value) == "table"
end

local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, child in pairs(value) do
    copy[key] = copyValue(child)
  end
  return copy
end

local function assertSlot(slot, move)
  assert(
    type(slot) == "number" and slot % 1 == 0 and slot >= 0 and slot <= 5,
    move .. " requires a zero-based party slot"
  )
  return slot
end

local function checkShape(self)
  assert(
    isRecord(self._policy) and type(self._policy.check) == "function",
    "field runtime requires the eligibility policy"
  )
  assert(
    isRecord(self._world)
      and type(self._world.isStrengthActive) == "function"
      and type(self._world.clearStrength) == "function",
    "field runtime requires the world adapter"
  )
end

---@param opts { policy: table<string, unknown>, world: table<string, unknown> }
---@return FieldMoveRuntime
function FieldMoveRuntime.new(opts)
  assert(isRecord(opts), "field runtime requires options")
  local runtime = setmetatable({
    _policy = assert(opts.policy, "field runtime requires the eligibility policy"),
    _world = assert(opts.world, "field runtime requires the world adapter"),
    _pending = nil,
    _activeRequest = nil,
    _activePlan = nil,
  }, FieldMoveRuntime)
  checkShape(runtime)
  return runtime
end

---@return boolean
function FieldMoveRuntime:isBusy()
  return self._pending ~= nil or self._activeRequest ~= nil
end

local function facingMatches(world, context)
  local facing = context.facingActor
  if facing == nil then
    return true
  end
  local live = world:resolveFacingTarget()
  if live == nil then
    return true
  end
  return live.actorId == facing.identity and live.obstacleKind == facing.obstacleKind
end

-- Admit one field-move request: a second pending/active operation is
-- rejected without mutation. Menu-origin requests carrying a context decide
-- eligibility through the policy before the application closes, and a moved
-- facing actor fails stale. Explicit script-origin requests carry no
-- context and admit on ownership/shape alone; they plan from live world
-- state instead of cached eligibility facts.
---@param request table<string, unknown> { move, slot?, partyRevision?, context? }
---@return table<string, unknown> { kind = "accepted" } or a nonaccepted Decision
function FieldMoveRuntime:queue(request)
  assert(isRecord(request), "field queue requires a request record")
  assert(type(request.move) == "string" and request.move ~= "", "field request needs a move key")
  if self:isBusy() then
    return { kind = "busy" }
  end
  local move = request.move
  if move ~= PUSH_STRENGTH and move ~= ESCAPE_ROPE then
    assertSlot(request.slot, move)
  end
  if request.partyRevision ~= nil then
    assert(
      type(request.partyRevision) == "number" and request.partyRevision % 1 == 0,
      "field request revision must be an integer"
    )
  end
  if move == ESCAPE_ROPE then
    local decision = self._policy.checkEscapeRope(assert(request.context, "escape rope admission needs its context"))
    assert(isRecord(decision) and type(decision.kind) == "string", "policy must return a decision record")
    if decision.kind ~= "ok" then
      return decision
    end
  end
  if move ~= PUSH_STRENGTH and POLICY_MOVES[move] and request.context ~= nil then
    local context = request.context
    local decision = self._policy.check(move, context)
    assert(isRecord(decision) and type(decision.kind) == "string", "policy must return a decision record")
    if decision.kind ~= "ok" then
      return decision
    end
    -- Request-scoped facing data revalidates against the live obstacle.
    if not facingMatches(self._world, context) then
      return { kind = "stale" }
    end
  end
  if move == "strength" and request.context ~= nil and self._world:isStrengthActive() then
    return { kind = "already_active" }
  end
  self._pending = copyValue(request)
  return { kind = "accepted" }
end

-- Transfer the queued request to the claiming task exactly once.
---@return table<string, unknown> the owned request copy
function FieldMoveRuntime:takePending()
  assert(self._pending ~= nil, "field runtime has no pending request to take")
  local request = self._pending
  self._pending = nil
  self._activeRequest = request
  self._activePlan = nil
  return copyValue(request)
end

-- Drop a still-unclaimed queued request, e.g. after failed scheduler
-- admission. Never touches an active operation. Arbitration pre-plans
-- (push/disembark/waterfall descent) synchronously plan before queueing,
-- registering a plan with no taken request; a blocked scheduler admission
-- abandons that pre-plan through this same path, so an untaken pre-plan
-- (no active request) drops with the queue. A taken operation's plan is
-- left alone.
function FieldMoveRuntime:discardPending()
  self._pending = nil
  if self._activeRequest == nil then
    self._activePlan = nil
  end
end

-- Stage the Fly destination choice: re-check eligibility, then carry the
-- initiating party slot/revision, the source map identity, the UI map
-- context, and the source-permitted destination set into the bounded
-- choose-destination phase. A missing or empty destination set refuses
-- as not now before any UI, mirroring return planning without travel
-- facts; the selector and travel revalidate the choice again.
---@param request table<string, unknown>
---@return table<string, unknown> plan or Decision
local function buildFlyPlan(self, request)
  if request.context ~= nil then
    local decision = self._policy.check("fly", request.context)
    assert(isRecord(decision) and type(decision.kind) == "string", "policy must return a decision record")
    if decision.kind ~= "ok" then
      return decision
    end
  end
  local context = assert(request.context, "fly planning requires its context")
  assert(type(context.mapId) == "number", "fly planning requires its source map")
  local mapContext = assert(request.mapContext, "fly planning requires its map context")
  assert(type(mapContext) == "table", "fly map contexts stay records")
  local source = mapContext --[[@as table<string, unknown>]]
  assert(
    type(source.fieldMap) == "string"
      and type(source.cellX) == "number"
      and type(source.cellY) == "number"
      and type(source.unlockLevel) == "number"
      and type(source.playerGender) == "string",
    "fly map contexts carry field, cell, tier, and gender facts"
  )
  local destinations = request.destinations
  if type(destinations) ~= "table" then
    return { kind = "not_now" }
  end
  local permitted = {}
  for _, key in
    ipairs(destinations --[[@as table]])
  do
    assert(type(key) == "string" and key ~= "", "fly destinations name semantic flypoint keys")
    permitted[#permitted + 1] = key
  end
  if #permitted == 0 then
    return { kind = "not_now" }
  end
  local withFollowMon = self._world:isFlyFollowerPerforming(assertSlot(request.slot, "fly"), context.avatarMode)
  local recallFollower = self._world:shouldRecallFlyFollower(assertSlot(request.slot, "fly"), context.avatarMode)
  return {
    kind = "fly",
    move = "fly",
    slot = assertSlot(request.slot, "fly"),
    partyRevision = request.partyRevision,
    mapId = context.mapId,
    mapContext = copyValue(mapContext),
    destinations = permitted,
    withFollowMon = withFollowMon,
    recallFollower = recallFollower,
    phase = "choose_destination",
    sequence = FieldWarpSequence.new("fly", { withFollowMon = withFollowMon }),
    committed = false,
    warpStarted = false,
    choice = nil,
  }
end

-- Plan a Dig/Teleport return from durable travel facts: without a travel
-- record there is no destination, so the request refuses as not now
-- instead of guessing. Destination records and Decisions both flow back
-- untouched; only records become executable plans.
---@param request table<string, unknown>
---@param move string
---@return table<string, unknown> plan or Decision
local function buildReturnPlan(self, request, move)
  local travel = request.travel
  if travel == nil then
    return { kind = "not_now" }
  end
  local context = assert(request.context, move .. " planning requires its context")
  -- The Escape Rope item returns to the Dig special spawn.
  local destination = self._world:planReturn(move == ESCAPE_ROPE and DIG or move, context, travel)
  assert(isRecord(destination), "return resolution answers a record")
  if type(destination.kind) == "string" then
    return destination
  end
  -- Dig and Teleport have distinct source performer predicates. Dig uses
  -- adjacency plus the selected lead; Teleport also excludes cycling and
  -- surfing. The captured avatar mode and answer ride the executable plan.
  local withFollowMon = false
  if move == DIG then
    withFollowMon = self._world:isFollowerPerforming(request.slot) == true
  elseif move == TELEPORT then
    withFollowMon = self._world:isTeleportFollowerPerforming(request.slot, context.avatarMode) == true
  end
  return {
    kind = move,
    move = move,
    slot = move ~= ESCAPE_ROPE and assertSlot(request.slot, move) or nil,
    partyRevision = request.partyRevision,
    mapId = assert(context.mapId, "return plans carry their source map"),
    avatarMode = context.avatarMode,
    destination = destination,
    phase = "depart",
    withFollowMon = withFollowMon,
    sequence = FieldWarpSequence.new(move, { withFollowMon = withFollowMon }),
    committed = false,
    warpStarted = false,
  }
end

local function planTarget(context, kind)
  local facing = assert(context.facingActor, kind .. " needs its facing actor")
  assert(type(facing.identity) == "string" and facing.identity ~= "", kind .. " needs a target identity")
  return {
    actorId = facing.identity,
    obstacleKind = facing.obstacleKind,
    mapId = context.mapId,
  }
end

-- Build the closed executable plan union for a taken or explicit request.
-- Menu requests re-check eligibility; explicit script-origin requests carry
-- no context and execute without re-gating, matching the source commands
-- that read a slot and act. Deferred traversal moves report honestly
-- instead of succeeding; Fly stages bounded destination selection before
-- its validated travel.
---@param request table<string, unknown>
---@return table<string, unknown> plan or Decision
local function buildPlan(self, request)
  assert(isRecord(request), "field planning requires a request record")
  local move = assert(request.move, "field planning requires a move key")
  if move == "fly" then
    return buildFlyPlan(self, request)
  end
  if POLICY_MOVES[move] and request.context ~= nil then
    local decision = self._policy.check(move, request.context)
    if decision.kind ~= "ok" then
      return decision
    end
  end
  -- The menu script checks Strength only after the normal menu eligibility
  -- gate. Explicit script-origin requests already passed their source gate.
  if move == "strength" and self._world:isStrengthActive() then
    return { kind = "already_active" }
  end
  if move == DIG or move == TELEPORT or move == ESCAPE_ROPE then
    return buildReturnPlan(self, request, move)
  end
  if move == CUT then
    local context = assert(request.context, "cut planning requires its context")
    local target = planTarget(context, CUT)
    if target.obstacleKind ~= "cut_tree" then
      return { kind = "not_here" }
    end
    return {
      kind = CUT,
      move = move,
      slot = assertSlot(request.slot, move),
      partyRevision = request.partyRevision,
      mapId = context.mapId,
      target = target,
      phase = "acknowledge",
      ticksLeft = FieldMoveRuntime.ACKNOWLEDGE_TICKS,
      committed = false,
    }
  end
  if move == "strength" then
    local context = assert(request.context, "strength planning requires its context")
    local target = planTarget(context, ENABLE_STRENGTH)
    if target.obstacleKind ~= "strength_boulder" then
      return { kind = "not_here" }
    end
    return {
      kind = ENABLE_STRENGTH,
      move = move,
      slot = assertSlot(request.slot, move),
      partyRevision = request.partyRevision,
      mapId = context.mapId,
      target = target,
      phase = "acknowledge",
      ticksLeft = FieldMoveRuntime.ACKNOWLEDGE_TICKS,
      committed = false,
    }
  end
  if move == PUSH_STRENGTH then
    local push = assert(request.push, "push planning requires its validated snapshot")
    assert(type(push.boulderActorId) == "string" and push.boulderActorId ~= "", "push needs its boulder identity")
    assert(type(push.direction) == "string" and push.direction ~= "", "push needs its direction")
    assert(type(push.mapId) == "number", "push needs its map identity")
    return {
      kind = PUSH_STRENGTH,
      move = move,
      partyRevision = request.partyRevision,
      mapId = push.mapId,
      target = { actorId = push.boulderActorId, obstacleKind = "strength_boulder", mapId = push.mapId },
      direction = push.direction,
      phase = "begin",
      committed = false,
    }
  end
  if move == FLASH then
    local context = assert(request.context, "flash planning requires its context")
    return {
      kind = FLASH,
      move = move,
      slot = assertSlot(request.slot, move),
      partyRevision = request.partyRevision,
      mapId = context.mapId,
      alphChamber = context.alphFlashSpot == true,
      phase = "acknowledge",
      ticksLeft = FieldMoveRuntime.ACKNOWLEDGE_TICKS,
      committed = false,
    }
  end
  if TRAVERSAL_MOVES[move] then
    -- Water and climb execution plans terrain-valid contiguous traversal
    -- through the world adapter. Menu requests re-check eligibility above
    -- when they carry a context; explicit script-origin requests plan from
    -- live world state like the other executable moves.
    local traversal =
      self._world:planTraversal({ move = move, auto = request.auto, slot = request.slot }, request.context)
    assert(isRecord(traversal) and type(traversal.kind) == "string", "traversal planning must decide")
    if not TRAVERSAL_PLANS[traversal.kind] then
      return traversal
    end
    local plan = {
      kind = traversal.kind,
      move = move,
      auto = request.auto == true,
      partyRevision = request.partyRevision,
      mapId = assert(traversal.sourceIdentity.mapId, "traversal plans carry their map"),
      segments = assert(traversal.segments, "traversal plans carry segments"),
      sourceIdentity = traversal.sourceIdentity,
      withFollowMon = traversal.withFollowMon == true,
      firstAliveNormal = traversal.firstAliveNormal == true,
      segmentIndex = 0,
      motionActive = false,
      effect = traversal.effect,
      preTicks = traversal.preTicks,
      postTicks = traversal.postTicks,
      phase = "traverse",
      committed = false,
    }
    if move ~= "disembark" and not request.auto then
      plan.slot = assertSlot(request.slot, move)
    end
    if move == "surf" then
      plan.withFollowMon = self._world:isSurfFollowerPerforming(
        plan.slot,
        request.context and request.context.avatarMode
      ) == true
    end
    return plan
  end
  local deferred = EXPLICIT_DEFERRED[move]
  if deferred then
    return { kind = "feature_unavailable", reason = deferred }
  end
  local scriptOwned = SCRIPT_OWNED[move]
  if scriptOwned then
    return { kind = "feature_unavailable", reason = scriptOwned }
  end
  if POLICY_MOVES[move] then
    return { kind = "feature_unavailable", reason = "move_execution_deferred" }
  end
  error("unknown field move " .. tostring(move), 0)
end

local PLAN_PHASES = {
  acknowledge = true,
  choose_destination = true,
  travel = true,
  complete = true,
  commit = true,
  begin = true,
  step = true,
  traverse = true,
  warp = true,
  depart = true,
  arrive = true,
}

-- Plan and register the live plan: the built plan table identifies the
-- active operation for settling, so a stale plan can advance safely
-- without clearing a newer operation's marker.
---@param request table<string, unknown>
---@return table<string, unknown> plan or Decision
function FieldMoveRuntime:plan(request)
  local ok, result = pcall(buildPlan, self, request)
  if not ok then
    -- A faulted plan abandons the taken operation like a refused one:
    -- nothing executable remains, so the runtime releases instead of
    -- leaking busy (which would refuse every later admission).
    self._activePlan = nil
    self._activeRequest = nil
    error(result, 0)
  end
  if isRecord(result) and PLAN_PHASES[result.phase] then
    self._activePlan = result
    return result
  end
  -- A refused plan abandons the taken operation: nothing executable
  -- remains, so the runtime releases instead of leaking busy.
  self._activePlan = nil
  self._activeRequest = nil
  return result
end

local function settle(self, plan)
  if self._activePlan == plan then
    self._activePlan = nil
    self._activeRequest = nil
  end
end

local function commitCut(self, plan)
  local stale = self._world:validateTarget(plan)
  if stale ~= nil then
    return { kind = "failed", error = stale }
  end
  self._world:removeObstacle(plan.target)
  plan.committed = true
  return nil
end

-- Advance one domain step: acknowledgement ticks, then exactly one commit.
-- A settled plan never recommits; settling clears the active marker here so
-- the task only forwards outcomes.
---@param plan table<string, unknown>
---@return table<string, unknown> { kind = "running" | "done" } or { kind = "failed", error }
function FieldMoveRuntime:advance(plan)
  assert(isRecord(plan) and type(plan.kind) == "string", "advance requires a plan")
  if plan.committed then
    settle(self, plan)
    return { kind = "done" }
  end
  local kind = plan.kind
  if kind == CUT or kind == FLASH or kind == ENABLE_STRENGTH then
    if plan.phase == "acknowledge" then
      plan.ticksLeft = (plan.ticksLeft or 0) - 1
      if plan.ticksLeft > 0 then
        return { kind = "running" }
      end
      plan.phase = "commit"
    end
    if kind == ENABLE_STRENGTH then
      self._world:activateStrength(plan)
    elseif kind == FLASH then
      local stale = self._world:validateTarget(plan)
      if stale ~= nil then
        settle(self, plan)
        return { kind = "failed", error = stale }
      end
      self._world:applyFlash(plan)
    else
      local failed = commitCut(self, plan)
      if failed ~= nil then
        settle(self, plan)
        return failed
      end
      settle(self, plan)
      return { kind = "done" }
    end
    plan.committed = true
    settle(self, plan)
    return { kind = "done" }
  end
  if kind == PUSH_STRENGTH then
    if plan.phase == "begin" then
      local stale = self._world:validateTarget(plan)
      if stale ~= nil then
        settle(self, plan)
        return { kind = "failed", error = stale }
      end
      local blocked = self._world:validatePush(plan)
      if blocked ~= nil then
        settle(self, plan)
        return { kind = "failed", error = blocked }
      end
      self._world:beginPush(plan)
      plan.phase = "step"
      return { kind = "running" }
    end
    if self._world:advancePush(plan) then
      local stale = self._world:validateTarget(plan)
      if stale ~= nil then
        self._world:cancelMotion(plan)
        settle(self, plan)
        return { kind = "failed", error = stale }
      end
      local blocked = self._world:validatePush(plan)
      if blocked ~= nil then
        self._world:cancelMotion(plan)
        settle(self, plan)
        return { kind = "failed", error = blocked }
      end
      self._world:commitPush(plan)
      plan.committed = true
      settle(self, plan)
      return { kind = "done" }
    end
    return { kind = "running" }
  end
  if kind == "fly" and plan.phase == "choose_destination" then
    -- Destination selection rides the selector UI the task drives; the
    -- runtime waits here until the one terminal arrives back through
    -- confirmation.
    return { kind = "running" }
  end
  if kind == DIG or kind == TELEPORT or kind == ESCAPE_ROPE or kind == "fly" then
    -- Warping moves run the source field animation (FieldWarpSequence)
    -- through the world adapter: departure to the colored cover, then the
    -- map warp started exactly once and observed to completion, then the
    -- arrival. A failed start or warp faults the plan with the service
    -- error after releasing the animation; the world and travel state stay
    -- exactly as the failure left them, and settling releases the runtime
    -- so nothing replays. Fly resolves its confirmed semantic choice
    -- through the world handoff after revalidating the source map, before
    -- anything animates.
    local function fail(err)
      self._world:cancelMotion(plan)
      settle(self, plan)
      return { kind = "failed", error = err }
    end
    if kind == "fly" and plan.destination == nil then
      local mapDecision = self._world:validateTarget(plan)
      if mapDecision ~= nil then
        return fail(mapDecision)
      end
      local resolved, destination = pcall(function()
        return self._world:planFly(
          assert(plan.choice, "fly travel needs its confirmed choice"),
          { slot = plan.slot, partyRevision = plan.partyRevision, mapContext = plan.mapContext }
        )
      end)
      if not resolved then
        if Errors.is(destination) then
          return fail(destination)
        end
        error(destination, 0)
      end
      assert(isRecord(destination), "fly resolution answers a record")
      if type(destination.kind) == "string" then
        return fail(destination)
      end
      plan.destination = destination
    end
    if not plan.followerCheered then
      -- The performing follower's jump opens the departure, once.
      plan.followerCheered = true
      self._world:cheerPerformingFollower(plan)
    end
    if plan.phase == "depart" then
      if self._world:stepWarpDeparture(plan) == "running" then
        return { kind = "running" }
      end
      plan.phase = "warp"
    end
    if plan.phase == "warp" then
      if not plan.warpStarted then
        local started, startErr = pcall(function()
          self._world:beginReturnWarp(plan)
        end)
        if not started then
          if Errors.is(startErr) then
            return fail(startErr)
          end
          error(startErr, 0)
        end
        return { kind = "running" }
      end
      if not self._world:returnWarpDone(plan) then
        return { kind = "running" }
      end
      local warpError = self._world:returnWarpError(plan)
      if warpError ~= nil then
        return fail(warpError)
      end
      self._world:settleWarp(plan)
      plan.phase = "arrive"
    end
    if self._world:stepWarpArrival(plan) == "running" then
      return { kind = "running" }
    end
    plan.committed = true
    if kind == "fly" then
      plan.phase = "complete"
    end
    settle(self, plan)
    return { kind = "done" }
  end
  if TRAVERSAL_PLANS[kind] then
    -- One committed segment per advance: begin only from idle after
    -- revalidation, observe the motion the session tick advances, then
    -- commit. The terminal avatar transition applies once the final
    -- segment committed; cancellation restores the last committed tile
    -- through the existing motion owner with no mode rollback.
    if not plan.motionActive then
      if kind == SURF_ENTER and plan.surfMusicStarted ~= true then
        self._world:beginSurfMusic()
        plan.surfMusicStarted = true
        return { kind = "running" }
      end
      if plan.segmentIndex == 0 and not plan.followerCheered then
        plan.followerCheered = true
        if kind ~= SURF_ENTER then
          self._world:cheerPerformingFollower(plan)
        end
      end
      if plan.segmentIndex == 0 then
        if kind ~= SURF_ENTER and not self._world:advanceTraversalPrelude(plan) then
          return { kind = "running" }
        end
        -- Surf creates a stationary mount between its waits while the
        -- walking visual remains published through the hop.
        if (plan.preTicks or 0) > 0 then
          plan.preTicks = plan.preTicks - 1
          return { kind = "running" }
        end
        if kind == SURF_ENTER and not plan.surfPreludeDone then
          plan.surfPreludeDone = self._world:advanceSurfPrelude(plan)
          if not plan.surfPreludeDone then
            return { kind = "running" }
          end
        end
        if kind == SURF_ENTER and not plan.mountStaged then
          self._world:beginSurfMount(plan)
          plan.mountStaged = true
        end
        if (plan.postTicks or 0) > 0 then
          plan.postTicks = plan.postTicks - 1
          return { kind = "running" }
        end
      end
      if plan.segmentIndex >= #plan.segments then
        if not plan.modeApplied then
          self._world:commitTraversalMode(plan)
        end
        plan.committed = true
        settle(self, plan)
        return { kind = "done" }
      end
      local refused = self._world:validateTraversalSegment(plan)
      if refused ~= nil then
        self._world:cancelTraversalPrelude(plan)
        settle(self, plan)
        return { kind = "failed", error = refused }
      end
      self._world:beginTraversalSegment(plan)
      return { kind = "running" }
    end
    if self._world:traversalMotionDone(plan) then
      self._world:commitTraversalSegment(plan)
      return { kind = "running" }
    end
    return { kind = "running" }
  end
  error("unknown field plan " .. tostring(kind), 0)
end

-- Release active motion and the active marker. Idempotent per plan: motion
-- already settled or absent is a no-op, and only the matching active plan
-- clears the marker. A committed plan releases nothing live. The markers
-- release even when physical cleanup faults: the fault stays loud, but the
-- queue must never wedge behind it.
---@param plan table<string, unknown>
function FieldMoveRuntime:cancel(plan)
  assert(isRecord(plan), "cancel requires a plan")
  local function cleanup()
    if not plan.cancelled then
      plan.cancelled = true
      if not plan.committed then
        if TRAVERSAL_PLANS[plan.kind] then
          self._world:resolveTraversalCancellation(plan)
        end
        self._world:cancelMotion(plan)
        if (plan.kind == SURF_ENTER or plan.kind == DISEMBARK) and plan.segmentIndex > 0 then
          self._world:commitTraversalMode(plan)
          plan.committed = true
        elseif TRAVERSAL_PLANS[plan.kind] then
          self._world:cancelTraversalPrelude(plan)
        end
      end
    end
  end
  local ok, err = pcall(cleanup)
  settle(self, plan)
  if not ok then
    error(err, 0)
  end
end

-- Deliver the selector's one terminal choice back to the live Fly
-- operation: only the active uncommitted plan in its choice phase
-- consumes a result, the flypoint must still name the permitted set,
-- and a supplied live party revision must still match admission. Any
-- rejection abandons the operation like a refused plan so the busy gate
-- releases with nothing half-published; a stale call against a settled
-- or foreign plan touches nothing and never warps.
---@param plan table<string, unknown> the live fly plan
---@param terminal table<string, unknown> the selector terminal
---@param livePartyRevision integer? the current party revision when the caller can read it
---@return table<string, unknown> { kind = "confirmed" } or a Decision
function FieldMoveRuntime:confirmFlyDestination(plan, terminal, livePartyRevision)
  assert(isRecord(plan) and plan.kind == "fly", "fly confirmation needs its fly plan")
  if self._activePlan ~= plan or plan.committed == true or plan.cancelled == true then
    return { kind = "stale" }
  end
  local function abandon(decision)
    self._activePlan = nil
    self._activeRequest = nil
    return decision
  end
  assert(type(plan.phase) == "string", "fly plans carry their phase")
  assert(type(plan.destinations) == "table", "fly plans carry their permitted set")
  if plan.phase ~= "choose_destination" then
    return abandon({ kind = "stale", reason = "choice_already_settled" })
  end
  if type(terminal) ~= "table" or terminal.kind ~= "destination" then
    return abandon({ kind = "stale", reason = "choice_unresolved" })
  end
  local key = terminal.flypointKey
  local permitted = false
  if type(key) == "string" and key ~= "" then
    for _, candidate in
      ipairs(plan.destinations --[[@as table]])
    do
      if candidate == key then
        permitted = true
        break
      end
    end
  end
  if not permitted then
    return abandon({ kind = "stale", reason = "unknown_destination" })
  end
  if livePartyRevision ~= nil and plan.partyRevision ~= nil and livePartyRevision ~= plan.partyRevision then
    return abandon({ kind = "stale", reason = "party_changed" })
  end
  plan.choice = key
  plan.phase = "depart"
  return { kind = "confirmed" }
end

-- Clear the map-lifetime strength permission flag. Called on the source
-- full-map reset by the composition; nothing else disarms.
function FieldMoveRuntime:clearTransient()
  self._world:clearStrength()
end

-- Final idempotent backstop for the owning composition: drop a
-- still-unclaimed queued request and cancel the active plan's physical
-- work exactly once through cancel, which settles the marker. Borrowed
-- services are never touched. Safe to call with nothing outstanding and
-- safe to repeat: settled markers make every path a no-op.
function FieldMoveRuntime:dispose()
  self._pending = nil
  local plan = self._activePlan
  self._activePlan = nil
  self._activeRequest = nil
  if plan ~= nil then
    self:cancel(plan)
  end
end

-- Session disembark port: validate the shore landing and queue the
-- single disembark operation. Expected refusals return Decisions for the
-- session's normal fallthrough; program errors raise. Mirrors the
-- Strength-push port: planning is synchronous, execution runs later
-- through the claiming task.
---@return table<string, unknown> { kind = "accepted" } or Decision
function FieldMoveRuntime:requestDisembark()
  if self:isBusy() then
    return { kind = "busy" }
  end
  local request = { move = "disembark" }
  local plan = self:plan(request)
  if plan.kind ~= DISEMBARK then
    return plan
  end
  self._pending = copyValue(request)
  return { kind = "accepted" }
end

-- Session descent port: a surfing step south into a fall runs the
-- unannounced Waterfall when any party mon knows it (source checks no badge).
-- Expected refusals return Decisions for the session's normal fallthrough.
---@return table<string, unknown> { kind = "accepted" } or Decision
function FieldMoveRuntime:requestWaterfallDescent()
  if self:isBusy() then
    return { kind = "busy" }
  end
  if not self._world:partyKnowsWaterfall() then
    return { kind = "not_here", reason = "no_waterfall_user" }
  end
  local request = { move = WATERFALL, auto = true }
  local plan = self:plan(request)
  if plan.kind ~= WATERFALL then
    return plan
  end
  self._pending = copyValue(request)
  return { kind = "accepted" }
end

-- Session push port: validate an armed walked-into boulder step and queue
-- the single push operation. Expected refusals return Decisions for the
-- session's normal bump fallthrough; program errors raise.
---@param snapshot table<string, unknown> { boulderActorId, direction, mapId }
---@return table<string, unknown> { kind = "accepted" } or Decision
function FieldMoveRuntime:tryStrengthPush(snapshot)
  assert(isRecord(snapshot), "push attempts require a snapshot")
  if not self._world:isStrengthActive() then
    return { kind = "not_here", reason = "strength_not_enabled" }
  end
  if self:isBusy() then
    return { kind = "busy" }
  end
  local request = {
    move = PUSH_STRENGTH,
    partyRevision = nil,
    push = {
      boulderActorId = snapshot.boulderActorId,
      direction = snapshot.direction,
      mapId = snapshot.mapId,
    },
  }
  local plan = self:plan(request)
  assert(plan.kind == PUSH_STRENGTH, "push planning must produce a push plan")
  local blocked = self._world:validatePush(plan)
  if blocked ~= nil then
    -- The validated push never queues: its synchronous pre-plan is
    -- unclaimed by definition, so release it instead of leaving it
    -- registered behind an idle gate.
    self._activePlan = nil
    return blocked
  end
  self._pending = copyValue(request)
  return { kind = "accepted" }
end

return FieldMoveRuntime
