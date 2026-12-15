-- The native picture-puzzle screen over its board model: every board
-- opens on the retail layout, a quick tap turns a tile through the
-- eight-step source rotation, a press held past the third held fixed
-- update drags to the last held cell, invalid drops snap back with
-- the rejection cue, the Quit prompt opens on No, and a solved board
-- clears through the source pulse and fade before one terminal
-- result. Pointer input arrives in the scheduler touch vocabulary at
-- native pane coordinates; sounds are recorded at the effect seam.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.AlphPuzzleDrive")

local T = {
  metadata = {
    tags = { "alph", "puzzle" },
  },
  tests = {},
}

-- The retail opening layouts, one row per tile id in order:
-- { x, z, rotation, immovable }. The fourth board names tile 5 twice
-- in the source table; the later entry stands, movable at (1, 5).
local LAYOUTS = {
  [0] = {
    { 1, 1, 0, true },
    { 0, 4, 3, false },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 1, 2, 0, true },
    { 0, 1, 1, false },
    { 3, 2, 0, true },
    { 4, 2, 0, true },
    { 4, 5, 1, false },
    { 2, 3, 0, true },
    { 5, 2, 2, false },
    { 4, 3, 0, true },
    { 1, 4, 0, true },
    { 2, 4, 0, true },
    { 3, 4, 0, true },
    { 4, 4, 0, true },
  },
  [1] = {
    { 2, 5, 2, false },
    { 0, 3, 3, false },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 4, 5, 1, false },
    { 5, 4, 2, false },
    { 3, 2, 0, true },
    { 4, 2, 0, true },
    { 1, 3, 0, true },
    { 1, 0, 3, false },
    { 3, 3, 0, true },
    { 4, 3, 0, true },
    { 1, 4, 0, true },
    { 3, 0, 2, false },
    { 3, 4, 0, true },
    { 5, 2, 3, false },
  },
  [2] = {
    { 0, 4, 3, false },
    { 2, 1, 0, true },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 1, 2, 0, true },
    { 2, 2, 0, true },
    { 1, 5, 2, false },
    { 0, 3, 0, false },
    { 0, 1, 0, false },
    { 4, 0, 0, false },
    { 2, 0, 1, false },
    { 2, 5, 1, false },
    { 5, 3, 3, false },
    { 5, 2, 2, false },
    { 3, 4, 0, true },
    { 4, 4, 0, true },
  },
  [3] = {
    { 4, 0, 3, false },
    { 0, 3, 3, false },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 1, 5, 2, false },
    { 2, 2, 0, true },
    { 3, 2, 0, true },
    { 2, 5, 1, false },
    { 2, 0, 0, false },
    { 5, 2, 3, false },
    { 5, 4, 3, false },
    { 4, 3, 0, true },
    { 0, 2, 2, false },
    { 3, 0, 3, false },
    { 0, 1, 2, false },
    { 4, 4, 0, true },
  },
}

local SELECT_CUE = "SEQ_SE_GS_SEKIBAN_SENTAKU"
local ROTATE_CUE = "SEQ_SE_GS_SEKIBAN_KAITEN"
local REJECT_CUE = "SEQ_SE_DP_BOX01"
local SOLVED_CUE = "SEQ_SE_GS_PUZZLETOKU"
local QUIT_CUE = "SEQ_SE_DP_SELECT"
local Pointer = "touch:puzzle"

local function openPuzzle(puzzleId)
  local lease, releases = Drive.readyLease()
  local screen, sounds = Drive.openScreen(puzzleId, lease)
  return screen, sounds, releases
end

-- The retail puzzle replaces the field BGM with its silent scene on
-- open (scene 74 loads only secondary SE): the screen suspends the
-- field-music policy at construction and resumes it exactly once
-- on disposal.
function T.tests.the_puzzle_suspends_field_music_once_and_resumes_on_disposal()
  local suspends, resumes = 0, 0
  local policy = {
    suspend = function()
      suspends = suspends + 1
    end,
    resume = function()
      resumes = resumes + 1
    end,
  }
  local lease = Drive.readyLease()
  local screen = Drive.openScreen(0, lease, { musicPolicy = policy })
  Assert.equal(suspends, 1, "construction suspends the field music for the scene switch")
  screen:updateFixed({})
  Assert.equal(suspends, 1, "the first tick does not suspend again")
  screen:updateFixed({})
  Assert.equal(suspends, 1, "later ticks suspend nothing more")
  screen:dispose()
  Assert.equal(resumes, 1, "disposal resumes the field music once")
  screen:dispose()
  Assert.equal(resumes, 1, "a second disposal resumes nothing more")
end

function T.tests.each_board_opens_on_its_source_layout_and_takes_no_input_during_the_entry_fade()
  for puzzleId = 0, 3 do
    local screen, sounds = openPuzzle(puzzleId)
    Assert.isTrue(screen:status().preparing, "the board prepares before it shows")
    Assert.isNil(screen:takeResult(), "no result exists before the board is touched")
    screen:updateFixed({})
    screen:updateFixed({})
    local view = Drive.viewOf(screen:status())
    Assert.isFalse(screen:status().preparing, "the ready board commits after preparation")
    local tiles = Drive.tilesOf(screen)
    Assert.equal(#tiles, 16, "puzzle " .. puzzleId .. " publishes sixteen tiles")
    for index, expected in ipairs(LAYOUTS[puzzleId]) do
      Assert.deepEqual(
        tiles[index],
        { id = index, x = expected[1], z = expected[2], rotation = expected[3], immovable = expected[4] },
        "puzzle " .. puzzleId .. " tile " .. index .. " opens on its source cell"
      )
    end
    -- The entry fade still runs: an immediate press selects nothing.
    Assert.isTrue(Drive.phaseOf(screen) ~= "idle" or view.animating == true, "the entry fade gates the first press")
    local firstMovable = nil
    for _, record in ipairs(tiles) do
      if not record.immovable then
        firstMovable = record
        break
      end
    end
    local x, y = Drive.tileCenter(firstMovable.x, firstMovable.z)
    Drive.pointerDown(screen, Pointer, x, y)
    if Drive.selectedOf(screen) == nil then
      Drive.pointerUp(screen, Pointer, x, y)
    end
    Assert.isNil(Drive.selectedOf(screen), "no tile selects during the entry fade")
    Assert.equal(Drive.cueCount(sounds, SELECT_CUE), 0, "the entry fade voices no selection cue")
    Drive.enterBoard(screen)
    screen:dispose()
  end
end

function T.tests.fixed_empty_and_corner_presses_select_nothing()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  -- Tile 1 is immovable at (1, 1); (2, 1) is empty; (0, 0) is a corner.
  for _, point in ipairs({ { 80, 48 }, { 112, 48 }, { 48, 16 } }) do
    Drive.pointerDown(screen, Pointer, point[1], point[2])
    Drive.stepScreen(screen, 4)
    Assert.isNil(Drive.selectedOf(screen), "only a movable tile selects")
    Drive.pointerUp(screen, Pointer, point[1], point[2])
    Drive.stepScreen(screen, 2)
  end
  Assert.equal(Drive.cueCount(sounds, SELECT_CUE), 0, "refused presses voice no selection cue")
  Assert.deepEqual(
    Drive.tileOf(screen, 1),
    { id = 1, x = 1, z = 1, rotation = 0, immovable = true },
    "the immovable tile never moves"
  )
  screen:dispose()
end

function T.tests.a_quick_tap_rotates_after_eight_animation_steps_and_blocks_input()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Assert.equal(Drive.selectedOf(screen), 6, "the press on tile 6 selects it")
  Drive.stepScreen(screen, 1)
  Drive.pointerUp(screen, Pointer, x, y)
  Assert.equal(Drive.cueCount(sounds, ROTATE_CUE), 0, "the turn cue waits for the rotation phase")
  for tick = 1, 8 do
    screen:updateFixed({})
    Assert.equal(Drive.tileOf(screen, 6).rotation, 1, "rotation " .. tick .. " of the turn leaves the tile uncommitted")
  end
  -- A press during the turn neither selects nor queues.
  local otherX, otherY = Drive.tileCenter(0, 4)
  Drive.pointerDown(screen, Pointer, otherX, otherY)
  Drive.pointerUp(screen, Pointer, otherX, otherY)
  Assert.isNil(Drive.selectedOf(screen), "no tile selects during the turn")
  Drive.waitIdle(screen)
  Assert.equal(Drive.tileOf(screen, 6).rotation, 2, "the tap commits exactly one quarter turn")
  Assert.equal(Drive.cueCount(sounds, ROTATE_CUE), 1, "the turn cue plays once")
  Assert.equal(Drive.cueCount(sounds, SELECT_CUE), 1, "the selection cue played once")
  Assert.deepEqual(
    Drive.tileOf(screen, 2),
    { id = 2, x = 0, z = 4, rotation = 3, immovable = false },
    "the blocked press leaves the other tile untouched"
  )
  screen:dispose()
end

function T.tests.releasing_on_the_second_held_update_still_rotates()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Drive.stepScreen(screen, 2)
  Drive.pointerUp(screen, Pointer, x, y)
  Drive.waitIdle(screen)
  Assert.equal(Drive.tileOf(screen, 6).rotation, 2, "a release before the third held update rotates")
  Assert.equal(Drive.tileOf(screen, 6).x, 0, "the rotated tile never travels")
  Assert.equal(Drive.cueCount(sounds, ROTATE_CUE), 1, "the short hold answers with the turn")
  screen:dispose()
end

function T.tests.a_held_press_drags_to_the_last_held_cell_not_the_release_point()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Drive.stepScreen(screen, 3)
  Assert.equal(Drive.selectedOf(screen), 6, "the third held update still carries tile 6")
  local toX, toY = Drive.tileCenter(2, 1)
  Drive.pointerMove(screen, Pointer, toX, toY)
  Drive.stepScreen(screen, 1)
  -- Release over the far corner: the last held sample stands.
  local cornerX, cornerY = Drive.tileCenter(0, 0)
  Drive.pointerUp(screen, Pointer, cornerX, cornerY)
  Drive.waitIdle(screen)
  Assert.deepEqual(
    Drive.tileOf(screen, 6),
    { id = 6, x = 2, z = 1, rotation = 1, immovable = false },
    "the drop lands on the last held cell"
  )
  Assert.equal(Drive.cueCount(sounds, REJECT_CUE), 0, "a legal drop voices no rejection")
  Assert.isTrue(Drive.cueCount(sounds, SELECT_CUE) >= 2, "selection and the slate drop cue both play")
  screen:dispose()
end

function T.tests.invalid_drops_snap_back_with_the_rejection_cue()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  -- Occupied cell (1, 1).
  Drive.dragTile(screen, 6, 1, 1)
  Assert.deepEqual(
    Drive.tileOf(screen, 6),
    { id = 6, x = 0, z = 1, rotation = 1, immovable = false },
    "an occupied drop snaps the tile home"
  )
  Assert.equal(Drive.cueCount(sounds, REJECT_CUE), 1, "the occupied drop voices the rejection once")
  -- Corner cell (0, 0): the held sample clamps into the corner and the
  -- drop resolver leaves its sentinel at the origin corner.
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Drive.stepScreen(screen, 3)
  Drive.pointerMove(screen, Pointer, 0, 0)
  Drive.stepScreen(screen, 1)
  Drive.pointerUp(screen, Pointer, 0, 0)
  Drive.waitIdle(screen)
  Assert.equal(Drive.tileOf(screen, 6).x, 0, "a corner drop snaps the tile home")
  Assert.equal(Drive.tileOf(screen, 6).z, 1, "a corner drop snaps the tile home")
  Assert.equal(Drive.cueCount(sounds, REJECT_CUE), 2, "the corner drop voices the rejection once more")
  screen:dispose()
end

function T.tests.dropping_on_the_own_cell_is_legal_and_changes_nothing()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  Drive.dragTile(screen, 6, 0, 1)
  Assert.deepEqual(
    Drive.tileOf(screen, 6),
    { id = 6, x = 0, z = 1, rotation = 1, immovable = false },
    "the own cell accepts the tile back"
  )
  Assert.equal(Drive.cueCount(sounds, REJECT_CUE), 0, "the own cell is no rejection")
  screen:dispose()
end

function T.tests.cancellation_releases_the_held_tile_like_a_lift()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Drive.stepScreen(screen, 3)
  local toX, toY = Drive.tileCenter(2, 1)
  Drive.pointerMove(screen, Pointer, toX, toY)
  Drive.stepScreen(screen, 1)
  -- A second pointer neither moves nor releases the held tile.
  Drive.pointerMove(screen, "touch:foreign", 300, 300)
  Drive.pointerUp(screen, "touch:foreign", 300, 300)
  Assert.equal(Drive.selectedOf(screen), 6, "a foreign pointer cannot steal the held tile")
  local selectBefore = Drive.cueCount(sounds, SELECT_CUE)
  -- Retail has no touch-cancel event: losing the held touch IS the
  -- release (alph_puzzle.c holding: !System_GetTouchHeld() drops),
  -- so a cancelled capture drops on the last held hover with its cue.
  screen:cancelPointerCapture()
  Drive.pointerUp(screen, Pointer, toX, toY)
  Drive.waitIdle(screen)
  Assert.deepEqual(
    Drive.tileOf(screen, 6),
    { id = 6, x = 2, z = 1, rotation = 1, immovable = false },
    "cancellation drops the tile on the last held cell"
  )
  Assert.equal(Drive.cueCount(sounds, SELECT_CUE), selectBefore + 1, "the cancelled drop voices the slate cue")
  Assert.equal(Drive.cueCount(sounds, REJECT_CUE), 0, "the cancelled legal drop voices no rejection")
  screen:dispose()
end

-- The same release semantics on the pickup branch: a cancel during
-- the hold threshold rotates in place, exactly like a quick lift.
function T.tests.cancellation_during_pickup_rotates_like_a_quick_release()
  local screen = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Drive.stepScreen(screen, 1)
  screen:updateFixed({ { type = "pointer_cancel", pointerId = Pointer } })
  Drive.waitIdle(screen)
  Assert.equal(Drive.tileOf(screen, 6).rotation, 2, "the cancelled pickup turns the tile")
  Assert.equal(Drive.tileOf(screen, 6).x, 0, "the cancelled pickup never travels")
  screen:dispose()
end

function T.tests.held_hover_publishes_origin_and_hover_marks_independently()
  local screen = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Drive.stepScreen(screen, 3)
  Assert.equal(Drive.phaseOf(screen), "holding", "the press holds into a drag on the third held update")
  local toX, toY = Drive.tileCenter(2, 1)
  Drive.pointerMove(screen, Pointer, toX, toY)
  Drive.stepScreen(screen, 1)
  local view = Drive.viewOf(screen:status())
  Assert.deepEqual(
    view.marks,
    { { x = 0, z = 1, role = 2 }, { x = 2, z = 1, role = 1 } },
    "the origin mark persists beside the distinct hover mark"
  )
  Assert.deepEqual(view.dragPoint, { x = toX, y = toY }, "the held cursor rides the clamped pointer")
  Drive.pointerMove(screen, Pointer, x, y)
  Drive.stepScreen(screen, 1)
  view = Drive.viewOf(screen:status())
  Assert.deepEqual(
    view.marks,
    { { x = 0, z = 1, role = 3 } },
    "hovering the origin merges both marks into the single role-3 mark"
  )
  screen:dispose()
end

-- Opens a puzzle whose confirmation message carries glyphCount
-- glyphs and steps it into the printing phase; the next empty
-- update is printer tick 1.
local function openPrintingScreen(textSpeed, glyphCount)
  local ScreenState = Drive.requireScreenState()
  local AlphPuzzle = require("libs.hgss.src.field.AlphPuzzle")
  local glyphs = {}
  for _ = 1, glyphCount do
    glyphs[#glyphs + 1] = { kind = "glyph", code = 1 }
  end
  local lease = {
    prepare = function()
      return {
        kind = "ready",
        assets = {
          renderer = {},
          manifest = {
            clips = { cursor = { [1] = { totalTicks = 2 } } },
            texts = { confirmQuit = glyphs },
          },
        },
      }
    end,
    release = function() end,
  }
  local screen = ScreenState.new({
    puzzleId = 0,
    board = AlphPuzzle.new(0),
    lease = lease,
    effect = function() end,
    inputMode = "touch",
    textSpeed = textSpeed,
    frameIndex = 1,
    measureDisplay = function()
      return Drive.measurement(256, 192)
    end,
  })
  Drive.enterBoard(screen)
  Drive.pointerDown(screen, Pointer, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  for _ = 1, 60 do
    if Drive.phaseOf(screen) == "confirmPrint" then
      break
    end
    screen:updateFixed({})
  end
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "the quit press prints before any prompt exists")
  return screen
end

local function revealedOf(screen)
  return Drive.viewOf(screen:status()).confirmRevealed
end

-- The native printer cadence: the print queue runs two substeps
-- per overlay tick and the supplied frame delay (slow 8, mid 4,
-- fast 1) arms that many minus one blank substeps between glyphs.
-- Slow lands glyphs on ticks 1 and 5, mid on ticks 1 and 3, and
-- fast prints two glyphs per tick with none blank. EOS consumes
-- a substep after the final glyph and the prompt admits on the
-- next tick after that. Elapsed-time shortcuts land early and
-- accumulate drift.
function T.tests.the_confirmation_prints_with_shared_delay_counter_cadence_at_each_speed()
  local slow = openPrintingScreen("slow", 4)
  local view = Drive.viewOf(slow:status())
  Assert.isTrue(view.confirmVisible, "the confirmation window shows while printing")
  Assert.isFalse(view.prompt.visible, "no prompt is actionable during printing")
  slow:updateFixed({})
  Assert.equal(revealedOf(slow), 1, "slow: the first glyph lands on printer tick 1")
  for tick = 2, 4 do
    slow:updateFixed({})
    Assert.equal(revealedOf(slow), 1, "slow: tick " .. tick .. " is still inside the seven-blank-substep delay")
  end
  slow:updateFixed({})
  Assert.equal(revealedOf(slow), 2, "slow: the second glyph lands on printer tick 5")
  slow:dispose()

  local mid = openPrintingScreen("mid", 4)
  mid:updateFixed({})
  Assert.equal(revealedOf(mid), 1, "mid: the first glyph lands on printer tick 1")
  mid:updateFixed({})
  Assert.equal(revealedOf(mid), 1, "mid: tick 2 is inside the three-blank-substep delay")
  mid:updateFixed({})
  Assert.equal(revealedOf(mid), 2, "mid: the second glyph lands on printer tick 3")
  mid:dispose()

  local fast = openPrintingScreen("fast", 4)
  fast:updateFixed({})
  Assert.equal(revealedOf(fast), 2, "fast: two glyphs land on printer tick 1, with no blank substeps")
  fast:updateFixed({})
  Assert.equal(revealedOf(fast), 4, "fast: the remaining two glyphs land on tick 2")
  Assert.equal(Drive.phaseOf(fast), "confirmPrint", "fast: the final glyph alone does not open the prompt")
  fast:updateFixed({})
  Assert.equal(Drive.phaseOf(fast), "confirmPrint", "fast: the EOS tick does not open the prompt yet")
  fast:updateFixed({})
  Assert.equal(Drive.phaseOf(fast), "prompt", "fast: the prompt admits on the tick after EOS")
  fast:dispose()
end

-- A fresh confirm press clears only the current delay: its first
-- substep emits nothing, the second substep of the same tick
-- emits the glyph the cleared delay owed, and the message never
-- completes from that single press. Releasing the button after
-- the press stops the acceleration (a release is not a hold);
-- only a genuinely fresh repress accelerates again.
function T.tests.a_fresh_confirm_edge_clears_one_delay_and_never_completes_the_message()
  local heldDown = { actionDown = true }
  local screen = openPrintingScreen("slow", 4)
  screen:updateFixed({})
  Assert.equal(revealedOf(screen), 1, "the first glyph printed")
  screen:updateFixed({ { type = "confirm" } }, heldDown)
  Assert.equal(revealedOf(screen), 2, "the press clears the delay and the tick's second substep prints")
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "a fresh press never answers or completes the prompt")
  for tick = 1, 3 do
    screen:updateFixed({})
    Assert.equal(revealedOf(screen), 2, "the released button accrues no acceleration, step " .. tick)
  end
  screen:updateFixed({})
  Assert.equal(revealedOf(screen), 3, "the following glyph lands after a full slow delay again")
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "one fresh press never completed the message")
  screen:updateFixed({ { type = "confirm" } }, heldDown)
  Assert.equal(revealedOf(screen), 4, "a genuine repress clears the new delay at once")
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "the repress still never answers the prompt early")
  screen:dispose()
end

-- Both native substeps of a tick read the one sampled keypad
-- state (src/render_text.c state 0): a fresh press landing on a
-- zero-delay glyph tick latches from the SECOND substep, once the
-- first substep has emitted and armed the delay, and the held
-- button then prints one glyph per substep from the next tick.
-- Slow (bottom 7) and mid (bottom 3) trace the same order.
function T.tests.a_fresh_press_on_a_zero_delay_tick_latches_from_the_second_substep()
  local heldDown = { actionDown = true }
  local slow = openPrintingScreen("slow", 4)
  slow:updateFixed({ { type = "confirm" } }, heldDown)
  Assert.equal(revealedOf(slow), 1, "slow: the zero-delay tick emits only the first glyph")
  Assert.equal(Drive.phaseOf(slow), "confirmPrint", "slow: the latching press does not answer the prompt")
  slow:updateFixed({}, heldDown)
  Assert.equal(revealedOf(slow), 3, "slow: the held tick after the latch prints one glyph per substep")
  slow:updateFixed({}, heldDown)
  Assert.equal(revealedOf(slow), 4, "slow: the held tick prints the final glyph and consumes EOS")
  Assert.equal(Drive.phaseOf(slow), "confirmPrint", "slow: EOS alone does not open the prompt")
  slow:updateFixed({}, heldDown)
  Assert.equal(Drive.phaseOf(slow), "prompt", "slow: the prompt admits on the tick after EOS")
  Assert.isNil(slow:takeResult(), "slow: the held press never answered the prompt it finished printing")
  slow:dispose()

  local mid = openPrintingScreen("mid", 4)
  mid:updateFixed({ { type = "cancel" } }, { cancelDown = true })
  Assert.equal(revealedOf(mid), 1, "mid: the zero-delay tick emits only the first glyph")
  mid:updateFixed({}, { cancelDown = true })
  Assert.equal(revealedOf(mid), 3, "mid: the held tick after the latch prints one glyph per substep")
  mid:dispose()
end

-- After the speedup latched and the button released, a repress
-- reaches the printer as both a fresh press and a held fact: the
-- latched-held branch clears the outstanding delay FIRST, so the
-- repress tick emits on its first substep instead of spending
-- that substep in the fresh-press branch. A fresh tap that is
-- already released (edge without the held fact) still only clears
-- the one delay it lands in, with no held acceleration after it.
function T.tests.a_repress_with_a_latched_speedup_clears_the_delay_before_the_fresh_branch()
  local heldDown = { actionDown = true }
  local screen = openPrintingScreen("slow", 4)
  screen:updateFixed({})
  Assert.equal(revealedOf(screen), 1, "the first glyph printed")
  screen:updateFixed({ { type = "confirm" } }, heldDown)
  Assert.equal(revealedOf(screen), 2, "the press latches inside the outstanding delay and the tick prints")
  screen:updateFixed({})
  screen:updateFixed({})
  Assert.equal(revealedOf(screen), 2, "the released button accrues no acceleration")
  screen:updateFixed({ { type = "confirm" } }, heldDown)
  Assert.equal(
    revealedOf(screen),
    4,
    "the repress emits on both substeps of its tick: the latched hold cleared the delay first"
  )
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "the repress tick that finishes printing opens no prompt")
  for _ = 1, 20 do
    if Drive.phaseOf(screen) == "prompt" then
      break
    end
    screen:updateFixed({})
  end
  Assert.equal(Drive.phaseOf(screen), "prompt", "the prompt admits after the released printer drains its delay")
  Assert.isNil(screen:takeResult(), "no press answered the prompt from the printing phase")
  screen:dispose()

  local tapped = openPrintingScreen("slow", 4)
  tapped:updateFixed({})
  tapped:updateFixed({ { type = "confirm" } }, heldDown)
  Assert.equal(revealedOf(tapped), 2, "the held press latched the speedup")
  tapped:updateFixed({})
  tapped:updateFixed({})
  tapped:updateFixed({ { type = "confirm" } })
  Assert.equal(revealedOf(tapped), 3, "a released tap clears one delay and prints exactly one glyph that tick")
  tapped:updateFixed({})
  Assert.equal(revealedOf(tapped), 3, "the tap leaves no held acceleration behind")
  tapped:dispose()
end

-- Held confirm input keeps clearing each delay: the physical
-- hold produces ONE fresh edge at press time and then only held
-- facts (the production FieldInput contract), and glyphs land on
-- consecutive substeps while held. The prompt admits only on the
-- tick after the EOS substep, and the still-held button never
-- answers the newly opened prompt.
function T.tests.held_confirm_input_prints_one_glyph_per_substep_until_the_prompt_tick()
  local heldDown = { actionDown = true }
  local screen = openPrintingScreen("slow", 4)
  screen:updateFixed({})
  Assert.equal(revealedOf(screen), 1, "the first glyph printed")
  screen:updateFixed({ { type = "confirm" } }, heldDown)
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "the fresh held press does not answer")
  Assert.equal(revealedOf(screen), 2, "the press tick prints through its second substep")
  screen:updateFixed({}, heldDown)
  Assert.equal(revealedOf(screen), 4, "the held tick prints one glyph per substep with no fresh edge")
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "the final glyph tick does not open the prompt")
  screen:updateFixed({}, heldDown)
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "the EOS tick still does not open the prompt")
  screen:updateFixed({}, heldDown)
  Assert.equal(Drive.phaseOf(screen), "prompt", "the prompt admits on the tick after EOS")
  Assert.equal(Drive.promptCursorOf(screen), 1, "the prompt opens on No")
  Assert.isNil(screen:takeResult(), "held input never answered the newly opened prompt")
  screen:updateFixed({ { type = "navigate", direction = "down" } })
  screen:updateFixed({ { type = "confirm" } })
  local result = nil
  for _ = 1, 120 do
    screen:updateFixed({})
    result = screen:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.deepEqual(
    result,
    { puzzleId = 0, solved = false, inputMode = "buttons" },
    "keyboard answers publish buttons modality"
  )
  screen:dispose()
end

-- The custom fastest policy carries no acceleration flag: its
-- two-glyph budget lands on the plain delay-0 cadence regardless
-- of confirm edges.
function T.tests.the_fastest_policy_emits_its_budget_without_acceleration()
  local screen = openPrintingScreen("fastest", 4)
  screen:updateFixed({ { type = "confirm" } }, { actionDown = true })
  Assert.equal(revealedOf(screen), 2, "fastest: two glyphs on printer tick 1 despite the edge")
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "fastest: the edge did not complete the message")
  screen:updateFixed({})
  Assert.equal(revealedOf(screen), 4, "fastest: the budget lands the rest on tick 2")
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "fastest: the final glyph tick admits no prompt")
  screen:updateFixed({})
  Assert.equal(Drive.phaseOf(screen), "confirmPrint", "fastest: EOS admits no prompt on its own tick")
  screen:updateFixed({})
  Assert.equal(Drive.phaseOf(screen), "prompt", "fastest: the prompt admits on the tick after EOS")
  screen:dispose()
end

local function answerPrompt(screen, answer)
  for _ = 1, 600 do
    if Drive.promptVisible(screen) then
      break
    end
    screen:updateFixed({})
  end
  Assert.isTrue(Drive.promptVisible(screen), "the quit prompt shows")
  Assert.equal(Drive.promptCursorOf(screen), 1, "the quit prompt opens on No")
  if answer == "yes" then
    screen:updateFixed({ { type = "navigate", direction = "down" } })
    screen:updateFixed({})
  end
  screen:updateFixed({ { type = "confirm" } })
end

function T.tests.quit_hitbox_wins_over_the_board_and_no_preserves_the_board()
  local screen, sounds, releases = openPuzzle(0)
  Drive.enterBoard(screen)
  Drive.dragTile(screen, 6, 2, 1)
  local before = Drive.tilesOf(screen)
  -- (215, 172) sits inside the board's last column and the Quit
  -- hitbox alike; Quit answers first.
  Drive.pointerDown(screen, Pointer, 215, 172)
  Assert.equal(Drive.cueCount(sounds, QUIT_CUE), 1, "the Quit press voices the select cue")
  Drive.pointerUp(screen, Pointer, 215, 172)
  answerPrompt(screen, "no")
  Drive.waitIdle(screen)
  Assert.deepEqual(Drive.tilesOf(screen), before, "declining the quit preserves the board exactly")
  Assert.isNil(screen:takeResult(), "declining publishes no result")
  -- The board still plays.
  Drive.tapTile(screen, 6)
  Assert.equal(Drive.tileOf(screen, 6).rotation, 2, "the preserved board still turns")
  screen:dispose()
  Assert.equal(releases(), 1, "the per-open lease releases exactly once")
end

local PROMPT_CUE = "SEQ_SE_DP_BUTTON9"

local function reachPrompt(screen)
  Drive.pointerDown(screen, Pointer, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  Drive.pointerUp(screen, Pointer, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  for _ = 1, 600 do
    if Drive.promptVisible(screen) then
      break
    end
    screen:updateFixed({})
  end
  Assert.isTrue(Drive.promptVisible(screen), "the quit prompt shows")
  Assert.equal(Drive.promptCursorOf(screen), 1, "the quit prompt opens on No")
end

-- The retail prompt rows are 48x32 (yes_no_prompt.c shape 0): the
-- lower half of each drawn row must answer it. Answers latch behind
-- an eight-tick confirmation blink with the BUTTON9 cue, and a
-- prompt toggle voices the select cue.
function T.tests.prompt_rows_answer_on_their_lower_halves_after_a_confirmation_blink()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  local before = Drive.tilesOf(screen)
  reachPrompt(screen)
  local selectBefore = Drive.cueCount(sounds, QUIT_CUE)
  screen:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(Drive.cueCount(sounds, QUIT_CUE), selectBefore + 1, "the prompt toggle voices the select cue")
  Assert.equal(Drive.promptCursorOf(screen), 0, "the toggle selects Yes")
  screen:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(Drive.promptCursorOf(screen), 1, "the toggle returns to No")
  -- Lower half of the No row (y 112..143 in retail geometry).
  Drive.pointerDown(screen, Pointer, 224, 120)
  Assert.equal(Drive.cueCount(sounds, PROMPT_CUE), 1, "answering the prompt voices BUTTON9")
  Assert.isTrue(Drive.promptVisible(screen), "the answer latches behind the confirmation blink")
  Assert.isNil(screen:takeResult(), "the latched No publishes nothing")
  Drive.waitIdle(screen)
  Assert.deepEqual(Drive.tilesOf(screen), before, "the touch-answered No preserves the board")
  Assert.isNil(screen:takeResult(), "declining publishes no result")
  screen:dispose()

  local yesScreen, yesSounds = openPuzzle(0)
  Drive.enterBoard(yesScreen)
  reachPrompt(yesScreen)
  -- Lower half of the Yes row (y 80..111 in retail geometry).
  Drive.pointerDown(yesScreen, Pointer, 224, 104)
  Assert.equal(Drive.cueCount(yesSounds, PROMPT_CUE), 1, "answering Yes voices BUTTON9")
  Assert.isTrue(Drive.promptVisible(yesScreen), "the Yes answer latches behind the blink")
  local result = nil
  for _ = 1, 120 do
    yesScreen:updateFixed({})
    result = yesScreen:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.isTrue(result ~= nil and result.solved == false, "the touch-answered Yes quits unsolved")
  yesScreen:dispose()
end

-- Retail starts the confirmation blink counter only on calls
-- after the answering frame (yes_no_prompt.c): the answer latched
-- on tick T commits on tick T+9, not T+8.
function T.tests.the_prompt_answer_commits_nine_ticks_after_the_answer_edge()
  local screen = openPuzzle(0)
  Drive.enterBoard(screen)
  reachPrompt(screen)
  screen:updateFixed({ { type = "confirm" } })
  Assert.equal(Drive.phaseOf(screen), "prompt", "the answer latches behind the blink")
  for tick = 1, 8 do
    screen:updateFixed({})
    Assert.equal(Drive.phaseOf(screen), "prompt", "the blink still runs " .. tick .. " ticks after the answer")
  end
  screen:updateFixed({})
  Assert.equal(Drive.phaseOf(screen), "idle", "the answered No commits on the ninth tick")
  screen:dispose()
end

-- Once the prompt answer latches, its input mode is frozen:
-- retail never re-enters the prompt's input internal during the
-- blink, so a later edge of the other kind cannot flip the
-- modality the result publishes.
function T.tests.the_latched_prompt_answer_freezes_the_input_mode()
  local screen = openPuzzle(0)
  Drive.enterBoard(screen)
  reachPrompt(screen)
  -- Answer Yes by touch, then press confirm during the blink.
  Drive.pointerDown(screen, Pointer, 224, 104)
  screen:updateFixed({ { type = "confirm" } })
  local result = nil
  for _ = 1, 120 do
    screen:updateFixed({})
    result = screen:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.isTrue(result ~= nil and result.solved == false, "the touch-answered Yes quits unsolved")
  Assert.equal(result.inputMode, "touch", "the answering touch modality survives the blink")
  screen:dispose()
end

-- A move and a release arriving in one scheduler batch still drop
-- on the final held move: retail samples the held touch every
-- frame, so the move precedes the release frame.
function T.tests.a_same_batch_move_and_release_drops_on_the_final_held_move()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  Drive.stepScreen(screen, 3)
  Assert.equal(Drive.selectedOf(screen), 6, "the held press carries tile 6")
  local toX, toY = Drive.tileCenter(2, 1)
  screen:updateFixed({ Drive.touch("move", Pointer, toX, toY), Drive.touch("up", Pointer, toX, toY) })
  Drive.waitIdle(screen)
  Assert.deepEqual(
    Drive.tileOf(screen, 6),
    { id = 6, x = 2, z = 1, rotation = 1, immovable = false },
    "the same-batch release drops on the final held cell"
  )
  Assert.equal(Drive.cueCount(sounds, REJECT_CUE), 0, "the legal drop voices no rejection")
  screen:dispose()
end

function T.tests.confirming_quit_publishes_one_unsolved_result_after_the_fade()
  local screen, sounds, releases = openPuzzle(2)
  Drive.enterBoard(screen)
  Drive.dragTile(screen, 11, 3, 3)
  Drive.pointerDown(screen, Pointer, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  Drive.pointerUp(screen, Pointer, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  answerPrompt(screen, "yes")
  Assert.isNil(screen:takeResult(), "no result publishes before the quit fade ends")
  local result = nil
  for _ = 1, 120 do
    screen:updateFixed({})
    result = screen:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.deepEqual(
    result,
    { puzzleId = 2, solved = false, inputMode = "buttons" },
    "the confirmed quit reports the keyboard-answered prompt in buttons mode"
  )
  Assert.isNil(screen:takeResult(), "the terminal result publishes exactly once")
  screen:dispose()
  screen:dispose()
  Assert.equal(releases(), 1, "disposal releases the lease exactly once")
end

function T.tests.a_solved_board_clears_through_the_pulse_before_one_solved_result()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  Drive.solveByGestures(screen)
  Assert.isNil(screen:takeResult(), "the solved board publishes nothing before the clear ends")
  screen:updateFixed({})
  Assert.equal(Drive.cueCount(sounds, SOLVED_CUE), 1, "the clear cue plays once when the pulse begins")
  local x, y = Drive.tileCenter(0, 4)
  Drive.pointerDown(screen, Pointer, x, y)
  Assert.isNil(Drive.selectedOf(screen), "no input lands during the clear")
  Drive.pointerUp(screen, Pointer, x, y)
  for _ = 1, 20 do
    screen:updateFixed({})
  end
  Assert.isNil(screen:takeResult(), "the pulse still runs twenty ticks in")
  local result = nil
  for _ = 1, 120 do
    screen:updateFixed({})
    result = screen:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.deepEqual(
    result,
    { puzzleId = 0, solved = true, inputMode = "touch" },
    "the cleared board reports solved in touch mode"
  )
  Assert.equal(Drive.cueCount(sounds, SOLVED_CUE), 1, "the clear cue never repeats")
  Assert.isNil(screen:takeResult(), "the solved result publishes exactly once")
  screen:dispose()
end

function T.tests.completion_by_last_rotation_also_clears()
  local screen, sounds = openPuzzle(0)
  Drive.enterBoard(screen)
  -- Solve every movable tile, then drag tile 6 home still turned:
  -- the final turn is the completing gesture.
  for tileId = 1, 16 do
    if tileId ~= 6 then
      local record = Drive.tileOf(screen, tileId)
      if not record.immovable then
        local homeX, homeZ = Drive.homeOf(tileId)
        if record.x ~= homeX or record.z ~= homeZ then
          Drive.dragTile(screen, tileId, homeX, homeZ)
        end
        Drive.rotateHome(screen, tileId)
      end
    end
  end
  Drive.dragTile(screen, 6, 2, 2)
  Assert.equal(Drive.tileOf(screen, 6).rotation, 1, "tile 6 stands home but turned")
  Drive.stepScreen(screen, 4)
  Assert.isNil(screen:takeResult(), "a turned home tile publishes nothing")
  Assert.equal(Drive.cueCount(sounds, SOLVED_CUE), 0, "no clear begins while a tile stands turned")
  Drive.tapTile(screen, 6)
  Drive.tapTile(screen, 6)
  Drive.tapTile(screen, 6)
  Assert.equal(Drive.tileOf(screen, 6).rotation, 0, "the last turn brings tile 6 home")
  local result = nil
  for _ = 1, 600 do
    screen:updateFixed({})
    result = screen:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.deepEqual(
    result,
    { puzzleId = 0, solved = true, inputMode = "touch" },
    "completion by rotation clears and reports solved"
  )
  screen:dispose()
end

function T.tests.reopening_after_a_quit_starts_the_fresh_board()
  local first, _, firstReleases = openPuzzle(2)
  Drive.enterBoard(first)
  Drive.dragTile(first, 11, 3, 3)
  Drive.pointerDown(first, Pointer, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  Drive.pointerUp(first, Pointer, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
  answerPrompt(first, "yes")
  Drive.waitIdle(first)
  first:dispose()
  Assert.equal(firstReleases(), 1, "the quit board releases its lease")
  local second = openPuzzle(2)
  Drive.enterBoard(second)
  Assert.deepEqual(
    Drive.tileOf(second, 11),
    { id = 11, x = 2, z = 0, rotation = 1, immovable = false },
    "the reopened board starts on its source cell, not the quit cell"
  )
  second:dispose()
end

-- The selected cursor's visual anchor is lift state, not hover
-- bookkeeping: it appears at the origin cell center on lift,
-- does not move when holding merely begins, moves only on the
-- first actual held sample, stays through rotation, and clears
-- on deselection. Tile 6 of board 0 stands at (0, 1) turned once.
function T.tests.the_selected_cursor_anchor_tracks_lift_holding_rotation_and_deselect()
  local screen = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  local view = Drive.viewOf(screen:status())
  Assert.deepEqual(view.cursorAnchor, { x = 48, y = 48 }, "pickup: the cursor anchors at the lifted cell center")
  Drive.stepScreen(screen, 3)
  Assert.equal(Drive.phaseOf(screen), "holding", "the press holds into a drag on the third held update")
  view = Drive.viewOf(screen:status())
  Assert.deepEqual(
    view.cursorAnchor,
    { x = 48, y = 48 },
    "holding entry: sprites stay at the lift anchor, not the (64,64) hover bookkeeping"
  )
  local toX, toY = Drive.tileCenter(2, 1)
  Drive.pointerMove(screen, Pointer, toX, toY)
  Drive.stepScreen(screen, 1)
  view = Drive.viewOf(screen:status())
  Assert.deepEqual(view.cursorAnchor, { x = toX, y = toY }, "the first held sample moves the anchor to the clamp")
  Assert.deepEqual(view.dragPoint, { x = toX, y = toY }, "the drag point agrees after the held sample")
  Drive.pointerUp(screen, Pointer, toX, toY)
  Drive.waitIdle(screen)
  Assert.isNil(Drive.viewOf(screen:status()).cursorAnchor, "deselection clears the anchor")
  screen:dispose()

  local rotating = openPuzzle(0)
  Drive.enterBoard(rotating)
  Drive.pointerDown(rotating, Pointer, x, y)
  Drive.stepScreen(rotating, 1)
  Drive.pointerUp(rotating, Pointer, x, y)
  Assert.equal(Drive.phaseOf(rotating), "rotate", "a quick tap enters the rotation")
  Assert.deepEqual(
    Drive.viewOf(rotating:status()).cursorAnchor,
    { x = 48, y = 48 },
    "rotation: the cursor stays at the lift anchor"
  )
  Drive.waitIdle(rotating)
  Assert.isNil(Drive.viewOf(rotating:status()).cursorAnchor, "the committed rotation deselects and hides the cursor")
  Assert.equal(Drive.tileOf(rotating, 6).rotation, 2, "the tap committed its quarter turn")
  rotating:dispose()
end

-- The rendered anchors: the surface draws the seq-3 cursor at the
-- view anchor in pickup/holding/rotation and the lifted tile at
-- anchor + rotation offset + (-2,-2); deselected, no seq-3 cursor
-- draws and the tile rests at its grid anchor. The same recording
-- proves hint/Quit palettes resolve from the manifest BG bank-3
-- colors, never the borrowed font palette.
function T.tests.the_surface_draws_selected_sprites_at_the_retail_anchors_with_bg_palettes()
  local AlphPuzzleSurface = require("game.hgss.src.alph.AlphPuzzleSurface")
  local tiles = {}
  for tileId = 1, 16 do
    tiles[tileId] = {
      image = "tile.png",
      width = 32,
      height = 32,
      offsetX = -16,
      offsetY = -16,
      pulse = { image = "pulse.png", width = 32, height = 32, offsetX = 0, offsetY = 0 },
    }
  end
  local function color(r, g, b)
    return { r = r, g = g, b = b }
  end
  local manifest = {
    backgrounds = {
      main = { image = "main.png" },
      sub = { image = "sub.png" },
      subOverlay = { image = "sub-overlay.png" },
    },
    puzzles = { [0] = { tiles = tiles } },
    textColors = {
      hint = { foreground = color(211, 212, 213), shadow = color(221, 222, 223), background = color(231, 232, 233) },
      quit = {
        [0] = { foreground = color(241, 242, 243), shadow = color(251, 252, 253), background = color(231, 232, 233) },
        [1] = { foreground = color(201, 202, 203), shadow = color(191, 192, 193), background = color(231, 232, 233) },
        [2] = { foreground = color(181, 182, 183), shadow = color(171, 172, 173), background = color(231, 232, 233) },
      },
      confirm = { foreground = color(11, 12, 13), shadow = color(21, 22, 23), background = color(31, 32, 33) },
    },
  }
  local fontPalette = {}
  for index = 1, 16 do
    fontPalette[index] = color(index, index, index)
  end
  local fakeFont = { fontDef = { palette = fontPalette } }
  local function recordingRenderer()
    local records = { draws = {}, cursors = {}, linePalettes = {} }
    -- Lease doubles mirror the pool lease surface: the
    -- palette-exact draw the renderer borrows for tiles and masks.
    local function fakeLease(image)
      return {
        image = image,
        width = 32,
        height = 32,
        draw = function(_, _, x, y, rot)
          records.draws[#records.draws + 1] = { image = image, x = x, y = y, rot = rot }
        end,
      }
    end
    local leases = { ["tile.png"] = fakeLease("tileimg"), ["pulse.png"] = fakeLease("pulseimg") }
    local renderer = AlphPuzzleSurface.newRenderer({
      manifest = manifest,
      prepared = {},
      texts = { hints = { [0] = { { tokens = {}, x = 0, y = 0 } } }, quit = { { tokens = {}, x = 0, y = 4 } } },
      clips = {},
      patches = { [1] = {}, [2] = {}, [3] = {} },
      leases = leases,
      pulseLeases = leases,
      text1 = fakeFont,
      text4 = fakeFont,
      window = {},
      prompt = nil,
    })
    renderer._drawPrepared = function() end
    renderer._drawCursor = function(_, _, sequence, cx, cy)
      records.cursors[#records.cursors + 1] = { seq = sequence, x = cx, y = cy }
    end
    renderer._drawLines = function(_, _, _, palette)
      records.linePalettes[#records.linePalettes + 1] = palette
    end
    local graphics = {
      push = function() end,
      pop = function() end,
      origin = function() end,
      intersectScissor = function() end,
      translate = function() end,
      scale = function() end,
      setColor = function() end,
      rectangle = function() end,
      draw = function(image, dx, dy, rot)
        records.draws[#records.draws + 1] = { image = image, x = dx, y = dy, rot = rot }
      end,
    }
    local placement = { frame = { x = 0, y = 0, width = 256, height = 192 }, origin = { x = 0, y = 0 }, scale = 1 }
    local plan = { panes = { { id = "sub", placement = placement }, { id = "main", placement = placement } } }
    return renderer, graphics, plan, records
  end
  local function countDrawsAt(records, dx, dy)
    local count = 0
    for _, draw in ipairs(records.draws) do
      if draw.image == "tileimg" and draw.x == dx and draw.y == dy then
        count = count + 1
      end
    end
    return count
  end
  local function originCursorAt(records, cx, cy)
    local count = 0
    for _, cursor in ipairs(records.cursors) do
      if cursor.seq == 3 and cursor.x == cx and cursor.y == cy then
        count = count + 1
      end
    end
    return count
  end

  local function drawableStatus(screen)
    local status = screen:status()
    local view = {}
    for key, value in pairs(status.view) do
      view[key] = value
    end
    view.marks = nil
    status.view = view
    return status
  end

  local screen = openPuzzle(0)
  Drive.enterBoard(screen)
  local x, y = Drive.tileCenter(0, 1)
  Drive.pointerDown(screen, Pointer, x, y)
  local renderer, graphics, plan, records = recordingRenderer()
  renderer:drawPair(graphics, drawableStatus(screen), plan)
  Assert.equal(originCursorAt(records, 48, 48), 1, "pickup: the origin cursor draws immediately at the cell center")
  Assert.equal(
    countDrawsAt(records, 29, 30),
    1,
    "pickup: the lifted tile draws at anchor + (-1,0) rotation offset - (2,2) + origin (-16,-16)"
  )
  Assert.isTrue(
    records.linePalettes[1].foreground.r == 211 and records.linePalettes[1].foreground.g == 212,
    "the hint palette resolves from BG bank 3, not the font palette"
  )
  Assert.equal(records.linePalettes[1].background.a, 0, "the hint background slot is the transparent index 0")
  Assert.isTrue(
    records.linePalettes[2].foreground.r == 181,
    "the selected Quit palette is BG bank-3 sequence 2, not font slots"
  )
  Drive.stepScreen(screen, 3)
  renderer, graphics, plan, records = recordingRenderer()
  renderer:drawPair(graphics, drawableStatus(screen), plan)
  Assert.equal(Drive.phaseOf(screen), "holding")
  Assert.equal(originCursorAt(records, 48, 48), 1, "holding entry: the cursor still draws at the lift anchor")
  Assert.equal(countDrawsAt(records, 29, 30), 1, "holding entry: the tile still draws at the lift position")
  Assert.equal(countDrawsAt(records, 45, 46), 0, "holding entry: no sprite jumps to the hover bookkeeping position")
  local toX, toY = Drive.tileCenter(2, 1)
  Drive.pointerMove(screen, Pointer, toX, toY)
  Drive.stepScreen(screen, 1)
  renderer, graphics, plan, records = recordingRenderer()
  renderer:drawPair(graphics, drawableStatus(screen), plan)
  Assert.equal(originCursorAt(records, toX, toY), 1, "the first held sample moves the cursor to the clamped pointer")
  Assert.equal(
    countDrawsAt(records, toX - 19, toY - 18),
    1,
    "the held tile rides the cursor with rotation offset, -2, and origin"
  )
  Drive.pointerUp(screen, Pointer, toX, toY)
  Drive.waitIdle(screen)
  screen:dispose()

  local rotating = openPuzzle(0)
  Drive.enterBoard(rotating)
  Drive.pointerDown(rotating, Pointer, x, y)
  Drive.stepScreen(rotating, 1)
  Drive.pointerUp(rotating, Pointer, x, y)
  renderer, graphics, plan, records = recordingRenderer()
  renderer:drawPair(graphics, drawableStatus(rotating), plan)
  Assert.equal(Drive.phaseOf(rotating), "rotate")
  Assert.equal(originCursorAt(records, 48, 48), 1, "rotation: the origin cursor stays visible")
  Assert.equal(
    countDrawsAt(records, 29, 30),
    1,
    "rotation: the tile keeps its lift position with the old rotation offset"
  )
  Drive.waitIdle(rotating)
  renderer, graphics, plan, records = recordingRenderer()
  renderer:drawPair(graphics, drawableStatus(rotating), plan)
  Assert.equal(originCursorAt(records, 48, 48), 0, "deselection hides the origin cursor")
  Assert.equal(countDrawsAt(records, 31, 31), 1, "after the turn the tile rests at center + the new rotation offset + origin")
  Assert.isTrue(records.linePalettes[2].foreground.r == 241, "the idle Quit palette is BG bank-3 sequence 0")
  rotating:dispose()
end

-- The confirmation glyphs and the window fill share the one
-- prepared FontPal1 triple from the manifest: the borrowed Font1
-- renderer's own (member-7) palette and window background never
-- supply either color.
function T.tests.the_confirmation_draws_with_the_fontpal1_triple_for_glyphs_and_fill()
  local AlphPuzzleSurface = require("game.hgss.src.alph.AlphPuzzleSurface")
  local AlphPuzzle = require("libs.hgss.src.field.AlphPuzzle")
  local function color(r, g, b)
    return { r = r, g = g, b = b }
  end
  local glyphPalettes = {}
  local text1 = {
    fontDef = { palette = {} },
    drawLineWithPalette = function(_, _, _, _, palette)
      glyphPalettes[#glyphPalettes + 1] = palette
    end,
    windowBackgroundColor = function()
      error("the confirmation fill never borrows the font palette background", 0)
    end,
  }
  local windowFills = {}
  local tiles = {}
  for tileId = 1, 16 do
    tiles[tileId] = { image = "tile.png", width = 32, height = 32, offsetX = -16, offsetY = -16 }
  end
  local renderer = AlphPuzzleSurface.newRenderer({
    manifest = {
      backgrounds = {
        main = { image = "main.png" },
        sub = { image = "sub.png" },
        subOverlay = { image = "sub-overlay.png" },
      },
      puzzles = { [0] = { tiles = tiles } },
      textColors = {
        hint = { foreground = color(1, 1, 1), shadow = color(2, 2, 2), background = color(3, 3, 3) },
        quit = {
          [0] = { foreground = color(1, 1, 1), shadow = color(2, 2, 2), background = color(3, 3, 3) },
          [1] = { foreground = color(1, 1, 1), shadow = color(2, 2, 2), background = color(3, 3, 3) },
          [2] = { foreground = color(1, 1, 1), shadow = color(2, 2, 2), background = color(3, 3, 3) },
        },
        confirm = { foreground = color(11, 12, 13), shadow = color(21, 22, 23), background = color(31, 32, 33) },
      },
    },
    prepared = {},
    texts = {
      hints = { [0] = {} },
      quit = {},
      confirmQuit = { { tokens = {}, x = 0, y = 0 } },
    },
    clips = {},
    patches = {},
    leases = { ["tile.png"] = { image = "tileimg", draw = function() end } },
    pulseLeases = {},
    text1 = text1,
    text4 = text1,
    window = {
      drawWindow = function(_, box, frameIndex, background)
        windowFills[#windowFills + 1] = { box = box, frameIndex = frameIndex, background = background }
      end,
    },
    prompt = nil,
  })
  renderer._drawPrepared = function() end
  renderer._drawCursor = function() end
  local graphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function() end,
    rectangle = function() end,
    draw = function() end,
  }
  local placement = { frame = { x = 0, y = 0, width = 256, height = 192 }, origin = { x = 0, y = 0 }, scale = 1 }
  local view = {
    phase = "confirmPrint",
    puzzleId = 0,
    tiles = AlphPuzzle.new(0):snapshot(),
    brightness = 0,
    confirmVisible = true,
    confirmRevealed = 0,
    cursorSeq = 0,
    cursorElapsed = 0,
    frameIndex = 3,
    prompt = { visible = false, cursorIndex = 1 },
  }
  renderer:drawPair(graphics, { view = view }, { panes = { { id = "main", placement = placement } } })
  Assert.equal(#windowFills, 1, "the confirmation window fills once")
  Assert.deepEqual(
    windowFills[1].background,
    { 31 / 255, 32 / 255, 33 / 255, 1 },
    "the window fill is the FontPal1 background entry, normalized"
  )
  Assert.equal(#glyphPalettes, 1, "the confirmation line draws once")
  Assert.deepEqual(glyphPalettes[1].foreground, color(11, 12, 13), "the glyph foreground is FontPal1 slot 1")
  Assert.deepEqual(glyphPalettes[1].shadow, color(21, 22, 23), "the glyph shadow is FontPal1 slot 2")
  Assert.deepEqual(
    glyphPalettes[1].background,
    color(31, 32, 33),
    "the glyph background is the opaque FontPal1 slot 15"
  )
  renderer:release()
end

-- Scope adoption is part of the protected publication: when the
-- candidate's adoption/retirement fails, the screen fails through
-- the normal path, advertises no bundle, and releases the lease
-- exactly once.
function T.tests.a_failed_adoption_never_publishes_a_usable_bundle()
  local ScreenState = Drive.requireScreenState()
  local releases = 0
  local lease = {
    prepare = function()
      return {
        kind = "ready",
        assets = { renderer = {} },
        adopt = function()
          return "injected adoption failure"
        end,
      }
    end,
    release = function()
      releases = releases + 1
    end,
  }
  local screen = ScreenState.new({
    puzzleId = 0,
    lease = lease,
    effect = function() end,
    inputMode = "touch",
    measureDisplay = function()
      return Drive.measurement(256, 192)
    end,
  })
  screen:updateFixed({})
  local status = screen:status()
  Assert.isTrue(
    status.preparationError ~= nil and status.preparationError:find("injected adoption failure", 1, true) ~= nil,
    "the adoption failure surfaces as the preparation diagnostic"
  )
  Assert.isNil(status.assets, "a failed adoption never advertises its bundle")
  Assert.isNil(screen:takeResult(), "a failed adoption publishes no result")
  screen:dispose()
  Assert.equal(releases, 1, "the lease releases exactly once")
end

function T.tests.failed_preparation_publishes_no_board_and_no_result()
  local lease, releases = Drive.failingLease("acceptance injected preparation failure")
  local screen = Drive.openScreen(1, lease)
  for _ = 1, 8 do
    screen:updateFixed({})
  end
  local status = screen:status()
  Assert.isTrue(
    status.preparationError ~= nil or Drive.phaseOf(screen) == "failed",
    "the failed preparation lands in the published status"
  )
  Assert.isNil(screen:takeResult(), "a failed board publishes no result")
  screen:dispose()
  Assert.equal(releases(), 1, "the failed lease releases exactly once")
end

return T
