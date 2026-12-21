-- The juice-stand opcode blocks on one serializable stand-feeding task
-- that reports whether any serving was drunk, for the script-side charge.

local Assert = require("tests.support.Assert")
local JuiceStandTask = require("libs.hgss.src.script.tasks.JuiceStandTask")

local T = {}

local function context(result, resultAfterSteps)
  local state = { opens = {}, steps = 0, results = {}, closes = 0, cancels = 0, active = nil }
  local host = {}
  function host:openJuiceStand(index)
    state.opens[#state.opens + 1] = index
    state.active = { id = #state.opens }
    state.results[state.active] = result
    return state.active
  end
  function host:activeHandle()
    return state.active
  end
  function host:step(handle, events)
    state.steps = state.steps + 1
    state.lastHandle = handle
    state.lastEvents = events
  end
  function host:result(handle)
    if state.steps < (resultAfterSteps or 1) then
      return nil
    end
    local value = state.results[handle]
    state.results[handle] = nil
    return value
  end
  function host:close(handle)
    Assert.equal(handle, state.active)
    state.closes = state.closes + 1
    state.active = nil
  end
  function host:cancel()
    state.cancels = state.cancels + 1
    state.active = nil
  end
  return {
    services = { kurtBoxHost = host },
    input = { uiEvents = { { type = "confirm" } } },
  }, state
end

function T.stand_task_reports_drunk_servings_once_and_closes()
  local ctx, host = context({ kind = "closed", juiceUsed = true }, 2)
  local state = JuiceStandTask.create({ juiceIndex = 3 }, ctx)
  Assert.equal(JuiceStandTask.type, "juice_stand")
  Assert.deepEqual(state, { completed = false, juiceIndex = 3 })
  Assert.deepEqual(host.opens, { 3 })
  Assert.isFalse(JuiceStandTask.poll(state, ctx).complete)
  local result = JuiceStandTask.poll(state, ctx)
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 1, "a drunk serving reports one to the script charge branch")
  Assert.isTrue(state.completed)
  Assert.equal(host.closes, 1)
  Assert.isTrue(JuiceStandTask.poll(state, ctx).complete)
  Assert.equal(#host.opens, 1, "a completed task cannot reopen the stand")
end

function T.stand_task_reports_zero_when_nothing_was_drunk()
  local ctx = context({ kind = "closed", juiceUsed = false }, 1)
  local state = JuiceStandTask.create({ juiceIndex = 0 }, ctx)
  local result = JuiceStandTask.poll(state, ctx)
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 0, "leaving without drinking reports zero so the script charges nothing")
end

function T.restore_reopens_only_an_incomplete_stand_and_cancel_releases_it()
  local ctx, host = context(nil, 100)
  local state = { completed = false, juiceIndex = 2 }
  Assert.isFalse(JuiceStandTask.poll(state, ctx).complete)
  Assert.deepEqual(host.opens, { 2 }, "restored work reopens the stand at its stored juice index")
  JuiceStandTask.cancel(state, "script cancelled", ctx)
  Assert.equal(host.cancels, 1)
  Assert.isTrue(state.completed)
end

function T.create_requires_a_juice_index()
  local ctx = context(nil, 1)
  Assert.throws(function()
    JuiceStandTask.create({}, ctx)
  end, "the stand launch carries its offer index")
end

return { tests = T }
