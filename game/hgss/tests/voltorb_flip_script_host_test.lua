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
    local glyph = { kind = "glyph", code = 65, text = "A" }
    local menuMessage = {}
    for _ = 1, 9 do
      menuMessage[#menuMessage + 1] = glyph
    end
    menuMessage[#menuMessage + 1] = { kind = "eos" }
    return {
      kind = "ready",
      assets = {
        manifest = { messages = { [15] = menuMessage } },
        images = {},
        renderer = { drawPair = function() end },
        prompt = { draw = function() end },
        continuationCursor = { path = "cursor", cycle = { 0 }, framePrinterTicks = 1, placement = { x = 0, y = 0 }, quads = {} },
        text0 = {},
        text1 = {},
        text4 = {},
        window = {},
      },
    }
  end
  function lease:release()
    record.releases = record.releases + 1
    return nil
  end
  return lease, record
end

---@param kind string
---@param options table? saved presentation options beside the profile
---@return table runtime, table record, table stream
local function fakeRuntime(kind, options)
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
    audio = {
      play = function() end,
      playFanfare = function() end,
      isEffectPlaying = function()
        return false
      end,
      isAnyEffectPlaying = function()
        return false
      end,
      isFanfarePlaying = function()
        return false
      end,
    },
    playerData = {
      profile = { coins = 100, name = "GOLD" },
      options = options or { textSpeed = "mid", textFrame = 0 },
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
  -- The entry wedge wipes in before the workflow's first tick.
  local view = host:status().view
  for _ = 1, 12 do
    if view.messageId == 15 then
      break
    end
    host:step(handle, {})
    view = host:status().view
  end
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

-- The real composition borrows the canonical playerData.options
-- sibling (never a profile field): its frame reaches the view and
-- its speed retimes the printer -- slow reveals one glyph every
-- three ticks, fastest two glyphs per tick.
function T.tests.composition_applies_saved_text_options()
  local slowRuntime = fakeRuntime("ready", { textSpeed = "slow", textFrame = 3 })
  local slowHost = Host.new({ runtime = slowRuntime })
  local slowHandle = slowHost:open({ machine = 0, city = 0 })
  slowHost:step(slowHandle, {})
  slowHost:step(slowHandle, {})
  local slowView = slowHost:status().view
  Assert.equal(slowView.frameIndex, 3, "the saved text frame reaches the composed view")
  Assert.equal(slowView.printerRevealed, 0, "the initializing tick prints nothing yet")
  -- Retail slow cadence is eight ticks per glyph: the entry wedge
  -- finishes and the controller initializes before printing starts.
  for _ = 1, 12 do
    if slowHost:status().view.messageId == 15 then
      break
    end
    slowHost:step(slowHandle, {})
  end
  Assert.equal(slowHost:status().view.messageId, 15, "slow composition reaches the main menu")
  for _ = 1, 7 do
    slowHost:step(slowHandle, {})
    Assert.equal(slowHost:status().view.printerRevealed, 0, "slow speed holds the first glyph for eight ticks")
  end
  slowHost:step(slowHandle, {})
  Assert.equal(slowHost:status().view.printerRevealed, 1, "slow speed reveals one glyph on the eighth tick")
  slowHost:dispose()

  local fastRuntime = fakeRuntime("ready", { textSpeed = "fastest", textFrame = 1 })
  local fastHost = Host.new({ runtime = fastRuntime })
  local fastHandle = fastHost:open({ machine = 0, city = 0 })
  fastHost:step(fastHandle, {})
  fastHost:step(fastHandle, {})
  Assert.equal(fastHost:status().view.frameIndex, 1, "the fastest record carries its own frame")
  for _ = 1, 12 do
    if fastHost:status().view.messageId == 15 then
      break
    end
    fastHost:step(fastHandle, {})
  end
  fastHost:step(fastHandle, {})
  Assert.equal(fastHost:status().view.printerRevealed, 2, "fastest speed reveals two glyphs per tick")
  fastHost:dispose()
end

-- Entry through the real composition reaches the audio owner only
-- with real cues: the resource-only entry load starts no music,
-- replaces no playing music, and never hands a scene token to the
-- effect or fanfare lanes.
function T.tests.entry_through_composition_plays_no_scene_or_music()
  local runtime = fakeRuntime("ready")
  local heard = {}
  local function recorder(lane)
    return function(_, sequence)
      heard[#heard + 1] = lane .. ":" .. tostring(sequence)
    end
  end
  runtime.audio.play = recorder("effect")
  runtime.audio.playFanfare = recorder("fanfare")
  runtime.audio.playMusic = recorder("music")
  runtime.audio.startMusic = recorder("music-start")
  runtime.audio.stopMusic = recorder("music-stop")
  local host = Host.new({ runtime = runtime })
  local handle = host:open({ machine = 0, city = 0 })
  host:step(handle, {})
  local view = host:status().view
  for _ = 1, 12 do
    if view.messageId == 15 then
      break
    end
    host:step(handle, {})
    view = host:status().view
  end
  Assert.equal(view.messageId, 15, "entry initializes to the main menu through composition")
  Assert.deepEqual(runtime.gameStats.events, { 6 }, "entry initialization ran before the audio boundary is judged")
  Assert.deepEqual(heard, {}, "entry plays no effect, fanfare, or music through the audio owner")
  host:dispose()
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

-- A retained terminal result never survives host disposal or a
-- failed reopen: one stale read after either must fault, not
-- answer with the previous child's publication.
function T.tests.retained_result_dies_with_disposal_and_failed_reopen()
  local runtime = fakeRuntime("ready")
  local host = Host.new({ runtime = runtime })
  local handle = host:open({ machine = 0, city = 0 })
  Assert.isNil(host:close(handle), "the close is clean")
  host:dispose()
  Assert.throws(function()
    host:result(handle)
  end, "disposal clears the retained terminal result")

  local reopenRuntime = fakeRuntime("ready")
  local reopenHost = Host.new({ runtime = reopenRuntime })
  local first = reopenHost:open({ machine = 0, city = 0 })
  Assert.isNil(reopenHost:close(first), "the first close is clean")
  reopenRuntime._voltorbFlipPreparation = nil
  Assert.throws(function()
    reopenHost:open({ machine = 0, city = 0 })
  end, "the reopen fails without its preparation binding")
  Assert.throws(function()
    reopenHost:result(first)
  end, "a failed reopen clears the retained terminal result")
end

return T
