-- Ordinary field dialogue answers a deliberate pointer tap anywhere on
-- the eligible game surface through the production composition: the real
-- field runtime, the ROM-backed New Bark interaction, the live session and
-- dialogue controller, and the genuine FieldState pointer lane. A tap
-- behaves like one physical confirm edge per page, never moves the player,
-- never opens the menu, and never answers an explicit choice. Audio is a
-- recording fake and the save root is isolated; acceptance stops before GPU
-- rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map:60" },
    tags = { "field", "dialogue", "acceptance" },
  },
  tests = {},
}

local TOWN = "MAP_NEW_BARK"
local BOUNDARY_NPC = { fieldX = 685, fieldZ = 406 }

local function singleTouchDisplay(width, height)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    touch = true,
    role = "world",
  })
end

local function withReadyGame(fn)
  local AcceptanceScripts = require("tests.acceptance.support.AcceptanceScripts")
  local harness = AcceptanceHarness.new()
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = TOWN,
    save = "fresh",
    fieldOptions = {
      screenTopology = singleTouchDisplay(640, 480),
      acceptanceScripts = AcceptanceScripts,
    },
  })
  game:waitForFieldEntry()
  for mapId in pairs(game.runtime.actors.maps) do
    for _, actor in ipairs(game.runtime.actors:actorsOf(mapId)) do
      game.runtime.actors:setMovementType(actor.actorId, "stationary")
    end
  end
  local ok, err = xpcall(function()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "dialogue tap acceptance must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- The production FieldState pointer lane over the live runtime input. Only
-- the closed-HUD shortcut seam is stubbed to decline (no shortcut target
-- yet); battle routing, the session gate, dialogue ownership, and the
-- world admission stay real.
---@param game table live acceptance game under test driving
---@return table FieldState over the production runtime
local function livePointerLane(game)
  return FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = game.runtime,
    presentationResources = {
      shortcutAt = function()
        return nil
      end,
    },
  }, FieldState))
end

---@param game table live acceptance game under test driving
---@return table snapshot holding the open ordinary dialogue
local function openOrdinaryDialogue(game)
  -- The boundary NPC owns the two-page ROM-backed message: the first
  -- tap advances to the second page (which the touch tap then closes),
  -- so one tap provably advances exactly one page.
  game:moveTo({ fieldX = 685, fieldZ = 406 })
  game:face("south")
  game:pressAction()
  return game:advanceUntil("the ROM-backed field interaction opens ordinary dialogue", function(snapshot)
    return snapshot.dialogue.modal
  end, 480)
end

---@param game table live acceptance game under test driving
---@return table snapshot holding the dialogue at a continuation boundary
local function waitForContinuation(game)
  return game:advanceUntil("field dialogue reaches a continuation boundary", function(snapshot)
    return snapshot.dialogue.waiting
  end, 480)
end

---@param dialogue table dialogue snapshot under comparison
---@return string compact progress identity under comparison
local function progressOf(dialogue)
  return table.concat({
    tostring(dialogue.modal),
    tostring(dialogue.waiting),
    tostring(dialogue.pageIndex),
    tostring(dialogue.pageCount),
    tostring(dialogue.revealedGlyphs),
  }, ":")
end

---@param game table live acceptance game under test driving
local function waitForDialogueWait(game)
  return waitForContinuation(game)
end

---@param game table live acceptance game under test driving
local function waitForContinuationSafe(game)
  local snapshot = game:snapshot()
  if snapshot.dialogue.modal and not snapshot.dialogue.waiting then
    game:advanceUntil("the page finishes printing", function(later)
      return later.dialogue.waiting or not later.dialogue.modal
    end, 480)
  end
end

-- A deliberate tap far from the text box advances ordinary dialogue exactly
-- like one physical confirm edge: mouse and touch share the lane, progress
-- needs a fresh tap per page, and the tap never moves the player.
function T.tests.pointer_taps_advance_ordinary_dialogue_like_one_confirm_edge()
  withReadyGame(function(game)
    local opened = openOrdinaryDialogue(game)
    Assert.isTrue(opened.dialogue.modal, "the ROM-backed interaction must open ordinary dialogue")
    local waiting = waitForDialogueWait(game)
    local playerBefore = { fieldX = waiting.player.fieldX, fieldZ = waiting.player.fieldZ }
    local lane = livePointerLane(game)

    -- A mouse tap away from the text box: the upper-middle world surface
    -- is inside the eligible game area on this single display.
    local before = progressOf(waiting.dialogue)
    lane:mousepressed(320, 120, 1)
    game:step()
    lane:mousereleased(320, 120, 1)
    local advanced = game:advanceUntil("the mouse tap advances the dialogue", function(snapshot)
      return progressOf(snapshot.dialogue) ~= before
    end, 120)
    Assert.isTrue(
      progressOf(advanced.dialogue) ~= before,
      "a mouse tap anywhere advances ordinary dialogue like one confirm edge"
    )
    -- The second page prints progressively without further input: wait
    -- for its continuation boundary before the stability compare, so the
    -- five quiet steps below prove no second advance rather than
    -- mid-print.
    local settledPage = game:advanceUntil("the second page finishes printing", function(snapshot)
      return snapshot.dialogue.waiting or not snapshot.dialogue.modal
    end, 480)
    local settled = nil
    for _ = 1, 5 do
      settled = game:step()
    end
    Assert.equal(
      progressOf(settled.dialogue),
      progressOf(settledPage.dialogue),
      "one tap advances at most one confirm edge: no second page without a second tap"
    )

    -- The next page answers a real touch through the same lane.
    local secondBefore = progressOf(settledPage.dialogue)
    lane:touchpressed(11, 320, 120)
    game:step()
    lane:touchreleased(11, 320, 120)
    local touched = game:advanceUntil("the touch tap advances the dialogue", function(snapshot)
      return progressOf(snapshot.dialogue) ~= secondBefore
    end, 120)
    Assert.isTrue(
      progressOf(touched.dialogue) ~= secondBefore,
      "a real touch advances ordinary dialogue like one confirm edge"
    )

    -- Fresh taps carry every remaining page to close; the gesture never
    -- becomes movement or a menu.
    for _ = 1, 6 do
      if not game:snapshot().dialogue.modal then
        break
      end
      waitForContinuationSafe(game)
      local pageBefore = progressOf(game:snapshot().dialogue)
      lane:mousepressed(320, 120, 1)
      game:step()
      lane:mousereleased(320, 120, 1)
      game:advanceUntil("each fresh tap advances the dialogue", function(snapshot)
        return progressOf(snapshot.dialogue) ~= pageBefore or not snapshot.dialogue.modal
      end, 120)
    end
    local closed = game:snapshot()
    Assert.isFalse(closed.dialogue.modal, "fresh taps close the dialogue without extra input")
    Assert.equal(closed.player.fieldX, playerBefore.fieldX, "dialogue taps never step the player")
    Assert.equal(closed.player.fieldZ, playerBefore.fieldZ, "dialogue taps never start a route")
    Assert.equal(
      game.runtime.applicationHost:status().phase,
      "closed",
      "a dialogue-ending tap never opens the field menu"
    )

    -- After close the lane is ordinary again: one more tap stays a quiet
    -- UI-lane press with no queued Action.
    lane:mousepressed(320, 120, 1)
    game:step()
    lane:mousereleased(320, 120, 1)
    game:step()
    game:step()
    local after = game:snapshot()
    Assert.equal(after.player.fieldX, playerBefore.fieldX, "no Action leaks into the field after close")
    Assert.equal(after.player.fieldZ, playerBefore.fieldZ, "no route starts from a post-dialogue tap")
  end)
end

return T
