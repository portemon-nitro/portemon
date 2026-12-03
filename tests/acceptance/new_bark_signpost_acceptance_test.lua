-- Production-composed New Bark friend-house signpost contract. Boots the
-- real field runtime, starts the real generated New Bark script through the
-- production script composition, and stops before rendering. The expected
-- name and label are derived from the generated message banks at run time,
-- so no retail wording is pinned here: the test proves the substitution
-- actually happened (resolved text equals counterpart name plus label) and
-- the signpost dismisses through the normal confirmation flow.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldMessageProvider = require("libs.hgss.src.interaction.FieldMessageProvider")
local FieldState = require("game.hgss.src.field.FieldState")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "message-bank:445",
      "message-bank:542",
      "map-data:31",
      "map:31",
      "map-data:33",
      "map:33",
      "map-data:47",
      "map:47",
      "map-data:48",
      "map:48",
      "map-data:60",
      "map:60",
      "map-data:61",
      "map:61",
    },
    tags = { "field", "signpost", "text" },
  },
  tests = {},
}

local TOWN = "MAP_NEW_BARK"
local FRIEND_HOUSE_SCRIPT = "vanilla.hgss.scr_seq.0842.script_016"

local function touchDisplay(width, height)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    touch = true,
    role = "world",
  })
end

-- The visible glyph text of the currently printed signpost message.
local function signpostText(game)
  local parts = {}
  for _, line in ipairs(game.runtime.signpost:status().visibleLines) do
    for _, token in ipairs(line) do
      if token.kind == "glyph" then
        parts[#parts + 1] = token.text
      end
    end
  end
  return table.concat(parts)
end

local function pointerLane(game)
  return setmetatable({
    runtime = game.runtime,
    presentationResources = {
      shortcutAt = function()
        return nil
      end,
    },
    _shortcutTabPresses = {},
    _menuPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
    _closedHudRevision = 0,
  }, FieldState)
end

-- The New Bark friend-house sign reads the opposite protagonist's canonical
-- name from the generated name bank, types the house label normally, and
-- dismisses through normal confirmation instead of faulting or stranding a
-- modal window.
function T.tests.friend_house_signpost_prints_the_counterpart_name_and_dismisses()
  local harness = AcceptanceHarness.new()
  local versionId = AcceptanceHarness.defaultVersion()
  local game = harness:boot({
    versionId = versionId,
    map = TOWN,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true, screenTopology = touchDisplay(640, 480) },
  })
  local ok, err = xpcall(function()
    game:startScript(FRIEND_HOUSE_SCRIPT)
    -- The typed house label must reach print completion without faulting:
    -- before the counterpart-name support lands, starting this print faults
    -- the script with the unsupported-name error instead. The scheduler
    -- archives the fault as a script.error record rather than raising
    -- through the tick, so the test watches for that record explicitly.
    local printed = false
    for _ = 1, 480 do
      game:step()
      if #game:recordsForScript(FRIEND_HOUSE_SCRIPT, "script.error") > 0 then
        break
      end
      local status = game.runtime.signpost:status()
      if status.active and status.printDone then
        printed = true
        break
      end
    end
    local faults = game:recordsForScript(FRIEND_HOUSE_SCRIPT, "script.error")
    Assert.equal(
      #faults,
      0,
      "the friend-house script must resolve its counterpart name without faulting; got "
        .. (faults[1] and faults[1].payload.code or "no record")
    )
    Assert.isTrue(printed, "the friend-house signpost must complete its typed print")
    local resolved = signpostText(game)
    -- Expectations come from the same generated banks the runtime reads: the
    -- counterpart name selected by the fresh protagonist's gender, plus the
    -- house-label template with its substitution marker removed.
    local cache = GeneratedCacheFixture.reader(versionId)
    local gender = game.runtime.playerData.profile.gender
    -- The provider borrows each open bank through the selected runtime's
    -- resident source branch.
    local selectedRuntime = SelectedAssetRuntimeFixture.new(cache)
    local provider = assert(FieldMessageProvider.new(cache, {
      acquireSource = SelectedAssetRuntimeFixture.acquireSource(selectedRuntime),
    }))
    assert(provider:acquireBank(445), "generated name bank 445 is required")
    local nameTemplate = assert(provider:get(445, gender == 0 and 1 or 0), "counterpart name is required")
    assert(provider:acquireBank(542), "generated bank 542 is required")
    local houseTemplate = assert(provider:get(542, 35), "house-label message is required")
    provider:releaseBank(445)
    provider:releaseBank(542)
    local label =
      assert(houseTemplate.text:match("^%b{}(.*)$"), "house-label template carries one leading substitution")
    Assert.equal(resolved, nameTemplate.text .. label, "the signpost names the counterpart's house")
    local scheduler = game.runtime.scripts.scheduler
    local awaitingDismissal = false
    for _ = 1, 30 do
      for _, task in ipairs(scheduler._tasks) do
        if task.taskType == "wait_signpost" and task.status == "active" then
          awaitingDismissal = true
          break
        end
      end
      if awaitingDismissal then
        break
      end
      game:step()
    end
    Assert.isTrue(awaitingDismissal, "the generated script must reach its signpost dismissal wait")
    -- A native touch tap acknowledges the active signpost through the real
    -- FieldState pointer lane, without a physical Action edge.
    local field = pointerLane(game)
    field:touchpressed(1, 320, 240)
    Assert.notNil(field._signpostCapture, "touch press must capture the presented signpost")
    field:touchreleased(1, 320, 240)
    Assert.isNil(field._signpostCapture, "touch release must complete the signpost gesture")
    Assert.isTrue(game.runtime.input.actionPressed, "touch tap must emit a semantic Action edge")
    local dismissed = nil
    for _ = 1, 480 do
      game:step()
      local snapshot = game:snapshot()
      if not snapshot.fieldLocked and not game.runtime.signpost:status().active then
        dismissed = snapshot
        break
      end
    end
    Assert.notNil(dismissed, "the friend-house signpost must dismiss through a touch tap")
    Assert.equal(game:renderAttempts(), 0, "the signpost flow must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
