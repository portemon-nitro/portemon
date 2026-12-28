-- Word editor screen lifetime: a pending lease commits one ready bundle
-- before any input is admitted, a failed preparation propagates its
-- original cause instead of a cancellation, disposal during preparation
-- releases exactly once and never commits late, and disposal stays
-- idempotent. The screen stays production; the editor core and the
-- resource lease are scripted doubles behind the documented per-open
-- seam, since the real siblings land in the same commit and their
-- composition is proven through the production factory journey.

local Assert = require("tests.support.Assert")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    tags = { "easychat" },
  },
  tests = {},
}

-- Loads the word editor screen owner that does not exist yet at this
-- baseline. The failure names the missing behaviour instead of surfacing
-- as a suite load error, so the pre-implementation red stays attributable.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

-- Scripts the editor core behind the screen: it advances per fixed tick,
-- projects a detached composition view, publishes no result, and records
-- its disposal.
---@return table controller
local function scriptedController()
  local calls = { updateFixed = 0, disposed = false, batches = {} }
  local controller = {
    updateFixed = function(_, events)
      calls.updateFixed = calls.updateFixed + 1
      calls.batches[#calls.batches + 1] = events
    end,
    view = function()
      return { level = "composition" }
    end,
    takeResult = function()
      return nil
    end,
    cancelPointerCapture = function() end,
    dispose = function()
      calls.disposed = true
    end,
  }
  controller._calls = calls
  return controller
end

-- Scripts the per-open resource lease: each prepare call consumes the
-- next scripted step, and releases are counted for exactly-once
-- ownership. A ready step commits a renderer-port bundle when the caller
-- supplies one; without a port the bundle stays renderer-less so the
-- rejection path can prove it never commits blank.
---@param script string[] "pending", "ready", or "failed" per prepare call
---@param port table? renderer draw port behind a committed ready bundle
---@param failRelease string? cleanup failure the lease release returns
---@return table lease
local function scriptedLease(script, port, failRelease)
  local calls = 0
  local releases = 0
  local lease = {
    prepare = function()
      calls = calls + 1
      local step = script[math.min(calls, #script)]
      if step == "failed" then
        return { kind = "failed", error = "test image pool failure" }
      end
      if step == "ready" then
        if port ~= nil then
          return { kind = "ready", assets = { renderer = port } }
        end
        return { kind = "ready", assets = { manifest = { layers = {}, sequences = {} }, images = {} } }
      end
      return { kind = "pending" }
    end,
    release = function()
      releases = releases + 1
      return failRelease
    end,
  }
  lease._releases = function()
    return releases
  end
  return lease
end

---@return fun(): table measurement
local function testMeasurement()
  local topology = ScreenTopology.dualDisplay(
    { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
    { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
  )
  local measured = { width = 512, height = 384, topology = topology, pixelRatio = 1, signature = "test" }
  return function()
    return measured
  end
end

---@param controller table
---@param lease table
---@return table screen
local function openScreen(controller, lease)
  local Screen = requireFeature(
    "game.hgss.src.easychat.EasyChatScreenState",
    "the shared word editor has no presentation owner yet: "
      .. "preparation cannot commit, fail, or release its per-open lease"
  )
  return Screen.new({
    controller = controller,
    lease = lease,
    measureDisplay = testMeasurement(),
    overrides = {},
    effect = function() end,
  })
end

-- A pending lease commits one ready bundle before input is admitted, and
-- disposal releases the lease exactly once even when repeated.
function T.tests.pending_prepare_commits_one_ready_bundle_and_dispose_releases_once()
  local controller = scriptedController()
  local port = {}
  function port.drawPair() end
  local lease = scriptedLease({ "pending", "pending", "ready" }, port)
  local screen = openScreen(controller, lease)

  screen:updateFixed({})
  local pending = screen:status()
  Assert.isTrue(pending.preparing, "the screen reports preparing while the lease pends")
  Assert.isNil(pending.assets, "no assets publish before the whole bundle commits")

  for _ = 1, 12 do
    screen:updateFixed({})
  end
  local ready = screen:status()
  Assert.isFalse(ready.preparing, "the screen leaves preparing once the bundle commits")
  Assert.notNil(ready.assets, "the committed bundle publishes its assets")
  Assert.isNil(screen:takeResult(), "committing publishes no terminal result")

  screen:dispose()
  Assert.equal(lease._releases(), 1, "disposal releases the lease exactly once")
  Assert.isTrue(controller._calls.disposed, "disposal releases the editor core")
  screen:dispose()
  Assert.equal(lease._releases(), 1, "repeated disposal never releases twice")
end

-- A failed preparation propagates its original cause: the failure is an
-- attributed error, never a synthetic user cancellation, and the lease
-- still releases exactly once with no result published.
function T.tests.failed_prepare_propagates_the_original_error_and_releases()
  local controller = scriptedController()
  local lease = scriptedLease({ "pending", "failed" })
  local screen = openScreen(controller, lease)

  local failedAt = nil
  local failure = nil
  for _ = 1, 12 do
    local ok, err = pcall(screen.updateFixed, screen, {})
    if not ok then
      failedAt = _
      failure = err
      break
    end
  end
  Assert.notNil(failedAt, "a failed preparation surfaces instead of pending forever")
  Assert.isTrue(
    tostring(failure):find("test image pool failure", 1, true) ~= nil,
    "the original acquisition cause propagates: " .. tostring(failure)
  )
  Assert.isNil(screen:takeResult(), "a failed preparation publishes no result")
  Assert.equal(lease._releases(), 1, "a failed preparation still releases its lease exactly once")
  screen:dispose()
  Assert.equal(lease._releases(), 1, "disposal after failure never releases twice")
end

-- Pointer input travels through the real presentation session exactly
-- once: a host press over the information pane never reaches the editor
-- as a touch, while a host press over the controls pane arrives once in
-- native controls coordinates. The session owns the inverse transform;
-- the leaf only honors the tagged controls pane (F01).
function T.tests.information_pane_pointer_never_activates_controls()
  local controller = scriptedController()
  local port = {}
  function port.drawPair() end
  local lease = scriptedLease({ "ready" }, port)
  local screen = openScreen(controller, lease)
  screen:updateFixed({})
  Assert.isFalse(screen:status().preparing, "the editor admits input once ready")
  for _ = 1, 5 do
    screen:updateFixed({})
  end
  controller._calls.batches = {}
  -- Host (128,96) sits on the information pane at (0,0); the session
  -- consumes it with no leaf event and no capture.
  screen:updateFixed({ { type = "pointer_down", x = 128, y = 96, pointerId = 7 } })
  screen:updateFixed({ { type = "pointer_move", x = 128, y = 96, pointerId = 7 } })
  screen:updateFixed({ { type = "pointer_up", x = 128, y = 96, pointerId = 7 } })
  for _, batch in ipairs(controller._calls.batches) do
    for _, event in ipairs(batch) do
      Assert.isTrue(
        type(event) ~= "table" or event.type ~= "touch",
        "an information-pane press never activates the editor"
      )
    end
  end
  -- Host (128,288) sits on the controls pane at (0,192): the session
  -- inverts it once to native (128,96) with the controls pane tag.
  controller._calls.batches = {}
  screen:updateFixed({ { type = "pointer_down", x = 128, y = 288, pointerId = 7 } })
  local delivered = false
  for _, batch in ipairs(controller._calls.batches) do
    for _, event in ipairs(batch) do
      if type(event) == "table" and event.type == "touch" and event.phase == "down" then
        delivered = true
        Assert.equal(event.x, 128, "controls touches arrive in native coordinates")
        Assert.equal(event.y, 96, "controls touches arrive in native coordinates")
        Assert.equal(event.pane, "controls", "controls touches keep their pane")
      end
    end
  end
  Assert.isTrue(delivered, "the same logical point on controls stays interactive")
  screen:cancelPointerCapture()
  screen:updateFixed({ { type = "pointer_up", x = 128, y = 288, pointerId = 7 } })
  screen:dispose()
end

-- A production bundle opens, steps, and releases balanced: the real
-- controller, the real preparation leaf with its mandatory prompt, and
-- the real session compose through host pointer events at a nonzero
-- origin, and every pool borrow returns exactly once on disposal.
function T.tests.production_bundle_opens_steps_and_releases_balanced()
  local EasyChatCache = require("libs.assets.src.EasyChatCache")
  local EasyChatPresentationResources = require("game.hgss.src.easychat.EasyChatPresentationResources")
  local EasyChatController = require("game.hgss.src.easychat.EasyChatController")
  -- Two referenced images shared across the six variants, mirroring the
  -- resource suite's closure shape.
  local first, second = "test/easy-chat-first.g4im", "test/easy-chat-second.g4im"
  local layers = {}
  for _, role in ipairs({
    "controlsBackdrop",
    "categoryPlane",
    "controlsSentence",
    "informationPage",
    "informationSentence",
  }) do
    layers[role] = { image = first, width = 256, height = 192 }
  end
  layers.categoryPlane.image = second
  local patches = {}
  for _, role in ipairs({
    "mainButtons",
    "listButton",
    "groupSelected",
    "groupNormal",
    "abcSelected",
    "abcNormal",
  }) do
    patches[role] = { image = first, width = 8, height = 8, x = 0, y = 0 }
  end
  local function rgb()
    return { r = 1, g = 2, b = 3 }
  end
  local function triple()
    return { foreground = rgb(), shadow = rgb(), background = { r = 4, g = 5, b = 6, a = 1 } }
  end
  local colors = {
    controlsBackdrop = rgb(),
    informationBackdrop = rgb(),
    sentenceFill = rgb(),
    slotFill = rgb(),
    literal = triple(),
    word = triple(),
    instruction = triple(),
    buttons = triple(),
    categoryEnabled = triple(),
    categoryDisabled = triple(),
    listWord = triple(),
    tab = triple(),
  }
  local sequences = {}
  for _, role in ipairs({
    "wordSlotCursorActive",
    "wordSlotCursorInactive",
    "mainButtonCursorActive",
    "mainButtonCursorInactive",
    "categoryCursorActive",
    "initialCursorActive",
    "listWordCursorActive",
    "sentenceCursorActive",
    "sentenceCursorInactive",
    "backCursor",
    "sliderThumb",
    "templateArrowLeft",
    "templateArrowRight",
    "sliderBar",
    "listArrowUp",
    "listArrowDown",
  }) do
    sequences[role] = {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = { { image = second, width = 8, height = 8, offsetX = 0, offsetY = 0, duration = 4 } },
    }
  end
  local variants = {}
  for _ = 1, 6 do
    variants[#variants + 1] = { layers = layers, patches = patches, colors = colors }
  end
  local manifest = { schema = EasyChatCache.SCHEMA, versionId = "heartgold", variants = variants, sequences = sequences }
  local assetId, promptPath = "test-prompt-atlas", "test/prompt-atlas.g4im"
  local function visual()
    return { asset = assetId, rect = { x = 0, y = 0, width = 48, height = 32 } }
  end
  local uiManifest = {
    assets = { [assetId] = { image = promptPath, width = 48, height = 32 } },
    yesNoPrompt = {
      shapes = {
        compact = {
          yes = { normal = visual(), selected = visual() },
          no = { normal = visual(), selected = visual() },
        },
      },
    },
  }
  local nextToken, live = 0, {}
  local releases = 0
  local pool = {}
  function pool:request(path)
    nextToken = nextToken + 1
    live[nextToken] = { path = path }
    return nextToken
  end
  function pool:poll(token)
    assert(live[token] ~= nil, "unknown image request token")
    return "ready"
  end
  function pool:acquire(token)
    local record = live[token]
    assert(record ~= nil, "unknown image request token")
    live[token] = nil
    local image = {
      setFilter = function() end,
      getWidth = function()
        return 48
      end,
      getHeight = function()
        return 32
      end,
    }
    return { _pool = pool, _released = false, path = record.path, image = image, width = 48, height = 32 }
  end
  function pool:release(lease)
    assert(lease ~= nil and lease._pool == pool, "image lease belongs to another pool")
    if lease._released then
      return false
    end
    lease._released = true
    releases = releases + 1
    return true
  end
  function pool:cancel(token)
    if live[token] == nil then
      return false
    end
    live[token] = nil
    return true
  end
  local owner = EasyChatPresentationResources.new({
    cacheFs = {
      read = function()
        return ""
      end,
      loadLua = function()
        return manifest
      end,
    },
    graphics = love.graphics,
    imagePool = pool,
    derivedAssets = {
      requestEasyChat = function()
        return true
      end,
    },
    uiManifest = uiManifest,
    text0 = {},
    text1 = {},
    text4 = {},
    window = {},
  })
  local lease = owner:acquire()
  local catalog = {
    template = function()
      return nil
    end,
    messageStatus = function()
      return "complete"
    end,
    wordTokens = function()
      return {}
    end,
  }
  local row = { normal = {}, selected = {} }
  local controller = EasyChatController.new({
    catalog = catalog,
    request = { mode = 0, words = { 0xFFFF, 0xFFFF }, promptId = 0, alwaysConfirm = false, inputMode = "buttons" },
    menu = { groups = {}, initials = {} },
    promptShape = { width = 48, height = 32, yes = row, no = row },
    effect = function() end,
  })
  local screen = openScreen(controller, lease)
  screen:updateFixed({})
  Assert.isFalse(screen:status().preparing, "the production bundle commits")
  Assert.equal(screen:status().view.level, "composition", "the editor opens in composition")
  -- Host (128,216) sits on the controls pane at (0,192): the session
  -- inverts it once to the native word slot and the real controller
  -- opens the browser. The entry fade gates the first editor ticks.
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  screen:updateFixed({ { type = "pointer_down", x = 128, y = 216, pointerId = 3 } })
  for _ = 1, 30 do
    if screen:status().view.level == "categories" then
      break
    end
    screen:updateFixed({})
  end
  Assert.equal(screen:status().view.level, "categories", "the production touch opens the browser")
  Assert.equal(screen:status().view.inputMode, "touch", "the pointer journey reports touch modality")
  screen:dispose()
  Assert.equal(releases, 3, "disposal returns every borrow: two images plus the prompt")
  owner:release()
end

-- A ready bundle without a renderer port never commits: the screen
-- fails instead of manufacturing a fallback presentation and drawing
-- blank. Only a complete renderer port is committable.
function T.tests.ready_without_a_renderer_port_fails_instead_of_drawing_blank()
  local controller = scriptedController()
  local lease = scriptedLease({ "ready" })
  local screen = openScreen(controller, lease)
  local failed = false
  for _ = 1, 12 do
    local ok, err = pcall(screen.updateFixed, screen, {})
    if not ok then
      failed = true
      Assert.isTrue(
        tostring(err):find("renderer", 1, true) ~= nil,
        "the failure names the missing renderer port: " .. tostring(err)
      )
      break
    end
  end
  Assert.isTrue(failed, "a renderer-less ready bundle fails instead of committing")
  Assert.isNil(screen:takeResult(), "a renderer-less bundle publishes no result")
  screen:dispose()
  Assert.equal(lease._releases(), 1, "the rejected bundle still releases its lease exactly once")
end

-- Disposal during preparation releases once and never commits late: a
-- bundle that turns ready after disposal publishes nothing.
function T.tests.dispose_during_pending_releases_once_and_never_commits()
  local controller = scriptedController()
  local script = { "pending" }
  local lease = scriptedLease(script)
  local screen = openScreen(controller, lease)

  for _ = 1, 3 do
    screen:updateFixed({})
  end
  Assert.isTrue(screen:status().preparing, "the screen still prepares before disposal")
  screen:dispose()
  Assert.equal(lease._releases(), 1, "disposal during preparation releases exactly once")

  script[1] = "ready"
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  Assert.isNil(screen:takeResult(), "a late bundle publishes no result after disposal")
  Assert.equal(lease._releases(), 1, "a late bundle never leaks a second release")
end

-- An ordinary close surfaces its lease cleanup failure: the actual screen
-- disposal returns the failing release instead of latching a clean close,
-- and a failed preparation carries both the primary cause and the
-- cleanup detail.
function T.tests.actual_screen_disposal_surfaces_its_failing_release()
  local controller = scriptedController()
  local port = {}
  function port.drawPair() end
  local lease = scriptedLease({ "ready" }, port, "injected lease release failure")
  local screen = openScreen(controller, lease)
  screen:updateFixed({})
  Assert.isFalse(screen:status().preparing, "the ready screen leaves preparing")
  local failure = screen:dispose()
  Assert.notNil(failure, "the actual screen disposal surfaces its cleanup failure")
  Assert.isTrue(
    tostring(failure):find("injected lease release failure", 1, true) ~= nil,
    "the surfaced failure names its cause: " .. tostring(failure)
  )
  Assert.equal(lease._releases(), 1, "the failing disposal still releases exactly once")
  local second = screen:dispose()
  Assert.isNil(second, "repeated disposal after failure never reports twice")
end

function T.tests.failed_prepare_carries_cleanup_detail_in_its_diagnostic()
  local controller = scriptedController()
  local lease = scriptedLease({ "failed" }, nil, "injected release failure")
  local screen = openScreen(controller, lease)
  local ok, err = pcall(screen.updateFixed, screen, {})
  Assert.isFalse(ok, "a failed preparation surfaces instead of pending")
  Assert.isTrue(
    tostring(err):find("test image pool failure", 1, true) ~= nil,
    "the primary cause stays first: " .. tostring(err)
  )
  Assert.isTrue(
    tostring(err):find("injected release failure", 1, true) ~= nil,
    "the cleanup detail propagates with the cause: " .. tostring(err)
  )
  local status = screen:status()
  Assert.isTrue(
    tostring(status.preparationError):find("injected release failure", 1, true) ~= nil,
    "the status carries the same cleanup detail"
  )
  screen:dispose()
end

-- The host surfaces cleanup failures to the owning task instead of
-- latching a clean close: close returns the disposal failure while
-- keeping the terminal for one post-close read, and a failed step
-- reports both the primary update failure and the close detail.
function T.tests.host_surfaces_cleanup_failures_to_the_owning_task()
  local Host = requireFeature(
    "game.hgss.src.easychat.EasyChatScriptHost",
    "the word editor has no script-owned host yet: close failures cannot surface"
  )
  local terminal = { mode = 0, words = { 1, 2 }, cancelled = false, changed = true }
  local host = Host.new({ runtime = {} })
  local handle = { id = 7 }
  host._active = {
    handle = handle,
    screen = {
      updateFixed = function() end,
      status = function()
        return {}
      end,
      takeResult = function()
        return terminal
      end,
      dispose = function()
        return "injected screen disposal failure"
      end,
      cancelPointerCapture = function() end,
    },
    result = terminal,
  }
  local failure = host:close(handle)
  Assert.notNil(failure, "the host close surfaces its cleanup failure")
  Assert.isTrue(
    tostring(failure):find("injected screen disposal failure", 1, true) ~= nil,
    "the surfaced failure names its cause: " .. tostring(failure)
  )
  Assert.isFalse(host:isActive(), "the failed close still detaches the child")
  Assert.equal(host:result(handle), terminal, "the terminal survives the failed close for one read")
  Assert.isNil(host:close(handle), "repeated close after failure never reports twice")
  local stepHandle = { id = 9 }
  host._active = {
    handle = stepHandle,
    screen = {
      updateFixed = function()
        error("injected update failure", 0)
      end,
      status = function()
        return {}
      end,
      takeResult = function()
        return nil
      end,
      dispose = function()
        return "injected close failure"
      end,
      cancelPointerCapture = function() end,
    },
  }
  local ok, err = pcall(host.step, host, stepHandle, {})
  Assert.isFalse(ok, "the failed step propagates instead of swallowing")
  Assert.isTrue(
    tostring(err):find("injected update failure", 1, true) ~= nil,
    "the primary cause stays first: " .. tostring(err)
  )
  Assert.isTrue(
    tostring(err):find("injected close failure", 1, true) ~= nil,
    "the close detail propagates with the cause: " .. tostring(err)
  )
  Assert.isFalse(host:isActive(), "the failed step still detaches the child")
end

-- Input edges arriving during the five-tick entry fade are dropped,
-- matching the source sub-handler gate: the controller only sees
-- input once the fade completes.
function T.tests.entry_fade_drops_input_until_it_completes()
  local controller = scriptedController()
  local port = {}
  function port.drawPair() end
  local lease = scriptedLease({ "ready" }, port)
  local screen = openScreen(controller, lease)
  screen:updateFixed({})
  Assert.isFalse(screen:status().preparing, "the screen leaves preparing once ready")
  controller._calls.batches = {}
  for _ = 1, 5 do
    screen:updateFixed({ { type = "pointer_down", x = 128, y = 288, pointerId = 7 } })
  end
  for _, batch in ipairs(controller._calls.batches) do
    Assert.equal(#batch, 0, "no input reaches the controller during the entry fade")
  end
  screen:updateFixed({ { type = "pointer_down", x = 128, y = 288, pointerId = 7 } })
  local delivered = false
  for _, batch in ipairs(controller._calls.batches) do
    for _, event in ipairs(batch) do
      if type(event) == "table" and event.type == "touch" then
        delivered = true
      end
    end
  end
  Assert.isTrue(delivered, "input reaches the controller after the entry fade")
  screen:dispose()
end

return T
