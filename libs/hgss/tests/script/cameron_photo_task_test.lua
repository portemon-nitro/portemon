-- Photographer script task protocol: creation validates the literal
-- photo index, the first poll opens the one capture child, polls block
-- until that child's terminal result, a refusal completes with no
-- result variable, an unknown photo faults, a lost handle is never
-- reopened, and cancellation releases the child and its borrowed
-- opening cover exactly once while publishing nothing itself.

local Assert = require("tests.support.Assert")

local T = {
  metadata = {
    tags = { "cameron-photo" },
  },
  tests = {},
}

-- Loaded lazily so a missing capture task reports as the missing
-- behavior under test rather than as a suite load failure.
local loadOk, LoadedTask = pcall(require, "libs.hgss.src.script.tasks.CameronPhotoTask")

local function requireTask()
  Assert.isTrue(loadOk, "the photographer command needs its blocking script task")
  return assert(LoadedTask)
end

---@return table host, table record
local function fakeHost(screen, screenRecord)
  local record = {
    opens = 0,
    closes = 0,
    cancels = 0,
    active = nil,
    terminal = nil,
    failStep = false,
  }
  local host = {}
  local function clearBorrowedCover()
    if screen ~= nil and record.borrowedLease ~= nil and type(screen.clearIfCurrent) == "function" then
      screen:clearIfCurrent(record.borrowedLease)
    end
  end
  function host:open(request)
    record.opens = record.opens + 1
    record.request = request
    record.active = { id = record.opens }
    if screen ~= nil and type(screen.currentLease) == "function" and screen:isOpaque() then
      record.borrowedLease = screen:currentLease()
    end
    return record.active
  end
  function host:activeHandle()
    return record.active
  end
  function host:step(handle, _events)
    Assert.equal(handle, record.active, "the task steps only its live child")
    record.steps = (record.steps or 0) + 1
    if record.failStep then
      error("injected capture step failure", 0)
    end
  end
  function host:advance(handle)
    return self:step(handle, {})
  end
  function host:result(handle)
    Assert.equal(handle, record.active, "the task reads only its live child")
    return record.terminal
  end
  function host:status()
    if record.terminal ~= nil then
      return record.terminal
    end
    if record.active ~= nil then
      return { phase = "pending" }
    end
    return nil
  end
  function host:isActive()
    return record.active ~= nil
  end
  function host:blocksSave(_scheduler)
    return record.active ~= nil
  end
  function host:close(handle)
    Assert.equal(handle, record.active, "the task closes only its live child")
    record.closes = record.closes + 1
    record.active = nil
    return nil
  end
  function host:cancel(_reason)
    record.cancels = record.cancels + 1
    clearBorrowedCover()
    record.active = nil
    return nil
  end
  function host:dispose()
    record.active = nil
    return nil
  end
  return host, record, clearBorrowedCover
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
---@param screen table?
---@return table ctx
local function context(host, screen)
  return {
    services = { photoCapture = host, screen = screen },
    instance = { scriptId = "test-photographer-script" },
    input = {},
  }
end

local function capturedTerminal()
  return {
    kind = "closed",
    outcome = "captured",
    status = "complete",
    complete = true,
    captured = true,
    refused = false,
  }
end

local function refusedTerminal(reason)
  return {
    kind = "closed",
    outcome = "refused",
    status = "refused",
    complete = true,
    captured = false,
    refused = true,
    reason = reason,
  }
end

function T.tests.create_validates_the_literal_index_and_polls_open_once()
  local Task = requireTask()
  local host, record = fakeHost(nil, nil)
  local ctx = context(host, nil)
  for _, bad in ipairs({ 93, -1, 0.5 }) do
    Assert.throws(function()
      Task.create({ photoId = bad }, ctx)
    end, "a photo index outside the authored rows is rejected")
  end
  Assert.throws(function()
    Task.create({}, ctx)
  end, "a missing photo index is rejected")
  Assert.throws(function()
    Task.create({ photoId = "0" }, ctx)
  end, "a symbolic photo index is rejected")
  Assert.equal(record.opens, 0, "rejected requests open nothing")

  local state = Task.create({ photoId = 53 }, ctx)
  Assert.isNil(Task.validate(state), "the created task state validates")
  Assert.notNil(Task.validate({}), "a partial task state does not validate")
  Assert.notNil(
    Task.validate({ photoId = 53, handle = {} }), --[[@as table]]
    "live child state never validates as plain task state"
  )
  local first = Task.poll(state, ctx)
  Assert.isFalse(first.complete, "the opening poll blocks the script")
  Assert.equal(record.opens, 1, "the first poll opens the one child exactly once")
  Assert.equal(record.request.photoId, 53, "the literal photo index reaches the host")
  Assert.equal(record.request.scriptId, "test-photographer-script", "the owning script reaches the host")
end

function T.tests.create_without_the_capture_service_faults_before_opening()
  local Task = requireTask()
  local ctx = { services = {}, instance = { scriptId = "test" }, input = {} }
  Assert.throws(function()
    Task.create({ photoId = 0 }, ctx)
  end, "a missing capture service faults creation")
end

function T.tests.poll_blocks_until_the_terminal_and_completes_without_a_result()
  local Task = requireTask()
  local host, record = fakeHost(nil, nil)
  local ctx = context(host, nil)
  local state = Task.create({ photoId = 0 }, ctx)
  Task.poll(state, ctx)
  local pending = Task.poll(state, ctx)
  Assert.isFalse(pending.complete, "a pending capture keeps the script blocked")
  Assert.equal(record.opens, 1, "polling never reopens the child")

  record.terminal = capturedTerminal()
  local done = Task.poll(state, ctx)
  Assert.isTrue(done.complete, "the captured terminal completes the source command")
  Assert.isNil(done.result, "the source command publishes no result variable")
  Assert.equal(record.opens, 1, "completion opens nothing new")
  local again = Task.poll(done.state, ctx)
  Assert.isTrue(again.complete, "a consumed completion stays complete")
end

function T.tests.a_refused_capture_completes_on_a_later_poll_without_publishing()
  local Task = requireTask()
  for _, reason in ipairs({ "full", "no_living_lead" }) do
    local host, record = fakeHost(nil, nil)
    local ctx = context(host, nil)
    local state = Task.create({ photoId = 0 }, ctx)
    record.terminal = refusedTerminal(reason)
    local first = Task.poll(state, ctx)
    Assert.isFalse(first.complete, "a refusal never resumes the script on the dispatch poll")
    local done = Task.poll(first.state or state, ctx)
    Assert.isTrue(done.complete, "the " .. reason .. " refusal yields once and completes")
    Assert.isNil(done.result, "a refusal publishes no result variable")
    Assert.equal(record.opens, 1, "a refusal opens the child once and never reopens it")
  end
end

function T.tests.an_unknown_photo_terminal_faults_instead_of_completing()
  local Task = requireTask()
  local host, record = fakeHost(nil, nil)
  local ctx = context(host, nil)
  local state = Task.create({ photoId = 0 }, ctx)
  Task.poll(state, ctx)
  record.terminal = refusedTerminal("unknown_photo")
  Assert.throws(function()
    Task.poll(state, ctx)
  end, "an unknown photo index faults the command instead of pretending a capture")
  Assert.equal(record.opens, 1, "the fault never reopens the child")
end

function T.tests.a_lost_handle_faults_and_is_never_reopened()
  local Task = requireTask()
  local host, record = fakeHost(nil, nil)
  local ctx = context(host, nil)
  local state = Task.create({ photoId = 0 }, ctx)
  Task.poll(state, ctx)
  record.active = nil
  Assert.throws(function()
    Task.poll(state, ctx)
  end, "a capture child lost after admission faults the command")
  Assert.equal(record.opens, 1, "the lost child is never silently reopened")
end

function T.tests.a_step_failure_cancels_the_child_and_propagates()
  local Task = requireTask()
  local host, record = fakeHost(nil, nil)
  local ctx = context(host, nil)
  local state = Task.create({ photoId = 0 }, ctx)
  Task.poll(state, ctx)
  record.failStep = true
  Assert.throws(function()
    Task.poll(state, ctx)
  end, "the child's failure propagates to the scheduler")
  Assert.equal(record.cancels, 1, "the failed child is cancelled exactly once")
  Assert.isNil(record.active, "no live child survives the failure")
end

function T.tests.normal_completion_keeps_the_borrowed_opening_cover_for_the_script_tail()
  local Task = requireTask()
  local screen, screenRecord = fakeScreen(true)
  local host, record = fakeHost(screen, screenRecord)
  local ctx = context(host, screen)
  local state = Task.create({ photoId = 0 }, ctx)
  Task.poll(state, ctx)
  record.terminal = capturedTerminal()
  local done = Task.poll(state, ctx)
  Assert.isTrue(done.complete, "the captured child completes the blocking command")
  Assert.equal(screenRecord.lease, 7, "normal completion leaves the script's opening cover generation intact")
  Assert.equal(#screenRecord.cleared, 0, "normal completion never clears the retained fade cover")
end

function T.tests.cancel_releases_the_child_and_the_borrowed_cover_exactly_once()
  local Task = requireTask()
  local screen, screenRecord = fakeScreen(true)
  local host, record = fakeHost(screen, screenRecord)
  local ctx = context(host, screen)
  local state = Task.create({ photoId = 0 }, ctx)
  Task.poll(state, ctx)
  Task.cancel(state, "capture cancelled", ctx)
  Assert.equal(record.cancels, 1, "cancellation releases the child exactly once")
  Assert.isNil(screenRecord.lease, "the borrowed opening cover is retired on cancellation")
  Task.cancel(state, "capture cancelled again", ctx)
  Assert.equal(record.cancels, 1, "a repeated cancellation stays a no-op")
end

function T.tests.cancel_never_clears_a_newer_cover_generation()
  local Task = requireTask()
  local screen, screenRecord = fakeScreen(true)
  local host, record = fakeHost(screen, screenRecord)
  local ctx = context(host, screen)
  local state = Task.create({ photoId = 0 }, ctx)
  Task.poll(state, ctx)
  screenRecord.lease = 9
  Task.cancel(state, "capture cancelled", ctx)
  Assert.equal(screenRecord.lease, 9, "a newer fade generation survives this task's cancellation")
  Assert.equal(record.cancels, 1, "the child is still released exactly once")
end

return T
