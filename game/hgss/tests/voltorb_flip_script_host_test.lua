-- Script-owned card game host: one live child behind the bound
-- preparation seam, scheduler-event stepping, one retained terminal
-- result, stale-handle rejection, and idempotent teardown. The real
-- composition, screen, and controller compose over a scripted lease
-- and a recorded draw stream; score and wallet stay with their owners.

local Assert = require("tests.support.Assert")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    tags = { "voltorb-flip" },
  },
  tests = {},
}

local PLACEMENT = { 14, 15, 12, 3, 22, 16, 7, 21, 10, 2, 18, 4, 19, 17, 1, 20, 5, 24, 8, 6, 11, 9, 0, 23, 13 }

---@return table stream
local function drawStream()
  local stream = { count = 0, selection = 0, place = 1 }
  function stream.draw(_label)
    stream.count = stream.count + 1
    if stream.selection ~= nil then
      local selection = stream.selection
      stream.selection = nil
      return selection
    end
    local value = PLACEMENT[stream.place]
    Assert.notNil(value, "the scripted placement stream is not exhausted")
    stream.place = stream.place + 1
    return value --[[@as integer]]
  end
  return stream
end

---@return table lease, table record
local function scriptedLease(kind)
  local record = { prepares = 0, releases = 0 }
  local lease = {}
  function lease:prepare()
    record.prepares = record.prepares + 1
    if kind == "failed" then
      return { kind = "failed", error = "injected host preparation failure" }
    end
    if kind == "pending" then
      return { kind = "pending" }
    end
    return { kind = "ready", assets = { renderer = { drawPair = function() end } } }
  end
  function lease:release()
    record.releases = record.releases + 1
    return nil
  end
  return lease, record
end

---@param kind string
---@return table runtime, table record, table stream
local function fakeRuntime(kind)
  local lease, leaseRecord = scriptedLease(kind)
  local stream = drawStream()
  local stats = { events = {} }
  function stats:awardScriptScoreEvent(eventId)
    self.events[#self.events + 1] = eventId
  end
  local topology = ScreenTopology.dualDisplay(
    { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
    { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
  )
  local function visual()
    return { asset = "voltorb-host-test-prompt", rect = { x = 0, y = 0, width = 48, height = 32 } }
  end
  local runtime = {
    playerData = {
      profile = { coins = 100 },
      options = {},
    },
    gameStats = stats,
    pokegearRandom = {
      mt = function(_self, label)
        return stream.draw(label)
      end,
    },
    uiManifest = {
      assets = {
        ["voltorb-host-test-prompt"] = {
          image = "assets/generated/voltorb-flip/prompt-test.g4im",
          width = 48,
          height = 32,
        },
      },
      yesNoPrompt = {
        shapes = {
          compact = {
            yes = { normal = visual(), selected = visual() },
            no = { normal = visual(), selected = visual() },
          },
        },
      },
    },
    presentationDisplay = { width = 512, height = 384, topology = topology, pixelRatio = 1, signature = "host-test" },
    _voltorbFlipPreparation = {
      acquire = function()
        return lease
      end,
    },
  }
  return runtime, leaseRecord, stream
end

local Host = require("game.hgss.src.voltorbflip.VoltorbFlipScriptHost")

function T.tests.opens_one_child_and_rejects_concurrent_and_stale_handles()
  local runtime, leaseRecord = fakeRuntime("pending")
  local host = Host.new({ runtime = runtime })
  Assert.isFalse(host:isActive(), "a fresh host owns no child")
  Assert.isNil(host:activeHandle(), "a fresh host publishes no handle")
  local handle = host:open({ machine = 0, city = 0 })
  Assert.isTrue(host:isActive(), "the opened host owns its child")
  Assert.equal(host:activeHandle(), handle, "the live handle is the opened identity")
  Assert.throws(function()
    host:open({ machine = 0, city = 0 })
  end, "a concurrent open is rejected")
  Assert.throws(function()
    host:step({ id = 999 }, {})
  end, "a stale handle cannot step the child")
  Assert.throws(function()
    host:result({ id = 999 })
  end, "a stale handle cannot read the result")
  Assert.isNil(host:result(handle), "no terminal result exists while preparing")
  host:step(handle, {})
  local status = host:status()
  Assert.notNil(status, "the live child publishes its status")
  Assert.isTrue(status.preparing == true, "the pending lease keeps the child preparing")
  Assert.equal(leaseRecord.releases, 0, "stepping a pending child releases nothing")
  host:cancelPointerCapture()
  host:dispose()
  Assert.isFalse(host:isActive(), "disposal releases the child")
  Assert.equal(leaseRecord.releases, 1, "disposal releases the lease exactly once")
end

function T.tests.ready_child_initializes_once_and_close_releases_once()
  local runtime, leaseRecord, stream = fakeRuntime("ready")
  local host = Host.new({ runtime = runtime })
  local handle = host:open({ machine = 0, city = 1 })
  host:step(handle, {})
  local status = host:status()
  Assert.isTrue(status.preparing == false, "the ready lease commits preparation")
  host:step(handle, {})
  local view = host:status().view
  Assert.equal(view.messageId, 15, "the first editor step reaches the main menu")
  Assert.deepEqual(runtime.gameStats.events, { 6 }, "initialization awards the score event exactly once")
  local drawsAtMenu = stream.count
  host:step(handle, {})
  Assert.equal(stream.count, drawsAtMenu, "idle menu steps draw nothing further")
  Assert.isNil(host:close(handle), "a clean close reports no cleanup failure")
  Assert.equal(leaseRecord.releases, 1, "close releases the lease exactly once")
  Assert.isNil(host:result(handle), "the retained publication serves one post-close read")
  Assert.throws(function()
    host:result(handle)
  end, "a second post-close read is stale")
end

function T.tests.failed_preparation_propagates_and_releases()
  local runtime, leaseRecord = fakeRuntime("failed")
  local host = Host.new({ runtime = runtime })
  local handle = host:open({ machine = 0, city = 0 })
  local ok, err = pcall(function()
    host:step(handle, {})
  end)
  Assert.isFalse(ok, "a preparation failure propagates out of the step")
  Assert.isTrue(
    tostring(err):find("injected host preparation failure", 1, true) ~= nil,
    "the original preparation cause survives"
  )
  Assert.isFalse(host:isActive(), "the failed child is released")
  Assert.equal(leaseRecord.releases, 1, "the failed open releases its lease exactly once")
  Assert.deepEqual(runtime.gameStats.events, {}, "a failed open awards no score")
end

function T.tests.dispose_is_idempotent_and_refuses_reopen()
  local runtime, leaseRecord = fakeRuntime("ready")
  local host = Host.new({ runtime = runtime })
  local handle = host:open({ machine = 0, city = 0 })
  host:dispose()
  host:dispose()
  Assert.isFalse(host:isActive(), "a disposed host owns nothing")
  Assert.equal(leaseRecord.releases, 1, "repeated disposal releases exactly once")
  Assert.throws(function()
    host:open({ machine = 0, city = 0 })
  end, "a disposed host refuses new children")
  Assert.throws(function()
    host:step(handle, {})
  end, "a disposed host has no live handle to step")
end

return T
