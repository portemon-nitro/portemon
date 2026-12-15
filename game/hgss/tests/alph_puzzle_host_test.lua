-- The single script-owned picture-puzzle child: one fresh board per
-- open, stale handles refuse, preparation failure propagates after
-- cleanup, and only a solved result closed through the owning task
-- publishes its native flag (and the shared touch modality) exactly
-- once. The runtime is a recording double at the composition seam;
-- the board, screen, and flag owners are the production ones.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.AlphPuzzleDrive")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

local T = {
  metadata = {
    tags = { "alph", "puzzle" },
  },
  tests = {},
}

local FLAG_BY_PUZZLE = {
  [0] = FieldScriptSymbols.flagsByName.FLAG_SYS_ALPH_PUZZLE_KABUTO,
  [1] = FieldScriptSymbols.flagsByName.FLAG_SYS_ALPH_PUZZLE_AERODACTYL,
  [2] = FieldScriptSymbols.flagsByName.FLAG_SYS_ALPH_PUZZLE_OMANYTE,
  [3] = FieldScriptSymbols.flagsByName.FLAG_SYS_ALPH_PUZZLE_HO_OH,
}

local function runtimeWith(lease)
  local flags = {}
  local runtime = {
    menuInputMode = "buttons",
    eventState = {
      setFlag = function(_, flag)
        flags[flag] = (flags[flag] or 0) + 1
      end,
      isFlagSet = function(_, flag)
        return flags[flag] ~= nil
      end,
    },
    audio = { play = function() end },
    presentationDisplay = Drive.measurement(256, 192),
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
  runtime._alphPuzzlePreparation = {
    acquire = function()
      return lease
    end,
  }
  return runtime, flags
end

local function openHost(puzzleId, lease)
  local Host = Drive.requireHost()
  local runtime, flags = runtimeWith(lease)
  local host = Host.new({ runtime = runtime })
  return host, runtime, flags
end

-- Steps the live child over empty batches until it publishes its
-- terminal result (the caller drives any gestures in between).
local function stepUntilResult(host, handle, budget)
  for _ = 1, budget or 900 do
    host:step(handle, {})
    local result = host:result(handle)
    if result ~= nil then
      return result
    end
  end
  error("the puzzle child never publishes a result", 0)
end

function T.tests.a_solved_close_publishes_only_its_own_flag_once()
  for puzzleId = 0, 3 do
    local lease = Drive.readyLease()
    local host, runtime, flags = openHost(puzzleId, lease)
    local handle = host:open({ puzzleId = puzzleId, inputMode = "touch" })
    Assert.isTrue(host:isActive(), "the child is live after open")
    Assert.throws(function()
      host:step({ id = -1 }, {})
    end, "a stale handle cannot step the live child")
    local screen = assert(host._active and host._active.screen, "the live child carries its screen")
    Drive.enterBoard(screen)
    Drive.solveByGestures(screen)
    local result = stepUntilResult(host, handle)
    Assert.deepEqual(
      result,
      { puzzleId = puzzleId, solved = true, inputMode = "touch" },
      "puzzle " .. puzzleId .. " reports solved in touch mode"
    )
    Assert.isNil(flags[FLAG_BY_PUZZLE[puzzleId]], "no flag publishes before the close")
    Assert.isNil(host:close(handle), "the child closes cleanly")
    host:publishResult(result)
    Assert.equal(flags[FLAG_BY_PUZZLE[puzzleId]], 1, "the solved flag publishes exactly once")
    for otherId = 0, 3 do
      if otherId ~= puzzleId then
        Assert.isNil(flags[FLAG_BY_PUZZLE[otherId]], "no sibling flag publishes")
      end
    end
    Assert.equal(runtime.menuInputMode, "touch", "the shared touch modality publishes with the result")
    Assert.throws(function()
      host:publishResult(result)
    end, "the same result cannot publish twice")
    Assert.equal(flags[FLAG_BY_PUZZLE[puzzleId]], 1, "the refused republish sets nothing more")
    Assert.isFalse(host:isActive(), "publication leaves no live child")
    host:dispose()
  end
end

function T.tests.a_quit_never_clears_or_sets_the_flag()
  local lease = Drive.readyLease()
  local host, runtime, flags = openHost(0, lease)
  runtime.eventState.setFlag(runtime.eventState, FLAG_BY_PUZZLE[0])
  flags[FLAG_BY_PUZZLE[0]] = 1
  local handle = host:open({ puzzleId = 0, inputMode = "touch" })
  local screen = assert(host._active.screen, "the live child carries its screen")
  Drive.enterBoard(screen)
  Drive.pointerDown(screen, "touch:puzzle", Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  Drive.pointerUp(screen, "touch:puzzle", Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  for _ = 1, 600 do
    if Drive.promptVisible(screen) then
      break
    end
    screen:updateFixed({})
  end
  Assert.isTrue(Drive.promptVisible(screen), "the quit prompt shows")
  screen:updateFixed({ { type = "navigate", direction = "down" } })
  screen:updateFixed({ { type = "confirm" } })
  local result = stepUntilResult(host, handle)
  Assert.deepEqual(
    result,
    { puzzleId = 0, solved = false, inputMode = "buttons" },
    "the keyboard-confirmed quit reports unsolved in buttons mode"
  )
  Assert.isNil(host:close(handle), "the child closes cleanly")
  host:publishResult(result)
  Assert.equal(flags[FLAG_BY_PUZZLE[0]], 1, "a quit leaves the existing solved flag untouched")
  host:dispose()
end

function T.tests.a_failed_preparation_releases_the_child_and_publishes_nothing()
  local lease, releases = Drive.failingLease("acceptance injected preparation failure")
  local host, _, flags = openHost(1, lease)
  local published = false
  local ok = pcall(function()
    local handle = host:open({ puzzleId = 1, inputMode = "touch" })
    stepUntilResult(host, handle, 60)
    published = true
  end)
  Assert.isFalse(ok, "the failed preparation surfaces through open or step")
  Assert.isFalse(published, "no result publishes from a failed board")
  Assert.isFalse(host:isActive(), "the failed child is gone")
  Assert.isNil(flags[FLAG_BY_PUZZLE[1]], "no flag publishes")
  Assert.equal(releases(), 1, "the failed lease releases exactly once")
  host:dispose()
end

local function schedulerFor(scriptId)
  return {
    foregroundScriptId = function()
      return scriptId
    end,
  }
end

-- A failed open never owned a child, so it must not arm the
-- post-close save gate for its script: the gate exists to cover the
-- script tail after a real close, not a factory failure.
function T.tests.a_failed_open_does_not_arm_the_save_gate()
  local lease = Drive.readyLease()
  local host, runtime = openHost(0, lease)
  runtime._alphPuzzlePreparation.acquire = function()
    error("injected acquire failure", 0)
  end
  Assert.throws(function()
    host:open({ puzzleId = 0, inputMode = "touch", scriptId = "script.x" })
  end, "the factory failure surfaces from open")
  Assert.isFalse(host:blocksSave(schedulerFor("script.x")), "a failed open arms no save gate")
  host:dispose()
end

-- Cleanup failures from cancel and dispose return to the caller
-- (the VoltorbFlip host contract) instead of vanishing: the field
-- failure path appends them to its diagnostic.
function T.tests.cancel_and_dispose_return_the_cleanup_failure()
  local lease, releases = Drive.readyLease()
  local host = openHost(0, lease)
  local handle = host:open({ puzzleId = 0, inputMode = "touch" })
  local screen = assert(host._active.screen, "the live child carries its screen")
  local originalDispose = screen.dispose
  screen.dispose = function(self)
    local failure = originalDispose(self)
    if failure == nil then
      error("injected dispose failure", 0)
    end
    return failure
  end
  local failure = host:cancel("test cancellation")
  Assert.isTrue(
    failure ~= nil and tostring(failure):find("injected dispose failure", 1, true) ~= nil,
    "cancel returns the disposal failure"
  )
  Assert.isFalse(host:isActive(), "the failed cleanup still releases the child")
  Assert.equal(releases(), 1, "the lease releases exactly once despite the failure")
  host:dispose()

  local lease2 = Drive.readyLease()
  local host2 = openHost(0, lease2)
  host2:open({ puzzleId = 0, inputMode = "touch" })
  local screen2 = assert(host2._active.screen, "the live child carries its screen")
  local originalDispose2 = screen2.dispose
  screen2.dispose = function(self)
    local failure = originalDispose2(self)
    if failure == nil then
      error("injected dispose failure", 0)
    end
    return failure
  end
  local failure2 = host2:dispose()
  Assert.isTrue(
    failure2 ~= nil and tostring(failure2):find("injected dispose failure", 1, true) ~= nil,
    "dispose returns the disposal failure"
  )
end

-- Close retains the child's publication for exactly one post-close
-- read even when nobody read it while the child was live: disposal
-- must not discard an untaken terminal result. Solved-board
-- publication is already covered by the solved-close scenario
-- above; here the quit prompt publishes the same terminal slot
-- through a handful of public gestures instead of re-solving the
-- whole board just to reach the host seam.
function T.tests.close_before_a_result_read_retains_the_published_result()
  local lease, releases = Drive.readyLease()
  local host = openHost(0, lease)
  local handle = host:open({ puzzleId = 0, inputMode = "touch" })
  local screen = assert(host._active.screen, "the live child carries its screen")
  Drive.enterBoard(screen)
  Drive.pointerDown(screen, "touch:puzzle", Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  Drive.pointerUp(screen, "touch:puzzle", Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  for _ = 1, 120 do
    if Drive.promptVisible(screen) then
      break
    end
    screen:updateFixed({})
  end
  Assert.isTrue(Drive.promptVisible(screen), "the quit prompt shows")
  -- Lower half of the Yes row answers the prompt.
  Drive.pointerDown(screen, "touch:puzzle", 224, 104)
  for _ = 1, 120 do
    if screen._published ~= nil then
      break
    end
    host:step(handle, {})
  end
  Assert.isTrue(screen._published ~= nil, "the child published its quit result")
  Assert.isNil(host:close(handle), "the child closes cleanly")
  Assert.deepEqual(
    host:result(handle),
    { puzzleId = 0, solved = false, inputMode = "touch" },
    "the post-close read returns the untaken quit result"
  )
  Assert.equal(releases(), 1, "the lease releases exactly once")
  host:dispose()
end

-- Publication lands the flag before latching the result identity:
-- a flag store that fails leaves modality untouched and the same
-- result publishable, so a retry sets the flag exactly once.
function T.tests.a_failed_flag_store_leaves_the_result_republishable()
  local lease = Drive.readyLease()
  local host, runtime, flags = openHost(0, lease)
  local attempts = 0
  runtime.eventState.setFlag = function(_, flag)
    attempts = attempts + 1
    if attempts == 1 then
      error("injected flag failure", 0)
    end
    flags[flag] = (flags[flag] or 0) + 1
  end
  local result = { puzzleId = 0, solved = true, inputMode = "touch" }
  Assert.throws(function()
    host:publishResult(result)
  end, "the flag failure surfaces from publication")
  Assert.equal(runtime.menuInputMode, "buttons", "the failed publication publishes no modality")
  Assert.isNil(flags[FLAG_BY_PUZZLE[0]], "the failed publication sets no flag")
  host:publishResult(result)
  Assert.equal(flags[FLAG_BY_PUZZLE[0]], 1, "the retry sets the flag exactly once")
  Assert.equal(runtime.menuInputMode, "touch", "the retry publishes the modality")
  host:dispose()
end

function T.tests.cancelling_releases_the_child_without_a_result()
  local lease, releases = Drive.readyLease()
  local host, _, flags = openHost(3, lease)
  local handle = host:open({ puzzleId = 3, inputMode = "touch" })
  Assert.isTrue(host:isActive(), "the child is live")
  host:cancel("acceptance injected host cancellation")
  Assert.isFalse(host:isActive(), "cancellation releases the child")
  Assert.isNil(flags[FLAG_BY_PUZZLE[3]], "cancellation publishes no flag")
  host:cancel("acceptance injected host cancellation again")
  host:dispose()
  Assert.equal(releases(), 1, "the cancelled lease releases exactly once")
  Assert.throws(function()
    host:step(handle, {})
  end, "the cancelled handle is stale")
end

return T
