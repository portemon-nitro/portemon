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
  end
  return host, record
end

---@return table lifecycle, table record
local function fakeLifecycle()
  local record = { leaves = 0, restores = 0 }
  local lifecycle = {}
  function lifecycle:leave()
    record.leaves = record.leaves + 1
  end
  function lifecycle:restore()
    record.restores = record.restores + 1
  end
  return lifecycle, record
end

---@param host table
---@param lifecycle table
---@return table ctx
local function context(host, lifecycle)
  return { services = { voltorbFlip = host, overworld = lifecycle }, instance = {}, input = {} }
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
