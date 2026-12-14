-- The chamber puzzle command blocks on one serializable foreground
-- task: the field leaves once after the request is constructed, the
-- child opens once on the first poll, and a terminal result closes
-- and restores before the host publishes it exactly once. Quit,
-- mismatch, close failure, step failure, and cancellation publish
-- nothing and restore exactly once.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.AlphPuzzleDrive")

local T = {
  metadata = {
    tags = { "alph", "puzzle" },
  },
  tests = {},
}

local EVENTS = { { type = "confirm" } }

local function fixture(opts)
  opts = opts or {}
  local order = {}
  local state = { opens = 0, steps = {}, heldSteps = {}, closes = 0, publishes = {}, cancels = 0, active = nil }
  local handle = { id = 1 }
  local host = {}
  function host:open(request)
    state.opens = state.opens + 1
    state.openRequest = request
    state.active = handle
    order[#order + 1] = "open"
    if opts.openFails then
      error("acceptance injected open failure", 0)
    end
    return handle
  end
  function host:activeHandle()
    return state.active
  end
  function host:step(stepHandle, events, heldButtons)
    Assert.equal(stepHandle, handle, "the task steps the live handle")
    state.steps[#state.steps + 1] = events
    state.heldSteps[#state.heldSteps + 1] = heldButtons
    order[#order + 1] = "step"
    if opts.stepFailsAfter ~= nil and #state.steps > opts.stepFailsAfter then
      error("acceptance injected step failure", 0)
    end
  end
  function host:result(resultHandle)
    Assert.equal(resultHandle, handle, "the task reads the live handle")
    if opts.resultAfterSteps ~= nil and #state.steps >= opts.resultAfterSteps then
      return opts.result
    end
    return nil
  end
  function host:close(closeHandle)
    Assert.equal(closeHandle, handle, "the task closes the live handle")
    state.closes = state.closes + 1
    state.active = nil
    order[#order + 1] = "close"
    if opts.closeFails then
      return "acceptance injected close failure"
    end
    return nil
  end
  function host:publishResult(result)
    state.publishes[#state.publishes + 1] = result
    order[#order + 1] = "publish"
    if opts.publishFails then
      error("acceptance injected publish failure", 0)
    end
  end
  function host:cancel(reason)
    state.cancels = state.cancels + 1
    state.cancelReason = reason
    state.active = nil
    order[#order + 1] = "cancel"
  end
  local lifecycle = { leaves = 0, restores = 0 }
  function lifecycle:leave()
    lifecycle.leaves = lifecycle.leaves + 1
    order[#order + 1] = "leave"
  end
  function lifecycle:restore()
    lifecycle.restores = lifecycle.restores + 1
    order[#order + 1] = "restore"
  end
  local services = { overworld = lifecycle }
  if not opts.missingHost then
    services.alphPuzzleScriptHost = host
  end
  local ctx = { services = services, input = { uiEvents = EVENTS, actionDown = true, cancelDown = false } }
  return ctx, state, lifecycle, order
end

local function node(puzzleId)
  return { node = { op = "alph_puzzle", puzzleId = puzzleId or 0 } }
end

function T.tests.blocks_until_the_terminal_result_then_closes_restores_and_publishes_once()
  local Task = Drive.requireTask()
  Assert.equal(Task.type, "alph_puzzle", "the task names its script operation")
  local solved = { puzzleId = 0, solved = true, inputMode = "touch" }
  local ctx, state, lifecycle, order = fixture({ result = solved, resultAfterSteps = 2 })
  local taskState = Task.create(node(0), ctx)
  Assert.equal(lifecycle.leaves, 1, "creation leaves the field once")
  Assert.equal(state.opens, 0, "creation opens no child before the first poll")
  Assert.isNil(Task.validate(taskState), "the created task state serializes")
  Assert.isFalse(Task.poll(taskState, ctx).complete, "the opening poll blocks")
  Assert.equal(state.opens, 1, "the first poll opens the child once")
  Assert.isFalse(Task.poll(taskState, ctx).complete, "the task waits on the live child")
  Assert.deepEqual(state.steps[1], EVENTS, "the task forwards the scheduler UI events")
  Assert.deepEqual(
    state.heldSteps[1],
    { actionDown = true, cancelDown = false },
    "the task forwards the held-button snapshot beside the edges"
  )
  local done = Task.poll(taskState, ctx)
  Assert.isTrue(done.complete, "the terminal poll completes the task")
  Assert.equal(state.closes, 1, "the child closes exactly once")
  Assert.equal(lifecycle.restores, 1, "the field restores exactly once")
  Assert.deepEqual(state.publishes, { solved }, "the solved result publishes exactly once")
  Assert.deepEqual(
    { order[#order - 2], order[#order - 1], order[#order] },
    { "close", "restore", "publish" },
    "publication follows close and restore, never precedes them"
  )
  Assert.isTrue(Task.poll(taskState, ctx).complete, "a completed task stays complete")
  Assert.equal(state.opens, 1, "a completed task never reopens")
  Assert.equal(#state.publishes, 1, "a completed task never republishes")
  Assert.equal(lifecycle.restores, 1, "completion restores once only")
end

function T.tests.an_unsolved_result_still_publishes_through_the_host_without_a_flag()
  local Task = Drive.requireTask()
  local quit = { puzzleId = 1, solved = false, inputMode = "touch" }
  local ctx, state, lifecycle = fixture({ result = quit, resultAfterSteps = 1 })
  local taskState = Task.create(node(1), ctx)
  Task.poll(taskState, ctx)
  Assert.isTrue(Task.poll(taskState, ctx).complete, "a quit completes the blocking task")
  Assert.deepEqual(state.publishes, { quit }, "the host receives the unsolved terminal result")
  Assert.equal(lifecycle.restores, 1, "the quit restores the field once")
end

function T.tests.a_missing_host_fails_before_the_field_leaves()
  local Task = Drive.requireTask()
  local ctx, state, lifecycle = fixture({ missingHost = true })
  Assert.throws(function()
    Task.create(node(0), ctx)
  end, "creation without the puzzle host refuses")
  Assert.equal(lifecycle.leaves, 0, "the field never leaves for a hostless puzzle")
  Assert.equal(state.opens, 0, "no child opens")
end

function T.tests.a_mismatched_result_publishes_nothing_and_restores()
  local Task = Drive.requireTask()
  local foreign = { puzzleId = 2, solved = true, inputMode = "touch" }
  local ctx, state, lifecycle = fixture({ result = foreign, resultAfterSteps = 1 })
  local taskState = Task.create(node(0), ctx)
  Task.poll(taskState, ctx)
  Assert.throws(function()
    Task.poll(taskState, ctx)
  end, "a result for another puzzle refuses")
  Assert.equal(#state.publishes, 0, "the mismatched result publishes nothing")
  Assert.equal(state.closes, 1, "the foreign child still closes")
  Assert.equal(lifecycle.restores, 1, "the field restores on the fault")
end

function T.tests.a_close_failure_publishes_nothing_and_restores()
  local Task = Drive.requireTask()
  local solved = { puzzleId = 0, solved = true, inputMode = "touch" }
  local ctx, state, lifecycle = fixture({ result = solved, resultAfterSteps = 1, closeFails = true })
  local taskState = Task.create(node(0), ctx)
  Task.poll(taskState, ctx)
  Assert.throws(function()
    Task.poll(taskState, ctx)
  end, "a failed close surfaces instead of completing")
  Assert.equal(#state.publishes, 0, "no flag can publish after a failed close")
  Assert.equal(lifecycle.restores, 1, "the field restores despite the close failure")
end

function T.tests.a_step_failure_restores_and_publishes_nothing()
  local Task = Drive.requireTask()
  local ctx, state, lifecycle = fixture({ stepFailsAfter = 0 })
  local taskState = Task.create(node(3), ctx)
  Task.poll(taskState, ctx)
  Assert.throws(function()
    Task.poll(taskState, ctx)
  end, "a failed step surfaces")
  Assert.equal(#state.publishes, 0, "the failed child publishes nothing")
  Assert.equal(lifecycle.restores, 1, "the field restores on the step fault")
end

function T.tests.cancellation_releases_the_child_and_restores_once()
  local Task = Drive.requireTask()
  local ctx, state, lifecycle = fixture({})
  local taskState = Task.create(node(0), ctx)
  Task.poll(taskState, ctx)
  Assert.equal(state.opens, 1, "the child is open before cancellation")
  Task.cancel(taskState, "acceptance injected cancellation", ctx)
  Assert.equal(state.cancels, 1, "cancellation reaches the host once")
  Assert.equal(lifecycle.restores, 1, "cancellation restores the field once")
  Assert.equal(#state.publishes, 0, "cancellation publishes nothing")
  Task.cancel(taskState, "acceptance injected cancellation again", ctx)
  Assert.equal(lifecycle.restores, 1, "repeated cancellation restores nothing more")
end

function T.tests.invalid_task_states_do_not_validate()
  local Task = Drive.requireTask()
  Assert.notNil(Task.validate("not a state"), "a non-record state is invalid")
  Assert.notNil(Task.validate({ phase = "open" }), "a partial state is invalid")
end

return T
