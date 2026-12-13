-- Card game script task protocol: creation validates the literal
-- machine and city bytes, leaves the field, and opens the one host
-- child; polls step that child over the scheduler UI events and
-- complete with no result variable while the leave stays with the
-- invoking script; cancellation and failures restore the field the
-- task left and publish nothing; a lost handle is never reopened.

local Assert = require("tests.support.Assert")

local T = {
  metadata = {
    tags = { "voltorb-flip" },
  },
  tests = {},
}

local Task = require("libs.hgss.src.script.tasks.VoltorbFlipTask")

---@return table host, table record
local function fakeHost()
  local record = { opens = 0, steps = 0, closes = 0, cancels = 0, active = nil, result = nil, failStep = false }
  local host = {}
  function host:open(request)
    record.opens = record.opens + 1
    record.request = request
    record.active = { id = record.opens }
    return record.active
  end
  function host:activeHandle()
    return record.active
  end
  function host:step(handle, events)
    Assert.equal(handle, record.active, "the task steps only its live child")
    record.steps = record.steps + 1
    record.events = events
    if record.failStep then
      error("injected card game step failure", 0)
    end
  end
  function host:result(handle)
    Assert.equal(handle, record.active, "the task reads only its live child")
    if record.failResult then
      error("injected card game result failure", 0)
    end
    return record.result
  end
  function host:close(handle)
    Assert.equal(handle, record.active, "the task closes only its live child")
    record.closes = record.closes + 1
    record.active = nil
    return nil
  end
  function host:cancel(_reason)
    record.cancels = record.cancels + 1
    record.active = nil
    if record.failCancel then
      return "injected card game cleanup failure"
    end
    return nil
  end
  return host, record
end

---@return table lifecycle, table record
local function fakeLifecycle()
  local record = { leaves = 0, restores = 0, present = true }
  local lifecycle = {}
  function lifecycle:leave()
    record.leaves = record.leaves + 1
    record.present = false
  end
  function lifecycle:restore()
    record.restores = record.restores + 1
    record.present = true
  end
  function lifecycle:isPresent()
    return record.present
  end
  return lifecycle, record
end

---@param opaque boolean
---@return table screen, table record
local function fakeScreen(opaque)
  local record = { lease = 7, cleared = {} }
  local screen = {}
  function screen:isOpaque()
    return opaque and record.lease ~= nil
  end
  function screen:currentLease()
    return record.lease
  end
  function screen:clearIfCurrent(lease)
    record.cleared[#record.cleared + 1] = lease
    if lease == record.lease then
      record.lease = nil
      return true
    end
    return false
  end
  return screen, record
end

---@param host table
---@param lifecycle table
---@param screen table?
---@return table ctx
local function context(host, lifecycle, screen)
  return {
    services = { voltorbFlip = host, overworld = lifecycle, screen = screen },
    instance = {},
    input = {},
  }
end

function T.tests.create_validates_bytes_and_opens_once()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local ctx = context(host, lifecycle)
  Assert.throws(function()
    Task.create({ machine = 0, city = 2 }, ctx)
  end, "a city the source never sends is rejected")
  Assert.throws(function()
    Task.create({ machine = 256, city = 0 }, ctx)
  end, "a machine past one byte is rejected")
  Assert.throws(function()
    Task.create({ machine = 0.5, city = 0 }, ctx)
  end, "a fractional machine byte is rejected")
  Assert.equal(hostRecord.opens, 0, "rejected requests open nothing")
  Assert.equal(lifeRecord.leaves, 0, "rejected requests never leave the field")

  local state = Task.create({ machine = 11, city = 1 }, ctx)
  Assert.equal(hostRecord.opens, 1, "creation opens the one child exactly once")
  Assert.deepEqual(hostRecord.request, { machine = 11, city = 1 }, "the literal operands reach the host")
  Assert.equal(lifeRecord.leaves, 1, "creation leaves the field for the launched game")
  Assert.isNil(Task.validate(state), "the opened task state validates")
  Assert.notNil(Task.validate({ machine = 0 }), "a partial task state does not validate")
  Assert.notNil(Task.validate({ screen = {} }), "live child state never validates as plain task state")
end

function T.tests.create_without_host_fails_before_leaving()
  local lifecycle, lifeRecord = fakeLifecycle()
  local ctx = { services = { overworld = lifecycle }, instance = {}, input = {} }
  Assert.throws(function()
    Task.create({ machine = 0, city = 0 }, ctx)
  end, "a missing host faults creation")
  Assert.equal(lifeRecord.leaves, 0, "a missing host never strands the lifecycle")
end

function T.tests.poll_steps_blocks_and_completes_without_result_or_restore()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local ctx = context(host, lifecycle)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  ctx.input = { uiEvents = { { type = "confirm" } } }
  local blocked = Task.poll(state, ctx)
  Assert.isFalse(blocked.complete, "a live game keeps the script blocked")
  Assert.equal(hostRecord.steps, 1, "the poll steps the child once")
  Assert.deepEqual(hostRecord.events, { { type = "confirm" } }, "the poll forwards the scheduler UI events")

  hostRecord.result = { kind = "closed" }
  local done = Task.poll(state, ctx)
  Assert.isTrue(done.complete, "the closed result completes the task")
  Assert.isNil(done.result, "completion carries no result for the script")
  Assert.equal(hostRecord.closes, 1, "completion closes the child exactly once")
  Assert.equal(lifeRecord.restores, 0, "the invoking script owns the field return, not the task")
  Assert.isNil(done.state.screen, "no live screen rides the plain task state")
  Assert.isNil(Task.validate(done.state), "the completed task state still validates")
end

function T.tests.poll_never_reopens_a_lost_handle()
  local host, hostRecord = fakeHost()
  local lifecycle = fakeLifecycle()
  local ctx = context(host, lifecycle)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  hostRecord.active = nil
  Assert.throws(function()
    Task.poll(state, ctx)
  end, "a missing live handle faults instead of reopening")
  Assert.equal(hostRecord.opens, 1, "the lost board is never recreated")
end

function T.tests.step_failure_restores_and_propagates()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local ctx = context(host, lifecycle)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  hostRecord.failStep = true
  local ok, err = pcall(Task.poll, state, ctx)
  Assert.isFalse(ok, "a failed step propagates out of the poll")
  Assert.isTrue(tostring(err):find("injected card game step failure", 1, true) ~= nil, "the original cause survives")
  Assert.equal(lifeRecord.restores, 1, "the failure restores the field the task left")
  Assert.equal(hostRecord.cancels, 1, "the failure cancels the child instead of relying on host self-close")
  Assert.isNil(hostRecord.active, "the cancelled child is no longer live after the failure")
end

-- A lost live handle likewise cancels the child before restoring:
-- the missing-handle fault must not strand a still-open child.
function T.tests.missing_handle_failure_cancels_the_child_and_restores()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local ctx = context(host, lifecycle)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  hostRecord.active = nil
  local ok, err = pcall(Task.poll, state, ctx)
  Assert.isFalse(ok, "a missing handle propagates out of the poll")
  Assert.isTrue(tostring(err):find("missing after acquisition", 1, true) ~= nil, "the original cause survives")
  Assert.equal(hostRecord.cancels, 1, "the missing-handle failure cancels the child")
  Assert.equal(lifeRecord.restores, 1, "the failure restores the field the task left")
end

-- A result-read failure likewise cancels the child before the field
-- restores: the task never leaves a live child behind a fault.
function T.tests.result_failure_cancels_the_child_and_restores()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local ctx = context(host, lifecycle)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  hostRecord.failResult = true
  local ok, err = pcall(Task.poll, state, ctx)
  Assert.isFalse(ok, "a failed result read propagates out of the poll")
  Assert.isTrue(tostring(err):find("injected card game result failure", 1, true) ~= nil, "the original cause survives")
  Assert.equal(hostRecord.cancels, 1, "the result failure cancels the child")
  Assert.isNil(hostRecord.active, "the cancelled child is no longer live after the failure")
  Assert.equal(lifeRecord.restores, 1, "the failure restores the field the task left")
end

function T.tests.cancel_releases_child_and_restores()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local ctx = context(host, lifecycle)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  Task.cancel(state, "owner cancellation", ctx)
  Assert.equal(hostRecord.cancels, 1, "cancellation releases the owned child")
  Assert.equal(lifeRecord.restores, 1, "cancellation restores the field the task left")
  Task.cancel(state, "owner cancellation", ctx)
  Assert.equal(hostRecord.cancels, 1, "a repeated cancellation stays released")
end

-- A child cleanup failure returned by the host surfaces through the
-- cancel boundary (the scheduler contains the raise and faults the
-- owner with it) only after the borrowed cover is cleared and the
-- field restored; the cancelled state is finalized first, so a
-- repeated cancellation neither repeats cleanup nor raises again.
function T.tests.cancel_surfaces_cleanup_failure_after_restoring()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local screen, screenRecord = fakeScreen(true)
  local ctx = context(host, lifecycle, screen)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  hostRecord.failCancel = true
  local ok, err = pcall(Task.cancel, state, "owner cancellation", ctx)
  Assert.isFalse(ok, "the cleanup failure surfaces out of the cancel")
  Assert.isTrue(
    tostring(err):find("injected card game cleanup failure", 1, true) ~= nil,
    "the host cleanup cause survives: " .. tostring(err)
  )
  Assert.equal(lifeRecord.restores, 1, "the field is restored before the failure surfaces")
  Assert.deepEqual(screenRecord.cleared, { 7 }, "the borrowed cover is cleared before the failure surfaces")
  Assert.equal(state.cancelled, "owner cancellation", "the cancelled state is finalized before the raise")
  Assert.isTrue(state.completed == true, "the completed state is finalized before the raise")
  Task.cancel(state, "owner cancellation", ctx)
  Assert.equal(hostRecord.cancels, 1, "a repeated cancellation repeats no cleanup")
  Assert.equal(lifeRecord.restores, 1, "a repeated cancellation restores nothing again")
end

-- Abnormal termination releases the borrowed opening cover exactly
-- once: step failure, explicit cancellation, and cancellation in
-- the completed-but-unconsumed interval all leave a visible field.
function T.tests.failure_and_cancellation_clear_the_borrowed_cover()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  local screen, screenRecord = fakeScreen(true)
  local ctx = context(host, lifecycle, screen)
  local state = Task.create({ machine = 0, city = 0 }, ctx)
  Assert.equal(state.fadeLease, 7, "creation borrows the opaque opening cover lease")
  hostRecord.failStep = true
  local ok = pcall(Task.poll, state, ctx)
  Assert.isFalse(ok, "the step failure still propagates")
  Assert.deepEqual(screenRecord.cleared, { 7 }, "the failure clears exactly the borrowed cover")
  Assert.equal(lifeRecord.restores, 1, "the failure restores the field once")

  local cancelHost = fakeHost()
  local cancelLife, cancelLifeRecord = fakeLifecycle()
  local cancelScreen, cancelScreenRecord = fakeScreen(true)
  local cancelCtx = context(cancelHost, cancelLife, cancelScreen)
  local cancelState = Task.create({ machine = 0, city = 0 }, cancelCtx)
  Task.cancel(cancelState, "owner cancellation", cancelCtx)
  Assert.deepEqual(cancelScreenRecord.cleared, { 7 }, "cancellation clears the borrowed cover")
  Assert.equal(cancelLifeRecord.restores, 1, "cancellation restores the field once")
  Task.cancel(cancelState, "owner cancellation", cancelCtx)
  Assert.deepEqual(cancelScreenRecord.cleared, { 7 }, "a repeated cancellation clears nothing again")

  -- Completion leaves restoration to the script, but cancellation
  -- landing before the scheduler resumes that script owns it now.
  local gapHost, gapHostRecord = fakeHost()
  local gapLife, gapLifeRecord = fakeLifecycle()
  local gapScreen, gapScreenRecord = fakeScreen(true)
  local gapCtx = context(gapHost, gapLife, gapScreen)
  local gapState = Task.create({ machine = 0, city = 0 }, gapCtx)
  gapHostRecord.result = { kind = "closed" }
  local done = Task.poll(gapState, gapCtx)
  Assert.isTrue(done.complete, "the closed child completes the task")
  Assert.equal(gapLifeRecord.restores, 0, "normal completion still leaves the restore to the script")
  Assert.deepEqual(gapScreenRecord.cleared, {}, "normal completion clears no cover")
  Task.cancel(gapState, "owner cancellation", gapCtx)
  Assert.equal(gapLifeRecord.restores, 1, "gap cancellation restores the field the script never reached")
  Assert.deepEqual(gapScreenRecord.cleared, { 7 }, "gap cancellation clears the borrowed cover")

  -- A newer fade owns the generation once the script's own fade-in
  -- starts: a late cancellation must not clear the unrelated cover.
  local staleHost, staleHostRecord = fakeHost()
  local staleLife, staleLifeRecord = fakeLifecycle()
  local staleScreen, staleScreenRecord = fakeScreen(true)
  local staleCtx = context(staleHost, staleLife, staleScreen)
  local staleState = Task.create({ machine = 0, city = 0 }, staleCtx)
  staleHostRecord.result = { kind = "closed" }
  Task.poll(staleState, staleCtx)
  staleLifeRecord.present = true
  staleScreenRecord.lease = 8
  Task.cancel(staleState, "owner cancellation", staleCtx)
  Assert.equal(staleScreenRecord.lease, 8, "a stale lease never clears a newer fade")
  Assert.equal(staleLifeRecord.restores, 0, "an already-present world is not restored again")

  -- Without an opaque opening cover there is nothing to borrow.
  local plainHost = fakeHost()
  local plainLife = fakeLifecycle()
  local plainScreen, plainScreenRecord = fakeScreen(false)
  local plainCtx = context(plainHost, plainLife, plainScreen)
  local plainState = Task.create({ machine = 0, city = 0 }, plainCtx)
  Assert.isNil(plainState.fadeLease, "a non-opaque cover is never borrowed")
  Task.cancel(plainState, "owner cancellation", plainCtx)
  Assert.deepEqual(plainScreenRecord.cleared, {}, "nothing borrowed means nothing cleared")
end

function T.tests.open_failure_restores_and_propagates()
  local host, hostRecord = fakeHost()
  local lifecycle, lifeRecord = fakeLifecycle()
  function host.open()
    error("injected card game open failure", 0)
  end
  local ctx = context(host, lifecycle)
  local ok, err = pcall(Task.create, { machine = 0, city = 0 }, ctx)
  Assert.isFalse(ok, "a failed open propagates out of creation")
  Assert.isTrue(tostring(err):find("injected card game open failure", 1, true) ~= nil, "the original cause survives")
  Assert.equal(hostRecord.opens, 0, "the failed open owns no child")
  Assert.equal(lifeRecord.restores, 1, "the failed open restores the leave it took")
end

return T
