-- Field-interaction input ownership: a foreground root launched through
-- ScriptInteractionClient:consume owns player input for its environment's
-- lifetime even without an explicit LOCK_PLAYER/LockAll opcode, while a root
-- launched through ScriptInteractionClient:startInitScript never gains that
-- ownership implicitly. Explicit lock, interaction claim, and their combined
-- OR must remain three separately observable scheduler facts, and normal
-- completion, fault, and cancellation must all release the claim through the
-- same environment teardown boundary. These fixtures compose synthetic
-- scripts so no ROM dump is required.

local Assert = require("tests.support.Assert")
local S = require("gen4.script")
local Registry = require("libs.script.src.Registry")
local Composition = require("libs.script.src.Composition")
local TaskRegistry = require("libs.script.src.TaskRegistry")
local Scheduler = require("libs.script.src.Scheduler")
local WaitTicksTask = require("libs.script.src.tasks.WaitTicksTask")
local ChildScriptTask = require("libs.script.src.tasks.ChildScriptTask")
local MovementTask = require("libs.hgss.src.script.tasks.MovementTask")
local ScriptInteractionClient = require("libs.hgss.src.script.ScriptInteractionClient")
local FakeServices = require("tests.support.script.FakeServices")
---@cast WaitTicksTask TaskImplementation
---@cast ChildScriptTask TaskImplementation

local T = {}

local function harness()
  local services = FakeServices.new()
  local registry = Registry.new()
  local composition = Composition.new(registry)
  local taskRegistry = TaskRegistry.new()
  taskRegistry:register("wait_ticks", 1, WaitTicksTask)
  taskRegistry:register("child_script", 1, ChildScriptTask)
  taskRegistry:register("movement", 1, MovementTask)
  local scheduler = Scheduler.new({
    semantics = require("libs.hgss.src.script.RuntimeValues"),
    services = services,
    taskRegistry = taskRegistry,
    resolveComposition = function(id)
      return composition:effective(id)
    end,
  })
  -- A fixed-answer bindings fake: every intent resolves to the one installed
  -- interaction script. The client under test never inspects the intent
  -- beyond handing it to bindings, so a fixed resolution is sufficient to
  -- prove launch-origin behavior.
  local resolvedScriptId = nil
  local bindings = {
    resolveIntent = function(_, _, _)
      if resolvedScriptId == nil then
        return nil
      end
      return { scriptId = resolvedScriptId, trigger = { type = "field_interaction" } }
    end,
  }
  local client = ScriptInteractionClient.new({
    bindings = bindings,
    compose = function(id)
      return composition:effective(id)
    end,
    scheduler = scheduler,
    worldState = services.world,
    scriptBankId = 0,
  })
  return {
    services = services,
    registry = registry,
    composition = composition,
    scheduler = scheduler,
    client = client,
    setResolvedScriptId = function(id)
      resolvedScriptId = id
    end,
  }
end

local function script(id, steps)
  return S.script({ api = 1, id = id, steps = steps })
end

local function install(h, resource)
  h.registry:installBase(resource.id, resource, "generated")
  return assert(h.composition:effective(resource.id))
end

-- An interaction root with blocking/wait nodes and no LOCK_PLAYER must be
-- reported as owning player input through the interaction-claim fact and
-- the combined fact, while the explicit-lock fact stays false.
function T.interaction_root_owns_input_without_lock_all()
  local h = harness()
  install(
    h,
    script("test.interaction_no_lock", {
      S.yieldTick(),
      S.waitTicks({ ticks = 5 }),
      S.stop(),
    })
  )
  h.setResolvedScriptId("test.interaction_no_lock")

  local result = h.client:consume({ kind = "background" }, 100)
  Assert.equal(result, ScriptInteractionClient.RESULTS.started)

  Assert.notNil(h.scheduler:foregroundEnvironmentId(), "a consumed interaction must own the field")
  Assert.isFalse(h.scheduler:explicitPlayerLocked(), "no LOCK_PLAYER/LockAll opcode ran")
  Assert.isTrue(h.scheduler:interactionOwnsPlayerInput(), "the root was launched by field interaction")
  Assert.isTrue(h.scheduler:playerInputOwned(), "combined ownership must be explicit OR interaction")
end

-- The claim belongs to the root environment, not to individual children or
-- lock toggles. A common child completing, and an explicit lock acquired
-- then released, must both leave the interaction claim (and therefore
-- combined ownership) true until the root itself ends.
function T.interaction_claim_survives_child_execution_and_explicit_unlock()
  local h = harness()
  install(
    h,
    script("common.ownership_child", {
      { op = "signal_caller" },
      S.setVar({ variable = "VAR_CHILD_FALLTHROUGH", value = 1 }),
      S.stop(),
    })
  )
  install(
    h,
    script("test.interaction_with_child_and_lock", {
      S.lockPlayer(),
      S.callCommon({ target = "common.ownership_child" }),
      S.waitTicks({ ticks = 2 }),
      S.releasePlayer(),
      S.waitTicks({ ticks = 2 }),
      S.stop(),
    })
  )
  h.setResolvedScriptId("test.interaction_with_child_and_lock")

  h.client:consume({ kind = "background" }, 200)

  -- Immediately after launch: LOCK_PLAYER ran and the common child executed
  -- in the same tick (its slot had not yet been visited), so both explicit
  -- and interaction facts are true.
  Assert.isTrue(h.scheduler:explicitPlayerLocked(), "LOCK_PLAYER already ran")
  Assert.isTrue(h.scheduler:interactionOwnsPlayerInput())
  Assert.isTrue(h.scheduler:playerInputOwned())
  Assert.equal(
    h.services.world:getVar("VAR_CHILD_FALLTHROUGH"),
    1,
    "the child must continue through its real successor before handoff"
  )

  -- Advance until the child has completed and the parent resumed past
  -- RELEASE_PLAYER: the explicit lock must clear while the interaction claim
  -- (and therefore combined ownership) stays true because the root
  -- environment is still alive.
  for tick = 201, 210 do
    if not h.scheduler:explicitPlayerLocked() then
      break
    end
    h.scheduler:step(tick, nil)
  end
  Assert.isFalse(h.scheduler:explicitPlayerLocked(), "RELEASE_PLAYER must have run by now")
  Assert.notNil(h.scheduler:foregroundEnvironmentId(), "the root has not completed yet")
  Assert.isTrue(
    h.scheduler:interactionOwnsPlayerInput(),
    "child completion and explicit unlock must not release the environment's interaction claim"
  )
  Assert.isTrue(h.scheduler:playerInputOwned(), "combined ownership must stay true from the surviving claim")
end

-- A map-init root launched for a map-load lifecycle gets no implicit
-- interaction claim; a frame-table entry is a source map-scene script and
-- does own the field while it runs. Explicit lock opcodes still work
-- normally and independently drive the explicit and combined facts.

-- A map-load lifecycle may start while a foreground script owns the field:
-- the map-entry lifecycle runs as a project-native background environment, so
-- the blocked warp script keeps its foreground slot and the lifecycle still
-- settles for the entry controller.
function T.map_load_init_runs_as_background_while_foreground_waits()
  local h = harness()
  install(
    h,
    script("test.foreground_warp_holder", {
      S.waitTicks({ ticks = 5 }),
      S.stop(),
    })
  )
  install(
    h,
    script("test.map_init_background", {
      S.setVar({ variable = "VAR_BACKGROUND_INIT", value = 7 }),
      S.stop(),
    })
  )
  h.setResolvedScriptId("test.foreground_warp_holder")
  h.client:consume({ kind = "background" }, 600)
  local foregroundId = assert(h.scheduler:foregroundEnvironmentId())

  Assert.isTrue(h.client:startInitScript("test.map_init_background", 601, false))
  h.scheduler:step(601, nil)
  Assert.equal(h.services.world:getVar("VAR_BACKGROUND_INIT"), 7, "the background lifecycle ran")
  Assert.isTrue(h.client:isInitLifecycleSettled(), "the background lifecycle settled for map entry")
  Assert.equal(h.scheduler:foregroundEnvironmentId(), foregroundId, "the warp script keeps its foreground slot")
end

function T.map_load_init_root_does_not_implicitly_own_player_input()
  local h = harness()
  install(
    h,
    script("test.map_init_no_lock", {
      S.yieldTick(),
      S.waitTicks({ ticks = 5 }),
      S.stop(),
    })
  )

  local started = h.client:startInitScript("test.map_init_no_lock", 300, false)
  Assert.isTrue(started)

  Assert.notNil(h.scheduler:foregroundEnvironmentId(), "map init still starts a foreground root")
  Assert.isFalse(h.scheduler:explicitPlayerLocked())
  Assert.isFalse(
    h.scheduler:interactionOwnsPlayerInput(),
    "a map-load initialization must never acquire the field-interaction claim"
  )
  Assert.isFalse(h.scheduler:playerInputOwned(), "a non-owning map-load root must not own player input")
end

function T.frame_table_init_root_owns_the_field_while_it_runs()
  local h = harness()
  install(
    h,
    script("test.map_frame_owns", {
      S.yieldTick(),
      S.waitTicks({ ticks = 5 }),
      S.stop(),
    })
  )

  local started = h.client:startInitScript("test.map_frame_owns", 300, true)
  Assert.isTrue(started)

  Assert.notNil(h.scheduler:foregroundEnvironmentId(), "the frame entry starts a foreground root")
  Assert.isFalse(h.scheduler:explicitPlayerLocked(), "the source frame script locks nothing explicitly")
  Assert.isTrue(h.scheduler:interactionOwnsPlayerInput(), "a source map-scene frame entry owns the field while it runs")
  Assert.isTrue(h.scheduler:playerInputOwned(), "the frame entry owns player input")
  h.scheduler:setMaxNodes(200)
  h.scheduler:step(330, {})
  h.scheduler:step(331, {})
  h.scheduler:step(332, {})
  h.scheduler:step(333, {})
  h.scheduler:step(334, {})
  h.scheduler:step(335, {})
  h.scheduler:step(336, {})
  h.scheduler:step(337, {})
  Assert.isNil(h.scheduler:foregroundEnvironmentId(), "the frame entry releases the field when it ends")
  Assert.isFalse(h.scheduler:playerInputOwned(), "the claim ends with its environment")
end

function T.map_init_lifecycle_does_not_settle_after_root_cancellation()
  local h = harness()
  install(
    h,
    script("test.map_init_cancelled", {
      S.waitTicks({ ticks = 5 }),
      S.stop(),
    })
  )

  Assert.isTrue(h.client:startInitScript("test.map_init_cancelled", 300))
  local environmentId = assert(h.scheduler:foregroundEnvironmentId())
  h.scheduler:cancelEnvironment(environmentId, "test cancellation")

  Assert.isFalse(h.client:isInitLifecycleSettled(), "a cancelled map-init root must not publish entry readiness")
end

function T.map_init_lifecycle_waits_for_nonblocking_movement_started_by_root()
  local h = harness()
  h.services.actors:add("elm", { fieldX = 4, fieldZ = 6, facing = "north" })
  install(
    h,
    script("test.map_init_moves_actor", {
      S.applyMovement({
        actor = "elm",
        movement = { S.m.face({ direction = "east" }) },
      }),
      S.stop(),
    })
  )

  Assert.isTrue(h.client:startInitScript("test.map_init_moves_actor", 350))
  Assert.isFalse(
    h.client:isInitLifecycleSettled(),
    "map-init readiness must include nonblocking movement owned by the lifecycle"
  )

  h.scheduler:step(351, nil)
  Assert.equal(h.services.actors.actors.elm.facing, "east")
  Assert.isFalse(h.client:isInitLifecycleSettled(), "the movement hand-off still holds readiness after the commit")
  h.scheduler:step(352, nil)
  Assert.isFalse(h.client:isInitLifecycleSettled(), "the movement hand-off spans two ticks")
  h.scheduler:step(353, nil)
  Assert.isTrue(h.client:isInitLifecycleSettled(), "readiness follows the movement hand-off")
end

function T.map_init_lifecycle_settlement_tracks_each_sequential_identity()
  local h = harness()
  install(h, script("test.map_init_first", { S.stop() }))
  install(
    h,
    script("test.map_init_second", {
      S.waitTicks({ ticks = 2 }),
      S.stop(),
    })
  )

  Assert.isTrue(h.client:startInitScript("test.map_init_first", 375))
  h.scheduler:step(376, nil)
  Assert.isTrue(h.client:isInitLifecycleSettled(), "the first lifecycle settles")

  Assert.isTrue(h.client:startInitScript("test.map_init_second", 377))
  Assert.isFalse(h.client:isInitLifecycleSettled(), "a previous settlement must not ready the new lifecycle")
  h.scheduler:step(378, nil)
  Assert.isFalse(h.client:isInitLifecycleSettled(), "the second lifecycle remains active while waiting")
  for tick = 379, 385 do
    h.scheduler:step(tick, nil)
    if h.client:isInitLifecycleSettled() then
      break
    end
  end
  Assert.isTrue(h.client:isInitLifecycleSettled(), "the second lifecycle becomes ready after its own settlement")
end

function T.map_init_lifecycle_retains_common_child_movement_owner()
  local h = harness()
  h.services.actors:add("elm", { fieldX = 4, fieldZ = 6, facing = "north" })
  install(
    h,
    script("common.map_init_mover", {
      { op = "signal_caller" },
      S.applyMovement({
        actor = "elm",
        movement = {
          S.m.delay({ ticks = 3 }),
          S.m.face({ direction = "east" }),
        },
      }),
      S.setVar({ variable = "VAR_CHILD_MOVEMENT_STARTED", value = 1 }),
      S.stop(),
    })
  )
  install(
    h,
    script("test.map_init_common_child_moves_actor", {
      S.callCommon({ target = "common.map_init_mover" }),
      S.setVar({ variable = "VAR_INIT_CHILD_RETURNED", value = 1 }),
      S.stop(),
    })
  )

  Assert.isTrue(h.client:startInitScript("test.map_init_common_child_moves_actor", 400))
  Assert.equal(h.services.world:getVar("VAR_CHILD_MOVEMENT_STARTED"), 1)
  Assert.isFalse(h.client:isInitLifecycleSettled(), "movement keeps map entry unready after both scripts return")

  h.scheduler:step(401, nil)
  Assert.isFalse(h.client:isInitLifecycleSettled(), "a multi-tick movement remains part of the lifecycle")
  Assert.equal(h.services.actors.actors.elm.facing, "north", "the movement has not committed yet")

  local committedAt
  for tick = 402, 410 do
    h.scheduler:step(tick, nil)
    if h.services.actors.actors.elm.facing == "east" then
      committedAt = tick
      break
    end
  end
  Assert.equal(h.services.actors.actors.elm.facing, "east", "the retained task must commit its movement")
  Assert.isFalse(h.client:isInitLifecycleSettled(), "the movement hand-off still holds readiness after the commit")
  h.scheduler:step(assert(committedAt) + 1, nil)
  Assert.isFalse(h.client:isInitLifecycleSettled(), "the movement hand-off spans two ticks")
  h.scheduler:step(committedAt + 2, nil)
  Assert.isTrue(h.client:isInitLifecycleSettled(), "readiness follows the movement hand-off")
  Assert.isNil(h.scheduler:foregroundEnvironmentId(), "settlement tears down the map-init environment")
  Assert.equal(#h.scheduler:tasks(), 0, "settlement leaves no movement task behind")
end

function T.map_init_root_with_explicit_lock_owns_input_only_while_held()
  local h = harness()
  install(
    h,
    script("test.map_init_with_lock", {
      S.lockPlayer(),
      S.waitTicks({ ticks = 2 }),
      S.releasePlayer(),
      S.waitTicks({ ticks = 2 }),
      S.stop(),
    })
  )

  h.client:startInitScript("test.map_init_with_lock", 400)

  Assert.isTrue(h.scheduler:explicitPlayerLocked(), "LOCK_PLAYER already ran on the trigger tick")
  Assert.isFalse(h.scheduler:interactionOwnsPlayerInput(), "map init never gains the interaction claim")
  Assert.isTrue(h.scheduler:playerInputOwned(), "the explicit lock alone must still own combined input")

  for tick = 401, 410 do
    if not h.scheduler:explicitPlayerLocked() then
      break
    end
    h.scheduler:step(tick, nil)
  end
  Assert.isFalse(h.scheduler:explicitPlayerLocked())
  Assert.isFalse(h.scheduler:interactionOwnsPlayerInput())
  Assert.isFalse(h.scheduler:playerInputOwned(), "releasing the only owning fact must release combined ownership")
end

-- Fault and cancellation must release the interaction claim through the
-- same environment teardown as normal completion, never leaving a stale
-- claim and never blocking a later interaction from starting.
function T.faulting_interaction_root_releases_the_claim()
  local h = harness()
  install(
    h,
    script("test.interaction_faults", {
      S.call({ target = "scripts.nowhere" }),
      S.stop(),
    })
  )
  h.setResolvedScriptId("test.interaction_faults")

  h.client:consume({ kind = "background" }, 500)

  Assert.isNil(h.scheduler:foregroundEnvironmentId(), "the faulting root must already have torn down")
  Assert.isFalse(h.scheduler:explicitPlayerLocked())
  Assert.isFalse(h.scheduler:interactionOwnsPlayerInput(), "a faulted environment must not retain its claim")
  Assert.isFalse(h.scheduler:playerInputOwned())
end

function T.cancelling_an_interaction_root_releases_the_claim_and_a_later_interaction_can_start()
  local h = harness()
  install(
    h,
    script("test.interaction_cancel_me", {
      S.yieldTick(),
      S.waitTicks({ ticks = 20 }),
      S.stop(),
    })
  )
  h.setResolvedScriptId("test.interaction_cancel_me")

  h.client:consume({ kind = "background" }, 600)
  local envId = assert(h.scheduler:foregroundEnvironmentId())
  Assert.isTrue(h.scheduler:interactionOwnsPlayerInput())

  h.scheduler:cancelEnvironment(envId, "test cancellation")

  Assert.isNil(h.scheduler:foregroundEnvironmentId())
  Assert.isFalse(h.scheduler:explicitPlayerLocked())
  Assert.isFalse(
    h.scheduler:interactionOwnsPlayerInput(),
    "cancellation must release the claim like any other teardown"
  )
  Assert.isFalse(h.scheduler:playerInputOwned())

  -- A later interaction may start once the field is free again.
  install(
    h,
    script("test.interaction_after_cancel", {
      S.waitTicks({ ticks = 1 }),
      S.stop(),
    })
  )
  h.setResolvedScriptId("test.interaction_after_cancel")
  local result = h.client:consume({ kind = "background" }, 601)
  Assert.equal(result, ScriptInteractionClient.RESULTS.started)
  Assert.isTrue(h.scheduler:interactionOwnsPlayerInput())
end

-- Truth table coverage: false/false and true/false are exercised by
-- `map_init_root_does_not_implicitly_own_player_input` and
-- `map_init_root_with_explicit_lock_owns_input_only_while_held` above;
-- false/true and true/true are exercised by `interaction_root_owns_input_
-- without_lock_all` and `interaction_claim_survives_child_execution_and_
-- explicit_unlock`. No composed-script fixture is needed to prove the fourth
-- combination beyond those already covered by the acceptance contract.

-- The field session holds ordinary movement while a runtime-owned
-- application script (field-move entries, menu field-move scripts, sweet
-- scent) owns the foreground, so it reads the launch origin through the
-- foreground trigger: application roots publish their trigger, and an idle
-- field publishes nothing.
function T.foreground_trigger_names_the_application_launch_origin()
  local h = harness()
  Assert.isNil(h.scheduler:foregroundTrigger(), "no foreground owns the field before launch")
  install(
    h,
    script("test.application_owned", {
      S.waitTicks({ ticks = 5 }),
      S.stop(),
    })
  )
  local instanceId = h.client:startApplicationScript("test.application_owned", 700)
  Assert.notNil(instanceId, "the application script must start")
  local trigger = h.scheduler:foregroundTrigger()
  Assert.notNil(trigger, "an application root publishes its trigger")
  Assert.equal(trigger.type, "application")
  Assert.equal(trigger.scriptId, "test.application_owned")
end

function T.foreground_trigger_reports_field_interaction_roots_and_clears_on_teardown()
  local h = harness()
  install(
    h,
    script("test.interaction_named", {
      S.waitTicks({ ticks = 5 }),
      S.stop(),
    })
  )
  h.setResolvedScriptId("test.interaction_named")
  h.client:consume({ kind = "background" }, 800)
  local trigger = h.scheduler:foregroundTrigger()
  Assert.notNil(trigger, "an interaction root publishes its trigger")
  Assert.equal(trigger.type, "field_interaction")
  for tick = 801, 810 do
    h.scheduler:step(tick, nil)
  end
  Assert.isNil(h.scheduler:foregroundEnvironmentId(), "the interaction root must have completed")
  Assert.isNil(h.scheduler:foregroundTrigger(), "a settled field publishes no trigger")
end

return { tests = T }
