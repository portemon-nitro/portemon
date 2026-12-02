-- The nonblocking field-move effect remains owned by its script task until completion.

local Assert = require("tests.support.Assert")
local FieldMoveEffectWaitTask = require("libs.hgss.src.script.tasks.FieldMoveEffectWaitTask")

local T = { tests = {} }

local function fixture()
  local pending = {}
  local nextId = 0
  local cue = {}
  function cue:startEffect(effect, onFinished)
    nextId = nextId + 1
    pending[nextId] = { effect = effect, onFinished = onFinished }
    return nextId
  end
  function cue:isEffectPending(id)
    return pending[id] ~= nil
  end
  function cue:cancelEffect(id)
    pending[id] = nil
  end
  function cue:finishEffect(id)
    local request = pending[id]
    if request == nil then
      return false
    end
    pending[id] = nil
    if request.onFinished ~= nil then
      request.onFinished()
    end
    return true
  end
  local values = {}
  local world = {
    setVar = function(_, id, value)
      values[id] = value
    end,
  }
  return cue, world, values, { services = { fieldMoveCue = cue, world = world } }
end

function T.tests.cancellation_retires_effect_before_a_late_completion_can_publish()
  local cue, _, values, ctx = fixture()
  local state = FieldMoveEffectWaitTask.create({ effect = 2, doneVariable = "VAR_EFFECT" }, ctx)
  Assert.equal(values.VAR_EFFECT, 0)
  FieldMoveEffectWaitTask.cancel(state, "script cancelled", ctx)
  Assert.isFalse(cue:finishEffect(state.id), "the canceled request rejects a late presentation completion")
  Assert.equal(values.VAR_EFFECT, 0, "the old effect cannot publish its done variable")
end

function T.tests.normal_completion_publishes_the_done_variable_and_retires_the_task()
  local cue, _, values, ctx = fixture()
  local state = FieldMoveEffectWaitTask.create({ effect = 3, doneVariable = "VAR_DONE" }, ctx)
  local waiting = FieldMoveEffectWaitTask.poll(state, ctx)
  Assert.isFalse(waiting.complete)
  Assert.isTrue(cue:finishEffect(state.id))
  local done = FieldMoveEffectWaitTask.poll(state, ctx)
  Assert.isTrue(done.complete)
  FieldMoveEffectWaitTask.onComplete(state, ctx)
  Assert.equal(values.VAR_DONE, 1)
end

return T
