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
    { 1, 1, 0, true }, { 0, 4, 3, false }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 1, 2, 0, true }, { 0, 1, 1, false }, { 3, 2, 0, true }, { 4, 2, 0, true },
    { 4, 5, 1, false }, { 2, 3, 0, true }, { 5, 2, 2, false }, { 4, 3, 0, true },
    { 1, 4, 0, true }, { 2, 4, 0, true }, { 3, 4, 0, true }, { 4, 4, 0, true },
  },
  [1] = {
    { 2, 5, 2, false }, { 0, 3, 3, false }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 4, 5, 1, false }, { 5, 4, 2, false }, { 3, 2, 0, true }, { 4, 2, 0, true },
    { 1, 3, 0, true }, { 1, 0, 3, false }, { 3, 3, 0, true }, { 4, 3, 0, true },
    { 1, 4, 0, true }, { 3, 0, 2, false }, { 3, 4, 0, true }, { 5, 2, 3, false },
  },
  [2] = {
    { 0, 4, 3, false }, { 2, 1, 0, true }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 1, 2, 0, true }, { 2, 2, 0, true }, { 1, 5, 2, false }, { 0, 3, 0, false },
    { 0, 1, 0, false }, { 4, 0, 0, false }, { 2, 0, 1, false }, { 2, 5, 1, false },
    { 5, 3, 3, false }, { 5, 2, 2, false }, { 3, 4, 0, true }, { 4, 4, 0, true },
  },
  [3] = {
    { 4, 0, 3, false }, { 0, 3, 3, false }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 1, 5, 2, false }, { 2, 2, 0, true }, { 3, 2, 0, true }, { 2, 5, 1, false },
    { 2, 0, 0, false }, { 5, 2, 3, false }, { 5, 4, 3, false }, { 4, 3, 0, true },
    { 0, 2, 2, false }, { 3, 0, 3, false }, { 0, 1, 2, false }, { 4, 4, 0, true },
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

function T.tests.cancellation_snaps_without_a_drop_and_foreign_pointers_are_ignored()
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
  local cueBefore = #sounds
  screen:cancelPointerCapture()
  Drive.pointerUp(screen, Pointer, toX, toY)
  Drive.waitIdle(screen)
  Assert.deepEqual(
    Drive.tileOf(screen, 6),
    { id = 6, x = 0, z = 1, rotation = 1, immovable = false },
    "cancellation returns the tile without a drop"
  )
  Assert.equal(#sounds, cueBefore, "cancellation voices no drop or rejection cue")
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
    { puzzleId = 2, solved = false, inputMode = "touch" },
    "the confirmed quit reports the board unsolved in touch mode"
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
