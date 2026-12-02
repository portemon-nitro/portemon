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
  local calls = { updateFixed = 0, disposed = false }
  local controller = {
    updateFixed = function()
      calls.updateFixed = calls.updateFixed + 1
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
---@return table lease
local function scriptedLease(script, port)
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

-- Pointer input on the information pane never activates the editor: a
-- down, move, or up at information coordinates maps to no activation,
-- while the same logical point on the controls pane starts a touch.
-- Touching the wrong pane must not open the browser or move any focus.
function T.tests.information_pane_pointer_never_activates_controls()
  local Interface = require("game.hgss.src.easychat.EasyChatInterface")
  local function placement(originX, originY)
    return {
      frame = { x = originX, y = originY, width = 256, height = 192 },
      origin = { x = originX, y = originY },
      scale = 1,
    }
  end
  local plan = {
    panes = {
      { id = "information", placement = placement(0, 0), interactive = false },
      { id = "controls", placement = placement(0, 192), interactive = true },
    },
  }
  for _, phase in ipairs({ "down", "move", "up" }) do
    local event = { type = "pointer_" .. phase, x = 128, y = 96, pointerId = 7 }
    Assert.isNil(Interface.mapInput(event, nil, plan), "an information-pane " .. phase .. " never activates the editor")
  end
  local touch = Interface.mapInput({ type = "pointer_down", x = 128, y = 288, pointerId = 7 }, nil, plan)
  Assert.notNil(touch, "the same logical point on controls stays interactive")
  assert(touch ~= nil, "controls touch asserted above")
  Assert.equal(touch.pane, "controls", "controls touches keep their pane")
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

return T
