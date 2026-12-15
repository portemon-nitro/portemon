-- The single script-owned Ruins of Alph inscription child: close
-- retains an untaken terminal result for one post-close read, and
-- cancel/dispose return the child's cleanup failure to the caller
-- (the VoltorbFlip host contract) instead of dropping it. The
-- runtime is a recording double at the preparation seam; the
-- screen is the production one.

local Assert = require("tests.support.Assert")
local Host = require("game.hgss.src.alph.AlphInscriptionHost")

local T = {
  metadata = {
    tags = { "alph", "inscription" },
  },
  tests = {},
}

local function readyLease()
  local releases = 0
  local lease = {
    prepare = function()
      return { kind = "ready", assets = {} }
    end,
    release = function()
      releases = releases + 1
    end,
  }
  return lease, function()
    return releases
  end
end

local function openHost(lease)
  local runtime = {
    audio = { play = function() end },
    scriptHosts = { audio = { play = function() end } },
  }
  runtime._alphInscriptionPreparation = {
    acquire = function()
      return lease
    end,
  }
  return Host.new({ runtime = runtime }), runtime
end

function T.tests.close_before_a_result_read_retains_the_published_result()
  local lease, releases = readyLease()
  local host = openHost(lease)
  local handle = host:open({ clueId = 1, scriptId = "script.x" })
  host:step(handle, {})
  host:step(handle, { { type = "confirm" } })
  local screen = assert(host._active.screen, "the live child carries its screen")
  Assert.isTrue(screen._published ~= nil, "the child published its closed result")
  Assert.isNil(host:close(handle), "the child closes cleanly")
  Assert.deepEqual(host:result(handle), { kind = "closed" }, "the post-close read returns the untaken result")
  Assert.equal(releases(), 1, "the lease releases exactly once")
  host:dispose()
end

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
  local lease, releases = readyLease()
  local host = openHost(lease)
  host:open({ clueId = 0 })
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

  local lease2 = readyLease()
  local host2 = openHost(lease2)
  host2:open({ clueId = 0 })
  local screen2 = assert(host2._active.screen, "the live child carries its screen")
  failingDispose(screen2)
  local failure2 = host2:dispose()
  Assert.isTrue(
    failure2 ~= nil and tostring(failure2):find("injected dispose failure", 1, true) ~= nil,
    "dispose returns the disposal failure"
  )
end

return T
