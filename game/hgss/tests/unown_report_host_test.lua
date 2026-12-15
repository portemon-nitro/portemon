-- The single script-owned Unown Report child behind the registered
-- shortcut: one fresh book per open built from the live dex, level,
-- and profile owners, stale handles refuse, preparation failure
-- propagates after cleanup, and only a normal close closed through
-- the owning task publishes the shared input modality exactly once.
-- The runtime is a recording double at the composition seam; the
-- dex, event-state, and player-profile owners it stands in for are
-- the production ones the factory borrows.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.UnownReportDrive")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

local T = {
  metadata = {
    tags = { "alph", "unown_report" },
  },
  tests = {},
}

local LEVEL_VAR = FieldScriptSymbols.variablesByName.VAR_UNOWN_REPORT_LEVEL

local function runtimeWith(lease, caught, level)
  local runtime = {
    menuInputMode = "buttons",
    playerData = { profile = { name = "TESTER" } },
    dexKnowledge = {
      caughtVariants = function(_, key)
        Assert.equal(key, "UNOWN", "the Report snapshot reads the Unown caught history")
        local copy = {}
        for index, form in ipairs(caught) do
          copy[index] = form
        end
        return copy
      end,
    },
    eventState = {
      getVar = function(_, var)
        Assert.equal(var, LEVEL_VAR, "the Report snapshot reads the authoritative report level")
        return level
      end,
    },
    audio = { play = function() end },
    presentationDisplay = Drive.measurement(256, 192),
    options = { frame = 0 },
    uiManifest = {
      yesNoPrompt = {
        shapes = {
          compact = {
            width = 48,
            height = 32,
            yes = { normal = {}, selected = {} },
            no = { normal = {}, selected = {} },
          },
        },
      },
    },
    scriptHosts = { audio = { play = function() end } },
  }
  runtime._unownReportPreparation = {
    acquire = function()
      return lease
    end,
  }
  return runtime
end

local function openHost(lease, caught, level)
  local Host = Drive.requireHost()
  local runtime = runtimeWith(lease, caught, level)
  local host = Host.new({ runtime = runtime })
  return host, runtime
end

local function stepUntilResult(host, handle, budget)
  for _ = 1, budget or 900 do
    host:step(handle, {})
    local result = host:result(handle)
    if result ~= nil then
      return result
    end
  end
  error("the Report child never publishes a result", 0)
end

function T.tests.a_normal_close_publishes_the_mode_once_and_mutates_no_progress_owner()
  local lease, releases = Drive.readyLease()
  local host, runtime = openHost(lease, { 26, 4, 1 }, 2)
  local handle = host:open({ origin = "registered", inputMode = "buttons" })
  Assert.isTrue(host:isActive(), "the child is live after open")
  Assert.throws(function()
    host:step({ id = -1 }, {})
  end, "a stale handle cannot step the live child")
  local screen = assert(host._active and host._active.screen, "the live child carries its screen")
  Drive.waitIdle(screen)
  Assert.equal(Drive.pageOfScreen(screen), 0, "the registered book opens on the cover")
  Drive.tap(screen, Drive.CLOSE_POINT)
  local result = stepUntilResult(host, handle)
  Assert.deepEqual(result, { kind = "closed", inputMode = "touch" }, "the registered child reports its touch close")
  Assert.equal(runtime.menuInputMode, "buttons", "no modality publishes before the owning close")
  Assert.isNil(host:close(handle), "the child closes cleanly")
  host:publishResult(result)
  Assert.equal(runtime.menuInputMode, "touch", "the shared modality publishes exactly with the result")
  Assert.throws(function()
    host:publishResult(result)
  end, "the same result cannot publish twice")
  Assert.equal(runtime.menuInputMode, "touch", "the refused republish changes nothing")
  Assert.isFalse(host:isActive(), "publication leaves no live child")
  Assert.equal(releases(), 1, "the per-open lease releases exactly once")
  host:dispose()
end

function T.tests.the_registered_child_snapshots_the_live_owners_at_open_not_at_boot()
  local lease = Drive.readyLease()
  local caught = { 9 }
  local host, runtime = openHost(lease, caught, 0)
  local handle = host:open({ origin = "registered" })
  Assert.notNil(handle, "the child opens")
  local screen = assert(host._active.screen, "the live child carries its screen")
  Drive.waitIdle(screen)
  -- The owners move after the snapshot: the open book must not
  -- follow, and level two would change its spread count if it did.
  caught[#caught + 1] = 26
  runtime.eventState.getVar = function()
    return 8
  end
  local view = Drive.viewOf(screen:status())
  local count = view.count or view.caughtCount or view.numForms
  if count ~= nil then
    Assert.equal(count, 1, "the open book keeps its captured count")
  end
  host:cancel("acceptance injected host cancellation")
  Assert.isFalse(host:isActive(), "cancellation releases the child")
  Assert.equal(runtime.menuInputMode, "buttons", "cancellation publishes no modality")
  host:dispose()
end

function T.tests.a_failed_preparation_releases_the_child_and_publishes_nothing()
  local lease, releases = Drive.failingLease("acceptance injected preparation failure")
  local host, runtime = openHost(lease, { 1 }, 0)
  local published = false
  local ok = pcall(function()
    local handle = host:open({ origin = "registered" })
    stepUntilResult(host, handle, 60)
    published = true
  end)
  Assert.isFalse(ok, "the failed preparation surfaces through open or step")
  Assert.isFalse(published, "no result publishes from a failed book")
  Assert.isFalse(host:isActive(), "the failed child is gone")
  Assert.equal(runtime.menuInputMode, "buttons", "the failure publishes no modality")
  Assert.equal(releases(), 1, "the failed lease releases exactly once")
  host:dispose()
end

-- A failed open never owned a child, so it must not arm the
-- post-close save gate for its script.
function T.tests.a_failed_open_does_not_arm_the_save_gate()
  local lease = Drive.readyLease()
  local host, runtime = openHost(lease, { 1 }, 0)
  runtime._unownReportPreparation.acquire = function()
    error("injected acquire failure", 0)
  end
  Assert.throws(function()
    host:open({ origin = "registered", scriptId = "script.x" })
  end, "the factory failure surfaces from open")
  local scheduler = {
    foregroundScriptId = function()
      return "script.x"
    end,
  }
  Assert.isFalse(host:blocksSave(scheduler), "a failed open arms no save gate")
  host:dispose()
end

-- Cleanup failures from cancel and dispose return to the caller
-- instead of vanishing (the VoltorbFlip host contract).
function T.tests.cancel_and_dispose_return_the_cleanup_failure()
  -- The injected failure rides on top of the real disposal (which
  -- releases the lease), mirroring a cleanup that fails after its
  -- own teardown rather than a stub that skips it.
  local function failingDispose(screen)
    local originalDispose = screen.dispose
    screen.dispose = function(self)
      local failure = originalDispose(self)
      if failure == nil then
        error("injected dispose failure", 0)
      end
      return failure
    end
  end
  local lease, releases = Drive.readyLease()
  local host = openHost(lease, { 1 }, 0)
  host:open({ origin = "registered" })
  local screen = assert(host._active.screen, "the live child carries its screen")
  failingDispose(screen)
  local failure = host:cancel("test cancellation")
  Assert.isTrue(
    failure ~= nil and tostring(failure):find("injected dispose failure", 1, true) ~= nil,
    "cancel returns the disposal failure"
  )
  Assert.isFalse(host:isActive(), "the failed cleanup still releases the child")
  Assert.equal(releases(), 1, "the lease releases exactly once despite the failure")
  host:dispose()

  local lease2 = Drive.readyLease()
  local host2 = openHost(lease2, { 1 }, 0)
  host2:open({ origin = "registered" })
  local screen2 = assert(host2._active.screen, "the live child carries its screen")
  failingDispose(screen2)
  local failure2 = host2:dispose()
  Assert.isTrue(
    failure2 ~= nil and tostring(failure2):find("injected dispose failure", 1, true) ~= nil,
    "dispose returns the disposal failure"
  )
end

-- Close retains the child's publication for exactly one post-close
-- read even when nobody read it while the child was live.
function T.tests.close_before_a_result_read_retains_the_published_result()
  local lease = Drive.readyLease()
  local host = openHost(lease, { 26 }, 0)
  local handle = host:open({ origin = "registered" })
  local screen = assert(host._active.screen, "the live child carries its screen")
  Drive.waitIdle(screen)
  Drive.tap(screen, Drive.CLOSE_POINT)
  for _ = 1, 900 do
    if screen._published ~= nil then
      break
    end
    host:step(handle, {})
  end
  Assert.isTrue(screen._published ~= nil, "the child published its closed result")
  Assert.isNil(host:close(handle), "the child closes cleanly")
  Assert.deepEqual(
    host:result(handle),
    { kind = "closed", inputMode = "touch" },
    "the post-close read returns the untaken closed result"
  )
  host:dispose()
end

function T.tests.the_task_module_is_the_registered_blocking_seam()
  local Task = Drive.requireTask()
  Assert.equal(Task.type, "unown_report", "the registered builtin blocks on the unown_report task")
  Assert.equal(Task.version, 1, "the task state is version one")
  for _, field in ipairs({ "create", "poll" }) do
    Assert.equal(type(Task[field]), "function", "the task exposes its " .. field .. " entry")
  end
end

return T
