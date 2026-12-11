-- The blocking gym mechanism task: one script frame per source ride or switch
-- flip, its completion only after the mechanism settled, cancellation through
-- the same owner, and the serialization refusal an active lease owes.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local GymMechanismTask = require("libs.hgss.src.script.tasks.GymMechanismTask")

local T = {}

local function newContext(statuses, result)
  local mechanism = { begins = {}, steps = 0, cancellations = {}, result = result }
  function mechanism:begin(action, operands)
    self.begins[#self.begins + 1] = { action = action, operands = operands }
  end
  function mechanism:step()
    self.steps = self.steps + 1
    return statuses[self.steps] or "complete"
  end
  function mechanism:takeResult()
    local taken = self.result
    self.result = nil
    return taken
  end
  function mechanism:cancelRide(reason)
    self.cancellations[#self.cancellations + 1] = reason
  end
  return { services = { gymMechanism = mechanism } }, mechanism
end

function T.the_task_blocks_until_the_mechanism_reports_its_settlement()
  local ctx, mechanism = newContext({ "riding", "riding", "complete" })
  local state = GymMechanismTask.create({ action = "spinarak", selector = 7 }, ctx)
  Assert.deepEqual(mechanism.begins, { { action = "spinarak", operands = { selector = 7 } } })
  Assert.equal(state.phase, "wait")
  Assert.isFalse(GymMechanismTask.poll(state, ctx).complete, "the ride still owns the script")
  Assert.isFalse(GymMechanismTask.poll(state, ctx).complete)
  local done = GymMechanismTask.poll(state, ctx)
  Assert.isTrue(done.complete, "the script resumes after the ride settled")
  Assert.equal(state.phase, "complete")
  Assert.isTrue(GymMechanismTask.poll(state, ctx).complete, "a completed task never replays its ride")
  Assert.equal(mechanism.steps, 3, "a completed task stops polling the mechanism")
end

-- The candle extinguish command carries the source selector and the actor the
-- invoked interaction names, so the mechanism never invents either.
function T.the_candle_command_carries_its_source_selector_and_actor()
  local ctx, mechanism = newContext({ "complete" })
  GymMechanismTask.create({
    action = "candle_extinguish",
    useLastInteracted = true,
    lastInteractedActor = "map:80:object:5",
  }, ctx)
  Assert.deepEqual(mechanism.begins[1], {
    action = "candle_extinguish",
    operands = { useLastInteracted = true, lastInteractedActor = "map:80:object:5" },
  })
end

-- The winch command answers its output variable: the completed task carries the
-- mechanism's source boolean exactly once.
function T.the_winch_answers_its_source_boolean_once()
  local ctx, mechanism = newContext({ "riding", "complete" }, 1)
  local state = GymMechanismTask.create({ action = "winch" }, ctx)
  Assert.isFalse(GymMechanismTask.poll(state, ctx).complete, "the cutscene still owns the field")
  local done = GymMechanismTask.poll(state, ctx)
  Assert.isTrue(done.complete)
  Assert.equal(done.result, 1, "the completed task carries the source boolean")
  Assert.isNil(mechanism:takeResult(), "the result is taken exactly once")
end

function T.the_switch_flip_carries_its_source_operand()
  local ctx, mechanism = newContext({ "riding", "complete" })
  GymMechanismTask.create({ action = "switch", switchNumber = 1 }, ctx)
  Assert.deepEqual(mechanism.begins[1].operands, { switchNumber = 1 })
end

-- The Vermilion lock action carries its two raw selector bytes to the
-- mechanism exactly as the runtime evaluated them.
function T.the_vermilion_lock_carries_its_source_selectors()
  local ctx, mechanism = newContext({ "complete" })
  GymMechanismTask.create({ action = "vermilion_lock", lockno = 1, relock = false }, ctx)
  Assert.deepEqual(mechanism.begins[1], {
    action = "vermilion_lock",
    operands = { lockno = 1, relock = false },
  })
end

-- The lighthouse light-up belongs to the field-effects owner, never to the
-- gym mechanism union: its task begins and cancels there.
function T.the_lighthouse_light_up_routes_to_the_field_effects_owner()
  local effects = { begins = {}, cancellations = {} }
  function effects:begin(action, operands)
    self.begins[#self.begins + 1] = { action = action, operands = operands }
  end
  function effects:step()
    return "complete"
  end
  function effects:takeResult()
    return nil
  end
  function effects:cancelRide(reason)
    self.cancellations[#self.cancellations + 1] = reason
  end
  local ctx = { services = { fieldEffects = effects } }
  local state = GymMechanismTask.create({ action = "lighthouse" }, ctx)
  Assert.deepEqual(effects.begins[1].action, "lighthouse")
  Assert.isTrue(GymMechanismTask.poll(state, ctx).complete)
  local state2 = GymMechanismTask.create({ action = "lighthouse" }, ctx)
  GymMechanismTask.cancel(state2, "test", ctx)
  Assert.deepEqual(effects.cancellations, { "test" })
end

-- Cancellation restores the mechanism's own settled state, and a repeated
-- cancellation is a clean no-op.
function T.cancellation_releases_the_mechanism_exactly_once()
  local ctx, mechanism = newContext({ "riding" })
  local state = GymMechanismTask.create({ action = "elevator" }, ctx)
  GymMechanismTask.cancel(state, "the script was cancelled", ctx)
  Assert.deepEqual(mechanism.cancellations, { "the script was cancelled" })
  Assert.equal(state.phase, "complete")
  GymMechanismTask.cancel(state, "again", ctx)
  Assert.equal(#mechanism.cancellations, 1, "a second cancellation is a no-op")
  Assert.isNil(GymMechanismTask.validate(state), "a cancelled task serializes as complete")
end

-- Serialization: an active ride owns a transport, presentation and sound
-- lease, so only its completed state may be restored.
function T.an_active_ride_is_unserializable()
  local ctx = newContext({ "riding", "riding" })
  local state = GymMechanismTask.create({ action = "elevator" }, ctx)
  local err = GymMechanismTask.validate(state)
  Assert.isTrue(Errors.is(err), "an active ride is refused")
  Assert.equal(err.code, "SCRIPT_TASK_UNSERIALIZABLE")
  Assert.equal(err.context.phase, "wait")
  Assert.equal(err.context.action, "elevator")
  state.phase = "complete"
  Assert.isNil(GymMechanismTask.validate(state), "the completed state restores")
  Assert.equal(GymMechanismTask.validate({ phase = "wait" }).code, "SCRIPT_TASK_UNSERIALIZABLE")
end

return { tests = T }
